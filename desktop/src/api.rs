//! Cliente HTTP de Supabase: GoTrue (`/auth/v1`) y PostgREST (`/rest/v1`).
//!
//! Usa `reqwest` en modo bloqueante, así que solo debe llamarse desde hilos de
//! fondo (ver `worker`), nunca desde el hilo que dibuja.

use std::sync::Mutex;
use std::time::Duration;

use reqwest::blocking::{Client as Http, RequestBuilder, Response};
use serde_json::{Value, json};

use crate::error::ApiError;
use crate::model::RawRow;

/// Una operación de escritura sobre una tabla de PostgREST.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Write {
    /// `INSERT`.
    Insert,
    /// `UPDATE … WHERE` (los filtros van en la consulta).
    Update,
    /// `INSERT … ON CONFLICT DO UPDATE` sobre las columnas indicadas
    /// (la clave primaria si va vacío).
    Upsert(&'static str),
}

/// Lo que la aplicación necesita de Supabase. Lo implementa [`Client`] (HTTP)
/// y, para demos y pruebas, [`crate::demo::DemoRemote`].
pub trait Remote: Send + Sync {
    /// `SELECT` de una tabla con filtros de PostgREST (`("rev", "gt.5")`).
    fn select(&self, table: &str, query: &[(&str, String)]) -> Result<Value, ApiError>;
    /// Llama a una función SQL (`/rest/v1/rpc/<nombre>`).
    fn rpc(&self, function: &str, body: &Value) -> Result<Value, ApiError>;
    /// Escribe en una tabla.
    fn write(&self, op: Write, table: &str, query: &[(&str, String)], body: &Value) -> Result<(), ApiError>;
    /// El usuario con la sesión iniciada.
    fn user_id(&self) -> Option<String>;
}

/// Una sesión de GoTrue.
#[derive(Clone, Debug, PartialEq)]
pub struct Session {
    /// JWT de acceso.
    pub access_token: String,
    /// Token para renovarlo (rota en cada uso).
    pub refresh_token: String,
    /// Caducidad del JWT, en segundos Unix.
    pub expires_at: i64,
    /// El usuario.
    pub user: User,
}

/// El usuario de una sesión.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct User {
    /// UUID.
    pub id: String,
    /// Correo.
    pub email: String,
    /// Proveedores con los que puede entrar (`email`, `google`…).
    pub providers: Vec<String>,
}

impl User {
    /// Si puede entrar con correo y contraseña.
    pub fn has_password(&self) -> bool {
        self.providers.iter().any(|p| p == "email")
    }
}

/// El resultado de crear una cuenta.
#[derive(Clone, Debug, PartialEq)]
pub enum SignUp {
    /// Cuenta creada y sesión abierta.
    SignedIn(Box<Session>),
    /// Hay que confirmar el correo.
    ConfirmEmail,
    /// Ya existía una cuenta con ese correo (quizá de Google).
    AlreadyExists,
}

type SessionListener = Box<dyn Fn(&Session) + Send + Sync>;

/// Cliente de Supabase con la sesión y su renovación automática.
pub struct Client {
    base: String,
    anon_key: String,
    http: Http,
    session: Mutex<Option<Session>>,
    listener: Mutex<Option<SessionListener>>,
}

fn unix_now() -> i64 {
    chrono::Utc::now().timestamp()
}

impl Client {
    /// Un cliente para el proyecto en `url` con la clave pública `anon_key`.
    pub fn new(url: &str, anon_key: &str) -> Result<Self, ApiError> {
        let http = Http::builder()
            .timeout(Duration::from_secs(30))
            .user_agent(concat!("flow-desktop/", env!("CARGO_PKG_VERSION")))
            .build()
            .map_err(|e| ApiError::Network(e.to_string()))?;
        Ok(Self {
            base: url.trim().trim_end_matches('/').to_owned(),
            anon_key: anon_key.trim().to_owned(),
            http,
            session: Mutex::new(None),
            listener: Mutex::new(None),
        })
    }

    /// Avisa cada vez que cambia la sesión (inicio, renovación), para guardar
    /// el refresh token, que rota.
    pub fn on_session(&self, listener: impl Fn(&Session) + Send + Sync + 'static) {
        *lock(&self.listener) = Some(Box::new(listener));
    }

    /// La sesión actual.
    pub fn session(&self) -> Option<Session> {
        lock(&self.session).clone()
    }

    fn set_session(&self, session: Session) {
        if let Some(listener) = lock(&self.listener).as_ref() {
            listener(&session);
        }
        *lock(&self.session) = Some(session);
    }

    fn url_for(&self, path: &str) -> String {
        format!("{}{path}", self.base)
    }

    fn anon(&self, request: RequestBuilder) -> RequestBuilder {
        request.header("apikey", &self.anon_key).header("Authorization", format!("Bearer {}", self.anon_key))
    }

    fn send(&self, request: RequestBuilder) -> Result<Response, ApiError> {
        request.send().map_err(|e| ApiError::Network(describe_network_error(&e)))
    }

    // ---- GoTrue ---------------------------------------------------------

    /// Entra con correo y contraseña.
    pub fn sign_in(&self, email: &str, password: &str) -> Result<Session, ApiError> {
        let response = self.send(
            self.anon(self.http.post(self.url_for("/auth/v1/token")))
                .query(&[("grant_type", "password")])
                .json(&json!({ "email": email, "password": password })),
        )?;
        let session = parse_session(&read_json(response)?)?;
        self.set_session(session.clone());
        Ok(session)
    }

    /// Crea una cuenta con correo y contraseña.
    pub fn sign_up(&self, email: &str, password: &str) -> Result<SignUp, ApiError> {
        let response = self.send(
            self.anon(self.http.post(self.url_for("/auth/v1/signup")))
                .json(&json!({ "email": email, "password": password })),
        )?;
        let body = read_json(response)?;
        if body.get("access_token").is_some() {
            let session = parse_session(&body)?;
            self.set_session(session.clone());
            return Ok(SignUp::SignedIn(Box::new(session)));
        }
        // Un correo ya registrado vuelve sin identidades: no se creó nada.
        let user = body.get("user").unwrap_or(&body);
        let identities = user.get("identities").and_then(Value::as_array);
        if identities.is_some_and(Vec::is_empty) {
            return Ok(SignUp::AlreadyExists);
        }
        Ok(SignUp::ConfirmEmail)
    }

    /// La dirección que abre el navegador para entrar con un proveedor OAuth
    /// (`google`) con PKCE; vuelve a `redirect_to` con `?code=…`.
    pub fn authorize_url(&self, provider: &str, redirect_to: &str, challenge: &str) -> String {
        let base = self.url_for("/auth/v1/authorize");
        reqwest::Url::parse_with_params(
            &base,
            &[
                ("provider", provider),
                ("redirect_to", redirect_to),
                ("code_challenge", challenge),
                ("code_challenge_method", "s256"),
            ],
        )
        .map_or(base, |url| url.to_string())
    }

    /// Canjea el código de vuelta del navegador por una sesión (PKCE).
    pub fn exchange_code(&self, code: &str, verifier: &str) -> Result<Session, ApiError> {
        let response = self.send(
            self.anon(self.http.post(self.url_for("/auth/v1/token")))
                .query(&[("grant_type", "pkce")])
                .json(&json!({ "auth_code": code, "code_verifier": verifier })),
        )?;
        let session = parse_session(&read_json(response)?)?;
        self.set_session(session.clone());
        Ok(session)
    }

    /// Renueva la sesión con un refresh token (p. ej. el guardado en el llavero).
    pub fn refresh(&self, refresh_token: &str) -> Result<Session, ApiError> {
        let response = self.send(
            self.anon(self.http.post(self.url_for("/auth/v1/token")))
                .query(&[("grant_type", "refresh_token")])
                .json(&json!({ "refresh_token": refresh_token })),
        )?;
        let session = parse_session(&read_json(response)?)?;
        self.set_session(session.clone());
        Ok(session)
    }

    /// Envía el correo para restablecer la contraseña.
    pub fn recover(&self, email: &str) -> Result<(), ApiError> {
        let response = self.send(
            self.anon(self.http.post(self.url_for("/auth/v1/recover"))).json(&json!({ "email": email })),
        )?;
        read_json(response).map(|_| ())
    }

    /// Cierra la sesión (en el servidor, si se puede) y la olvida.
    pub fn sign_out(&self) {
        if let Ok(token) = self.access_token() {
            let _ = self.send(
                self.http
                    .post(self.url_for("/auth/v1/logout"))
                    .header("apikey", &self.anon_key)
                    .header("Authorization", format!("Bearer {token}")),
            );
        }
        *lock(&self.session) = None;
    }

    /// Pide por correo el código para confirmar un cambio de contraseña.
    pub fn reauthenticate(&self) -> Result<(), ApiError> {
        self.authed_json(|c| c.http.get(c.url_for("/auth/v1/reauthenticate")), None).map(|_| ())
    }

    /// Cambia la contraseña (con el código del correo si lo pidió).
    pub fn update_password(&self, password: &str, nonce: Option<&str>) -> Result<(), ApiError> {
        let mut body = json!({ "password": password });
        if let Some(nonce) = nonce {
            body["nonce"] = json!(nonce);
        }
        let result = self.authed_json(|c| c.http.put(c.url_for("/auth/v1/user")), Some(&body))?;
        if let Some(mut session) = self.session()
            && let Some(user) = result.get("identities").and_then(Value::as_array)
        {
            session.user.providers = providers_of(user, &result);
            *lock(&self.session) = Some(session);
        }
        Ok(())
    }

    /// El JWT de acceso vigente, renovándolo antes si va a caducar.
    fn access_token(&self) -> Result<String, ApiError> {
        let session = self.session().ok_or(ApiError::NotSignedIn)?;
        if session.expires_at - unix_now() > 30 {
            return Ok(session.access_token);
        }
        Ok(self.refresh(&session.refresh_token)?.access_token)
    }

    // ---- Peticiones autenticadas ----------------------------------------

    /// Ejecuta una petición con el JWT; si el servidor lo rechaza por
    /// caducado, renueva la sesión y la repite una vez.
    fn authed_json(
        &self,
        build: impl Fn(&Self) -> RequestBuilder,
        body: Option<&Value>,
    ) -> Result<Value, ApiError> {
        let response = self.authed(&build, body, &[])?;
        read_json(response)
    }

    fn authed(
        &self,
        build: &impl Fn(&Self) -> RequestBuilder,
        body: Option<&Value>,
        headers: &[(&str, &str)],
    ) -> Result<Response, ApiError> {
        for attempt in 0..2 {
            let token = self.access_token()?;
            let mut request = build(self)
                .header("apikey", &self.anon_key)
                .header("Authorization", format!("Bearer {token}"));
            for (name, value) in headers {
                request = request.header(*name, *value);
            }
            if let Some(body) = body {
                request = request.json(body);
            }
            let response = self.send(request)?;
            if response.status().as_u16() == 401 && attempt == 0 {
                // El JWT caducó entre medias: se renueva y se reintenta.
                if let Some(session) = self.session() {
                    self.refresh(&session.refresh_token)?;
                    continue;
                }
            }
            return Ok(response);
        }
        Err(ApiError::NotSignedIn)
    }
}

impl Remote for Client {
    fn select(&self, table: &str, query: &[(&str, String)]) -> Result<Value, ApiError> {
        let response = self.authed(
            &|c: &Self| c.http.get(c.url_for(&format!("/rest/v1/{table}"))).query(query),
            None,
            &[],
        )?;
        read_json(response)
    }

    fn rpc(&self, function: &str, body: &Value) -> Result<Value, ApiError> {
        let response = self.authed(
            &|c: &Self| c.http.post(c.url_for(&format!("/rest/v1/rpc/{function}"))),
            Some(body),
            &[],
        )?;
        read_json(response)
    }

    fn write(&self, op: Write, table: &str, query: &[(&str, String)], body: &Value) -> Result<(), ApiError> {
        let (prefer, on_conflict) = match op {
            Write::Insert | Write::Update => ("return=minimal", None),
            Write::Upsert(columns) => ("resolution=merge-duplicates,return=minimal", Some(columns)),
        };
        let response = self.authed(
            &|c: &Self| {
                let url = c.url_for(&format!("/rest/v1/{table}"));
                let request = match op {
                    Write::Update => c.http.patch(url),
                    _ => c.http.post(url),
                };
                let request = request.query(query);
                match on_conflict {
                    Some(columns) if !columns.is_empty() => request.query(&[("on_conflict", columns)]),
                    _ => request,
                }
            },
            Some(body),
            &[("Prefer", prefer)],
        )?;
        read_json(response).map(|_| ())
    }

    fn user_id(&self) -> Option<String> {
        self.session().map(|s| s.user.id)
    }
}

// ---- Utilidades -----------------------------------------------------------

fn lock<T>(mutex: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(std::sync::PoisonError::into_inner)
}

fn describe_network_error(error: &reqwest::Error) -> String {
    if error.is_timeout() {
        "Tiempo de espera agotado al conectar con Flow Cloud".to_owned()
    } else if error.is_connect() {
        "No se pudo conectar con Flow Cloud (¿sin conexión?)".to_owned()
    } else {
        error.to_string()
    }
}

/// Lee la respuesta como JSON, o la convierte en un [`ApiError`].
fn read_json(response: Response) -> Result<Value, ApiError> {
    let status = response.status().as_u16();
    let text = response.text().map_err(|e| ApiError::Network(e.to_string()))?;
    if (200..300).contains(&status) {
        if text.trim().is_empty() {
            return Ok(Value::Null);
        }
        return serde_json::from_str(&text).map_err(|e| ApiError::Decode(e.to_string()));
    }
    Err(http_error(status, &text))
}

/// El error de una respuesta fallida de GoTrue o PostgREST.
pub fn http_error(status: u16, text: &str) -> ApiError {
    let body: Value = serde_json::from_str(text).unwrap_or(Value::Null);
    let field = |names: &[&str]| {
        names.iter().find_map(|name| body.get(*name).and_then(Value::as_str)).map(str::to_owned)
    };
    let message = field(&["msg", "message", "error_description", "error"]).unwrap_or_else(|| {
        if text.is_empty() { format!("HTTP {status}") } else { text.chars().take(200).collect() }
    });
    let code = field(&["error_code", "code"]).or_else(|| {
        // GoTrue antiguo pone el código numérico en `code`.
        body.get("code").map(|c| c.to_string())
    });
    ApiError::Http { status, code, message }
}

fn providers_of(identities: &[Value], user: &Value) -> Vec<String> {
    let mut providers: Vec<String> = identities
        .iter()
        .filter_map(|i| i.get("provider").and_then(Value::as_str))
        .map(str::to_owned)
        .collect();
    if providers.is_empty()
        && let Some(list) = user.pointer("/app_metadata/providers").and_then(Value::as_array)
    {
        providers = list.iter().filter_map(Value::as_str).map(str::to_owned).collect();
    }
    providers
}

fn parse_session(body: &Value) -> Result<Session, ApiError> {
    let text = |value: &Value, name: &str| -> Result<String, ApiError> {
        value
            .get(name)
            .and_then(Value::as_str)
            .map(str::to_owned)
            .ok_or_else(|| ApiError::Decode(format!("falta `{name}`")))
    };
    let user = body.get("user").ok_or_else(|| ApiError::Decode("falta `user`".into()))?;
    let identities = user.get("identities").and_then(Value::as_array).cloned().unwrap_or_default();
    let expires_at = body
        .get("expires_at")
        .and_then(Value::as_i64)
        .or_else(|| body.get("expires_in").and_then(Value::as_i64).map(|s| unix_now() + s))
        .unwrap_or_else(|| unix_now() + 3600);
    Ok(Session {
        access_token: text(body, "access_token")?,
        refresh_token: text(body, "refresh_token")?,
        expires_at,
        user: User {
            id: text(user, "id")?,
            email: user.get("email").and_then(Value::as_str).unwrap_or("").to_owned(),
            providers: providers_of(&identities, user),
        },
    })
}

/// Filas de `sync_entities` de una respuesta de PostgREST.
pub fn parse_rows(value: &Value) -> Result<Vec<RawRow>, ApiError> {
    serde_json::from_value(value.clone()).map_err(|e| ApiError::Decode(e.to_string()))
}

#[cfg(test)]
mod tests {
    use httpmock::prelude::*;

    use super::*;

    #[test]
    fn google_sign_in_builds_the_url_and_exchanges_the_code() {
        let server = MockServer::start();
        let token = server.mock(|when, then| {
            when.method(POST)
                .path("/auth/v1/token")
                .query_param("grant_type", "pkce")
                .json_body(json!({ "auth_code": "code-1", "code_verifier": "verifier-1" }));
            then.status(200).json_body(session_body("access-g", "refresh-g", 4_000_000_000));
        });
        let client = Client::new(&server.base_url(), "anon").unwrap();
        let url = client.authorize_url("google", "http://127.0.0.1:53682/callback", "chal");
        assert!(url.starts_with(&format!("{}/auth/v1/authorize?provider=google", server.base_url())));
        assert!(url.contains("redirect_to=http%3A%2F%2F127.0.0.1%3A53682%2Fcallback"));
        assert!(url.contains("code_challenge=chal&code_challenge_method=s256"));
        let session = client.exchange_code("code-1", "verifier-1").unwrap();
        token.assert();
        assert_eq!(session.access_token, "access-g");
        assert_eq!(client.session().unwrap().refresh_token, "refresh-g");
    }

    fn session_body(access: &str, refresh: &str, expires_at: i64) -> Value {
        json!({
            "access_token": access, "refresh_token": refresh, "expires_at": expires_at,
            "user": {"id": "u1", "email": "a@b.c", "identities": [{"provider": "email"}, {"provider": "google"}]},
        })
    }

    #[test]
    fn password_sign_in_parses_the_session_and_notifies() {
        let server = MockServer::start();
        let mock = server.mock(|when, then| {
            when.method(POST)
                .path("/auth/v1/token")
                .query_param("grant_type", "password")
                .header("apikey", "anon")
                .json_body(json!({"email": "a@b.c", "password": "secret"}));
            then.status(200).json_body(session_body("jwt1", "ref1", unix_now() + 3600));
        });
        let client = Client::new(&server.base_url(), "anon").unwrap();
        let seen = std::sync::Arc::new(Mutex::new(Vec::new()));
        let sink = seen.clone();
        client.on_session(move |s| sink.lock().unwrap().push(s.refresh_token.clone()));

        let session = client.sign_in("a@b.c", "secret").unwrap();
        mock.assert();
        assert_eq!(session.user.id, "u1");
        assert!(session.user.has_password());
        assert_eq!(client.user_id().as_deref(), Some("u1"));
        assert_eq!(*seen.lock().unwrap(), ["ref1"]);
    }

    #[test]
    fn wrong_credentials_surface_the_gotrue_code() {
        let server = MockServer::start();
        server.mock(|when, then| {
            when.method(POST).path("/auth/v1/token");
            then.status(400).json_body(
                json!({"code": 400, "error_code": "invalid_credentials", "msg": "Invalid login credentials"}),
            );
        });
        let client = Client::new(&server.base_url(), "anon").unwrap();
        let error = client.sign_in("a@b.c", "bad").unwrap_err();
        assert_eq!(error.code(), Some("invalid_credentials"));
        assert_eq!(error.to_string(), "Invalid login credentials");
    }

    #[test]
    fn sign_up_distinguishes_confirmation_and_existing_accounts() {
        let server = MockServer::start();
        let mut existing = server.mock(|when, then| {
            when.method(POST).path("/auth/v1/signup");
            then.status(200).json_body(json!({"id": "u9", "email": "a@b.c", "identities": []}));
        });
        let client = Client::new(&server.base_url(), "anon").unwrap();
        assert_eq!(client.sign_up("a@b.c", "password1").unwrap(), SignUp::AlreadyExists);
        existing.delete();

        server.mock(|when, then| {
            when.method(POST).path("/auth/v1/signup");
            then.status(200)
                .json_body(json!({"id": "u9", "email": "a@b.c", "identities": [{"provider": "email"}]}));
        });
        assert_eq!(client.sign_up("a@b.c", "password1").unwrap(), SignUp::ConfirmEmail);
    }

    #[test]
    fn an_expired_jwt_is_refreshed_and_the_request_repeated() {
        let server = MockServer::start();
        server.mock(|when, then| {
            when.method(POST)
                .path("/auth/v1/token")
                .query_param("grant_type", "refresh_token")
                .json_body(json!({"refresh_token": "ref1"}));
            then.status(200).json_body(session_body("jwt2", "ref2", unix_now() + 3600));
        });
        let stale = server.mock(|when, then| {
            when.method(GET).path("/rest/v1/sync_entities").header("authorization", "Bearer jwt1");
            then.status(401).json_body(json!({"code": "PGRST301", "message": "JWT expired"}));
        });
        let fresh = server.mock(|when, then| {
            when.method(GET)
                .path("/rest/v1/sync_entities")
                .header("authorization", "Bearer jwt2")
                .query_param("rev", "gt.5");
            then.status(200).json_body(json!([{"entity_type": "account", "uuid": "a1", "data": {"name": "X"}, "deleted": false, "rev": 6}]));
        });
        let client = Client::new(&server.base_url(), "anon").unwrap();
        *lock(&client.session) =
            Some(parse_session(&session_body("jwt1", "ref1", unix_now() + 3600)).unwrap());

        let rows = client.select("sync_entities", &[("rev", "gt.5".into())]).unwrap();
        stale.assert();
        fresh.assert();
        assert_eq!(parse_rows(&rows).unwrap()[0].rev, 6);
        assert_eq!(client.session().unwrap().refresh_token, "ref2");
    }

    #[test]
    fn rpc_and_upsert_send_the_expected_requests() {
        let server = MockServer::start();
        let rpc = server.mock(|when, then| {
            when.method(POST)
                .path("/rest/v1/rpc/set_account_balance")
                .json_body(json!({"account_uuid": "a", "balance": 10.5, "as_interest": null}));
            then.status(200).json_body(json!({"difference": 1.5, "recorded_as": "interest"}));
        });
        let upsert = server.mock(|when, then| {
            when.method(POST)
                .path("/rest/v1/yield_rates")
                .query_param("on_conflict", "user_id,account_uuid,effective_from")
                .header("prefer", "resolution=merge-duplicates,return=minimal");
            then.status(201);
        });
        let client = Client::new(&server.base_url(), "anon").unwrap();
        *lock(&client.session) = Some(parse_session(&session_body("jwt", "ref", unix_now() + 3600)).unwrap());

        let result = client
            .rpc("set_account_balance", &json!({"account_uuid": "a", "balance": 10.5, "as_interest": null}))
            .unwrap();
        assert_eq!(result["recorded_as"], "interest");
        client
            .write(
                Write::Upsert("user_id,account_uuid,effective_from"),
                "yield_rates",
                &[],
                &json!({"annual_rate": 9}),
            )
            .unwrap();
        rpc.assert();
        upsert.assert();
    }

    #[test]
    fn without_a_session_nothing_is_sent() {
        let client = Client::new("http://127.0.0.1:9", "anon").unwrap();
        assert_eq!(client.select("sync_entities", &[]).unwrap_err(), ApiError::NotSignedIn);
    }
}
