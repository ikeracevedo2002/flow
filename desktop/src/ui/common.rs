//! Piezas pequeñas que usan todas las pantallas.

use egui::{Align, Color32, CornerRadius, Frame, Layout, Margin, RichText, Stroke, Ui};
use fastframe_ui::{Label, TextRole, Weight};

use crate::format::format_money;
use crate::i18n::{self, tr};
use crate::theme::Palette;

/// Una tarjeta con borde, como las de la web.
pub fn card<R>(ui: &mut Ui, pal: &Palette, add: impl FnOnce(&mut Ui) -> R) -> R {
    Frame::new()
        .fill(pal.card)
        .stroke(Stroke::new(1.0, pal.border))
        .corner_radius(CornerRadius::same(12))
        .inner_margin(Margin::same(16))
        .show(ui, |ui| {
            ui.set_width(ui.available_width());
            add(ui)
        })
        .inner
}

/// El título de una sección dentro de una tarjeta.
pub fn section_title(ui: &mut Ui, text: &str) {
    ui.label(RichText::new(text).font(Weight::SemiBold.font_id(15.0)));
}

/// Texto atenuado y pequeño.
pub fn muted(ui: &mut Ui, pal: &Palette, text: impl Into<String>) {
    ui.label(RichText::new(text.into()).color(pal.muted).size(12.5));
}

/// El título grande de una página.
pub fn page_title(ui: &mut Ui, text: &str) {
    ui.add(Label::new(text).font(TextRole::Title));
}

/// Un importe con signo coloreado (ingresos en verde, gastos en rojo).
pub fn signed_money(ui: &mut Ui, pal: &Palette, amount: f64, currency: &str) {
    let color = if amount < 0.0 { pal.expense } else { pal.income };
    let text = format_money(amount, currency, i18n::lang());
    ui.label(RichText::new(text).color(color).font(Weight::Medium.font_id(14.0)));
}

/// Un campo con su etiqueta encima.
pub fn field<R>(ui: &mut Ui, pal: &Palette, label: &str, add: impl FnOnce(&mut Ui) -> R) -> R {
    ui.label(RichText::new(label).color(pal.muted).size(12.5));
    ui.add_space(2.0);
    let result = add(ui);
    ui.add_space(8.0);
    result
}

/// Un mensaje de error en rojo.
pub fn error_text(ui: &mut Ui, pal: &Palette, text: &str) {
    ui.label(RichText::new(text).color(pal.expense));
}

/// Un recuadro que avisa de algo (banner).
pub fn banner<R>(ui: &mut Ui, color: Color32, add: impl FnOnce(&mut Ui) -> R) -> R {
    Frame::new()
        .fill(color.gamma_multiply(0.12))
        .stroke(Stroke::new(1.0, color.gamma_multiply(0.5)))
        .corner_radius(CornerRadius::same(10))
        .inner_margin(Margin::symmetric(14, 10))
        .show(ui, |ui| {
            ui.set_width(ui.available_width());
            add(ui)
        })
        .inner
}

/// Coloca algo a la derecha de la fila actual.
pub fn right<R>(ui: &mut Ui, add: impl FnOnce(&mut Ui) -> R) -> R {
    ui.with_layout(Layout::right_to_left(Align::Center), add).inner
}

/// «Texto vacío» centrado para listas sin datos.
pub fn empty(ui: &mut Ui, pal: &Palette, key: &str) {
    ui.add_space(12.0);
    ui.vertical_centered(|ui| muted(ui, pal, tr(key)));
    ui.add_space(12.0);
}
