//! Dónde se guarda el refresh token: el llavero del sistema (Credential
//! Manager, Keychain, Secret Service) y, si no hay, un archivo con permisos
//! 0600 en la carpeta de estado.

use std::path::PathBuf;

const SERVICE: &str = "flow-desktop";

/// Guarda y recupera el refresh token de un proyecto.
#[derive(Clone, Debug)]
pub struct TokenStore {
    account: String,
    file: PathBuf,
    use_keyring: bool,
}

impl TokenStore {
    /// Un almacén para el proyecto `cloud_url`, con respaldo en `file`.
    pub fn new(cloud_url: &str, file: PathBuf) -> Self {
        Self { account: format!("refresh-token:{cloud_url}"), file, use_keyring: true }
    }

    /// Un almacén que solo usa el archivo (pruebas, sistemas sin llavero).
    pub fn file_only(file: PathBuf) -> Self {
        Self { account: String::new(), file, use_keyring: false }
    }

    fn entry(&self) -> Option<keyring::Entry> {
        self.use_keyring.then(|| keyring::Entry::new(SERVICE, &self.account).ok()).flatten()
    }

    /// Guarda el token; devuelve dónde quedó.
    pub fn save(&self, token: &str) -> Where {
        if let Some(entry) = self.entry() {
            match entry.set_password(token) {
                Ok(()) => {
                    let _ = std::fs::remove_file(&self.file);
                    return Where::Keyring;
                }
                Err(error) => log::info!("llavero no disponible, se usa un archivo: {error}"),
            }
        }
        if let Some(dir) = self.file.parent() {
            let _ = std::fs::create_dir_all(dir);
        }
        match fastframe_file::write_private(&self.file, token.as_bytes()) {
            Ok(()) => Where::File,
            Err(error) => {
                log::warn!("no se pudo guardar la sesión: {error}");
                Where::Nowhere
            }
        }
    }

    /// El token guardado, si lo hay.
    pub fn load(&self) -> Option<String> {
        if let Some(entry) = self.entry() {
            if let Ok(token) = entry.get_password() {
                if !token.is_empty() {
                    return Some(token);
                }
            }
        }
        let text = std::fs::read_to_string(&self.file).ok()?;
        let token = text.trim();
        (!token.is_empty()).then(|| token.to_owned())
    }

    /// Olvida el token en todos los sitios.
    pub fn clear(&self) {
        if let Some(entry) = self.entry() {
            let _ = entry.delete_credential();
        }
        let _ = std::fs::remove_file(&self.file);
    }
}

/// Dónde se guardó el token.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Where {
    /// En el llavero del sistema.
    Keyring,
    /// En un archivo privado.
    File,
    /// En ningún sitio (no se pudo escribir).
    Nowhere,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn file_fallback_round_trip_with_private_permissions() {
        let dir = std::env::temp_dir().join(format!("flow-secrets-{}", uuid::Uuid::new_v4()));
        let store = TokenStore::file_only(dir.join("state").join("session"));
        assert_eq!(store.load(), None);
        assert_eq!(store.save("refresh-1"), Where::File);
        assert_eq!(store.load().as_deref(), Some("refresh-1"));
        // El refresh token rota: el último guardado manda.
        store.save("refresh-2");
        assert_eq!(store.load().as_deref(), Some("refresh-2"));
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = std::fs::metadata(dir.join("state").join("session")).unwrap().permissions().mode();
            assert_eq!(mode & 0o777, 0o600);
        }
        store.clear();
        assert_eq!(store.load(), None);
        let _ = std::fs::remove_dir_all(dir);
    }
}
