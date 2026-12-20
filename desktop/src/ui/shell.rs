//! El marco de la ventana: barra lateral, cabecera y atajos de teclado.

use egui::{Align, Align2, Color32, CornerRadius, FontId, Layout, RichText, Sense, Ui, vec2};
use fastframe_ui::{Button, Weight};

use crate::config::ThemeChoice;
use crate::i18n::{self, Lang, tr, tr_with};
use crate::symbols::glyph;
use crate::theme::{self, Palette, palette};
use crate::ui::dialogs::Modal;
use crate::ui::main::{Exit, Main, Page};

const SIDEBAR_WIDTH: f32 = 236.0;

impl Main {
    /// Dibuja la barra lateral y la página actual.
    pub fn shell(&mut self, ui: &mut Ui) {
        let pal = palette(ui.ctx());
        egui::Panel::left("sidebar")
            .exact_size(SIDEBAR_WIDTH)
            .resizable(false)
            .frame(
                egui::Frame::new()
                    .fill(pal.sidebar)
                    .stroke(egui::Stroke::new(1.0, pal.border))
                    .inner_margin(egui::Margin::symmetric(12, 14)),
            )
            .show(ui, |ui| self.sidebar(ui, &pal));
        egui::CentralPanel::default()
            .frame(egui::Frame::new().fill(pal.background).inner_margin(egui::Margin::symmetric(32, 20)))
            .show(ui, |ui| {
                egui::ScrollArea::vertical().auto_shrink([false, false]).show(ui, |ui| {
                    let width = ui.available_width().min(1180.0);
                    ui.set_max_width(width);
                    self.header(ui, &pal);
                    ui.add_space(14.0);
                    if self.store.loading {
                        ui.add_space(40.0);
                        ui.vertical_centered(|ui| {
                            ui.spinner();
                            ui.add_space(8.0);
                            ui.label(RichText::new(tr("loading")).color(pal.muted));
                        });
                        return;
                    }
                    match self.page {
                        Page::Overview => self.overview_page(ui, &pal),
                        Page::Transactions => self.transactions_page(ui, &pal),
                        Page::Accounts => self.accounts_page(ui, &pal),
                        Page::Automation => self.automation_page(ui, &pal),
                    }
                });
            });
    }

    fn header(&mut self, ui: &mut Ui, pal: &Palette) {
        ui.horizontal(|ui| {
            let title = if self.page == Page::Overview { greeting() } else { tr(self.page.label_key()) };
            crate::ui::common::page_title(ui, &title);
            ui.with_layout(Layout::right_to_left(Align::Center), |ui| {
                let can_create = !self.store.active_accounts().is_empty();
                let label = format!("{}  {}", glyph::ADD, tr("newTransaction"));
                let button = Button::primary(label).disabled(!can_create).tooltip("N");
                if ui.add(button).clicked() {
                    self.open_new_transaction();
                }
                if self.sync.error.is_some() {
                    ui.add_space(8.0);
                    ui.label(RichText::new(glyph::CLOUD_OFF.to_string()).color(pal.expense).size(18.0))
                        .on_hover_text(self.sync.error.clone().unwrap_or_default());
                }
            });
        });
    }

    fn sidebar(&mut self, ui: &mut Ui, pal: &Palette) {
        ui.horizontal(|ui| {
            if let Some(logo) = theme::logo(ui.ctx()) {
                ui.add(egui::Image::new(&logo).fit_to_exact_size(vec2(28.0, 28.0)).corner_radius(6));
            }
            ui.label(RichText::new(tr("appName")).font(Weight::Bold.font_id(20.0)).color(pal.brand));
        });
        ui.add_space(18.0);
        let pending = self.store.transactions().iter().filter(|tx| tx.is_pending()).count();
        for (index, page) in Page::ALL.into_iter().enumerate() {
            let icon = match page {
                Page::Overview => glyph::SPACE_DASHBOARD,
                Page::Transactions => glyph::RECEIPT_LONG,
                Page::Accounts => glyph::ACCOUNT_BALANCE_WALLET,
                Page::Automation => glyph::BOLT,
            };
            let badge = (page == Page::Transactions && pending > 0).then_some(pending);
            let response = nav_item(ui, pal, icon, &tr(page.label_key()), self.page == page, badge);
            if response.on_hover_text(format!("{}", index + 1)).clicked() {
                self.page = page;
            }
        }

        ui.with_layout(Layout::bottom_up(Align::Min), |ui| {
            self.sidebar_footer(ui, pal);
        });
    }

    fn sidebar_footer(&mut self, ui: &mut Ui, pal: &Palette) {
        // De abajo arriba: cerrar sesión, cuenta, preferencias, estado.
        if ui
            .add(
                Button::ghost(format!("{}  {}", glyph::LOGOUT, tr("signOut")))
                    .min_width(ui.available_width()),
            )
            .clicked()
        {
            self.exit = Some(Exit::SignOut);
        }
        if self.client.is_some() {
            let label = format!("{}  {}", glyph::PASSWORD, tr("password.dialogTitle"));
            if ui.add(Button::ghost(label).min_width(ui.available_width())).clicked() {
                self.open_password_dialog();
            }
        }
        ui.label(RichText::new(&self.user.email).color(pal.muted).size(12.0));
        ui.add_space(10.0);
        ui.horizontal(|ui| {
            for (choice, icon) in [
                (ThemeChoice::System, glyph::BRIGHTNESS_AUTO),
                (ThemeChoice::Light, glyph::LIGHT_MODE),
                (ThemeChoice::Dark, glyph::DARK_MODE),
            ] {
                let selected = self.settings.theme == choice;
                let button = Button::ghost(icon.to_string())
                    .small()
                    .selected(selected)
                    .tooltip(tr(choice.label_key()));
                if ui.add(button).clicked() {
                    self.set_theme(choice);
                }
            }
            if ui.add(Button::ghost(glyph::KEYBOARD.to_string()).small().tooltip(tr("shortcuts"))).clicked() {
                self.modal = Some(Modal::Shortcuts);
            }
        });
        ui.add_space(6.0);
        ui.horizontal(|ui| {
            for lang in [Lang::Es, Lang::En] {
                let selected = i18n::lang() == lang;
                let button = Button::ghost(lang.code().to_uppercase()).small().selected(selected);
                if ui.add(button).clicked() {
                    self.set_language(lang);
                }
            }
        });
        ui.add_space(10.0);
        self.sync_status(ui, pal);
        ui.add_space(6.0);
        ui.separator();
    }

    fn sync_status(&self, ui: &mut Ui, pal: &Palette) {
        let (color, text) = if let Some(error) = &self.sync.error {
            let _ = error;
            (pal.expense, tr("sync.offline"))
        } else if let Some(at) = self.sync.last_ok {
            let seconds = at.elapsed().as_secs();
            let ago = if seconds < 90 {
                tr_with("sync.ago", &[("seconds", &seconds.to_string())])
            } else {
                tr_with("sync.agoMinutes", &[("minutes", &(seconds / 60).to_string())])
            };
            (pal.income, format!("{} · {ago}", tr("sync.ok")))
        } else {
            (pal.muted, tr("sync.loading"))
        };
        ui.horizontal(|ui| {
            let (rect, _) = ui.allocate_exact_size(vec2(8.0, 8.0), Sense::hover());
            ui.painter().circle_filled(rect.center(), 4.0, color);
            ui.label(RichText::new(text).color(pal.muted).size(12.0));
        });
    }

    /// Atajos de teclado globales (solo si no se está escribiendo).
    pub fn shortcuts(&mut self, ctx: &egui::Context) {
        if self.modal.is_some() || ctx.egui_wants_keyboard_input() {
            return;
        }
        let typed: Vec<String> = ctx.input(|input| {
            input
                .events
                .iter()
                .filter_map(|event| match event {
                    egui::Event::Text(text) => Some(text.clone()),
                    _ => None,
                })
                .collect()
        });
        let command = ctx.input(|input| input.modifiers.command || input.modifiers.alt);
        if command {
            return;
        }
        for key in typed {
            match key.as_str() {
                "1" => self.page = Page::Overview,
                "2" => self.page = Page::Transactions,
                "3" => self.page = Page::Accounts,
                "4" => self.page = Page::Automation,
                "n" | "N" => self.open_new_transaction(),
                "/" => {
                    self.page = Page::Transactions;
                    self.tx.focus_search = true;
                }
                "?" => self.modal = Some(Modal::Shortcuts),
                _ => {}
            }
        }
    }
}

/// «Buenos días», «Buenas tardes» o «Buenas noches» según la hora.
pub fn greeting() -> String {
    use chrono::Timelike;
    let hour = chrono::Local::now().hour();
    let key = match hour {
        5..=11 => "greeting.morning",
        12..=19 => "greeting.afternoon",
        _ => "greeting.evening",
    };
    tr(key)
}

/// Un elemento de la barra lateral; devuelve su respuesta y apunta el clic
/// para que `sidebar` cambie de página.
fn nav_item(
    ui: &mut Ui,
    pal: &Palette,
    icon: char,
    label: &str,
    active: bool,
    badge: Option<usize>,
) -> egui::Response {
    let (rect, response) = ui.allocate_exact_size(vec2(ui.available_width(), 38.0), Sense::click());
    let fill = if active {
        pal.brand.gamma_multiply(0.14)
    } else if response.hovered() {
        pal.soft
    } else {
        Color32::TRANSPARENT
    };
    let painter = ui.painter();
    painter.rect_filled(rect, CornerRadius::same(8), fill);
    let color = if active { pal.brand } else { pal.text };
    painter.text(
        rect.left_center() + vec2(12.0, 0.0),
        Align2::LEFT_CENTER,
        icon.to_string(),
        FontId::proportional(21.0),
        color,
    );
    let weight = if active { Weight::SemiBold } else { Weight::Medium };
    painter.text(
        rect.left_center() + vec2(44.0, 0.0),
        Align2::LEFT_CENTER,
        label,
        weight.font_id(14.5),
        color,
    );
    if let Some(count) = badge {
        let text = count.to_string();
        let badge_rect =
            egui::Rect::from_center_size(rect.right_center() - vec2(22.0, 0.0), vec2(26.0, 18.0));
        painter.rect_filled(badge_rect, CornerRadius::same(9), pal.brand);
        painter.text(
            badge_rect.center(),
            Align2::CENTER_CENTER,
            text,
            FontId::proportional(11.0),
            Color32::WHITE,
        );
    }
    response
}
