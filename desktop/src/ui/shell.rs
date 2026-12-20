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
/// Ancho de la barra lateral compacta (solo iconos).
const SIDEBAR_COMPACT: f32 = 68.0;
/// Por debajo de este ancho de ventana la barra lateral se queda en iconos.
const COMPACT_BELOW: f32 = 1040.0;
/// Ancho máximo del contenido; si sobra sitio, se centra.
const CONTENT_MAX: f32 = 1560.0;

impl Main {
    /// Dibuja la barra lateral y la página actual.
    pub fn shell(&mut self, ui: &mut Ui) {
        let pal = palette(ui.ctx());
        let window = ui.ctx().content_rect().width();
        let compact = window < COMPACT_BELOW;
        let margin_x: i8 = if window < 900.0 { 20 } else { 32 };
        egui::Panel::left("sidebar")
            .exact_size(if compact { SIDEBAR_COMPACT } else { SIDEBAR_WIDTH })
            .resizable(false)
            .frame(
                egui::Frame::new()
                    .fill(pal.sidebar)
                    .stroke(egui::Stroke::new(1.0, pal.border))
                    .inner_margin(egui::Margin::symmetric(if compact { 10 } else { 12 }, 14)),
            )
            .show(ui, |ui| self.sidebar(ui, &pal, compact));
        egui::CentralPanel::default()
            .frame(
                egui::Frame::new().fill(pal.background).inner_margin(egui::Margin::symmetric(margin_x, 20)),
            )
            .show(ui, |ui| {
                egui::ScrollArea::vertical().auto_shrink([false, false]).show(ui, |ui| {
                    // Con la ventana muy ancha, el contenido se centra en vez de
                    // quedarse pegado a la izquierda.
                    let available = ui.available_width();
                    let width = available.min(CONTENT_MAX);
                    let inset = ((available - width) / 2.0).floor();
                    if inset > 0.0 {
                        ui.horizontal_top(|ui| {
                            ui.add_space(inset);
                            ui.vertical(|ui| {
                                ui.set_width(width);
                                self.page_body(ui, &pal);
                            });
                        });
                    } else {
                        ui.set_max_width(width);
                        self.page_body(ui, &pal);
                    }
                });
            });
    }

    fn page_body(&mut self, ui: &mut Ui, pal: &Palette) {
        let pal = *pal;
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

    fn sidebar(&mut self, ui: &mut Ui, pal: &Palette, compact: bool) {
        ui.horizontal(|ui| {
            if compact {
                ui.add_space(((ui.available_width() - 28.0) / 2.0).max(0.0));
            }
            if let Some(logo) = theme::logo(ui.ctx()) {
                ui.add(egui::Image::new(&logo).fit_to_exact_size(vec2(28.0, 28.0)).corner_radius(6));
            }
            if !compact {
                ui.label(RichText::new(tr("appName")).font(Weight::Bold.font_id(20.0)).color(pal.brand));
            }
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
            let label = tr(page.label_key());
            let response = nav_item(ui, pal, icon, &label, self.page == page, badge, compact);
            let hint = if compact { format!("{label}  ({})", index + 1) } else { format!("{}", index + 1) };
            if response.on_hover_text(hint).clicked() {
                self.page = page;
            }
        }

        ui.with_layout(Layout::bottom_up(Align::Min), |ui| {
            self.sidebar_footer(ui, pal, compact);
        });
    }

    /// El pie de la barra lateral: el estado de la sincronización y un único
    /// botón de cuenta que abre el menú (tema, idioma, atajos, contraseña y
    /// cerrar sesión), como en la web.
    fn sidebar_footer(&mut self, ui: &mut Ui, pal: &Palette, compact: bool) {
        let response = account_button(ui, pal, &self.user.email, compact);
        let response = if compact { response.on_hover_text(&self.user.email) } else { response };
        egui::Popup::menu(&response)
            .align(egui::RectAlign::TOP_START)
            .close_behavior(egui::PopupCloseBehavior::CloseOnClickOutside)
            .show(|ui| {
                ui.set_min_width(230.0);
                ui.label(RichText::new(&self.user.email).color(pal.muted).size(12.0));
                ui.separator();
                ui.label(RichText::new(tr("appearance")).color(pal.muted).size(12.0));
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
                    ui.add_space(10.0);
                    for lang in [Lang::Es, Lang::En] {
                        let selected = i18n::lang() == lang;
                        let button = Button::ghost(lang.code().to_uppercase()).small().selected(selected);
                        if ui.add(button).clicked() {
                            self.set_language(lang);
                        }
                    }
                });
                ui.separator();
                let item = |ui: &mut Ui, icon: char, text: String| menu_item(ui, pal, icon, &text).clicked();
                if item(ui, glyph::KEYBOARD, tr("shortcuts")) {
                    self.modal = Some(Modal::Shortcuts);
                    ui.close();
                }
                if self.client.is_some() && item(ui, glyph::PASSWORD, tr("password.dialogTitle")) {
                    self.open_password_dialog();
                    ui.close();
                }
                if item(ui, glyph::LOGOUT, tr("signOut")) {
                    self.exit = Some(Exit::SignOut);
                    ui.close();
                }
            });
        ui.add_space(8.0);
        self.sync_status(ui, pal, compact);
        ui.add_space(6.0);
        ui.separator();
    }

    fn sync_status(&self, ui: &mut Ui, pal: &Palette, compact: bool) {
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
            if compact {
                ui.add_space(((ui.available_width() - 8.0) / 2.0).max(0.0));
            }
            let (rect, response) = ui.allocate_exact_size(vec2(8.0, 8.0), Sense::hover());
            ui.painter().circle_filled(rect.center(), 4.0, color);
            if compact {
                response.on_hover_text(text);
            } else {
                ui.add(egui::Label::new(RichText::new(text).color(pal.muted).size(12.0)).truncate());
            }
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
    compact: bool,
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
    if compact {
        painter.text(
            rect.center(),
            Align2::CENTER_CENTER,
            icon.to_string(),
            FontId::proportional(22.0),
            color,
        );
        if badge.is_some() {
            painter.circle_filled(rect.right_top() + vec2(-10.0, 9.0), 4.5, pal.brand);
        }
        return response;
    }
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
            Weight::SemiBold.font_id(11.0),
            theme::on_brand(pal),
        );
    }
    response
}

/// El botón de cuenta del pie de la barra lateral: la inicial en un círculo y,
/// si cabe, el correo y una flecha.
fn account_button(ui: &mut Ui, pal: &Palette, email: &str, compact: bool) -> egui::Response {
    let (rect, response) = ui.allocate_exact_size(vec2(ui.available_width(), 42.0), Sense::click());
    let painter = ui.painter();
    if response.hovered() {
        painter.rect_filled(rect, CornerRadius::same(8), pal.soft);
    }
    let initial = email.chars().next().map(|c| c.to_uppercase().to_string()).unwrap_or_default();
    let center = if compact { rect.center() } else { rect.left_center() + vec2(20.0, 0.0) };
    painter.circle_filled(center, 15.0, pal.brand.gamma_multiply(0.22));
    painter.text(center, Align2::CENTER_CENTER, initial, Weight::SemiBold.font_id(14.0), pal.brand);
    if !compact {
        let chevron = rect.right_center() - vec2(14.0, 0.0);
        painter.text(
            chevron,
            Align2::CENTER_CENTER,
            glyph::EXPAND_MORE.to_string(),
            FontId::proportional(18.0),
            pal.muted,
        );
        let text_rect = egui::Rect::from_min_max(
            egui::pos2(rect.left() + 42.0, rect.top()),
            egui::pos2(rect.right() - 28.0, rect.bottom()),
        );
        let galley =
            ui.painter().layout(email.to_owned(), FontId::proportional(12.5), pal.text, f32::INFINITY);
        let painter = ui.painter().with_clip_rect(text_rect);
        let pos = egui::pos2(text_rect.left(), text_rect.center().y - galley.size().y / 2.0);
        painter.galley(pos, galley, pal.text);
    }
    response
}

/// Una opción del menú de cuenta: icono y texto alineados a la izquierda.
fn menu_item(ui: &mut Ui, pal: &Palette, icon: char, text: &str) -> egui::Response {
    let (rect, response) = ui.allocate_exact_size(vec2(ui.available_width(), 32.0), Sense::click());
    let painter = ui.painter();
    if response.hovered() {
        painter.rect_filled(rect, CornerRadius::same(6), pal.soft);
    }
    painter.text(
        rect.left_center() + vec2(10.0, 0.0),
        Align2::LEFT_CENTER,
        icon.to_string(),
        FontId::proportional(18.0),
        pal.muted,
    );
    painter.text(
        rect.left_center() + vec2(38.0, 0.0),
        Align2::LEFT_CENTER,
        text,
        Weight::Medium.font_id(13.5),
        pal.text,
    );
    response.on_hover_cursor(egui::CursorIcon::PointingHand)
}
