//! Pantallas previas a la ventana principal: ajustes del servidor, entrada y
//! espera mientras se recupera la sesión.

use egui::{Align, Layout, RichText, Ui};
use fastframe_ui::{Button, Input, Label, TextRole};

use crate::config::Settings;
use crate::i18n::{self, Lang, tr};
use crate::theme::{self, Palette, palette};
use crate::ui::common::{card, error_text, field, muted};

/// Lo que se pide al pulsar un botón de la pantalla de entrada.
#[derive(Clone, Debug, PartialEq)]
pub enum LoginAction {
    /// Entrar.
    SignIn,
    /// Crear cuenta.
    SignUp,
    /// Enviar el correo para restablecer la contraseña.
    Recover,
    /// Abrir los ajustes del servidor.
    Server,
    /// Cambiar de idioma.
    Language(Lang),
}

/// El formulario de entrada.
#[derive(Clone, Debug, Default)]
pub struct LoginForm {
    /// Correo.
    pub email: String,
    /// Contraseña.
    pub password: String,
    /// Hay una petición en marcha.
    pub busy: bool,
    /// Último mensaje (texto, si es un error).
    pub message: Option<(String, bool)>,
}

impl LoginForm {
    /// Dibuja la pantalla; devuelve la acción pedida.
    pub fn show(&mut self, ui: &mut Ui) -> Option<LoginAction> {
        let pal = palette(ui.ctx());
        let mut action = None;
        let mut submitted = false;
        ui.add_space((ui.available_height() * 0.12).min(90.0));
        ui.vertical_centered(|ui| {
            ui.set_max_width(400.0);
            if let Some(logo) = theme::logo(ui.ctx()) {
                ui.add(egui::Image::new(&logo).fit_to_exact_size(egui::vec2(56.0, 56.0)).corner_radius(12));
            }
            ui.add_space(8.0);
            ui.add(Label::new(tr("appName")).font(TextRole::Title));
            muted(ui, &pal, tr("signInHint"));
            ui.add_space(14.0);
            card(ui, &pal, |ui| {
                ui.with_layout(Layout::top_down(Align::Min), |ui| {
                    field(ui, &pal, &tr("email"), |ui| {
                        let response = ui.add(Input::new(&mut self.email).width(ui.available_width()));
                        let _ = response;
                    });
                    field(ui, &pal, &tr("password"), |ui| {
                        let response = Input::new(&mut self.password)
                            .password()
                            .mask_toggle()
                            .width(ui.available_width())
                            .show(ui);
                        submitted |= response.submitted;
                    });
                    if let Some((text, is_error)) = &self.message {
                        if *is_error {
                            error_text(ui, &pal, text);
                        } else {
                            ui.label(RichText::new(text).color(pal.income));
                        }
                        ui.add_space(6.0);
                    }
                    let ready = !self.busy && !self.email.trim().is_empty() && !self.password.is_empty();
                    if ui
                        .add(Button::primary(tr("signIn")).disabled(!ready).min_width(ui.available_width()))
                        .clicked()
                        || (submitted && ready)
                    {
                        action = Some(LoginAction::SignIn);
                    }
                    ui.add_space(4.0);
                    if ui
                        .add(Button::new(tr("signUp")).disabled(!ready).min_width(ui.available_width()))
                        .clicked()
                    {
                        action = Some(LoginAction::SignUp);
                    }
                    ui.add_space(4.0);
                    let can_recover = !self.busy && !self.email.trim().is_empty();
                    if ui.add(Button::ghost(tr("forgotPassword")).small().disabled(!can_recover)).clicked() {
                        action = Some(LoginAction::Recover);
                    }
                });
            });
            ui.add_space(10.0);
            ui.horizontal(|ui| {
                for lang in [Lang::Es, Lang::En] {
                    let button =
                        Button::ghost(lang.code().to_uppercase()).small().selected(i18n::lang() == lang);
                    if ui.add(button).clicked() {
                        action = Some(LoginAction::Language(lang));
                    }
                }
                if ui.add(Button::ghost(tr("server.title")).small()).clicked() {
                    action = Some(LoginAction::Server);
                }
            });
        });
        action
    }
}

/// El formulario de conexión con el servidor.
#[derive(Clone, Debug)]
pub struct ConfigForm {
    /// URL.
    pub url: String,
    /// Clave pública.
    pub key: String,
    /// Mensaje de error.
    pub error: Option<String>,
}

impl ConfigForm {
    /// Parte de los ajustes actuales.
    pub fn from(settings: &Settings) -> Self {
        Self { url: settings.effective_url(), key: settings.effective_key(), error: None }
    }

    /// Dibuja la pantalla; devuelve `Some(true)` al guardar y `Some(false)` al cancelar.
    pub fn show(&mut self, ui: &mut Ui, can_cancel: bool) -> Option<bool> {
        let pal: Palette = palette(ui.ctx());
        let mut result = None;
        ui.add_space((ui.available_height() * 0.1).min(80.0));
        ui.vertical_centered(|ui| {
            ui.set_max_width(520.0);
            ui.add(Label::new(tr("server.title")).font(TextRole::Title));
            muted(ui, &pal, tr("server.hint"));
            ui.add_space(14.0);
            card(ui, &pal, |ui| {
                ui.with_layout(Layout::top_down(Align::Min), |ui| {
                    field(ui, &pal, &tr("server.url"), |ui| {
                        ui.add(Input::new(&mut self.url).width(ui.available_width()));
                    });
                    field(ui, &pal, &tr("server.key"), |ui| {
                        ui.add(Input::new(&mut self.key).width(ui.available_width()));
                    });
                    if let Some(error) = &self.error {
                        error_text(ui, &pal, error);
                    }
                    ui.horizontal(|ui| {
                        if ui.add(Button::primary(tr("save"))).clicked() {
                            result = Some(true);
                        }
                        if can_cancel && ui.add(Button::ghost(tr("cancel"))).clicked() {
                            result = Some(false);
                        }
                    });
                });
            });
        });
        result
    }
}

/// La espera mientras se recupera la sesión guardada.
pub fn restoring(ui: &mut Ui) {
    let pal = palette(ui.ctx());
    ui.add_space(ui.available_height() * 0.35);
    ui.vertical_centered(|ui| {
        ui.spinner();
        ui.add_space(8.0);
        ui.label(RichText::new(tr("loading")).color(pal.muted));
    });
}
