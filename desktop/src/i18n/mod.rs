//! Textos de la interfaz en español e inglés.
//!
//! Los textos compartidos con la web salen de `lib/web/web_strings.dart`
//! (`strings.rs`, generado); los propios del escritorio están en `extra.rs`.
//! El idioma es el del sistema (español si empieza por «es») salvo que el
//! usuario elija otro en los ajustes.

mod extra;
mod strings;

use std::sync::atomic::{AtomicU8, Ordering};

/// Idiomas disponibles.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Lang {
    /// Español (por defecto si el sistema está en español).
    #[default]
    Es,
    /// Inglés.
    En,
}

impl Lang {
    /// El idioma del sistema: español si la configuración regional empieza por «es».
    pub fn from_locale_tag(tag: Option<&str>) -> Self {
        match tag {
            Some(tag) if tag.to_ascii_lowercase().starts_with("es") => Lang::Es,
            _ => Lang::En,
        }
    }

    /// El idioma del sistema operativo.
    pub fn system() -> Self {
        Self::from_locale_tag(sys_locale::get_locale().as_deref())
    }

    /// Código de dos letras («es» o «en»).
    pub fn code(self) -> &'static str {
        match self {
            Lang::Es => "es",
            Lang::En => "en",
        }
    }

    fn to_u8(self) -> u8 {
        match self {
            Lang::Es => 0,
            Lang::En => 1,
        }
    }
}

static CURRENT: AtomicU8 = AtomicU8::new(0);

/// Cambia el idioma de toda la aplicación.
pub fn set_lang(lang: Lang) {
    CURRENT.store(lang.to_u8(), Ordering::Relaxed);
}

/// El idioma actual.
pub fn lang() -> Lang {
    match CURRENT.load(Ordering::Relaxed) {
        0 => Lang::Es,
        _ => Lang::En,
    }
}

/// Si el idioma actual es el español.
pub fn is_spanish() -> bool {
    lang() == Lang::Es
}

type Table = &'static [(&'static str, &'static str, &'static str)];

fn pick(entry: (&'static str, &'static str, &'static str)) -> &'static str {
    if is_spanish() { entry.1 } else { entry.2 }
}

/// El texto de `key` en el idioma actual; si no existe, la propia clave
/// (como hace la web).
pub fn tr(key: &str) -> String {
    let extra: Table = extra::EXTRA;
    if let Some(entry) = extra.iter().find(|entry| entry.0 == key) {
        return pick(*entry).to_owned();
    }
    let shared: Table = strings::STRINGS;
    match shared.binary_search_by(|entry| entry.0.cmp(key)) {
        Ok(at) => pick(shared[at]).to_owned(),
        Err(_) => key.to_owned(),
    }
}

/// El texto de `key` con los marcadores `{nombre}` sustituidos.
pub fn tr_with(key: &str, args: &[(&str, &str)]) -> String {
    let mut text = tr(key);
    for (name, value) in args {
        text = text.replace(&format!("{{{name}}}"), value);
    }
    text
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tables_are_sorted_for_binary_search() {
        assert!(strings::STRINGS.windows(2).all(|w| w[0].0 < w[1].0), "tabla sin ordenar");
    }

    #[test]
    fn looks_up_both_languages_and_substitutes() {
        set_lang(Lang::Es);
        assert_eq!(tr("overview"), "Resumen");
        assert_eq!(tr_with("count", &[("count", "3")]), "3 transacciones");
        set_lang(Lang::En);
        assert_eq!(tr("overview"), "Overview");
        assert_eq!(tr_with("count", &[("count", "3")]), "3 transactions");
        assert_eq!(tr("no.such.key"), "no.such.key");
        set_lang(Lang::Es);
    }

    #[test]
    fn spanish_only_for_es_locales() {
        assert_eq!(Lang::from_locale_tag(Some("es-CO")), Lang::Es);
        assert_eq!(Lang::from_locale_tag(Some("es")), Lang::Es);
        assert_eq!(Lang::from_locale_tag(Some("en-US")), Lang::En);
        assert_eq!(Lang::from_locale_tag(Some("pt-BR")), Lang::En);
        assert_eq!(Lang::from_locale_tag(None), Lang::En);
    }
}
