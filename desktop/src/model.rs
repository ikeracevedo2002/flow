//! Las entidades de Flow Cloud: el JSON que escribe la app móvil, tal cual.

use std::sync::Arc;

use chrono::{DateTime, Local, NaiveDateTime, TimeZone, Utc};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};

/// Un objeto JSON.
pub type Json = Map<String, Value>;

/// Una fila de `sync_entities` tal como llega del servidor.
#[derive(Clone, Debug, Deserialize)]
pub struct RawRow {
    /// `account`, `category`, `transaction`, `tag`…
    pub entity_type: String,
    /// Identificador de la entidad.
    pub uuid: String,
    /// El JSON de la entidad.
    #[serde(default)]
    pub data: Option<Json>,
    /// Si está borrada.
    #[serde(default)]
    pub deleted: bool,
    /// Número de revisión global.
    pub rev: i64,
}

/// Una entidad sincronizada, con el JSON exacto que produce la app móvil.
#[derive(Clone, Debug, PartialEq)]
pub struct CloudRow {
    /// Tipo de entidad.
    pub kind: String,
    /// Identificador.
    pub uuid: String,
    /// JSON de la entidad.
    pub data: Json,
    /// Revisión.
    pub rev: i64,
    /// Borrada en la nube.
    pub deleted: bool,
}

impl From<RawRow> for CloudRow {
    fn from(raw: RawRow) -> Self {
        Self {
            kind: raw.entity_type,
            uuid: raw.uuid,
            data: raw.data.unwrap_or_default(),
            rev: raw.rev,
            deleted: raw.deleted,
        }
    }
}

/// Fila compartida (las filas no cambian: se reemplazan).
pub type Row = Arc<CloudRow>;

impl CloudRow {
    /// Clave `tipo/uuid`.
    pub fn key(&self) -> String {
        format!("{}/{}", self.kind, self.uuid)
    }

    /// Un campo de texto.
    pub fn str(&self, field: &str) -> Option<&str> {
        self.data.get(field).and_then(Value::as_str)
    }

    /// Un campo numérico (0 si falta).
    pub fn num(&self, field: &str) -> f64 {
        self.data.get(field).and_then(Value::as_f64).unwrap_or(0.0)
    }

    /// Un campo booleano (falso si falta).
    pub fn flag(&self, field: &str) -> bool {
        self.data.get(field).and_then(Value::as_bool) == Some(true)
    }

    /// Nombre de una cuenta o categoría.
    pub fn name(&self) -> &str {
        self.str("name").unwrap_or("")
    }

    // ---- Transacciones --------------------------------------------------

    /// Importe con signo: negativo es gasto.
    pub fn amount(&self) -> f64 {
        self.num("amount")
    }

    /// Moneda ISO.
    pub fn currency(&self) -> &str {
        self.str("currency").unwrap_or("")
    }

    /// Título.
    pub fn title(&self) -> &str {
        self.str("title").unwrap_or("")
    }

    /// Cuenta de la transacción.
    pub fn account_uuid(&self) -> Option<&str> {
        self.str("accountUuid")
    }

    /// Categoría de la transacción.
    pub fn category_uuid(&self) -> Option<&str> {
        self.str("categoryUuid")
    }

    /// Pendiente de confirmar (no cuenta en los saldos).
    pub fn is_pending(&self) -> bool {
        self.flag("isPending")
    }

    /// En la papelera de la app.
    pub fn is_tx_deleted(&self) -> bool {
        self.flag("isDeleted")
    }

    /// Transferencia entre cuentas propias.
    pub fn is_transfer(&self) -> bool {
        self.str("extra").unwrap_or("").contains("@flow/default-transfer")
    }

    /// Etiquetas extra (`flow:ingest`, `ingest:source:…`).
    pub fn extra_tags(&self) -> Vec<&str> {
        self.data
            .get("extraTags")
            .and_then(Value::as_array)
            .map(|tags| tags.iter().filter_map(Value::as_str).collect())
            .unwrap_or_default()
    }

    /// Importada automáticamente.
    pub fn is_auto_imported(&self) -> bool {
        self.extra_tags().contains(&"flow:ingest")
    }

    /// Llegó por Apple Pay.
    pub fn from_apple_pay(&self) -> bool {
        self.extra_tags().contains(&"ingest:source:apple_pay")
    }

    /// Llegó por e-mail.
    pub fn from_email(&self) -> bool {
        self.extra_tags().contains(&"ingest:source:email")
    }

    /// Fecha de la transacción, en hora local (la época si no se entiende).
    pub fn transaction_date(&self) -> DateTime<Local> {
        parse_date(self.str("transactionDate").unwrap_or(""))
            .unwrap_or_else(|| Local.timestamp_opt(0, 0).single().unwrap_or_else(Local::now))
    }
}

/// Lee una fecha ISO 8601 (con o sin zona; sin zona se toma como local).
pub fn parse_date(text: &str) -> Option<DateTime<Local>> {
    if let Ok(date) = DateTime::parse_from_rfc3339(text) {
        return Some(date.with_timezone(&Local));
    }
    for format in ["%Y-%m-%dT%H:%M:%S%.f", "%Y-%m-%d %H:%M:%S%.f", "%Y-%m-%d"] {
        if let Ok(naive) = NaiveDateTime::parse_from_str(text, format) {
            return Local.from_local_datetime(&naive).earliest();
        }
        if let Ok(day) = chrono::NaiveDate::parse_from_str(text, format) {
            return Local.from_local_datetime(&day.and_hms_opt(0, 0, 0)?).earliest();
        }
    }
    None
}

/// Instante en ISO 8601 UTC con milisegundos y `Z`, como lo escribe la web
/// (`DateTime.now().toUtc().toIso8601String()`).
pub fn iso_utc(date: DateTime<Utc>) -> String {
    date.format("%Y-%m-%dT%H:%M:%S%.3fZ").to_string()
}

/// El instante actual en ISO 8601 UTC.
pub fn now_iso() -> String {
    iso_utc(Utc::now())
}

// ---- Reglas de importación -----------------------------------------------

/// Ajustes de la importación de pagos (`ingest_settings`).
#[derive(Clone, Debug, PartialEq)]
pub struct IngestSettings {
    /// Cuenta por defecto.
    pub default_account_uuid: Option<String>,
    /// Marcar como pendientes para revisar.
    pub mark_pending: bool,
    /// Ventana anti-duplicados, en horas.
    pub dedupe_window_hours: i64,
    /// Reglas comercio → categoría (`{match, category_uuid}`).
    pub merchant_rules: Vec<std::collections::BTreeMap<String, String>>,
    /// Tarjeta → cuenta.
    pub card_accounts: std::collections::BTreeMap<String, String>,
}

impl Default for IngestSettings {
    fn default() -> Self {
        Self {
            default_account_uuid: None,
            mark_pending: true,
            dedupe_window_hours: 48,
            merchant_rules: Vec::new(),
            card_accounts: Default::default(),
        }
    }
}

impl IngestSettings {
    /// Lee la fila de `ingest_settings`.
    pub fn from_json(json: &Value) -> Self {
        let strings = |value: &Value| -> std::collections::BTreeMap<String, String> {
            value
                .as_object()
                .map(|map| {
                    map.iter().map(|(k, v)| (k.clone(), v.as_str().unwrap_or("").to_owned())).collect()
                })
                .unwrap_or_default()
        };
        Self {
            default_account_uuid: json.get("default_account_uuid").and_then(Value::as_str).map(str::to_owned),
            mark_pending: json.get("mark_pending").and_then(Value::as_bool).unwrap_or(true),
            dedupe_window_hours: json
                .get("dedupe_window_hours")
                .and_then(Value::as_f64)
                .map_or(48, |n| n as i64),
            merchant_rules: json
                .get("merchant_rules")
                .and_then(Value::as_array)
                .map(|rules| rules.iter().map(strings).collect())
                .unwrap_or_default(),
            card_accounts: json.get("card_accounts").map(strings).unwrap_or_default(),
        }
    }

    /// El JSON que se guarda (con `updated_at` de ahora).
    pub fn to_json(&self) -> Value {
        serde_json::json!({
            "default_account_uuid": self.default_account_uuid,
            "mark_pending": self.mark_pending,
            "dedupe_window_hours": self.dedupe_window_hours,
            "merchant_rules": self.merchant_rules,
            "card_accounts": self.card_accounts,
            "updated_at": now_iso(),
        })
    }
}

/// Para qué sirve un token personal (los `scopes` que guarda la base de datos).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
pub enum TokenKind {
    /// Pagos (Apple Pay, Gmail, API).
    Ingest,
    /// Claude, solo lectura.
    ClaudeRead,
    /// Claude, lectura y escritura.
    ClaudeWrite,
}

impl TokenKind {
    /// Los `scopes` de este tipo.
    pub fn scopes(self) -> &'static [&'static str] {
        match self {
            TokenKind::Ingest => &["ingest"],
            TokenKind::ClaudeRead => &["mcp:read"],
            TokenKind::ClaudeWrite => &["mcp:read", "mcp:write"],
        }
    }

    /// Si es un token de Claude.
    pub fn is_claude(self) -> bool {
        self != TokenKind::Ingest
    }

    /// El tipo de una fila de `ingest_tokens`.
    pub fn of(token: &Value) -> Self {
        let scopes: Vec<&str> = token
            .get("scopes")
            .and_then(Value::as_array)
            .map(|s| s.iter().filter_map(Value::as_str).collect())
            .unwrap_or_default();
        if scopes.contains(&"mcp:write") {
            TokenKind::ClaudeWrite
        } else if scopes.contains(&"mcp:read") {
            TokenKind::ClaudeRead
        } else {
            TokenKind::Ingest
        }
    }

    /// Clave de traducción.
    pub fn label_key(self) -> &'static str {
        match self {
            TokenKind::Ingest => "tokenKind.ingest",
            TokenKind::ClaudeRead => "tokenKind.claudeRead",
            TokenKind::ClaudeWrite => "tokenKind.claudeWrite",
        }
    }
}

/// El comando de Claude Code que añade Flow como servidor MCP.
pub fn claude_mcp_command(cloud_url: &str, token: &str) -> String {
    format!(
        "claude mcp add --transport http flow {cloud_url}/functions/v1/mcp --header \"Authorization: Bearer {token}\""
    )
}

/// Una cuenta que genera rendimientos: Flow suma los intereses cada día.
#[derive(Clone, Debug, PartialEq)]
pub struct AccountYield {
    /// Cuenta.
    pub account_uuid: String,
    /// Activo.
    pub enabled: bool,
    /// Palabras que deben aparecer todas en un e-mail de cambio de tasa.
    pub email_keywords: Vec<String>,
    /// Tasa efectiva anual en %, si ya hay una.
    pub annual_rate: Option<f64>,
    /// Desde cuándo rige la tasa (`yyyy-mm-dd`).
    pub rate_since: Option<String>,
    /// `manual`, `email` o `mcp`.
    pub rate_source: Option<String>,
}

impl AccountYield {
    /// Une la fila de `account_yields` con la tasa más reciente (`rates`, de
    /// más nueva a más antigua).
    pub fn from_rows(settings: &Value, rates: &[Value]) -> Self {
        let current = rates.first();
        Self {
            account_uuid: settings.get("account_uuid").and_then(Value::as_str).unwrap_or("").to_owned(),
            enabled: settings.get("enabled").and_then(Value::as_bool) != Some(false),
            email_keywords: settings
                .get("email_keywords")
                .and_then(Value::as_array)
                .map(|k| k.iter().filter_map(Value::as_str).map(str::to_owned).collect())
                .unwrap_or_default(),
            annual_rate: current.and_then(|r| r.get("annual_rate")).and_then(Value::as_f64),
            rate_since: current
                .and_then(|r| r.get("effective_from"))
                .and_then(Value::as_str)
                .map(str::to_owned),
            rate_source: current.and_then(|r| r.get("source")).and_then(Value::as_str).map(str::to_owned),
        }
    }
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn a_yield_takes_the_newest_rate() {
        let accrued = AccountYield::from_rows(
            &json!({"account_uuid": "nu", "enabled": true, "email_keywords": ["nu.com.co", "Cajitas"]}),
            &[
                json!({"account_uuid": "nu", "annual_rate": 9.25, "effective_from": "2026-05-06", "source": "email"}),
                json!({"account_uuid": "nu", "annual_rate": 9.5, "effective_from": "2026-04-01", "source": "manual"}),
            ],
        );
        assert_eq!(accrued.annual_rate, Some(9.25));
        assert_eq!(accrued.rate_since.as_deref(), Some("2026-05-06"));
        assert_eq!(accrued.rate_source.as_deref(), Some("email"));
        assert_eq!(accrued.email_keywords, ["nu.com.co", "Cajitas"]);

        let none = AccountYield::from_rows(&json!({"account_uuid": "x", "email_keywords": null}), &[]);
        assert_eq!(none.annual_rate, None);
        assert!(none.enabled);
    }

    #[test]
    fn token_kinds_round_trip_through_scopes() {
        for kind in [TokenKind::Ingest, TokenKind::ClaudeRead, TokenKind::ClaudeWrite] {
            assert_eq!(TokenKind::of(&json!({"scopes": kind.scopes()})), kind);
        }
        assert_eq!(TokenKind::of(&json!({"name": "old"})), TokenKind::Ingest);
    }

    #[test]
    fn claude_command_matches_the_web() {
        assert_eq!(
            claude_mcp_command("https://x.supabase.co", "flw_abc"),
            "claude mcp add --transport http flow https://x.supabase.co/functions/v1/mcp --header \"Authorization: Bearer flw_abc\""
        );
    }

    #[test]
    fn ingest_settings_round_trip() {
        let settings = IngestSettings::from_json(&json!({
            "default_account_uuid": "a1",
            "mark_pending": false,
            "dedupe_window_hours": 24,
            "merchant_rules": [{"match": "mercadona", "category": "food"}],
            "card_accounts": {"1234": "a1"},
        }));
        assert_eq!(settings.default_account_uuid.as_deref(), Some("a1"));
        assert!(!settings.mark_pending);
        assert_eq!(settings.dedupe_window_hours, 24);
        assert_eq!(settings.merchant_rules[0]["match"], "mercadona");
        let json = settings.to_json();
        assert_eq!(json["card_accounts"]["1234"], "a1");
        assert!(json["updated_at"].as_str().unwrap().ends_with('Z'));
        assert_eq!(IngestSettings::from_json(&json!({})), IngestSettings::default());
    }

    #[test]
    fn dates_parse_and_print_like_the_app() {
        let date = parse_date("2026-12-19T10:30:15.123Z").unwrap();
        assert_eq!(iso_utc(date.with_timezone(&Utc)), "2026-12-19T10:30:15.123Z");
        assert!(parse_date("not a date").is_none());
        assert!(parse_date("2026-12-19T10:30:00").is_some());
    }
}
