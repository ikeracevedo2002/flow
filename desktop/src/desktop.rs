//! La integración con el escritorio: una sola ventana abierta, icono en la
//! bandeja y notificaciones del sistema cuando llegan pagos por revisar.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, OnceLock};

use fastframe_instance::{Claim, Guard, Slot};
use fastframe_notifications::{App, Client, Event as NoticeEvent, Handle, Notification, Sound};
use fastframe_tray::{Config, Event as TrayEvent, MenuItem, Tray};

use crate::i18n::{tr, tr_with};
use crate::theme::LOGO_PNG;

/// Identificador de la aplicación (también para notificaciones y bandeja).
pub const APP_ID: &str = "app.flow.desktop";

static SHOW_REQUESTED: AtomicBool = AtomicBool::new(false);
static WAKE: OnceLock<egui::Context> = OnceLock::new();

/// Pide que la ventana se muestre (desde otro hilo) y la despierta.
pub fn request_show() {
    SHOW_REQUESTED.store(true, Ordering::SeqCst);
    if let Some(ctx) = WAKE.get() {
        ctx.request_repaint();
    }
}

/// Si alguien pidió mostrar la ventana desde la última vez.
pub fn take_show_request() -> bool {
    SHOW_REQUESTED.swap(false, Ordering::SeqCst)
}

/// El resultado de intentar ser la única copia abierta.
pub enum Instance {
    /// Esta copia manda; hay que guardar el guardián hasta salir.
    First(Box<Guard>),
    /// Ya había otra y se le pidió que se muestre.
    AlreadyRunning,
}

/// Se asegura de que solo haya una copia (por usuario; la demo tiene la suya).
pub fn claim_instance(demo: bool) -> Instance {
    let slot = if demo { Slot::new(APP_ID).scoped("demo") } else { Slot::new(APP_ID) };
    match slot.claim("show", |request| {
        if request == "show" {
            request_show();
            Some("ok".to_owned())
        } else {
            None
        }
    }) {
        Claim::First(guard) => Instance::First(Box::new(guard)),
        _ => Instance::AlreadyRunning,
    }
}

/// Lo que se pide desde la bandeja.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TrayAction {
    /// Mostrar u ocultar la ventana.
    Toggle,
    /// Mostrarla.
    Show,
    /// Salir del todo.
    Quit,
}

/// El icono de la bandeja y las notificaciones.
pub struct Desktop {
    tray: Option<Tray>,
    notifier: Option<Arc<Client>>,
}

impl std::fmt::Debug for Desktop {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Desktop")
            .field("tray", &self.tray.is_some())
            .field("notifier", &self.notifier.is_some())
            .finish()
    }
}

/// Dibuja el logotipo a `size` × `size` píxeles RGBA.
fn draw_icon(size: usize) -> Vec<u8> {
    let Ok(image) = image::load_from_memory(LOGO_PNG) else { return vec![0; size * size * 4] };
    let side = size as u32;
    image::imageops::resize(&image.to_rgba8(), side, side, image::imageops::FilterType::Lanczos3).into_raw()
}

impl Desktop {
    /// Crea la bandeja y el cliente de notificaciones; lo que no se pueda
    /// (sin bandeja, sin servicio de notificaciones) simplemente falta.
    pub fn new(ctx: &egui::Context) -> Self {
        let _ = WAKE.set(ctx.clone());
        let wake = ctx.clone();
        let tray = Tray::spawn(
            Config {
                id: "flow",
                title: "Flow".to_owned(),
                icon: draw_icon,
                template_icon: None,
                themed_icon: false,
                menu: vec![
                    MenuItem::action("show", tr("tray.show")),
                    MenuItem::Separator,
                    MenuItem::action("quit", tr("tray.quit")),
                ],
            },
            move || wake.request_repaint(),
        );
        let notifier = match Client::new(
            App::new(APP_ID, "Flow").desktop_entry("flow").icon("flow").logo(LOGO_PNG, [0x86, 0x00, 0xa5]),
        ) {
            Ok(client) => Some(Arc::new(client)),
            Err(error) => {
                log::info!("sin notificaciones del sistema: {error}");
                None
            }
        };
        Self { tray, notifier }
    }

    /// Si hay icono en la bandeja (si no, cerrar la ventana cierra la app).
    pub fn has_tray(&self) -> bool {
        self.tray.as_ref().is_some_and(Tray::is_shown)
    }

    /// El cliente de notificaciones, para dárselo a la ventana principal.
    pub fn notifier(&self) -> Option<Arc<Client>> {
        self.notifier.clone()
    }

    /// Lo que se pidió desde la bandeja desde la última vez.
    pub fn tray_actions(&mut self) -> Vec<TrayAction> {
        let Some(tray) = &self.tray else { return Vec::new() };
        tray.events()
            .into_iter()
            .filter_map(|event| match event {
                TrayEvent::Toggle => Some(TrayAction::Toggle),
                TrayEvent::Show => Some(TrayAction::Show),
                TrayEvent::Menu("show") => Some(TrayAction::Show),
                TrayEvent::Menu("quit") => Some(TrayAction::Quit),
                _ => None,
            })
            .collect()
    }

    /// Pone los textos de la bandeja en el idioma actual.
    pub fn relabel(&mut self) {
        if let Some(tray) = &mut self.tray {
            tray.set_label("show", tr("tray.show"));
            tray.set_label("quit", tr("tray.quit"));
        }
    }
}

/// Muestra una notificación por pagos nuevos por revisar; `lines` son las
/// descripciones de cada pago («Mercadona · -42,10 €»). Hay que guardar el
/// manejador mientras importe el clic.
pub fn notify_payments(client: &Client, lines: &[String]) -> Option<Handle> {
    let (title, body) = match lines {
        [] => return None,
        [one] => (tr("notify.oneTitle"), one.clone()),
        many => (tr_with("notify.manyTitle", &[("count", &many.len().to_string())]), many.join("\n")),
    };
    let notification = Notification::new(title).body(body).key("flow-new-payments").sound(Sound::Default);
    let shown = client.show_with(notification, |event| {
        if matches!(event, NoticeEvent::Activated { .. }) {
            request_show();
        }
    });
    match shown {
        Ok(handle) => Some(handle),
        Err(error) => {
            log::debug!("no se pudo mostrar la notificación: {error}");
            None
        }
    }
}
