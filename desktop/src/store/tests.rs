//! Pruebas del almacén: mezcla por `rev`, escritura con conflictos y JSON.

use serde_json::json;

use super::*;
use crate::demo::DemoRemote;
use crate::model::CloudRow;

fn row(kind: &str, uuid: &str, rev: i64, data: Value) -> CloudRow {
    CloudRow {
        kind: kind.into(),
        uuid: uuid.into(),
        data: data.as_object().cloned().unwrap(),
        rev,
        deleted: false,
    }
}

fn raw(kind: &str, uuid: &str, rev: i64, data: Value, deleted: bool) -> RawRow {
    RawRow { entity_type: kind.into(), uuid: uuid.into(), data: data.as_object().cloned(), deleted, rev }
}

fn tx(uuid: &str, amount: f64, account: &str, date: &str, pending: bool) -> CloudRow {
    row(
        "transaction",
        uuid,
        1,
        json!({"uuid": uuid, "title": uuid, "amount": amount, "currency": "EUR", "accountUuid": account,
               "transactionDate": date, "isPending": pending, "isDeleted": false}),
    )
}

#[test]
fn merge_keeps_the_highest_rev_and_advances_the_cursor() {
    let mut store = CloudStore::new();
    assert!(store.merge([raw("account", "a1", 3, json!({"name": "Nuevo"}), false)]));
    // Una revisión más vieja de la misma entidad no pisa a la nueva.
    assert!(!store.merge([raw("account", "a1", 2, json!({"name": "Viejo"}), false)]));
    assert_eq!(store.row("account", Some("a1")).unwrap().name(), "Nuevo");
    assert_eq!(store.cursor(), 3);
    // Borrada en la nube: ya no se lista.
    store.merge([raw("account", "a1", 5, json!({"name": "Nuevo"}), true)]);
    assert!(store.accounts().is_empty());
    assert_eq!(store.cursor(), 5);
}

#[test]
fn balances_skip_pending_and_trashed_transactions() {
    let mut store = CloudStore::new();
    let mut trashed = tx("t4", -999.0, "a1", "2026-12-04T10:00:00.000Z", false);
    trashed.data.insert("isDeleted".into(), json!(true));
    store.load([
        tx("t1", 1000.0, "a1", "2026-12-01T10:00:00.000Z", false),
        tx("t2", -250.0, "a1", "2026-12-02T10:00:00.000Z", false),
        tx("t3", -40.0, "a1", "2026-12-03T10:00:00.000Z", true),
        trashed,
        tx("t5", 5.0, "a2", "2026-12-03T10:00:00.000Z", false),
    ]);
    assert_eq!(store.balance_of("a1"), 750.0);
    assert_eq!(store.balance_of("a2"), 5.0);
    assert_eq!(store.balance_of("nope"), 0.0);
    // Más reciente primero.
    let order: Vec<_> = store.transactions().iter().map(|t| t.uuid.as_str()).collect();
    assert_eq!(order, ["t3", "t5", "t2", "t1"]);
}

#[test]
fn refresh_pages_through_everything_after_the_cursor() {
    let remote = DemoRemote::empty();
    for i in 0..1203 {
        remote.external_update(
            "category",
            &format!("c{i}"),
            json!({"name": format!("Cat {i:04}")}).as_object().cloned().unwrap(),
        );
    }
    let mut store = CloudStore::new();
    assert!(store.loading);
    assert!(store.refresh(&remote).unwrap());
    assert!(!store.loading);
    assert_eq!(store.categories().len(), 1203);
    assert_eq!(store.cursor(), 1203);
    // Nada nuevo: no hay cambios.
    assert!(!store.refresh(&remote).unwrap());
    remote.external_update("category", "c0", json!({"name": "Renombrada"}).as_object().cloned().unwrap());
    assert!(store.refresh(&remote).unwrap());
    assert_eq!(store.row("category", Some("c0")).unwrap().name(), "Renombrada");
}

#[test]
fn saving_sends_base_rev_and_stores_the_new_rev() {
    let remote = DemoRemote::empty();
    let mut store = CloudStore::new();
    let spec = AccountSpec::new("Principal", "EUR", "CharacterFlowIcon:💳");
    store.save_account(&remote, &spec).unwrap();
    let first = store.row("account", Some(&spec.uuid)).unwrap().rev;

    let mut renamed = spec.clone();
    renamed.name = "  Nómina  ".into();
    store.save_account(&remote, &renamed).unwrap();
    let second = store.row("account", Some(&spec.uuid)).unwrap();
    assert!(second.rev > first);
    assert_eq!(second.name(), "Nómina");
    // El servidor aceptó el segundo guardado porque base_rev era el vigente.
    assert_eq!(remote.calls(), ["push_changes", "push_changes"]);
}

#[test]
fn a_conflict_reloads_and_reports_without_saving_that_entity() {
    let remote = DemoRemote::empty();
    let mut store = CloudStore::new();
    let spec = AccountSpec::new("Principal", "EUR", "CharacterFlowIcon:💳");
    store.save_account(&remote, &spec).unwrap();

    // Otro dispositivo cambia la cuenta antes de que guardemos.
    let mut theirs = store.row("account", Some(&spec.uuid)).unwrap().data.clone();
    theirs.insert("name".into(), json!("Cambiada en el móvil"));
    remote.external_update("account", &spec.uuid, theirs);

    let mut mine = spec.clone();
    mine.name = "Mi nombre".into();
    let other = AccountSpec::new("Otra", "EUR", "CharacterFlowIcon:💳");
    let items = vec![
        (spec.uuid.clone(), store.account_json(&mine)),
        (other.uuid.clone(), store.account_json(&other)),
    ];
    let error = store.save_all(&remote, "account", items).unwrap_err();
    assert_eq!(error, StoreError::Conflict);
    // La conflictiva se recargó con la versión de la nube; la otra sí se guardó.
    assert_eq!(store.row("account", Some(&spec.uuid)).unwrap().name(), "Cambiada en el móvil");
    assert_eq!(store.row("account", Some(&other.uuid)).unwrap().name(), "Otra");
    // Y ahora, con los datos al día, se puede guardar.
    store.save_account(&remote, &mine).unwrap();
    assert_eq!(store.row("account", Some(&spec.uuid)).unwrap().name(), "Mi nombre");
}

#[test]
fn account_json_matches_the_dart_builder() {
    let mut store = CloudStore::new();
    store.load([row(
        "account",
        "old",
        1,
        json!({"uuid": "old", "name": "A", "sortOrder": 4, "extraKey": 1, "creditLimit": 500}),
    )]);
    let mut spec = AccountSpec::new(
        " Ahorros ",
        "COP",
        "IconFlowIcon:MaterialSymbolsRounded,material_symbols_icons_flow,e2eb",
    );
    spec.exclude_from_total = true;
    let data = store.account_json(&spec);
    assert_eq!(data["name"], "Ahorros");
    assert_eq!(data["type"], "debit");
    assert_eq!(data["excludeFromTotalBalance"], true);
    assert_eq!(data["archived"], false);
    assert_eq!(data["creditLimit"], Value::Null);
    assert_eq!(data["colorSchemeName"], Value::Null);
    assert_eq!(data["sortOrder"], 5, "la siguiente tras el máximo");
    assert!(data["createdDate"].as_str().unwrap().ends_with('Z'));

    // Editar conserva lo que la web no toca y la posición.
    let mut edit = AccountSpec::new("A2", "EUR", "x");
    edit.uuid = "old".into();
    let data = store.account_json(&edit);
    assert_eq!(data["sortOrder"], 4);
    assert_eq!(data["extraKey"], 1);
    assert_eq!(data["creditLimit"], 500);
    let keys: Vec<_> = data.keys().map(String::as_str).collect();
    for key in [
        "createdDate",
        "creditLimit",
        "colorSchemeName",
        "uuid",
        "name",
        "currency",
        "type",
        "iconCode",
        "excludeFromTotalBalance",
        "archived",
        "sortOrder",
    ] {
        assert!(keys.contains(&key), "falta {key}");
    }
}

#[test]
fn category_json_matches_the_dart_builder() {
    let mut store = CloudStore::new();
    store.load([row(
        "category",
        "c1",
        1,
        json!({"uuid": "c1", "name": "Vieja", "colorSchemeName": "blue", "extra": 3}),
    )]);
    let data = store.category_json("c1", " Comida ", "CharacterFlowIcon:🍕");
    assert_eq!(data["name"], "Comida");
    assert_eq!(data["colorSchemeName"], "blue");
    assert_eq!(data["extra"], 3);
    let fresh = store.category_json("c2", "Nueva", "CharacterFlowIcon:🍕");
    assert_eq!(fresh["colorSchemeName"], Value::Null);
    assert!(fresh["createdDate"].as_str().unwrap().ends_with('Z'));
}

#[test]
fn transaction_json_has_every_field_the_app_parses() {
    let mut store = CloudStore::new();
    store.load([row("account", "a1", 1, json!({"uuid": "a1", "name": "Principal", "currency": "EUR"}))]);
    let when = chrono::DateTime::parse_from_rfc3339("2026-12-19T10:30:15.123456Z")
        .unwrap()
        .with_timezone(&chrono::Local);
    let spec = TransactionSpec {
        uuid: None,
        title: "Café".into(),
        signed_amount: -3.5,
        account_uuid: "a1".into(),
        category_uuid: None,
        date: when,
        description: None,
        is_pending: false,
    };
    let data = store.transaction_json(&spec, "t-1");
    let expected = json!({
        "uuid": "t-1", "title": "Café", "amount": -3.5, "currency": "EUR", "accountUuid": "a1",
        "categoryUuid": null, "transactionDate": "2026-12-19T10:30:15.123Z", "description": null,
        "isPending": false, "isDeleted": false, "deletedDate": null, "location": null, "subtype": null,
        "extra": null, "extraTags": [], "tagsUuids": [], "attachmentsUuids": [],
    });
    let mut actual = Value::Object(data);
    let created = actual.as_object_mut().unwrap().remove("createdDate").unwrap();
    assert!(created.as_str().unwrap().len() == 24 && created.as_str().unwrap().ends_with('Z'));
    assert_eq!(actual, expected);
}

#[test]
fn editing_a_transaction_preserves_unknown_fields_and_tags() {
    let mut store = CloudStore::new();
    store.load([
        row("account", "a1", 1, json!({"uuid": "a1", "name": "P", "currency": "EUR"})),
        row(
            "transaction",
            "t1",
            7,
            json!({"uuid": "t1", "title": "Mercadona", "amount": -10.0, "currency": "EUR", "accountUuid": "a1",
                   "extraTags": ["flow:ingest"], "tagsUuids": ["tag1"], "attachmentsUuids": ["att"],
                   "extra": "{\"k\":1}", "futureField": [1, 2], "isPending": true}),
        ),
    ]);
    let spec = TransactionSpec {
        uuid: Some("t1".into()),
        title: "Mercadona Centro".into(),
        signed_amount: -12.0,
        account_uuid: "a1".into(),
        category_uuid: Some("c".into()),
        date: chrono::Local::now(),
        description: Some("nota".into()),
        is_pending: false,
    };
    let data = store.transaction_json(&spec, "t1");
    assert_eq!(data["extraTags"], json!(["flow:ingest"]));
    assert_eq!(data["tagsUuids"], json!(["tag1"]));
    assert_eq!(data["futureField"], json!([1, 2]));
    assert_eq!(data["extra"], "{\"k\":1}");
    assert_eq!(data["title"], "Mercadona Centro");
    assert_eq!(data["isPending"], false);
}

#[test]
fn delete_is_a_soft_delete_and_confirm_clears_pending() {
    let remote = DemoRemote::with_demo_data();
    let mut store = CloudStore::new();
    store.refresh(&remote).unwrap();
    let pending: Vec<String> =
        store.transactions().iter().filter(|t| t.is_pending()).map(|t| t.uuid.clone()).collect();
    assert_eq!(pending.len(), 3);
    let main = crate::presets::ACCOUNT_PRESETS[0].uuid;
    let balance_before = store.balance_of(main);

    store.confirm_transactions(&remote, &pending[..1]).unwrap();
    assert_eq!(store.transactions().iter().filter(|t| t.is_pending()).count(), 2);
    assert!(store.balance_of(main) < balance_before);

    store.delete_transactions(&remote, &pending[1..2]).unwrap();
    let trashed = store.row("transaction", Some(&pending[1])).unwrap();
    assert!(trashed.flag("isDeleted"));
    assert!(trashed.str("deletedDate").unwrap().ends_with('Z'));
    assert!(store.transactions().iter().all(|t| t.uuid != pending[1]));
}

#[test]
fn balance_update_goes_through_the_rpc_and_refreshes() {
    let remote = DemoRemote::with_demo_data();
    let mut store = CloudStore::new();
    store.refresh(&remote).unwrap();
    store.start_yields(&remote);
    let savings = crate::presets::ACCOUNT_PRESETS[2].uuid;
    assert!(store.yields_available);
    assert_eq!(store.yields[savings].annual_rate, Some(9.25));

    let before = store.balance_of(savings);
    let result = store.set_account_balance(&remote, savings, before + 25.5, None).unwrap();
    assert_eq!(result["recorded_as"], "interest");
    assert!((store.balance_of(savings) - (before + 25.5)).abs() < 1e-6);
    let result = store.set_account_balance(&remote, savings, before + 25.5, None).unwrap();
    assert_eq!(result["recorded_as"], "nothing");
}

#[test]
fn saving_a_yield_inserts_then_updates_and_records_the_rate() {
    let remote = DemoRemote::with_demo_data();
    let mut store = CloudStore::new();
    store.refresh(&remote).unwrap();
    let main = crate::presets::ACCOUNT_PRESETS[0].uuid;
    store.save_yield(&remote, main, true, Some(4.0), &["banco".into()]).unwrap();
    assert_eq!(store.yields[main].annual_rate, Some(4.0));
    assert_eq!(store.yields[main].email_keywords, ["banco"]);
    store.save_yield(&remote, main, false, None, &[]).unwrap();
    assert!(!store.yields[main].enabled);
    // Sin fila y desactivado: no se escribe nada.
    let before = remote.calls().len();
    store.save_yield(&remote, crate::presets::ACCOUNT_PRESETS[1].uuid, false, None, &[]).unwrap();
    assert_eq!(remote.calls().len(), before);
}

#[test]
fn names_are_unique_ignoring_case_and_the_edited_row() {
    let mut store = CloudStore::new();
    store.load([row("account", "a1", 1, json!({"name": "Principal"}))]);
    assert!(store.with_name("account", " principal ", None).is_some());
    assert!(store.with_name("account", "PRINCIPAL", Some("a1")).is_none());
    assert!(store.with_name("category", "Principal", None).is_none());
}

#[test]
fn ingest_helpers_use_the_expected_tables() {
    let remote = DemoRemote::with_demo_data();
    assert_eq!(load_ingest_settings(&remote).unwrap(), IngestSettings::default());
    let settings = IngestSettings { mark_pending: false, ..IngestSettings::default() };
    save_ingest_settings(&remote, &settings).unwrap();
    assert!(!load_ingest_settings(&remote).unwrap().mark_pending);

    let token = create_access_token(&remote, "Claude Code", TokenKind::ClaudeWrite).unwrap();
    assert!(token.starts_with("flw_"));
    let tokens = ingest_tokens(&remote).unwrap();
    assert_eq!(TokenKind::of(&tokens[0]), TokenKind::ClaudeWrite);
    revoke_ingest_token(&remote, tokens[0]["id"].as_str().unwrap()).unwrap();
    assert_eq!(ingest_tokens(&remote).unwrap()[0]["revoked"], true);
    assert_eq!(ingest_events(&remote).unwrap().len(), 1);
}
