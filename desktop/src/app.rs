//! La aplicación: decide qué pantalla toca (ajustes del servidor, entrada o
//! ventana principal) y hace la autenticación en un hilo aparte.

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{Receiver, channel};
use std::time::Duration;

use egui::Context;

use crate::api::{Client, Remote, Session, SignUp, User};
use crate::config::{Paths, Settings};
use crate::demo::{DEMO_USER, DemoRemote};
use crate::desktop::{self, Desktop, TrayAction};
use crate::error::ApiError;
use crate::i18n::{self, tr, tr_with};
use crate::secrets::TokenStore;
use crate::theme;
use crate::ui::login::{ConfigForm, LoginAction, LoginForm, restoring};
use crate::ui::main::{Exit, Main};

/// Qué pantalla se ve.
enum Stage {
    /// Pidiendo la URL y la clave del servidor.
    Config(ConfigForm, bool),
    /// Recuperando la sesión guardada.
    Restoring,
    /// Pidiendo correo y contraseña.
    Login(LoginForm),
    /// Dentro.
    Main(Box<Main>),
}

/// Lo que hace el hilo de autenticación.
enum AuthRequest {
    Restore(String),
    SignIn {
        email: String,
        password: String,
    },
    SignUp {
        email: String,
        password: String,
    },
    Recover {
        email: String,
    },
    /// Entrar con Google en el navegador; `cancel` corta la espera.
    Google {
        cancel: Arc<AtomicBool>,
    },
}

/// Lo que devuelve.
enum AuthOutcome {
    Session(Box<Session>),
    /// No había sesión que recuperar.
    NoSession,
    Message(String, bool),
}

/// La aplicación de eframe.
pub struct FlowApp {
    settings: Settings,
    paths: Paths,
    stage: Stage,
    client: Option<Arc<Client>>,
    tokens: TokenStore,
    auth: Option<Receiver<AuthOutcome>>,
    ctx: Context,
    pending_login: Option<LoginAction>,
    pending_config: Option<bool>,
    desktop: Desktop,
    hidden: bool,
    quitting: bool,
    tray_lang: crate::i18n::Lang,
    /// Corta la espera de la entrada con Google en curso.
    google_cancel: Option<Arc<AtomicBool>>,
}

impl FlowApp {
    /// Crea la aplicación; `demo` usa un servidor de mentira con datos de ejemplo.
    pub fn new(ctx: &Context, settings: Settings, paths: Paths, demo: bool) -> Self {
        let tokens = TokenStore::new(&settings.effective_url(), paths.session_file());
        let mut app = Self {
            settings,
            paths,
            stage: Stage::Restoring,
            client: None,
            tokens,
            auth: None,
            ctx: ctx.clone(),
            pending_login: None,
            pending_config: None,
            desktop: Desktop::new(ctx),
            hidden: false,
            quitting: false,
            tray_lang: i18n::lang(),
            google_cancel: None,
        };
        if demo {
            app.enter_demo();
        } else if !app.settings.is_configured() {
            app.stage = Stage::Config(ConfigForm::from(&app.settings), false);
        } else {
            app.connect();
        }
        app
    }

    fn enter_demo(&mut self) {
        let remote: Arc<dyn Remote> = Arc::new(DemoRemote::with_demo_data());
        let user = User {
            id: DEMO_USER.to_owned(),
            email: "demo@example.com".to_owned(),
            providers: vec!["email".into()],
        };
        let mut main = Main::new(&self.ctx, remote, None, user, self.settings.clone(), self.paths.clone());
        main.notifier = self.desktop.notifier();
        self.stage = Stage::Main(Box::new(main));
    }

    /// Crea el cliente y, si hay una sesión guardada, la recupera.
    fn connect(&mut self) {
        let client = match Client::new(&self.settings.effective_url(), &self.settings.effective_key()) {
            Ok(client) => Arc::new(client),
            Err(error) => {
                let mut form = ConfigForm::from(&self.settings);
                form.error = Some(error.to_string());
                self.stage = Stage::Config(form, false);
                return;
            }
        };
        self.tokens = TokenStore::new(&self.settings.effective_url(), self.paths.session_file());
        let store = self.tokens.clone();
        client.on_session(move |session| {
            store.save(&session.refresh_token);
        });
        self.client = Some(client);
        match self.tokens.load() {
            Some(token) => {
                self.stage = Stage::Restoring;
                self.start_auth(AuthRequest::Restore(token));
            }
            None => self.stage = Stage::Login(self.new_login_form()),
        }
    }

    fn new_login_form(&self) -> LoginForm {
        LoginForm { email: self.settings.last_email.clone(), ..LoginForm::default() }
    }

    fn start_auth(&mut self, request: AuthRequest) {
        let Some(client) = self.client.clone() else { return };
        let (sender, receiver) = channel();
        let ctx = self.ctx.clone();
        std::thread::spawn(move || {
            let outcome = run_auth(&client, request);
            let _ = sender.send(outcome);
            ctx.request_repaint();
        });
        self.auth = Some(receiver);
    }

    fn poll_auth(&mut self) {
        let Some(receiver) = &self.auth else { return };
        let Ok(outcome) = receiver.try_recv() else { return };
        self.auth = None;
        self.google_cancel = None;
        if let Stage::Login(form) = &mut self.stage {
            form.waiting_google = false;
        }
        match outcome {
            AuthOutcome::Session(session) => self.enter(*session),
            AuthOutcome::NoSession => {
                self.tokens.clear();
                self.stage = Stage::Login(self.new_login_form());
            }
            AuthOutcome::Message(text, is_error) => {
                if let Stage::Login(form) = &mut self.stage {
                    form.busy = false;
                    form.message = Some((text, is_error));
                } else {
                    let mut form = self.new_login_form();
                    form.message = Some((text, is_error));
                    self.stage = Stage::Login(form);
                }
            }
        }
    }

    fn enter(&mut self, session: Session) {
        self.settings.last_email.clone_from(&session.user.email);
        if let Err(error) = self.settings.save(&self.paths.settings_file()) {
            log::warn!("no se pudieron guardar los ajustes: {error}");
        }
        let Some(client) = self.client.clone() else { return };
        let remote: Arc<dyn Remote> = client.clone();
        let main = Main::new(
            &self.ctx,
            remote,
            Some(client),
            session.user,
            self.settings.clone(),
            self.paths.clone(),
        );
        self.stage = Stage::Main(Box::new(main));
    }

    /// Cierra la sesión y vuelve a la entrada.
    fn leave(&mut self, exit: Exit) {
        if let Stage::Main(main) = &self.stage {
            self.settings = main.settings.clone();
        }
        if exit == Exit::SignOut
            && let Some(client) = self.client.clone()
        {
            std::thread::spawn(move || client.sign_out());
        }
        self.tokens.clear();
        let mut form = self.new_login_form();
        if exit == Exit::Expired {
            form.message = Some((tr("login.invalid"), true));
        }
        self.stage = Stage::Login(form);
    }

    fn handle_login(&mut self, action: LoginAction) {
        let Stage::Login(form) = &mut self.stage else { return };
        match action {
            LoginAction::Language(lang) => {
                i18n::set_lang(lang);
                self.settings.language = Some(lang);
                let _ = self.settings.save(&self.paths.settings_file());
            }
            LoginAction::Google => {
                form.busy = true;
                form.waiting_google = true;
                form.message = None;
                let cancel = Arc::new(AtomicBool::new(false));
                self.google_cancel = Some(cancel.clone());
                self.start_auth(AuthRequest::Google { cancel });
            }
            LoginAction::CancelGoogle => {
                if let Some(cancel) = &self.google_cancel {
                    cancel.store(true, Ordering::Relaxed);
                }
            }
            LoginAction::Server => {
                self.stage = Stage::Config(ConfigForm::from(&self.settings), true);
            }
            LoginAction::SignIn | LoginAction::SignUp | LoginAction::Recover => {
                form.busy = true;
                form.message = None;
                let (email, password) = (form.email.trim().to_owned(), form.password.clone());
                let request = match action {
                    LoginAction::SignIn => AuthRequest::SignIn { email, password },
                    LoginAction::SignUp => AuthRequest::SignUp { email, password },
                    _ => AuthRequest::Recover { email },
                };
                self.start_auth(request);
            }
        }
    }

    fn handle_config(&mut self, save: bool) {
        let Stage::Config(form, _) = &self.stage else { return };
        if !save {
            self.stage = Stage::Login(self.new_login_form());
            return;
        }
        let (url, key) = (form.url.trim().to_owned(), form.key.trim().to_owned());
        if url.is_empty() || key.is_empty() {
            if let Stage::Config(form, _) = &mut self.stage {
                form.error = Some(tr("server.missing"));
            }
            return;
        }
        self.settings.cloud_url = url;
        self.settings.anon_key = key;
        if let Err(error) = self.settings.save(&self.paths.settings_file()) {
            log::warn!("no se pudieron guardar los ajustes: {error}");
        }
        self.connect();
    }
}

fn run_auth(client: &Client, request: AuthRequest) -> AuthOutcome {
    let message = |error: ApiError| AuthOutcome::Message(auth_error_text(&error), true);
    match request {
        AuthRequest::Restore(token) => match client.refresh(&token) {
            Ok(session) => AuthOutcome::Session(Box::new(session)),
            Err(ApiError::Network(error)) => {
                AuthOutcome::Message(tr_with("login.network", &[("error", &error)]), true)
            }
            Err(_) => AuthOutcome::NoSession,
        },
        AuthRequest::SignIn { email, password } => match client.sign_in(&email, &password) {
            Ok(session) => AuthOutcome::Session(Box::new(session)),
            Err(error) => message(error),
        },
        AuthRequest::SignUp { email, password } => match client.sign_up(&email, &password) {
            Ok(SignUp::SignedIn(session)) => AuthOutcome::Session(session),
            Ok(SignUp::ConfirmEmail) => AuthOutcome::Message(tr("confirmEmail"), false),
            Ok(SignUp::AlreadyExists) => AuthOutcome::Message(tr("login.exists"), true),
            Err(error) => message(error),
        },
        AuthRequest::Recover { email } => match client.recover(&email) {
            Ok(()) => AuthOutcome::Message(tr("resetSent"), false),
            Err(error) => message(error),
        },
        AuthRequest::Google { cancel } => google_sign_in(client, &cancel),
    }
}

/// Entra con Google: abre el navegador y espera a que vuelva al puerto local.
fn google_sign_in(client: &Client, cancel: &AtomicBool) -> AuthOutcome {
    use crate::oauth::{self, Callback, Pkce, WaitError};
    let error = |text: String| AuthOutcome::Message(text, true);
    let listener = match oauth::listen() {
        Ok(listener) => listener,
        Err(e) => {
            return error(tr_with(
                "google.portBusy",
                &[("port", &oauth::PORT.to_string()), ("error", &e.to_string())],
            ));
        }
    };
    let pkce = Pkce::new();
    let url = client.authorize_url("google", &oauth::redirect_uri(), &pkce.challenge);
    if let Err(e) = webbrowser::open(&url) {
        log::warn!("no se pudo abrir el navegador: {e}");
        return error(tr_with("google.browserFailed", &[("error", &e.to_string())]));
    }
    let waited = oauth::wait_for_callback(
        &listener,
        cancel,
        Duration::from_secs(300),
        &tr("google.donePage"),
        &tr("google.errorPage"),
    );
    match waited {
        Ok(Callback::Code(code)) => match client.exchange_code(&code, &pkce.verifier) {
            Ok(session) => AuthOutcome::Session(Box::new(session)),
            Err(e) => error(auth_error_text(&e)),
        },
        Ok(Callback::Error(text)) => error(tr_with("google.failed", &[("error", &text)])),
        Err(WaitError::Cancelled) => AuthOutcome::Message(tr("google.cancelled"), false),
        Err(WaitError::TimedOut) => {
            error(tr_with("google.timeout", &[("pattern", &oauth::redirect_pattern())]))
        }
        Err(WaitError::Io(e)) => error(tr_with("login.network", &[("error", &e)])),
    }
}

/// El texto de un fallo de autenticación.
fn auth_error_text(error: &ApiError) -> String {
    match error {
        ApiError::Http { status, code, .. }
            if code.as_deref() == Some("invalid_credentials") || *status == 400 || *status == 401 =>
        {
            tr("login.invalid")
        }
        ApiError::Network(text) => tr_with("login.network", &[("error", text)]),
        other => other.to_string(),
    }
}

impl FlowApp {
    fn show_window(&mut self, ctx: &Context) {
        self.hidden = false;
        ctx.send_viewport_cmd(egui::ViewportCommand::Visible(true));
        ctx.send_viewport_cmd(egui::ViewportCommand::Minimized(false));
        ctx.send_viewport_cmd(egui::ViewportCommand::Focus);
    }

    fn hide_window(&mut self, ctx: &Context) {
        self.hidden = true;
        ctx.send_viewport_cmd(egui::ViewportCommand::Visible(false));
    }
}

impl eframe::App for FlowApp {
    /// Corre aunque la ventana esté oculta: bandeja, avisos y sincronización.
    fn logic(&mut self, ctx: &Context, _frame: &mut eframe::Frame) {
        if desktop::take_show_request() {
            self.show_window(ctx);
        }
        for action in self.desktop.tray_actions() {
            match action {
                TrayAction::Show => self.show_window(ctx),
                TrayAction::Toggle if self.hidden => self.show_window(ctx),
                TrayAction::Toggle => self.hide_window(ctx),
                TrayAction::Quit => {
                    self.quitting = true;
                    ctx.send_viewport_cmd(egui::ViewportCommand::Close);
                }
            }
        }
        // Cerrar la ventana la guarda en la bandeja si hay una.
        if ctx.input(|i| i.viewport().close_requested()) && !self.quitting && self.desktop.has_tray() {
            ctx.send_viewport_cmd(egui::ViewportCommand::CancelClose);
            self.hide_window(ctx);
        }
        if i18n::lang() != self.tray_lang {
            self.tray_lang = i18n::lang();
            self.desktop.relabel();
        }
        if let Stage::Main(main) = &mut self.stage {
            main.hidden = self.hidden;
            main.poll();
        }
    }

    fn ui(&mut self, ui: &mut egui::Ui, _frame: &mut eframe::Frame) {
        self.poll_auth();
        let mut exit = None;
        match &mut self.stage {
            Stage::Main(main) => {
                main.ui(ui);
                exit = main.exit;
            }
            other => {
                let pal = theme::palette(ui.ctx());
                egui::CentralPanel::default()
                    .frame(egui::Frame::new().fill(pal.background).inner_margin(24))
                    .show(ui, |ui| match other {
                        Stage::Restoring => restoring(ui),
                        Stage::Login(form) => {
                            if let Some(action) = form.show(ui) {
                                self.pending_login = Some(action);
                            }
                        }
                        Stage::Config(form, can_cancel) => {
                            if let Some(save) = form.show(ui, *can_cancel) {
                                self.pending_config = Some(save);
                            }
                        }
                        Stage::Main(_) => {}
                    });
            }
        }
        if let Some(action) = self.pending_login.take() {
            self.handle_login(action);
        }
        if let Some(save) = self.pending_config.take() {
            self.handle_config(save);
        }
        if let Some(exit) = exit {
            self.leave(exit);
        }
    }
}
