//! Ajustes del usuario (`settings.json` en la carpeta de configuración) y
//! dónde se guarda cada cosa.

use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::i18n::Lang;

/// La URL del proyecto de Supabase por defecto (pública).
pub const DEFAULT_CLOUD_URL: &str = "https://lxcfytcltczlsmxgyqsd.supabase.co";

/// Apariencia.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ThemeChoice {
    /// La del sistema.
    #[default]
    System,
    /// Siempre clara.
    Light,
    /// Siempre oscura.
    Dark,
}

impl ThemeChoice {
    /// Clave de traducción.
    pub fn label_key(self) -> &'static str {
        match self {
            ThemeChoice::System => "theme.system",
            ThemeChoice::Light => "theme.light",
            ThemeChoice::Dark => "theme.dark",
        }
    }
}

/// Lo que se guarda en `settings.json`.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    /// URL del proyecto de Supabase; vacía = la de compilación o la oficial.
    pub cloud_url: String,
    /// Clave pública (anon / publishable); vacía = la de compilación.
    pub anon_key: String,
    /// Apariencia.
    pub theme: ThemeChoice,
    /// Idioma; `None` = el del sistema.
    pub language: Option<Lang>,
    /// Último correo con el que se entró.
    pub last_email: String,
}

impl Settings {
    /// La URL efectiva: la guardada, si no la de compilación, si no la oficial.
    pub fn effective_url(&self) -> String {
        let chosen = self.cloud_url.trim();
        if !chosen.is_empty() {
            return chosen.trim_end_matches('/').to_owned();
        }
        option_env!("FLOW_CLOUD_URL")
            .filter(|url| !url.trim().is_empty())
            .unwrap_or(DEFAULT_CLOUD_URL)
            .trim_end_matches('/')
            .to_owned()
    }

    /// La clave efectiva: la guardada o la de compilación (puede ser vacía).
    pub fn effective_key(&self) -> String {
        let chosen = self.anon_key.trim();
        if !chosen.is_empty() {
            return chosen.to_owned();
        }
        option_env!("FLOW_CLOUD_ANON_KEY").unwrap_or("").trim().to_owned()
    }

    /// Si hay lo necesario para conectar.
    pub fn is_configured(&self) -> bool {
        !self.effective_url().is_empty() && !self.effective_key().is_empty()
    }

    /// El idioma efectivo.
    pub fn effective_lang(&self) -> Lang {
        self.language.unwrap_or_else(Lang::system)
    }

    /// Lee los ajustes; si no existen o están dañados, los de por defecto.
    pub fn load(path: &Path) -> Self {
        std::fs::read(path).ok().and_then(|bytes| serde_json::from_slice(&bytes).ok()).unwrap_or_default()
    }

    /// Guarda los ajustes de forma atómica.
    pub fn save(&self, path: &Path) -> std::io::Result<()> {
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir)?;
        }
        let json = serde_json::to_vec_pretty(self).map_err(std::io::Error::other)?;
        fastframe_file::write(path, json)
    }
}

/// Las carpetas de la aplicación.
#[derive(Clone, Debug)]
pub struct Paths {
    /// Configuración.
    pub config: PathBuf,
    /// Estado (sesión de respaldo, registros).
    pub state: PathBuf,
}

impl Paths {
    /// Las carpetas del usuario (o, sin carpeta personal, la temporal).
    pub fn discover() -> Self {
        const APP: fastframe_dirs::App = fastframe_dirs::App::new("flow", "app", "flow", "flow");
        let dirs = APP
            .discover(|_, _| Ok(()))
            .dirs
            .unwrap_or_else(|| fastframe_dirs::Dirs::inside(&std::env::temp_dir().join("flow-desktop")));
        Self { config: dirs.config, state: dirs.state }
    }

    /// `settings.json`.
    pub fn settings_file(&self) -> PathBuf {
        self.config.join("settings.json")
    }

    /// El respaldo del refresh token cuando no hay llavero.
    pub fn session_file(&self) -> PathBuf {
        self.state.join("session")
    }

    /// El registro de la aplicación.
    pub fn log_file(&self) -> PathBuf {
        self.state.join("flow.log")
    }

    /// La fuente completa de Material Symbols, si el usuario la dejó aquí.
    pub fn symbols_font_file(&self) -> PathBuf {
        self.config.join("MaterialSymbolsRounded.ttf")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn settings_round_trip_and_fall_back_to_defaults() {
        let dir = std::env::temp_dir().join(format!("flow-settings-{}", uuid::Uuid::new_v4()));
        let path = dir.join("settings.json");
        assert_eq!(Settings::load(&path), Settings::default());

        let settings = Settings {
            cloud_url: "https://example.supabase.co/".into(),
            anon_key: "sb_publishable_x".into(),
            theme: ThemeChoice::Dark,
            language: Some(Lang::En),
            last_email: "a@b.c".into(),
        };
        settings.save(&path).unwrap();
        assert_eq!(Settings::load(&path), settings);
        assert_eq!(settings.effective_url(), "https://example.supabase.co");
        assert!(settings.is_configured());

        std::fs::write(&path, "{ not json").unwrap();
        assert_eq!(Settings::load(&path), Settings::default());
        std::fs::write(&path, r#"{"theme":"dark","unknown":1}"#).unwrap();
        assert_eq!(Settings::load(&path).theme, ThemeChoice::Dark);
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn empty_settings_use_the_official_url() {
        let settings = Settings::default();
        if option_env!("FLOW_CLOUD_URL").is_none() {
            assert_eq!(settings.effective_url(), DEFAULT_CLOUD_URL);
        }
    }
}
