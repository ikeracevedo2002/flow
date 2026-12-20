//! Un Flow Cloud falso, en memoria: para la opción `--demo`, las capturas de
//! pantalla y las pruebas. Imita `sync_entities` + `push_changes` (con su
//! concurrencia optimista) y las funciones y tablas que usa la interfaz.

use std::sync::{Mutex, MutexGuard};

use chrono::{Datelike, Duration, Local, TimeZone, Utc};
use serde_json::{Value, json};

use crate::api::{Remote, Write};
use crate::error::ApiError;
use crate::model::{Json, iso_utc};
use crate::presets::{ACCOUNT_PRESETS, CATEGORY_PRESETS, glyph_icon_code};

/// El usuario de la demo.
pub const DEMO_USER: &str = "00000000-0000-4000-8000-000000000001";

#[derive(Default)]
struct State {
    /// (tipo, uuid, datos, rev, borrada)
    rows: Vec<(String, String, Json, i64, bool)>,
    next_rev: i64,
    yields: Vec<Value>,
    rates: Vec<Value>,
    settings: Option<Value>,
    tokens: Vec<Value>,
    events: Vec<Value>,
    llm_key: Option<String>,
    /// Llamadas hechas (nombre del RPC o `tabla:operación`), para las pruebas.
    calls: Vec<String>,
}

/// El servidor de demostración.
pub struct DemoRemote {
    state: Mutex<State>,
}

fn http(status: u16, message: &str) -> ApiError {
    ApiError::Http { status, code: None, message: message.to_owned() }
}

impl DemoRemote {
    /// Un servidor sin datos.
    pub fn empty() -> Self {
        Self { state: Mutex::new(State { next_rev: 1, ..State::default() }) }
    }

    /// Un servidor con cuentas, categorías y un año de movimientos.
    pub fn with_demo_data() -> Self {
        let remote = Self::empty();
        {
            let mut state = remote.lock();
            for (kind, uuid, data) in demo_entities(Local::now()) {
                let rev = state.next_rev;
                state.next_rev += 1;
                state.rows.push((kind, uuid, data, rev, false));
            }
            state.yields.push(json!({"account_uuid": ACCOUNT_PRESETS[2].uuid, "enabled": true, "email_keywords": ["nu.com.co", "Cajitas"]}));
            state.rates.push(json!({"account_uuid": ACCOUNT_PRESETS[2].uuid, "annual_rate": 9.25, "effective_from": "2026-05-06", "source": "email"}));
            state.events.push(json!({"received_at": iso_utc(Utc::now() - Duration::hours(3)), "source": "apple_pay", "status": "imported", "summary": "Mercadona · -42,10 EUR", "transaction_uuid": null}));
        }
        remote
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(std::sync::PoisonError::into_inner)
    }

    /// Simula que otro dispositivo cambió una entidad: sube su `rev`.
    #[cfg(test)]
    pub fn external_update(&self, kind: &str, uuid: &str, data: Json) {
        let mut state = self.lock();
        let rev = state.next_rev;
        state.next_rev += 1;
        match state.rows.iter_mut().find(|r| r.0 == kind && r.1 == uuid) {
            Some(row) => {
                row.2 = data;
                row.3 = rev;
            }
            None => state.rows.push((kind.to_owned(), uuid.to_owned(), data, rev, false)),
        }
    }

    #[cfg(test)]
    /// Los nombres de las llamadas hechas hasta ahora.
    pub fn calls(&self) -> Vec<String> {
        self.lock().calls.clone()
    }

    fn balance(state: &State, account: &str) -> f64 {
        state
            .rows
            .iter()
            .filter(|r| r.0 == "transaction" && !r.4)
            .filter(|r| r.2.get("accountUuid").and_then(Value::as_str) == Some(account))
            .filter(|r| r.2.get("isDeleted").and_then(Value::as_bool) != Some(true))
            .filter(|r| r.2.get("isPending").and_then(Value::as_bool) != Some(true))
            .map(|r| r.2.get("amount").and_then(Value::as_f64).unwrap_or(0.0))
            .sum()
    }

    fn push_changes(state: &mut State, body: &Value) -> Value {
        let mut applied = Vec::new();
        let mut conflicts = Vec::new();
        for change in body.get("changes").and_then(Value::as_array).into_iter().flatten() {
            let kind = change["entity_type"].as_str().unwrap_or("").to_owned();
            let uuid = change["uuid"].as_str().unwrap_or("").to_owned();
            let data = change["data"].as_object().cloned().unwrap_or_default();
            let deleted = change["deleted"].as_bool().unwrap_or(false);
            let base = change["base_rev"].as_i64();
            let rev = state.next_rev;
            match state.rows.iter_mut().find(|r| r.0 == kind && r.1 == uuid) {
                None => {
                    state.rows.push((kind.clone(), uuid.clone(), data, rev, deleted));
                    state.next_rev += 1;
                    applied.push(json!({"entity_type": kind, "uuid": uuid, "rev": rev}));
                }
                Some(row) if Some(row.3) == base => {
                    if !deleted {
                        row.2 = data;
                    }
                    row.3 = rev;
                    row.4 = deleted;
                    state.next_rev += 1;
                    applied.push(json!({"entity_type": kind, "uuid": uuid, "rev": rev}));
                }
                Some(row) => conflicts.push(json!({"entity_type": kind, "uuid": uuid, "rev": row.3})),
            }
        }
        json!({"applied": applied, "conflicts": conflicts})
    }

    fn set_balance(state: &mut State, body: &Value) -> Result<Value, ApiError> {
        let account = body["account_uuid"].as_str().unwrap_or("").to_owned();
        let target = body["balance"].as_f64().unwrap_or(0.0);
        let currency = state
            .rows
            .iter()
            .find(|r| r.0 == "account" && r.1 == account && !r.4)
            .map(|r| r.2.get("currency").cloned().unwrap_or(Value::Null))
            .ok_or_else(|| http(400, "account not found"))?;
        let previous = Self::balance(state, &account);
        let difference = ((target - previous) * 100.0).round() / 100.0;
        let has_yield =
            state.yields.iter().any(|y| y["account_uuid"] == account.as_str() && y["enabled"] == true);
        let recorded = if difference == 0.0 {
            "nothing"
        } else {
            let interest = difference > 0.0 && has_yield && body["as_interest"] != json!(false);
            let uuid = uuid::Uuid::new_v4().to_string();
            let data = json!({
                "uuid": uuid, "title": if interest { "Rendimientos" } else { "Ajuste de saldo" },
                "amount": difference, "currency": currency, "accountUuid": account, "categoryUuid": null,
                "transactionDate": iso_utc(Utc::now()), "createdDate": iso_utc(Utc::now()), "isPending": false,
                "isDeleted": false, "deletedDate": null, "description": null, "location": null, "subtype": null,
                "extra": null, "extraTags": [], "tagsUuids": [], "attachmentsUuids": [],
            });
            let rev = state.next_rev;
            state.next_rev += 1;
            state.rows.push((
                "transaction".into(),
                uuid,
                data.as_object().cloned().unwrap_or_default(),
                rev,
                false,
            ));
            if interest { "interest" } else { "balance_update" }
        };
        Ok(
            json!({"previous_balance": previous, "balance": target, "difference": difference, "recorded_as": recorded}),
        )
    }
}

fn filter_param<'a>(query: &'a [(&str, String)], name: &str) -> Option<&'a str> {
    query.iter().find(|(k, _)| *k == name).map(|(_, v)| v.as_str())
}

impl Remote for DemoRemote {
    fn select(&self, table: &str, query: &[(&str, String)]) -> Result<Value, ApiError> {
        let state = self.lock();
        Ok(match table {
            "sync_entities" => {
                let after: i64 = filter_param(query, "rev")
                    .and_then(|v| v.strip_prefix("gt."))
                    .and_then(|v| v.parse().ok())
                    .unwrap_or(0);
                let limit: usize =
                    filter_param(query, "limit").and_then(|v| v.parse().ok()).unwrap_or(usize::MAX);
                let mut rows: Vec<_> = state.rows.iter().filter(|r| r.3 > after).collect();
                rows.sort_by_key(|r| r.3);
                Value::Array(
                    rows.into_iter()
                        .take(limit)
                        .map(|r| json!({"entity_type": r.0, "uuid": r.1, "data": r.2, "deleted": r.4, "rev": r.3}))
                        .collect(),
                )
            }
            "account_yields" => Value::Array(state.yields.clone()),
            "yield_rates" => Value::Array(state.rates.clone()),
            "ingest_settings" => Value::Array(state.settings.clone().into_iter().collect()),
            "ingest_tokens" => Value::Array(state.tokens.clone()),
            "ingest_events" => Value::Array(state.events.clone()),
            other => return Err(http(404, &format!("tabla desconocida: {other}"))),
        })
    }

    fn rpc(&self, function: &str, body: &Value) -> Result<Value, ApiError> {
        let mut state = self.lock();
        state.calls.push(function.to_owned());
        match function {
            "push_changes" => Ok(Self::push_changes(&mut state, body)),
            "accrue_my_yields" => Ok(json!(0)),
            "set_account_balance" => Self::set_balance(&mut state, body),
            "llm_api_key_hint" => Ok(state.llm_key.as_ref().map_or(Value::Null, |key| {
                json!(key.chars().rev().take(4).collect::<Vec<_>>().into_iter().rev().collect::<String>())
            })),
            "set_llm_api_key" => {
                let key = body["api_key"].as_str().unwrap_or("").to_owned();
                state.llm_key = (!key.is_empty()).then_some(key);
                Ok(Value::Null)
            }
            "create_ingest_token" | "create_access_token" => {
                let token = format!("flw_demo{:04}", state.tokens.len());
                let scopes = body.get("token_scopes").cloned().unwrap_or(json!(["ingest"]));
                state.tokens.push(json!({
                    "id": uuid::Uuid::new_v4().to_string(), "name": body["token_name"], "token_hint": &token[token.len() - 4..],
                    "created_at": iso_utc(Utc::now()), "last_used_at": null, "revoked": false, "scopes": scopes,
                }));
                Ok(json!(token))
            }
            other => Err(http(404, &format!("función desconocida: {other}"))),
        }
    }

    fn write(&self, op: Write, table: &str, query: &[(&str, String)], body: &Value) -> Result<(), ApiError> {
        let mut state = self.lock();
        state.calls.push(format!("{table}:{op:?}"));
        match (table, op) {
            ("account_yields", Write::Insert) => state.yields.push(body.clone()),
            ("account_yields", Write::Update) => {
                let wanted =
                    filter_param(query, "account_uuid").and_then(|v| v.strip_prefix("eq.")).unwrap_or("");
                for y in state.yields.iter_mut().filter(|y| y["account_uuid"] == wanted) {
                    if let (Some(y), Some(patch)) = (y.as_object_mut(), body.as_object()) {
                        y.extend(patch.clone());
                    }
                }
            }
            ("yield_rates", _) => state.rates.insert(0, body.clone()),
            ("ingest_settings", _) => {
                // Como el upsert de PostgREST: solo cambian las columnas que llegan.
                let mut merged = state.settings.clone().unwrap_or_else(|| json!({}));
                if let (Some(current), Some(patch)) = (merged.as_object_mut(), body.as_object()) {
                    current.extend(patch.clone());
                }
                state.settings = Some(merged);
            }
            ("ingest_tokens", Write::Update) => {
                let id = filter_param(query, "id").and_then(|v| v.strip_prefix("eq.")).unwrap_or("");
                for token in state.tokens.iter_mut().filter(|t| t["id"] == id) {
                    token["revoked"] = json!(true);
                }
            }
            _ => return Err(http(404, "escritura no soportada en la demo")),
        }
        Ok(())
    }

    fn user_id(&self) -> Option<String> {
        Some(DEMO_USER.to_owned())
    }
}

/// Las entidades de la demo: cuentas, categorías y movimientos de ~14 meses.
pub fn demo_entities(now: chrono::DateTime<Local>) -> Vec<(String, String, Json)> {
    let mut out: Vec<(String, String, Json)> = Vec::new();
    let obj = |value: Value| value.as_object().cloned().unwrap_or_default();

    for (order, preset) in ACCOUNT_PRESETS.iter().enumerate() {
        out.push((
            "account".into(),
            preset.uuid.into(),
            obj(json!({
                "uuid": preset.uuid, "name": preset.es, "currency": "EUR", "iconCode": glyph_icon_code(preset.icon),
                "type": if preset.exclude_from_total { "savings" } else { "debit" },
                "excludeFromTotalBalance": preset.exclude_from_total, "archived": false, "sortOrder": order,
                "createdDate": iso_utc(Utc::now()), "creditLimit": null, "colorSchemeName": null,
            })),
        ));
    }
    for preset in CATEGORY_PRESETS {
        out.push((
            "category".into(),
            preset.uuid.into(),
            obj(json!({
                "uuid": preset.uuid, "name": preset.es, "iconCode": glyph_icon_code(preset.icon),
                "createdDate": iso_utc(Utc::now()), "colorSchemeName": null,
            })),
        ));
    }

    let cat = |name: &str| CATEGORY_PRESETS.iter().find(|c| c.es == name).map_or("", |c| c.uuid);
    let main = ACCOUNT_PRESETS[0].uuid;
    let cash = ACCOUNT_PRESETS[1].uuid;
    let savings = ACCOUNT_PRESETS[2].uuid;
    let mut seed = 42u32;
    let mut next = move |n: u32| {
        seed = seed.wrapping_mul(1_103_515_245).wrapping_add(12_345);
        (seed >> 8) % n
    };

    let mut counter = 0u32;
    let mut push = |out: &mut Vec<(String, String, Json)>,
                    title: &str,
                    amount: f64,
                    account: &str,
                    category: Option<&str>,
                    when: chrono::DateTime<Local>,
                    pending: bool| {
        counter += 1;
        let uuid = format!("00000000-0000-4000-8000-{counter:012}");
        let tags: Vec<&str> = if pending { vec!["flow:ingest", "ingest:source:apple_pay"] } else { vec![] };
        out.push((
            "transaction".into(),
            uuid.clone(),
            obj(json!({
                "uuid": uuid, "title": title, "amount": amount, "currency": "EUR", "accountUuid": account,
                "categoryUuid": category, "transactionDate": iso_utc(when.with_timezone(&Utc)),
                "createdDate": iso_utc(when.with_timezone(&Utc)), "isPending": pending, "isDeleted": false,
                "deletedDate": null, "description": null, "location": null, "subtype": null, "extra": null,
                "extraTags": tags, "tagsUuids": [], "attachmentsUuids": [],
            })),
        ));
    };

    let at = |year: i32, month: i32, day: u32, hour: u32| {
        let total = year * 12 + (month - 1);
        let (y, m) = (total.div_euclid(12), total.rem_euclid(12) as u32 + 1);
        Local.with_ymd_and_hms(y, m, day.min(28), hour, 15, 0).earliest().unwrap_or(now)
    };

    for back in (0..14).rev() {
        let (year, month) = (now.year(), now.month() as i32 - back);
        let current = back == 0;
        let last_day = if current { now.day().max(1) } else { 28 };
        let on = |day: u32, hour: u32| at(year, month, day.min(last_day), hour);
        push(&mut out, "Nómina", 2850.0 + f64::from(next(150)), main, Some(cat("Nómina")), on(1, 9), false);
        push(&mut out, "Alquiler", -950.0, main, Some(cat("Alquiler")), on(3, 8), false);
        push(&mut out, "Netflix", -12.99, main, Some(cat("Suscripciones online")), on(5, 7), false);
        push(&mut out, "Gimnasio", -34.9, main, Some(cat("Fitness")), on(6, 10), false);
        for week in 0..5u32 {
            let day = 2 + week * 6 + next(3);
            if current && day > last_day {
                continue;
            }
            push(
                &mut out,
                "Mercadona",
                -(30.0 + f64::from(next(5500)) / 100.0),
                main,
                Some(cat("Compra")),
                on(day, 18),
                false,
            );
        }
        for _ in 0..4 {
            let day = 4 + next(22);
            if current && day > last_day {
                continue;
            }
            let (place, base) =
                [("Restaurante La Plaza", 28.0), ("Café Central", 4.5), ("Pizzería Napoli", 19.0)]
                    [next(3) as usize];
            push(
                &mut out,
                place,
                -(base + f64::from(next(900)) / 100.0),
                cash,
                Some(cat("Comer fuera")),
                on(day, 21),
                false,
            );
        }
        push(&mut out, "Abono transporte", -40.0, main, Some(cat("Transporte")), on(8, 8), false);
        push(
            &mut out,
            "Gasolina",
            -(45.0 + f64::from(next(2500)) / 100.0),
            main,
            Some(cat("Gasolina")),
            on(14, 19),
            false,
        );
        if month % 3 == 0 {
            push(
                &mut out,
                "Vuelo Madrid–Lisboa",
                -(80.0 + f64::from(next(8000)) / 100.0),
                main,
                Some(cat("Viajes")),
                on(12, 12),
                false,
            );
        }
        push(
            &mut out,
            "Rendimientos",
            18.0 + f64::from(next(900)) / 100.0,
            savings,
            None,
            on(last_day, 23),
            false,
        );
    }
    push(
        &mut out,
        "Ahorro inicial",
        12_000.0,
        savings,
        None,
        at(now.year(), now.month() as i32 - 14, 1, 9),
        false,
    );
    let yesterday = now - Duration::days(1);
    push(&mut out, "Mercadona", -42.1, main, Some(cat("Compra")), yesterday, true);
    push(
        &mut out,
        "Spotify",
        -10.99,
        main,
        Some(cat("Suscripciones online")),
        now - Duration::hours(5),
        true,
    );
    push(&mut out, "Repsol", -58.4, main, None, now - Duration::hours(30), true);
    out
}
