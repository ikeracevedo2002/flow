//! Ajustes de la IA que lee los correos bancarios: la API key propia de
//! OpenCode Go (solo se escribe, de ella solo se lee el final), los modelos y
//! lo que se le permite hacer.

use std::collections::BTreeMap;
use std::time::Duration;

use serde_json::{Value, json};

use crate::api::{Remote, Write};
use crate::error::ApiError;
use crate::model::now_iso;

/// El modelo principal por defecto.
pub const DEFAULT_MODEL: &str = "deepseek-v4.1-flash";
/// El modelo de respaldo por defecto.
pub const DEFAULT_FALLBACK_MODEL: &str = "muse-ember-1.1";
/// El catálogo de modelos de OpenCode Go.
pub const MODELS_URL: &str = "https://opencode.ai/inference/go/v1/models";
/// Dónde se consigue una key.
pub const DOCS_URL: &str = "https://opencode.ai/docs/go/";

/// Lo que se le deja hacer a la IA (`ingest_settings.ai_capabilities`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Capability {
    /// Leer correos y tickets que las reglas no entienden y crear transacciones.
    CreateTransactions,
    /// Elegir una de las categorías si ninguna regla sirve.
    AssignCategories,
    /// Crear una categoría si ninguna encaja (necesita la anterior).
    CreateCategories,
}

impl Capability {
    /// Todas, en el orden de la pantalla.
    pub const ALL: [Capability; 3] =
        [Capability::CreateTransactions, Capability::AssignCategories, Capability::CreateCategories];

    /// La clave que guarda y lee el servidor.
    pub fn key(self) -> &'static str {
        match self {
            Capability::CreateTransactions => "create_transactions",
            Capability::AssignCategories => "assign_categories",
            Capability::CreateCategories => "create_categories",
        }
    }

    /// Valor si la persona no ha elegido.
    pub fn default_value(self) -> bool {
        self != Capability::CreateCategories
    }

    /// De cuál depende.
    pub fn requires(self) -> Option<Capability> {
        (self == Capability::CreateCategories).then_some(Capability::AssignCategories)
    }

    /// Clave de traducción del nombre.
    pub fn label_key(self) -> &'static str {
        match self {
            Capability::CreateTransactions => "ai.cap.createTransactions",
            Capability::AssignCategories => "ai.cap.assignCategories",
            Capability::CreateCategories => "ai.cap.createCategories",
        }
    }
}

/// Lo que configuró la persona.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct AiSettings {
    /// Los 4 últimos caracteres de la key guardada.
    pub key_hint: Option<String>,
    /// Modelo principal (`None` = el de por defecto).
    pub model: Option<String>,
    /// Modelo de respaldo.
    pub fallback_model: Option<String>,
    /// Lo elegido para cada capacidad.
    pub capabilities: BTreeMap<String, bool>,
}

impl AiSettings {
    /// Lo que eligió la persona, sin mirar de qué depende.
    pub fn chosen(&self, capability: Capability) -> bool {
        self.capabilities.get(capability.key()).copied().unwrap_or_else(|| capability.default_value())
    }

    /// Si de verdad se hace: elegido y con lo que necesita activado.
    pub fn is_enabled(&self, capability: Capability) -> bool {
        self.chosen(capability) && capability.requires().is_none_or(|needed| self.is_enabled(needed))
    }
}

/// Un modelo del catálogo que lee imágenes.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ModelInfo {
    /// Identificador.
    pub id: String,
    /// Nombre legible.
    pub name: String,
    /// Admite razonamiento alto.
    pub high_reasoning: bool,
}

/// Lee los ajustes de IA.
pub fn load(remote: &dyn Remote) -> Result<AiSettings, ApiError> {
    let hint = remote.rpc("llm_api_key_hint", &json!({}))?;
    let rows = remote.select(
        "ingest_settings",
        &[("select", "llm_model,llm_fallback_model,ai_capabilities".into()), ("limit", "1".into())],
    )?;
    let row = rows.as_array().and_then(|rows| rows.first());
    let text = |field: &str| row.and_then(|r| r.get(field)).and_then(Value::as_str).map(str::to_owned);
    let capabilities = row
        .and_then(|r| r.get("ai_capabilities"))
        .and_then(Value::as_object)
        .map(|map| map.iter().filter_map(|(k, v)| v.as_bool().map(|b| (k.clone(), b))).collect())
        .unwrap_or_default();
    Ok(AiSettings {
        key_hint: hint.as_str().filter(|h| !h.is_empty()).map(str::to_owned),
        model: text("llm_model"),
        fallback_model: text("llm_fallback_model"),
        capabilities,
    })
}

/// Guarda la key (vacía = quitarla).
pub fn save_key(remote: &dyn Remote, api_key: &str) -> Result<(), ApiError> {
    remote.rpc("set_llm_api_key", &json!({ "api_key": api_key.trim() })).map(|_| ())
}

fn upsert(remote: &dyn Remote, mut body: Value) -> Result<(), ApiError> {
    let user_id = remote.user_id().ok_or(ApiError::NotSignedIn)?;
    body["user_id"] = json!(user_id);
    body["updated_at"] = json!(now_iso());
    remote.write(Write::Upsert(""), "ingest_settings", &[], &body)
}

/// Activa o desactiva una capacidad sin tocar las demás.
pub fn save_capability(
    remote: &dyn Remote,
    current: &AiSettings,
    capability: Capability,
    enabled: bool,
) -> Result<(), ApiError> {
    let mut capabilities = current.capabilities.clone();
    capabilities.insert(capability.key().to_owned(), enabled);
    upsert(remote, json!({ "ai_capabilities": capabilities }))
}

/// Guarda los modelos; el de por defecto se guarda como «sin elegir».
pub fn save_models(remote: &dyn Remote, model: Option<&str>, fallback: Option<&str>) -> Result<(), ApiError> {
    let clean = |value: Option<&str>, default: &str| value.filter(|v| *v != default).map(str::to_owned);
    upsert(
        remote,
        json!({
            "llm_model": clean(model, DEFAULT_MODEL),
            "llm_fallback_model": clean(fallback, DEFAULT_FALLBACK_MODEL),
        }),
    )
}

/// Los modelos con entrada de imágenes del catálogo, por nombre.
pub fn parse_catalog(catalog: &Value) -> Vec<ModelInfo> {
    let mut models: Vec<ModelInfo> = catalog
        .get("data")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|entry| {
            let id = entry.get("id")?.as_str()?;
            let accepts_images =
                entry.pointer("/modalities/input").and_then(Value::as_array).is_some_and(|inputs| {
                    inputs.iter().filter_map(Value::as_str).any(|i| i.starts_with("image/"))
                });
            if entry.get("type").and_then(Value::as_str) != Some("chat") || !accepts_images {
                return None;
            }
            let high = entry
                .pointer("/capabilities/reasoning/effort")
                .and_then(Value::as_array)
                .is_some_and(|efforts| efforts.iter().any(|e| e.as_str() == Some("high")));
            Some(ModelInfo {
                id: id.to_owned(),
                name: entry.get("name").and_then(Value::as_str).unwrap_or(id).to_owned(),
                high_reasoning: high,
            })
        })
        .collect();
    models.sort_by_key(|m| m.name.to_lowercase());
    models
}

/// Descarga el catálogo de modelos (sin sesión: es público).
pub fn fetch_models() -> Result<Vec<ModelInfo>, ApiError> {
    let http = reqwest::blocking::Client::builder()
        .timeout(Duration::from_secs(20))
        .user_agent(concat!("flow-desktop/", env!("CARGO_PKG_VERSION")))
        .build()
        .map_err(|e| ApiError::Network(e.to_string()))?;
    let response = http.get(MODELS_URL).send().map_err(|e| ApiError::Network(e.to_string()))?;
    if !response.status().is_success() {
        return Err(ApiError::Http {
            status: response.status().as_u16(),
            code: None,
            message: format!("OpenCode Go models: HTTP {}", response.status().as_u16()),
        });
    }
    let value: Value = response.json().map_err(|e| ApiError::Decode(e.to_string()))?;
    Ok(parse_catalog(&value))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::demo::DemoRemote;

    #[test]
    fn capabilities_follow_defaults_and_dependencies() {
        let mut settings = AiSettings::default();
        assert!(settings.is_enabled(Capability::CreateTransactions));
        assert!(settings.is_enabled(Capability::AssignCategories));
        assert!(!settings.is_enabled(Capability::CreateCategories));
        settings.capabilities.insert("create_categories".into(), true);
        assert!(settings.is_enabled(Capability::CreateCategories));
        settings.capabilities.insert("assign_categories".into(), false);
        assert!(settings.chosen(Capability::CreateCategories));
        assert!(!settings.is_enabled(Capability::CreateCategories));
    }

    #[test]
    fn the_catalog_keeps_chat_models_that_read_images() {
        let catalog = json!({"data": [
            {"id": "b", "name": "Beta", "type": "chat", "modalities": {"input": ["text", "image/png"]},
             "capabilities": {"reasoning": {"effort": ["low", "high"]}}},
            {"id": "a", "name": "Alpha", "type": "chat", "modalities": {"input": ["image/jpeg"]}},
            {"id": "t", "name": "Text only", "type": "chat", "modalities": {"input": ["text"]}},
            {"id": "e", "name": "Embed", "type": "embedding", "modalities": {"input": ["image/png"]}},
        ]});
        let models = parse_catalog(&catalog);
        assert_eq!(models.iter().map(|m| m.id.as_str()).collect::<Vec<_>>(), ["a", "b"]);
        assert!(models[1].high_reasoning);
        assert!(!models[0].high_reasoning);
    }

    #[test]
    fn settings_round_trip_through_the_server() {
        let remote = DemoRemote::with_demo_data();
        let loaded = load(&remote).expect("carga");
        assert_eq!(loaded.key_hint, None);
        save_key(&remote, "sk-abcdwxyz").expect("guarda");
        save_capability(&remote, &loaded, Capability::CreateCategories, true).expect("capacidad");
        save_models(&remote, Some(DEFAULT_MODEL), Some("otro")).expect("modelos");
        let again = load(&remote).expect("recarga");
        assert_eq!(again.key_hint.as_deref(), Some("wxyz"));
        assert!(again.chosen(Capability::CreateCategories));
        assert_eq!(again.model, None);
        assert_eq!(again.fallback_model.as_deref(), Some("otro"));
        save_key(&remote, "").expect("quita");
        assert_eq!(load(&remote).expect("recarga").key_hint, None);
    }
}
