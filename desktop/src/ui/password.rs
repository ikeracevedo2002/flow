//! Crear o cambiar la contraseña de la cuenta (por ejemplo, para quien
//! entró con Google y quiere entrar también con correo).

use std::sync::Arc;
use std::sync::mpsc::{Receiver, channel};

use egui::Context;
use fastframe_ui::{Button, Dialog, Input};

use crate::api::{Client, User};
use crate::error::ApiError;
use crate::i18n::tr;
use crate::theme::Palette;
use crate::ui::common::{error_text, field, muted};
use crate::ui::dialogs::FormState;
use crate::ui::main::Main;

/// Lo que devuelve el hilo que habla con el servidor.
enum Outcome {
    Saved,
    NeedsCode,
    Failed(String),
}

/// El formulario de contraseña.
pub struct PasswordForm {
    /// La nueva contraseña.
    pub password: String,
    /// Repetida.
    pub repeat: String,
    /// El código que llega por correo.
    pub code: String,
    /// El servidor pidió confirmar con un código.
    pub needs_code: bool,
    /// Ya podía entrar con contraseña (cambiar en vez de crear).
    pub existing: bool,
    /// Correo de la cuenta.
    pub email: String,
    /// «Google · Correo y contraseña».
    pub methods: String,
    /// Estado.
    pub state: FormState,
    rx: Option<Receiver<Outcome>>,
}

impl PasswordForm {
    /// Para el usuario que ha iniciado sesión.
    pub fn new(user: &User) -> Self {
        let methods: Vec<String> = user
            .providers
            .iter()
            .map(|p| match p.as_str() {
                "google" => "Google".to_owned(),
                "email" => tr("password.methodEmail"),
                other => other.to_owned(),
            })
            .collect();
        let mut unique: Vec<String> = Vec::new();
        for method in methods {
            if !unique.contains(&method) {
                unique.push(method);
            }
        }
        Self {
            password: String::new(),
            repeat: String::new(),
            code: String::new(),
            needs_code: false,
            existing: user.has_password(),
            email: user.email.clone(),
            methods: unique.join(" · "),
            state: FormState::default(),
            rx: None,
        }
    }

    /// Comprueba lo escrito; el error es una clave de traducción.
    pub fn problem(&self) -> Option<&'static str> {
        if self.password.chars().count() < 8 {
            Some("password.tooShort")
        } else if self.password != self.repeat {
            Some("password.mismatch")
        } else if self.needs_code && self.code.trim().is_empty() {
            Some("password.codeRequired")
        } else {
            None
        }
    }

    fn start(&mut self, client: Arc<Client>, ctx: &Context) {
        let (sender, receiver) = channel();
        self.rx = Some(receiver);
        self.state = FormState { busy: true, error: None };
        let password = self.password.clone();
        let nonce = self.needs_code.then(|| self.code.trim().to_owned());
        let first_try = !self.needs_code;
        let ctx = ctx.clone();
        std::thread::spawn(move || {
            let outcome = match client.update_password(&password, nonce.as_deref()) {
                Ok(()) => Outcome::Saved,
                Err(error) => match (error.code(), first_try) {
                    // Las sesiones que no son recientes confirman con un código por correo.
                    (Some("reauthentication_needed"), true) => match client.reauthenticate() {
                        Ok(()) => Outcome::NeedsCode,
                        Err(error) => Outcome::Failed(error.to_string()),
                    },
                    (Some("same_password"), _) => Outcome::Failed(tr("password.same")),
                    (Some("weak_password"), _) => Outcome::Failed(tr("password.weak")),
                    _ => Outcome::Failed(describe(&error)),
                },
            };
            let _ = sender.send(outcome);
            ctx.request_repaint();
        });
    }
}

fn describe(error: &ApiError) -> String {
    error.to_string()
}

impl Main {
    /// Abre el diálogo de contraseña (solo con sesión real).
    pub fn open_password_dialog(&mut self) {
        if self.client.is_some() {
            self.modal = Some(crate::ui::dialogs::Modal::Password(Box::new(PasswordForm::new(&self.user))));
        }
    }

    /// Dibuja el diálogo de contraseña; devuelve si sigue abierto.
    pub fn password_dialog(&mut self, ctx: &Context, pal: &Palette, form: &mut PasswordForm) -> bool {
        if let Some(rx) = &form.rx
            && let Ok(outcome) = rx.try_recv()
        {
            form.rx = None;
            form.state.busy = false;
            match outcome {
                Outcome::Saved => {
                    self.toast(tr("password.saved"));
                    if let Some(user) = self.client.as_ref().and_then(|c| c.session()).map(|s| s.user) {
                        self.user = user;
                    }
                    return false;
                }
                Outcome::NeedsCode => form.needs_code = true,
                Outcome::Failed(text) => form.state.error = Some(text),
            }
        }
        let mut open = true;
        let (mut cancel, mut save) = (false, false);
        let busy = form.state.busy;
        let title = tr(if form.existing { "password.change" } else { "password.create" });
        Dialog::new("password-dialog")
            .title(title)
            .width(460.0)
            .footer(|ui| {
                save = ui.add(Button::primary(tr("save")).disabled(busy)).clicked();
                cancel = ui.add(Button::new(tr("cancel"))).clicked();
            })
            .show(ctx, &mut open, |ui| {
                let hint = tr(if form.existing { "password.changeHint" } else { "password.createHint" });
                ui.label(hint.replace("{email}", &form.email));
                if !form.methods.is_empty() {
                    muted(ui, pal, format!("{}: {}", tr("password.methods"), form.methods));
                }
                ui.add_space(8.0);
                field(ui, pal, &tr("newPassword"), |ui| {
                    ui.add(
                        Input::new(&mut form.password).password().mask_toggle().width(ui.available_width()),
                    );
                });
                field(ui, pal, &tr("password.repeat"), |ui| {
                    ui.add(Input::new(&mut form.repeat).password().width(ui.available_width()));
                });
                if form.needs_code {
                    muted(ui, pal, tr("password.codeSent"));
                    field(ui, pal, &tr("password.code"), |ui| {
                        ui.add(Input::new(&mut form.code).width(200.0));
                    });
                }
                if let Some(error) = &form.state.error {
                    error_text(ui, pal, error);
                }
            });
        if save && !form.state.busy {
            match (form.problem(), self.client.clone()) {
                (Some(key), _) => form.state.error = Some(tr(key)),
                (None, Some(client)) => form.start(client, ctx),
                (None, None) => {}
            }
        }
        open && !cancel
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn form() -> PasswordForm {
        PasswordForm::new(&User {
            id: "1".into(),
            email: "a@b.c".into(),
            providers: vec!["google".into(), "google".into()],
        })
    }

    #[test]
    fn validates_length_match_and_code() {
        let mut form = form();
        assert!(!form.existing);
        assert_eq!(form.methods, "Google");
        form.password = "corta".into();
        assert_eq!(form.problem(), Some("password.tooShort"));
        form.password = "suficientemente".into();
        form.repeat = "otra".into();
        assert_eq!(form.problem(), Some("password.mismatch"));
        form.repeat = form.password.clone();
        assert_eq!(form.problem(), None);
        form.needs_code = true;
        assert_eq!(form.problem(), Some("password.codeRequired"));
        form.code = "123456".into();
        assert_eq!(form.problem(), None);
    }
}
