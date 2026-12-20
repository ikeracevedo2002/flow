//! La réplica en memoria de Flow Cloud (`lib/web/cloud_store.dart`).
//!
//! Lee con un cursor por `rev` y escribe con el RPC `push_changes`, el mismo
//! que usa la app móvil, con concurrencia optimista (`base_rev`).

use std::collections::HashMap;
use std::sync::Arc;

use chrono::Utc;
use serde_json::{Value, json};
use uuid::Uuid;

use crate::api::{Remote, Write, parse_rows};
use crate::error::{ApiError, StoreError};
use crate::model::{AccountYield, CloudRow, IngestSettings, Json, RawRow, Row, TokenKind, now_iso};

/// Filas por página al descargar.
const PAGE: usize = 1000;
/// Quién firma los cambios (`updated_by`).
pub const WRITER: &str = "desktop";

/// Réplica de las entidades del usuario. Las filas son inmutables y se
/// comparten (`Arc`), así que clonar el almacén es barato: cada cambio
/// publica una copia nueva a la interfaz.
#[derive(Clone, Debug, Default)]
pub struct CloudStore {
    rows: HashMap<String, Row>,
    cursor: i64,
    /// Transacciones vivas, la más reciente primero.
    tx_order: Vec<Row>,
    balances: HashMap<String, f64>,
    /// Cuentas con rendimiento, por uuid de cuenta.
    pub yields: HashMap<String, AccountYield>,
    /// Si la base de datos tiene la migración de rendimientos.
    pub yields_available: bool,
    /// Falta la primera descarga.
    pub loading: bool,
}

impl CloudStore {
    /// Un almacén vacío que aún no ha descargado nada.
    pub fn new() -> Self {
        Self { loading: true, ..Self::default() }
    }

    // ---- Lectura --------------------------------------------------------

    fn of_kind<'a, 'k>(&'a self, kind: &'k str) -> impl Iterator<Item = &'a Row> + use<'a, 'k> {
        self.rows.values().filter(move |row| row.kind == kind && !row.deleted)
    }

    /// Todas las cuentas, por `sortOrder`.
    pub fn accounts(&self) -> Vec<Row> {
        let mut accounts: Vec<Row> = self.of_kind("account").cloned().collect();
        accounts.sort_by(|a, b| {
            a.num("sortOrder").total_cmp(&b.num("sortOrder")).then_with(|| a.uuid.cmp(&b.uuid))
        });
        accounts
    }

    /// Las cuentas no archivadas.
    pub fn active_accounts(&self) -> Vec<Row> {
        self.accounts().into_iter().filter(|a| !a.flag("archived")).collect()
    }

    /// Todas las categorías, por nombre.
    pub fn categories(&self) -> Vec<Row> {
        let mut categories: Vec<Row> = self.of_kind("category").cloned().collect();
        categories.sort_by(|a, b| a.name().cmp(b.name()).then_with(|| a.uuid.cmp(&b.uuid)));
        categories
    }

    /// Transacciones vivas (no borradas ni en la papelera), la más reciente primero.
    pub fn transactions(&self) -> &[Row] {
        &self.tx_order
    }

    /// Una entidad por tipo y uuid (aunque esté borrada en la nube).
    pub fn row(&self, kind: &str, uuid: Option<&str>) -> Option<&Row> {
        self.rows.get(&format!("{kind}/{}", uuid?))
    }

    /// Una entidad viva por tipo y uuid.
    pub fn live(&self, kind: &str, uuid: Option<&str>) -> Option<&Row> {
        self.row(kind, uuid).filter(|row| !row.deleted)
    }

    /// Saldo de una cuenta: suma de sus transacciones confirmadas.
    pub fn balance_of(&self, account_uuid: &str) -> f64 {
        self.balances.get(account_uuid).copied().unwrap_or(0.0)
    }

    /// La cuenta o categoría ya llamada `name` (los nombres son únicos).
    pub fn with_name(&self, kind: &str, name: &str, except_uuid: Option<&str>) -> Option<&Row> {
        let wanted = name.trim().to_lowercase();
        self.of_kind(kind)
            .find(|row| Some(row.uuid.as_str()) != except_uuid && row.name().trim().to_lowercase() == wanted)
    }

    /// Si alguna transacción viva usa la cuenta.
    pub fn account_has_transactions(&self, account_uuid: &str) -> bool {
        self.tx_order.iter().any(|tx| tx.account_uuid() == Some(account_uuid))
    }

    /// Cursor de la última revisión descargada.
    #[cfg(test)]
    pub fn cursor(&self) -> i64 {
        self.cursor
    }

    /// Carga filas sin servidor, para demos y pruebas.
    #[cfg(test)]
    pub fn load(&mut self, rows: impl IntoIterator<Item = CloudRow>) {
        for row in rows {
            self.cursor = self.cursor.max(row.rev);
            self.rows.insert(row.key(), Arc::new(row));
        }
        self.loading = false;
        self.reindex();
    }

    fn reindex(&mut self) {
        let mut txs: Vec<Row> = self
            .rows
            .values()
            .filter(|row| row.kind == "transaction" && !row.deleted && !row.is_tx_deleted())
            .cloned()
            .collect();
        txs.sort_by(|a, b| b.transaction_date().cmp(&a.transaction_date()).then_with(|| a.uuid.cmp(&b.uuid)));
        let mut balances: HashMap<String, f64> = HashMap::new();
        for tx in txs.iter().filter(|tx| !tx.is_pending()) {
            if let Some(account) = tx.account_uuid() {
                *balances.entry(account.to_owned()).or_insert(0.0) += tx.amount();
            }
        }
        self.tx_order = txs;
        self.balances = balances;
    }

    // ---- Sincronización -------------------------------------------------

    /// Mezcla filas descargadas: la de mayor `rev` gana. Devuelve si cambió algo.
    pub fn merge(&mut self, raws: impl IntoIterator<Item = RawRow>) -> bool {
        let mut changed = false;
        for raw in raws {
            let row = CloudRow::from(raw);
            self.cursor = self.cursor.max(row.rev);
            let key = row.key();
            if self.rows.get(&key).is_some_and(|known| known.rev > row.rev) {
                continue;
            }
            self.rows.insert(key, Arc::new(row));
            changed = true;
        }
        if changed {
            self.reindex();
        }
        changed
    }

    /// Descarga todo lo que cambió desde el último cursor. Devuelve si cambió algo.
    pub fn refresh(&mut self, remote: &dyn Remote) -> Result<bool, ApiError> {
        let mut changed = false;
        loop {
            let page = remote.select(
                "sync_entities",
                &[
                    ("select", "entity_type,uuid,data,deleted,rev".into()),
                    ("rev", format!("gt.{}", self.cursor)),
                    ("order", "rev.asc".into()),
                    ("limit", PAGE.to_string()),
                ],
            )?;
            let rows = parse_rows(&page)?;
            let count = rows.len();
            changed |= self.merge(rows);
            if count < PAGE {
                break;
            }
        }
        if self.loading {
            self.loading = false;
            changed = true;
        }
        Ok(changed)
    }

    /// Guarda varias entidades de un tipo con una sola llamada a `push_changes`.
    ///
    /// Las que cambiaron en otro sitio entretanto no se guardan: se recargan
    /// los datos y se devuelve [`StoreError::Conflict`] después de guardar las demás.
    pub fn save_all(
        &mut self,
        remote: &dyn Remote,
        kind: &str,
        items: Vec<(String, Json)>,
    ) -> Result<(), StoreError> {
        if items.is_empty() {
            return Ok(());
        }
        let changes: Vec<Value> = items
            .iter()
            .map(|(uuid, data)| {
                json!({
                    "entity_type": kind,
                    "uuid": uuid,
                    "data": data,
                    "deleted": false,
                    "base_rev": self.row(kind, Some(uuid)).map(|row| row.rev),
                })
            })
            .collect();
        let response = remote.rpc("push_changes", &json!({ "changes": changes, "writer": WRITER }))?;

        let by_uuid: HashMap<&str, &Json> = items.iter().map(|(uuid, data)| (uuid.as_str(), data)).collect();
        for applied in response.get("applied").and_then(Value::as_array).into_iter().flatten() {
            let (Some(uuid), Some(rev)) =
                (applied.get("uuid").and_then(Value::as_str), applied.get("rev").and_then(Value::as_i64))
            else {
                continue;
            };
            let Some(data) = by_uuid.get(uuid) else { continue };
            let row = CloudRow {
                kind: kind.to_owned(),
                uuid: uuid.to_owned(),
                data: (*data).clone(),
                rev,
                deleted: false,
            };
            self.rows.insert(row.key(), Arc::new(row));
        }
        self.reindex();

        let conflicts = response.get("conflicts").and_then(Value::as_array).is_some_and(|c| !c.is_empty());
        if conflicts {
            self.refresh(remote)?;
            return Err(StoreError::Conflict);
        }
        Ok(())
    }

    /// Guarda una sola entidad.
    pub fn save(
        &mut self,
        remote: &dyn Remote,
        kind: &str,
        uuid: &str,
        data: Json,
    ) -> Result<(), StoreError> {
        self.save_all(remote, kind, vec![(uuid.to_owned(), data)])
    }

    /// Aplica `update` al JSON guardado de cada transacción y las guarda juntas.
    pub fn update_transactions(
        &mut self,
        remote: &dyn Remote,
        uuids: &[String],
        update: impl Fn(&mut Json),
    ) -> Result<(), StoreError> {
        let items = uuids
            .iter()
            .filter_map(|uuid| self.row("transaction", Some(uuid)))
            .map(|tx| {
                let mut data = tx.data.clone();
                update(&mut data);
                (tx.uuid.clone(), data)
            })
            .collect();
        self.save_all(remote, "transaction", items)
    }

    /// Borra transacciones como la papelera de la app (borrado lógico).
    pub fn delete_transactions(&mut self, remote: &dyn Remote, uuids: &[String]) -> Result<(), StoreError> {
        let now = now_iso();
        self.update_transactions(remote, uuids, |data| {
            data.insert("isDeleted".into(), json!(true));
            data.insert("deletedDate".into(), json!(now));
        })
    }

    /// Confirma transacciones pendientes.
    pub fn confirm_transactions(&mut self, remote: &dyn Remote, uuids: &[String]) -> Result<(), StoreError> {
        self.update_transactions(remote, uuids, |data| {
            data.insert("isPending".into(), json!(false));
        })
    }

    // ---- Constructores de JSON (idénticos a los de la web y la app) -------

    /// El JSON de una cuenta, exactamente como lo escribe `Account.toJson`.
    pub fn account_json(&self, spec: &AccountSpec) -> Json {
        let existing = self.row("account", Some(&spec.uuid));
        let mut data = Json::new();
        data.insert("createdDate".into(), json!(now_iso()));
        data.insert("creditLimit".into(), Value::Null);
        data.insert("colorSchemeName".into(), Value::Null);
        if let Some(existing) = existing {
            for (key, value) in &existing.data {
                data.insert(key.clone(), value.clone());
            }
        }
        data.insert("uuid".into(), json!(spec.uuid));
        data.insert("name".into(), json!(spec.name.trim()));
        data.insert("currency".into(), json!(spec.currency));
        data.insert("type".into(), json!(spec.kind));
        data.insert("iconCode".into(), json!(spec.icon_code));
        data.insert("excludeFromTotalBalance".into(), json!(spec.exclude_from_total));
        data.insert("archived".into(), json!(spec.archived));
        let sort_order = match (spec.sort_order, existing.and_then(|e| e.data.get("sortOrder"))) {
            (Some(order), _) => json!(order),
            (None, Some(order)) => order.clone(),
            (None, None) => {
                let max = self.accounts().iter().map(|a| a.num("sortOrder") as i64).fold(-1, i64::max);
                json!(max + 1)
            }
        };
        data.insert("sortOrder".into(), sort_order);
        data
    }

    /// El JSON de una categoría, exactamente como lo escribe `Category.toJson`.
    pub fn category_json(&self, uuid: &str, name: &str, icon_code: &str) -> Json {
        let mut data = Json::new();
        data.insert("createdDate".into(), json!(now_iso()));
        data.insert("colorSchemeName".into(), Value::Null);
        if let Some(existing) = self.row("category", Some(uuid)) {
            for (key, value) in &existing.data {
                data.insert(key.clone(), value.clone());
            }
        }
        data.insert("uuid".into(), json!(uuid));
        data.insert("name".into(), json!(name.trim()));
        data.insert("iconCode".into(), json!(icon_code));
        data
    }

    /// El JSON de una transacción. Parte del JSON guardado para conservar lo que
    /// la web no edita (etiquetas, adjuntos, ubicación, extensiones).
    pub fn transaction_json(&self, spec: &TransactionSpec, id: &str) -> Json {
        let existing = self.row("transaction", Some(id));
        let currency = self
            .row("account", Some(&spec.account_uuid))
            .and_then(|account| account.data.get("currency").cloned())
            .unwrap_or(Value::Null);
        let mut data = Json::new();
        data.insert("createdDate".into(), json!(now_iso()));
        data.insert("isDeleted".into(), json!(false));
        data.insert("deletedDate".into(), Value::Null);
        data.insert("location".into(), Value::Null);
        data.insert("subtype".into(), Value::Null);
        data.insert("extra".into(), Value::Null);
        data.insert("extraTags".into(), json!([]));
        data.insert("tagsUuids".into(), json!([]));
        data.insert("attachmentsUuids".into(), json!([]));
        if let Some(existing) = existing {
            for (key, value) in &existing.data {
                data.insert(key.clone(), value.clone());
            }
        }
        data.insert("uuid".into(), json!(id));
        data.insert("title".into(), json!(spec.title));
        data.insert("amount".into(), json!(spec.signed_amount));
        data.insert("currency".into(), currency);
        data.insert("accountUuid".into(), json!(spec.account_uuid));
        data.insert("categoryUuid".into(), json!(spec.category_uuid));
        data.insert("transactionDate".into(), json!(crate::model::iso_utc(spec.date.with_timezone(&Utc))));
        data.insert("description".into(), json!(spec.description));
        data.insert("isPending".into(), json!(spec.is_pending));
        data
    }

    /// Crea o actualiza una cuenta; devuelve su uuid.
    pub fn save_account(&mut self, remote: &dyn Remote, spec: &AccountSpec) -> Result<String, StoreError> {
        let data = self.account_json(spec);
        self.save(remote, "account", &spec.uuid, data)?;
        Ok(spec.uuid.clone())
    }

    /// Crea o actualiza una categoría; devuelve su uuid.
    pub fn save_category(
        &mut self,
        remote: &dyn Remote,
        uuid: Option<&str>,
        name: &str,
        icon_code: &str,
    ) -> Result<String, StoreError> {
        let id = uuid.map_or_else(|| Uuid::new_v4().to_string(), str::to_owned);
        let data = self.category_json(&id, name, icon_code);
        self.save(remote, "category", &id, data)?;
        Ok(id)
    }

    /// Crea o actualiza una transacción; devuelve su uuid.
    pub fn save_transaction(
        &mut self,
        remote: &dyn Remote,
        spec: &TransactionSpec,
    ) -> Result<String, StoreError> {
        let id = spec.uuid.clone().unwrap_or_else(|| Uuid::new_v4().to_string());
        let data = self.transaction_json(spec, &id);
        self.save(remote, "transaction", &id, data)?;
        Ok(id)
    }

    // ---- Rendimientos ---------------------------------------------------

    /// Suma los intereses pendientes del día y carga las tasas. Si la base de
    /// datos no tiene la migración, la función queda oculta.
    pub fn start_yields(&mut self, remote: &dyn Remote) {
        match remote.rpc("accrue_my_yields", &json!({})).and_then(|_| self.load_yields(remote)) {
            Ok(()) => self.yields_available = true,
            Err(error) => log::debug!("rendimientos no disponibles: {error}"),
        }
    }

    /// Carga `account_yields` y `yield_rates`.
    pub fn load_yields(&mut self, remote: &dyn Remote) -> Result<(), ApiError> {
        let today = chrono::Local::now().format("%Y-%m-%d").to_string();
        let settings =
            remote.select("account_yields", &[("select", "account_uuid,enabled,email_keywords".into())])?;
        let rates = remote.select(
            "yield_rates",
            &[
                ("select", "account_uuid,annual_rate,effective_from,source".into()),
                ("effective_from", format!("lte.{today}")),
                ("order", "effective_from.desc".into()),
            ],
        )?;
        let rates: Vec<Value> = rates.as_array().cloned().unwrap_or_default();
        self.yields = settings
            .as_array()
            .into_iter()
            .flatten()
            .map(|row| {
                let uuid = row.get("account_uuid").and_then(Value::as_str).unwrap_or("");
                let own: Vec<Value> = rates
                    .iter()
                    .filter(|r| r.get("account_uuid").and_then(Value::as_str) == Some(uuid))
                    .cloned()
                    .collect();
                (uuid.to_owned(), AccountYield::from_rows(row, &own))
            })
            .collect();
        self.yields_available = true;
        Ok(())
    }

    /// Activa o desactiva el rendimiento de una cuenta, o cambia su tasa (desde
    /// hoy) o las palabras que identifican los correos del banco.
    pub fn save_yield(
        &mut self,
        remote: &dyn Remote,
        account_uuid: &str,
        enabled: bool,
        annual_rate: Option<f64>,
        email_keywords: &[String],
    ) -> Result<(), ApiError> {
        let existing = self.yields.get(account_uuid).cloned();
        match &existing {
            None if !enabled => return Ok(()),
            None => remote.write(
                Write::Insert,
                "account_yields",
                &[],
                &json!({"account_uuid": account_uuid, "enabled": true, "email_keywords": email_keywords}),
            )?,
            Some(_) => remote.write(
                Write::Update,
                "account_yields",
                &[("account_uuid", format!("eq.{account_uuid}"))],
                &json!({"enabled": enabled, "email_keywords": email_keywords, "updated_at": now_iso()}),
            )?,
        }
        let changed = annual_rate.is_some() && annual_rate != existing.as_ref().and_then(|y| y.annual_rate);
        if let (true, Some(rate), Some(user_id)) = (enabled && changed, annual_rate, remote.user_id()) {
            remote.write(
                Write::Upsert("user_id,account_uuid,effective_from"),
                "yield_rates",
                &[],
                &json!({
                    "user_id": user_id,
                    "account_uuid": account_uuid,
                    "annual_rate": rate,
                    "effective_from": chrono::Local::now().format("%Y-%m-%d").to_string(),
                    "source": "manual",
                }),
            )?;
        }
        self.load_yields(remote)
    }

    /// Hace que el saldo de la cuenta sea `balance`; la diferencia se apunta
    /// como rendimientos (en cuentas con rendimiento) o como ajuste de saldo.
    pub fn set_account_balance(
        &mut self,
        remote: &dyn Remote,
        account_uuid: &str,
        balance: f64,
        as_interest: Option<bool>,
    ) -> Result<Value, ApiError> {
        let result = remote.rpc(
            "set_account_balance",
            &json!({"account_uuid": account_uuid, "balance": balance, "as_interest": as_interest}),
        )?;
        self.refresh(remote)?;
        Ok(result)
    }
}

/// Lo que define una cuenta al guardarla.
#[derive(Clone, Debug)]
pub struct AccountSpec {
    /// Identificador.
    pub uuid: String,
    /// Nombre.
    pub name: String,
    /// Moneda ISO.
    pub currency: String,
    /// Tipo: `debit`, `savings`, `creditLine`, `loan`, `asset`, `other`.
    pub kind: String,
    /// Icono (`iconCode`).
    pub icon_code: String,
    /// Excluir del patrimonio total.
    pub exclude_from_total: bool,
    /// Archivada.
    pub archived: bool,
    /// Posición; si falta, la que ya tenía o al final.
    pub sort_order: Option<i64>,
}

impl AccountSpec {
    /// Una cuenta nueva de débito con un uuid nuevo.
    pub fn new(name: &str, currency: &str, icon_code: &str) -> Self {
        Self {
            uuid: Uuid::new_v4().to_string(),
            name: name.to_owned(),
            currency: currency.to_owned(),
            kind: "debit".to_owned(),
            icon_code: icon_code.to_owned(),
            exclude_from_total: false,
            archived: false,
            sort_order: None,
        }
    }
}

/// Lo que define una transacción al guardarla.
#[derive(Clone, Debug)]
pub struct TransactionSpec {
    /// uuid de la que se edita; `None` para una nueva.
    pub uuid: Option<String>,
    /// Título.
    pub title: String,
    /// Importe con signo (negativo es gasto).
    pub signed_amount: f64,
    /// Cuenta.
    pub account_uuid: String,
    /// Categoría.
    pub category_uuid: Option<String>,
    /// Fecha y hora.
    pub date: chrono::DateTime<chrono::Local>,
    /// Notas.
    pub description: Option<String>,
    /// Pendiente de confirmar.
    pub is_pending: bool,
}

impl TransactionSpec {}

// ---- Importación de pagos ---------------------------------------------------

/// Carga los ajustes de importación.
pub fn load_ingest_settings(remote: &dyn Remote) -> Result<IngestSettings, ApiError> {
    let rows = remote.select("ingest_settings", &[("select", "*".into()), ("limit", "1".into())])?;
    Ok(rows.as_array().and_then(|rows| rows.first()).map(IngestSettings::from_json).unwrap_or_default())
}

/// Guarda los ajustes de importación.
pub fn save_ingest_settings(remote: &dyn Remote, settings: &IngestSettings) -> Result<(), ApiError> {
    let user_id = remote.user_id().ok_or(ApiError::NotSignedIn)?;
    let mut body = settings.to_json();
    body["user_id"] = json!(user_id);
    remote.write(Write::Upsert(""), "ingest_settings", &[], &body)
}

/// Los tokens de acceso del usuario (sin la columna `scopes` en bases antiguas).
pub fn ingest_tokens(remote: &dyn Remote) -> Result<Vec<Value>, ApiError> {
    const COLUMNS: &str = "id,name,token_hint,created_at,last_used_at,revoked";
    let query = |columns: String| [("select", columns), ("order", "created_at.desc".into())];
    let rows = match remote.select("ingest_tokens", &query(format!("{COLUMNS},scopes"))) {
        Ok(rows) => rows,
        Err(ApiError::Http { .. }) => remote.select("ingest_tokens", &query(COLUMNS.to_owned()))?,
        Err(other) => return Err(other),
    };
    Ok(rows.as_array().cloned().unwrap_or_default())
}

/// Crea un token personal `flw_…`; el texto solo se devuelve aquí.
pub fn create_access_token(remote: &dyn Remote, name: &str, kind: TokenKind) -> Result<String, ApiError> {
    let value = if kind == TokenKind::Ingest {
        remote.rpc("create_ingest_token", &json!({ "token_name": name }))?
    } else {
        remote.rpc("create_access_token", &json!({ "token_name": name, "token_scopes": kind.scopes() }))?
    };
    value.as_str().map(str::to_owned).ok_or_else(|| ApiError::Decode("el token no es texto".into()))
}

/// Revoca un token.
pub fn revoke_ingest_token(remote: &dyn Remote, id: &str) -> Result<(), ApiError> {
    remote.write(Write::Update, "ingest_tokens", &[("id", format!("eq.{id}"))], &json!({ "revoked": true }))
}

/// Los últimos 50 pagos recibidos.
pub fn ingest_events(remote: &dyn Remote) -> Result<Vec<Value>, ApiError> {
    let rows = remote.select(
        "ingest_events",
        &[
            ("select", "received_at,source,status,summary,transaction_uuid".into()),
            ("order", "received_at.desc".into()),
            ("limit", "50".into()),
        ],
    )?;
    Ok(rows.as_array().cloned().unwrap_or_default())
}

#[cfg(test)]
mod tests;
