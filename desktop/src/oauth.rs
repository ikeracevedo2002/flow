//! Entrada con Google: OAuth de Supabase con PKCE y un servidor de un solo uso
//! en `127.0.0.1`, como hacen las aplicaciones de escritorio.
//!
//! 1. Se abre el navegador en `/auth/v1/authorize?provider=google` con un
//!    `code_challenge` y `redirect_to=http://127.0.0.1:53682/callback`.
//! 2. Tras entrar con Google, Supabase redirige a esa dirección con `?code=…`.
//! 3. El código se canjea en `/auth/v1/token?grant_type=pkce` junto con el
//!    `code_verifier`, que nunca sale de esta máquina.
//!
//! La dirección de vuelta tiene que estar en la lista de «Redirect URLs» de
//! Supabase (Authentication › URL Configuration); si no, Supabase manda a la
//! «Site URL» (la web) y aquí solo se ve que no llega nada.

use std::io::{BufRead, BufReader, Write as _};
use std::net::{TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use base64::Engine as _;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use sha2::{Digest, Sha256};

/// El puerto local al que vuelve el navegador.
pub const PORT: u16 = 53682;

/// La dirección a la que Supabase devuelve el navegador.
pub fn redirect_uri() -> String {
    format!("http://127.0.0.1:{PORT}/callback")
}

/// El patrón que hay que añadir a las «Redirect URLs» de Supabase.
pub fn redirect_pattern() -> String {
    format!("http://127.0.0.1:{PORT}/**")
}

/// El par de PKCE: el verificador (secreto) y su reto (SHA-256 en base64url).
#[derive(Clone, Debug)]
pub struct Pkce {
    /// Se manda solo al canjear el código.
    pub verifier: String,
    /// Va en la URL de autorización.
    pub challenge: String,
}

impl Pkce {
    /// Un par nuevo con 64 caracteres aleatorios.
    pub fn new() -> Self {
        let verifier = format!("{}{}", uuid::Uuid::new_v4().simple(), uuid::Uuid::new_v4().simple());
        let challenge = challenge_of(&verifier);
        Self { verifier, challenge }
    }
}

/// `BASE64URL(SHA256(verifier))`, sin relleno (RFC 7636, método S256).
pub fn challenge_of(verifier: &str) -> String {
    URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes()))
}

/// Lo que trae el navegador de vuelta.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Callback {
    /// El código que se canjea por la sesión.
    Code(String),
    /// Supabase o Google devolvieron un error (texto para el usuario).
    Error(String),
}

/// Por qué no llegó el código.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum WaitError {
    /// El usuario canceló desde la app.
    Cancelled,
    /// Pasó el tiempo sin que volviera el navegador.
    TimedOut,
    /// Fallo de red local.
    Io(String),
}

/// Lee la línea de petición (`GET /callback?code=… HTTP/1.1`). `None` si no es
/// la vuelta del inicio de sesión (p. ej. `/favicon.ico`).
pub fn parse_request_line(line: &str) -> Option<Callback> {
    let target = line.split_whitespace().nth(1)?;
    let (path, query) = target.split_once('?').unwrap_or((target, ""));
    if path != "/callback" {
        return None;
    }
    let mut code = None;
    let mut error = None;
    let mut description = None;
    for pair in query.split('&') {
        let (key, value) = pair.split_once('=').unwrap_or((pair, ""));
        let value = percent_decode(value);
        match key {
            "code" if !value.is_empty() => code = Some(value),
            "error" => error = Some(value),
            "error_description" => description = Some(value),
            _ => {}
        }
    }
    if let Some(code) = code {
        return Some(Callback::Code(code));
    }
    // Sin código ni error: Supabase pone a veces el error en el fragmento
    // (`#error=…`), que el navegador no envía. Se informa igual.
    Some(Callback::Error(description.or(error).unwrap_or_else(|| "sin código de acceso".to_owned())))
}

/// Decodifica `%XX` y `+` de una cadena de consulta.
pub fn percent_decode(text: &str) -> String {
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'+' => out.push(b' '),
            b'%' if i + 2 < bytes.len() => {
                let hex = std::str::from_utf8(&bytes[i + 1..i + 3]).ok();
                match hex.and_then(|h| u8::from_str_radix(h, 16).ok()) {
                    Some(byte) => {
                        out.push(byte);
                        i += 2;
                    }
                    None => out.push(b'%'),
                }
            }
            byte => out.push(byte),
        }
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// Abre el puerto local. Hay que hacerlo antes de abrir el navegador.
pub fn listen() -> std::io::Result<TcpListener> {
    let listener = TcpListener::bind(("127.0.0.1", PORT))?;
    listener.set_nonblocking(true)?;
    Ok(listener)
}

/// Espera la vuelta del navegador; responde con una página corta
/// (`done_page` si trae código, `error_page` si no).
pub fn wait_for_callback(
    listener: &TcpListener,
    cancel: &AtomicBool,
    timeout: Duration,
    done_page: &str,
    error_page: &str,
) -> Result<Callback, WaitError> {
    let deadline = Instant::now() + timeout;
    loop {
        if cancel.load(Ordering::Relaxed) {
            return Err(WaitError::Cancelled);
        }
        if Instant::now() >= deadline {
            return Err(WaitError::TimedOut);
        }
        match listener.accept() {
            Ok((stream, _)) => {
                if let Some(callback) = answer(stream, done_page, error_page) {
                    return Ok(callback);
                }
            }
            Err(error) if error.kind() == std::io::ErrorKind::WouldBlock => {
                std::thread::sleep(Duration::from_millis(100));
            }
            Err(error) => return Err(WaitError::Io(error.to_string())),
        }
    }
}

fn answer(stream: TcpStream, done_page: &str, error_page: &str) -> Option<Callback> {
    let _ = stream.set_nonblocking(false);
    let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
    let mut reader = BufReader::new(stream);
    let mut line = String::new();
    reader.read_line(&mut line).ok()?;
    // Se descartan las cabeceras.
    let mut header = String::new();
    while reader.read_line(&mut header).is_ok_and(|n| n > 2) {
        header.clear();
    }
    let callback = parse_request_line(&line);
    let (status, body) = match &callback {
        Some(Callback::Code(_)) => ("200 OK", page(done_page)),
        Some(Callback::Error(text)) => {
            ("200 OK", page(&format!("{error_page}<br><small>{}</small>", escape(text))))
        }
        None => ("404 Not Found", String::new()),
    };
    let mut stream = reader.into_inner();
    let _ = write!(
        stream,
        "HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
        body.len()
    );
    let _ = stream.flush();
    callback
}

fn page(message: &str) -> String {
    format!(
        "<!doctype html><html><head><meta charset=\"utf-8\"><title>Flow</title></head>\
         <body style=\"font-family:system-ui,sans-serif;background:#0b0b0d;color:#eee;display:flex;\
         align-items:center;justify-content:center;height:100vh;margin:0\">\
         <div style=\"text-align:center;max-width:420px\"><div style=\"font-size:28px;font-weight:700;\
         color:#f2c0ff;margin-bottom:12px\">Flow</div><p style=\"font-size:16px;line-height:1.5\">{message}</p>\
         </div></body></html>"
    )
}

fn escape(text: &str) -> String {
    text.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn challenge_matches_rfc_7636_example() {
        // Apéndice B del RFC 7636.
        assert_eq!(
            challenge_of("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        );
    }

    #[test]
    fn verifier_is_long_enough_and_url_safe() {
        let pkce = Pkce::new();
        assert!((43..=128).contains(&pkce.verifier.len()));
        assert!(pkce.verifier.chars().all(|c| c.is_ascii_alphanumeric()));
        assert_eq!(pkce.challenge, challenge_of(&pkce.verifier));
    }

    #[test]
    fn reads_the_code_or_the_error() {
        assert_eq!(
            parse_request_line("GET /callback?code=abc-123&state=x HTTP/1.1\r\n"),
            Some(Callback::Code("abc-123".into()))
        );
        assert_eq!(
            parse_request_line(
                "GET /callback?error=access_denied&error_description=User+said+no%21 HTTP/1.1"
            ),
            Some(Callback::Error("User said no!".into()))
        );
        assert_eq!(parse_request_line("GET /favicon.ico HTTP/1.1"), None);
    }

    #[test]
    fn decodes_percent_escapes_and_utf8() {
        assert_eq!(percent_decode("a%20b+c%C3%B1"), "a b cñ");
        assert_eq!(percent_decode("100%"), "100%");
        assert_eq!(percent_decode("%zz"), "%zz");
    }

    #[test]
    fn serves_the_callback_over_tcp() {
        let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
        listener.set_nonblocking(true).unwrap();
        let port = listener.local_addr().unwrap().port();
        let client = std::thread::spawn(move || {
            let mut stream = TcpStream::connect(("127.0.0.1", port)).unwrap();
            stream.write_all(b"GET /callback?code=xyz HTTP/1.1\r\nHost: x\r\n\r\n").unwrap();
            let mut text = String::new();
            std::io::Read::read_to_string(&mut stream, &mut text).unwrap();
            text
        });
        let cancel = AtomicBool::new(false);
        let got = wait_for_callback(&listener, &cancel, Duration::from_secs(5), "ok", "ko").unwrap();
        assert_eq!(got, Callback::Code("xyz".into()));
        assert!(client.join().unwrap().contains("200 OK"));
    }

    #[test]
    fn cancelling_stops_the_wait() {
        let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
        listener.set_nonblocking(true).unwrap();
        let cancel = AtomicBool::new(true);
        assert_eq!(
            wait_for_callback(&listener, &cancel, Duration::from_secs(5), "", ""),
            Err(WaitError::Cancelled)
        );
    }
}
