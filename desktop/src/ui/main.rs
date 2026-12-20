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
use crate::ui::automation::{AutomationPage, CreatedToken};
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
    /// Pagos automáticos.
    Automation,
}

impl Page {
    /// Todas, en el orden de la barra lateral.
    pub const ALL: [Page; 4] = [Page::Overview, Page::Transactions, Page::Accounts, Page::Automation];

    /// Clave de traducción del título.
    pub fn label_key(self) -> &'static str {
        match self {
            Page::Overview => "overview",
            Page::Transactions => "transactions",
            Page::Accounts => "accountsAndCategories",
            Page::Automation => "automation",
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
    /// Los datos de Pagos automáticos.
    Ingest,
    /// Los ajustes de la IA.
    Ai,
    /// Un cambio de la IA: avisa con este texto y recarga.
    AiSave(&'static str),
    /// El catálogo de modelos.
    Models,
    /// Un token que se está creando.
    Token,
    /// Recarga los datos de Pagos automáticos al terminar.
    Reload,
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
    /// Estado de Pagos automáticos.
    pub automation: AutomationPage,
    /// Si hay que salir.
    pub exit: Option<Exit>,
    start_modal: Option<String>,
    /// Las notificaciones del sistema, si hay.
    pub notifier: Option<Arc<fastframe_notifications::Client>>,
    notice: Option<fastframe_notifications::Handle>,
    known_pending: Option<std::collections::HashSet<String>>,
    /// La ventana está oculta (en la bandeja).
    pub hidden: bool,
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
            automation: AutomationPage { tab: tab_from_env(), ..AutomationPage::default() },
            exit: None,
            start_modal: std::env::var("FLOW_START_MODAL").ok(),
            notifier: None,
            notice: None,
            known_pending: None,
            hidden: false,
            was_focused: true,
            last_focus_refresh: Instant::now(),
        }
    }

    /// Para capturas y pruebas manuales: `FLOW_START_PAGE=transactions|accounts`.
    fn start_from_env() -> (Page, ()) {
        let page = match std::env::var("FLOW_START_PAGE").as_deref() {
            Ok("transactions") => Page::Transactions,
            Ok("accounts") => Page::Accounts,
            Ok("automation") => Page::Automation,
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

    /// Avisa con una notificación del sistema de los pagos importados que
    /// acaban de llegar para revisar (si la ventana no se está viendo).
    fn notify_new_payments(&mut self) {
        let (lines, known) = new_pending_payments(&self.store, self.known_pending.as_ref());
        self.known_pending = Some(known);
        if lines.is_empty() || (self.was_focused && !self.hidden) {
            return;
        }
        if let Some(notifier) = &self.notifier {
            self.notice = crate::desktop::notify_payments(notifier, &lines);
        }
    }

    // ---- Ciclo de dibujado ------------------------------------------------

    /// Procesa lo que llegó del hilo de fondo.
    pub fn poll(&mut self) {
        while let Ok(event) = self.worker.events.try_recv() {
            match event {
                Event::Store(store) => {
                    self.store = store;
                    self.open_start_modal();
                    self.notify_new_payments();
                }
                Event::Synced => {
                    self.sync.last_ok = Some(Instant::now());
                    self.sync.error = None;
                    if self.page == Page::Automation && self.automation.loaded {
                        self.submit(Job::LoadIngest, Waiting::Ingest);
                    }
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
            (Waiting::Ingest, Ok(Done::Ingest { settings, tokens, events })) => {
                self.automation.settings = settings;
                self.automation.tokens = tokens;
                self.automation.events = events;
                self.automation.loaded = true;
                self.automation.error = None;
            }
            (Waiting::Ingest, Err(failure)) => {
                self.automation.error = Some(Self::failure_text(&failure));
            }
            (Waiting::Ai, Ok(Done::Ai(settings))) => {
                self.automation.ai.model =
                    Some(settings.model.clone().unwrap_or_else(|| crate::ai::DEFAULT_MODEL.to_owned()));
                self.automation.ai.fallback = Some(
                    settings
                        .fallback_model
                        .clone()
                        .unwrap_or_else(|| crate::ai::DEFAULT_FALLBACK_MODEL.to_owned()),
                );
                self.automation.ai.settings = Some(settings);
            }
            (Waiting::Ai, Err(_)) => {
                // Sin la migración de IA la pestaña queda vacía; no es un error de la pantalla.
                self.automation.ai.settings.get_or_insert_with(Default::default);
            }
            (Waiting::AiSave(key), result) => {
                match result {
                    Ok(_) => self.toast(tr(key)),
                    Err(failure) => self.toast_error(Self::failure_text(&failure)),
                }
                self.submit(Job::LoadAi, Waiting::Ai);
            }
            (Waiting::Models, Ok(Done::Models(models))) => {
                self.automation.ai.models = models;
                self.automation.ai.models_loading = false;
            }
            (Waiting::Models, Err(failure)) => {
                self.automation.ai.models_loading = false;
                self.automation.ai.models_error = Some(Self::failure_text(&failure));
            }
            (Waiting::Token, Ok(Done::Token { token, kind })) => {
                self.modal = Some(Modal::TokenCreated(Box::new(CreatedToken { token, kind })));
                self.submit(Job::LoadIngest, Waiting::Ingest);
            }
            (Waiting::Token, Err(failure)) => {
                let text = Self::failure_text(&failure);
                if let Some(modal) = self.modal.as_mut() {
                    modal.fail(text);
                }
            }
            (Waiting::Reload, result) => {
                if let Err(failure) = result {
                    self.toast_error(Self::failure_text(&failure));
                }
                self.submit(Job::LoadIngest, Waiting::Ingest);
            }
            (_, Ok(_)) => {}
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

/// Los pagos importados y pendientes que no estaban en `known`, descritos en
/// una línea («Mercadona · -42,10 €»), y el conjunto actual de pendientes.
/// Con `known` vacío (la primera descarga) no hay nada nuevo.
pub fn new_pending_payments(
    store: &CloudStore,
    known: Option<&std::collections::HashSet<String>>,
) -> (Vec<String>, std::collections::HashSet<String>) {
    let pending: Vec<&crate::model::Row> =
        store.transactions().iter().filter(|tx| tx.is_pending() && tx.is_auto_imported()).collect();
    let current = pending.iter().map(|tx| tx.uuid.clone()).collect();
    let lines = known.map_or_else(Vec::new, |known| {
        pending
            .iter()
            .filter(|tx| !known.contains(&tx.uuid))
            .map(|tx| {
                let money = crate::format::format_money(tx.amount(), tx.currency(), i18n::lang());
                format!("{} · {money}", tx.title())
            })
            .collect()
    });
    (lines, current)
}

/// Para capturas: `FLOW_START_TAB=rules|ai|tokens|activity`.
fn tab_from_env() -> crate::ui::automation::Tab {
    use crate::ui::automation::Tab;
    match std::env::var("FLOW_START_TAB").as_deref() {
        Ok("rules") => Tab::Rules,
        Ok("ai") => Tab::Ai,
        Ok("tokens") => Tab::Tokens,
        Ok("activity") => Tab::Activity,
        _ => Tab::Setup,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::demo::demo_entities;
    use crate::model::CloudRow;

    #[test]
    fn only_payments_that_arrive_after_the_first_load_are_new() {
        let mut store = CloudStore::new();
        let rows: Vec<CloudRow> = demo_entities(chrono::Local::now())
            .into_iter()
            .enumerate()
            .map(|(i, (kind, uuid, data))| CloudRow { kind, uuid, data, rev: i as i64 + 1, deleted: false })
            .collect();
        store.load(rows);
        let (first, known) = new_pending_payments(&store, None);
        assert!(first.is_empty());
        assert!(!known.is_empty(), "la demo trae pagos pendientes importados");
        let (again, _) = new_pending_payments(&store, Some(&known));
        assert!(again.is_empty());
        let mut fewer = known.clone();
        let removed = fewer.iter().next().cloned().expect("alguno");
        fewer.remove(&removed);
        let (lines, _) = new_pending_payments(&store, Some(&fewer));
        assert_eq!(lines.len(), 1);
    }
}
