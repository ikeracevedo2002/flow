//! La ventana principal una vez iniciada la sesión: estado, eventos del hilo
//! de fondo y reparto del dibujado entre pantallas y diálogos.

use std::collections::HashMap;
use std::sync::Arc;
use std::time::{Duration, Instant};

use egui::Context;
use fastframe_ui::{Notification, Notifications};

use crate::api::{Client, Remote, User};
use crate::config::{Paths, Settings, ThemeChoice};
use crate::i18n::{self, Lang, tr};
use crate::store::CloudStore;
use crate::theme;
use crate::ui::accounts::AccountsPage;
use crate::ui::dialogs::Modal;
use crate::ui::transactions::TxPage;
use crate::worker::{Done, Event, Failure, Job, REFRESH_EVERY, Worker};

/// Las pantallas de la barra lateral.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Page {
    /// Resumen.
    Overview,
    /// Transacciones.
    Transactions,
    /// Cuentas y categorías.
    Accounts,
}

impl Page {
    /// Todas, en el orden de la barra lateral.
    pub const ALL: [Page; 3] = [Page::Overview, Page::Transactions, Page::Accounts];

    /// Clave de traducción del título.
    pub fn label_key(self) -> &'static str {
        match self {
            Page::Overview => "overview",
            Page::Transactions => "transactions",
            Page::Accounts => "accountsAndCategories",
        }
    }
}

/// Qué hacer cuando termine un trabajo.
#[derive(Clone, Debug)]
pub enum Waiting {
    /// Cierra el diálogo y avisa con este texto (clave); si falla, muestra el error en el diálogo.
    Dialog(&'static str),
    /// Avisa con este texto (clave); si falla, avisa del error.
    Toast(&'static str),
    /// El resultado de actualizar un saldo.
    Balance(String),
}

/// Por qué se sale de la ventana principal.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Exit {
    /// El usuario cerró la sesión.
    SignOut,
    /// La sesión caducó.
    Expired,
}

/// Cómo va la sincronización.
#[derive(Clone, Debug, Default)]
pub struct SyncState {
    /// Última vez que fue bien.
    pub last_ok: Option<Instant>,
    /// El último error, hasta que una sincronización vuelva a ir bien.
    pub error: Option<String>,
}

/// La ventana principal.
pub struct Main {
    /// Contexto de egui (para avisos y repintados).
    pub ctx: Context,
    /// Los datos, tal como los publicó el hilo de fondo.
    pub store: Arc<CloudStore>,
    /// El hilo de fondo.
    pub worker: Worker,
    /// URL del proyecto.
    pub cloud_url: String,
    /// El cliente, si hay sesión real (no en la demo).
    pub client: Option<Arc<Client>>,
    /// El usuario.
    pub user: User,
    /// Preferencias.
    pub settings: Settings,
    /// Carpetas de la aplicación.
    pub paths: Paths,
    /// Pantalla actual.
    pub page: Page,
    /// Diálogo abierto.
    pub modal: Option<Modal>,
    /// Trabajos en marcha.
    pub waiting: HashMap<u64, Waiting>,
    /// Estado de la sincronización.
    pub sync: SyncState,
    /// Estado de Transacciones.
    pub tx: TxPage,
    /// Estado de Cuentas y categorías.
    pub accounts: AccountsPage,
    /// Si hay que salir.
    pub exit: Option<Exit>,
    start_modal: Option<String>,
    was_focused: bool,
    last_focus_refresh: Instant,
}

impl Main {
    /// Arranca el hilo de fondo y abre la ventana principal.
    pub fn new(
        ctx: &Context,
        remote: Arc<dyn Remote>,
        client: Option<Arc<Client>>,
        user: User,
        settings: Settings,
        paths: Paths,
    ) -> Self {
        let wake = ctx.clone();
        let start = Self::start_from_env();
        let worker = Worker::spawn(remote, REFRESH_EVERY, move || wake.request_repaint());
        Self {
            ctx: ctx.clone(),
            store: Arc::new(CloudStore::new()),
            worker,
            cloud_url: settings.effective_url(),
            client,
            user,
            settings,
            paths,
            page: start.0,
            modal: None,
            waiting: HashMap::new(),
            sync: SyncState::default(),
            tx: TxPage::default(),
            accounts: AccountsPage::default(),
            exit: None,
            start_modal: std::env::var("FLOW_START_MODAL").ok(),
            was_focused: true,
            last_focus_refresh: Instant::now(),
        }
    }

    /// Para capturas y pruebas manuales: `FLOW_START_PAGE=transactions|accounts`.
    fn start_from_env() -> (Page, ()) {
        let page = match std::env::var("FLOW_START_PAGE").as_deref() {
            Ok("transactions") => Page::Transactions,
            Ok("accounts") => Page::Accounts,
            _ => Page::Overview,
        };
        (page, ())
    }

    /// Para capturas: `FLOW_START_MODAL=tx|account|category|balance|shortcuts`.
    fn open_start_modal(&mut self) {
        use crate::ui::dialogs::{AccountForm, BalanceForm, CategoryForm, Modal};
        let Some(kind) = self.start_modal.take() else { return };
        let accounts = self.store.active_accounts();
        self.modal = match (kind.as_str(), accounts.first()) {
            ("tx", _) => {
                self.open_new_transaction();
                self.modal.take()
            }
            ("account", Some(account)) => {
                Some(Modal::Account(Box::new(AccountForm::editing(&self.store, account))))
            }
            ("category", _) => Some(Modal::Category(Box::new(CategoryForm::new_blank()))),
            ("balance", Some(account)) => {
                Some(Modal::Balance(Box::new(BalanceForm::new_for(&self.store, account))))
            }
            ("shortcuts", _) => Some(Modal::Shortcuts),
            _ => None,
        };
    }

    // ---- Trabajos y avisos ------------------------------------------------

    /// Encarga un trabajo al hilo de fondo.
    pub fn submit(&mut self, job: Job, waiting: Waiting) {
        let tag = self.worker.submit(job);
        self.waiting.insert(tag, waiting);
    }

    /// Un aviso de éxito.
    pub fn toast(&self, text: impl Into<String>) {
        Notifications::push(&self.ctx, Notification::success(text));
    }

    /// Un aviso de error.
    pub fn toast_error(&self, text: impl Into<String>) {
        Notifications::push(&self.ctx, Notification::error(text));
    }

    /// El texto de un fallo.
    pub fn failure_text(failure: &Failure) -> String {
        match failure {
            Failure::Conflict => tr("conflict"),
            Failure::Message(text) => text.clone(),
            Failure::SignedOut => tr("signIn"),
        }
    }

    // ---- Preferencias -----------------------------------------------------

    /// Cambia y guarda la apariencia.
    pub fn set_theme(&mut self, choice: ThemeChoice) {
        self.settings.theme = choice;
        theme::apply(&self.ctx, choice);
        self.save_settings();
    }

    /// Cambia y guarda el idioma.
    pub fn set_language(&mut self, lang: Lang) {
        self.settings.language = Some(lang);
        i18n::set_lang(lang);
        self.save_settings();
    }

    fn save_settings(&self) {
        if let Err(error) = self.settings.save(&self.paths.settings_file()) {
            log::warn!("no se pudieron guardar los ajustes: {error}");
        }
    }

    // ---- Ciclo de dibujado ------------------------------------------------

    /// Procesa lo que llegó del hilo de fondo.
    fn poll(&mut self) {
        while let Ok(event) = self.worker.events.try_recv() {
            match event {
                Event::Store(store) => {
                    self.store = store;
                    self.open_start_modal();
                }
                Event::Synced => {
                    self.sync.last_ok = Some(Instant::now());
                    self.sync.error = None;
                }
                Event::SyncError(error) => self.sync.error = Some(error),
                Event::SignedOut => self.exit = Some(Exit::Expired),
                Event::Reply { tag, result } => self.on_reply(tag, result),
            }
        }
    }

    fn on_reply(&mut self, tag: u64, result: Result<Done, Failure>) {
        let Some(waiting) = self.waiting.remove(&tag) else { return };
        match (waiting, result) {
            (Waiting::Dialog(key), Ok(_)) => {
                self.modal = None;
                self.toast(tr(key));
            }
            (Waiting::Dialog(_), Err(failure)) => {
                let text = Self::failure_text(&failure);
                if let Some(modal) = self.modal.as_mut() {
                    modal.fail(text);
                } else {
                    self.toast_error(text);
                }
            }
            (Waiting::Toast(key), Ok(_)) => self.toast(tr(key)),
            (Waiting::Balance(currency), Ok(done)) => {
                self.modal = None;
                self.on_balance_done(&done, &currency);
            }
            (Waiting::Balance(_), Err(failure)) => {
                let text = Self::failure_text(&failure);
                if let Some(modal) = self.modal.as_mut() {
                    modal.fail(text);
                }
            }
            (Waiting::Toast(_), Err(failure)) => self.toast_error(Self::failure_text(&failure)),
        }
    }

    /// Refresca al volver a la ventana (como la web al recuperar el foco).
    fn refresh_on_focus(&mut self, ctx: &Context) {
        let focused = ctx.input(|input| input.viewport().focused).unwrap_or(true);
        if focused && !self.was_focused && self.last_focus_refresh.elapsed() > Duration::from_secs(3) {
            self.worker.refresh();
            self.last_focus_refresh = Instant::now();
        }
        self.was_focused = focused;
    }

    /// Dibuja la ventana entera.
    pub fn ui(&mut self, ui: &mut egui::Ui) {
        let ctx = ui.ctx().clone();
        self.poll();
        self.refresh_on_focus(&ctx);
        self.shortcuts(&ctx);
        self.shell(ui);
        self.show_modal(&ctx);
        Notifications::show(&ctx);
        // La hora de «última sincronización» y los avisos se mueven solos.
        ctx.request_repaint_after(Duration::from_secs(1));
    }
}
