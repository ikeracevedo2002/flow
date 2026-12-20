//! Errores de red, de Supabase y de sincronización.

use thiserror::Error;

/// Un fallo al hablar con Supabase.
#[derive(Clone, Debug, Error, PartialEq)]
pub enum ApiError {
    /// Sin conexión, DNS, TLS, tiempo agotado…
    #[error("{0}")]
    Network(String),
    /// El servidor contestó con un error (GoTrue o PostgREST).
    #[error("{message}")]
    Http {
        /// Código HTTP.
        status: u16,
        /// Código del error (`invalid_credentials`, `PGRST…`, `42501`…).
        code: Option<String>,
        /// Mensaje del servidor.
        message: String,
    },
    /// Respuesta que no se entiende.
    #[error("respuesta no válida: {0}")]
    Decode(String),
    /// Falta iniciar sesión (o la sesión caducó sin remedio).
    #[error("sesión no iniciada")]
    NotSignedIn,
}

impl ApiError {
    /// El código del error, si el servidor dio uno.
    pub fn code(&self) -> Option<&str> {
        match self {
            ApiError::Http { code, .. } => code.as_deref(),
            _ => None,
        }
    }
}

/// Un fallo al guardar cambios.
#[derive(Clone, Debug, Error, PartialEq)]
pub enum StoreError {
    /// Otra instalación modificó la entidad entre medias: se recargaron los
    /// datos y hay que volver a intentarlo.
    #[error("conflicto")]
    Conflict,
    /// Fallo de red o del servidor.
    #[error(transparent)]
    Api(#[from] ApiError),
}
