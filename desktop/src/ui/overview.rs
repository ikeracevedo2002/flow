//! Resumen: patrimonio, ingresos y gastos del mes, flujo de caja, gasto por
//! categoría, actividad reciente y cuentas.

use std::collections::BTreeMap;

use chrono::{DateTime, Local};
use egui::{Align2, Color32, CornerRadius, FontId, RichText, Sense, Stroke, Ui, vec2};
use fastframe_ui::{Button, Weight};

use crate::analytics::{
    self, CategorySpend, MonthTotals, Period, Totals, category_breakdown, monthly_totals, primary_currency,
};
use crate::format::{format_money, format_percent, format_short_date, month_short};
use crate::i18n::{self, tr, tr_with};
use crate::model::Row;
use crate::store::CloudStore;
use crate::symbols::glyph;
use crate::theme::{self, Palette};
use crate::ui::common::{banner, card, empty, muted, section_title, signed_money};
use crate::ui::main::{Main, Page};

/// Patrimonio: suma de las cuentas activas no excluidas, por moneda.
pub fn net_worth(store: &CloudStore) -> BTreeMap<String, f64> {
    let mut totals: BTreeMap<String, f64> = BTreeMap::new();
    for account in store.active_accounts() {
        if account.flag("excludeFromTotalBalance") {
            continue;
        }
        *totals.entry(account.currency().to_owned()).or_default() += store.balance_of(&account.uuid);
    }
    totals
}

/// El paso «redondo» (1, 2, 5 × 10ⁿ) para dividir `max` en unas cuatro franjas.
pub fn nice_interval(max: f64) -> f64 {
    if max <= 0.0 {
        return 1.0;
    }
    let raw = max / 4.0;
    let magnitude = 10f64.powf(raw.log10().floor());
    let fraction = raw / magnitude;
    let nice = if fraction <= 1.0 {
        1.0
    } else if fraction <= 2.0 {
        2.0
    } else if fraction <= 5.0 {
        5.0
    } else {
        10.0
    };
    nice * magnitude
}

/// Cuánto sube o baja `ratio` respecto al mes pasado, en texto («+12 %»).
fn change_text(ratio: f64) -> String {
    let sign = if ratio >= 0.0 { "+" } else { "-" };
    format!("{sign}{}", format_percent(ratio.abs(), i18n::lang()))
}

impl Main {
    /// La página Resumen.
    pub fn overview_page(&mut self, ui: &mut Ui, pal: &Palette) {
        if self.store.active_accounts().is_empty() {
            self.quick_setup_card(ui, pal);
            return;
        }
        let store = self.store.clone();
        let now = Local::now();
        let currency = primary_currency(&store);
        let months = monthly_totals(store.transactions().iter().map(|r| r.as_ref()), &currency, 12, now);
        let this_month = months.last().map(|m| m.totals).unwrap_or_default();
        let last_month = months.get(months.len().saturating_sub(2)).map(|m| m.totals).unwrap_or_default();
        let pending = store.transactions().iter().filter(|tx| tx.is_pending()).count();

        self.kpi_row(ui, pal, &store, &currency, this_month, last_month);
        ui.add_space(12.0);
        if pending > 0 {
            self.pending_banner(ui, pal, pending);
            ui.add_space(12.0);
        }

        let wide = ui.available_width() >= 900.0;
        let gap = 16.0;
        if wide {
            let total = ui.available_width();
            let left = ((total - gap) * 0.58).floor();
            let right = total - gap - left;
            ui.horizontal_top(|ui| {
                ui.spacing_mut().item_spacing.x = gap;
                ui.vertical(|ui| {
                    ui.set_width(left);
                    self.cashflow_panel(ui, pal, &months, &currency);
                    ui.add_space(gap);
                    self.recent_panel(ui, pal, &store, now);
                });
                ui.vertical(|ui| {
                    ui.set_width(right);
                    self.categories_panel(ui, pal, &store, &currency, now);
                    ui.add_space(gap);
                    self.accounts_panel(ui, pal, &store);
                });
            });
        } else {
            self.cashflow_panel(ui, pal, &months, &currency);
            ui.add_space(gap);
            self.categories_panel(ui, pal, &store, &currency, now);
            ui.add_space(gap);
            self.recent_panel(ui, pal, &store, now);
            ui.add_space(gap);
            self.accounts_panel(ui, pal, &store);
        }
    }

    fn kpi_row(
        &mut self,
        ui: &mut Ui,
        pal: &Palette,
        store: &CloudStore,
        currency: &str,
        this: Totals,
        last: Totals,
    ) {
        let lang = i18n::lang();
        let worth = net_worth(store);
        let primary_worth = worth.get(currency).copied().unwrap_or(0.0);
        let others: Vec<String> = worth
            .iter()
            .filter(|(c, v)| c.as_str() != currency && v.abs() >= 0.005)
            .map(|(c, v)| format_money(*v, c, lang))
            .collect();
        let vs = tr("vsLastMonth");
        let income_change = analytics::change(this.income, last.income);
        let expense_change = analytics::change(this.expense, last.expense);
        let saved = this.net();
        let columns = if ui.available_width() >= 760.0 { 4 } else { 2 };
        let kpis: Vec<(String, String, Color32, String)> = vec![
            (
                tr("netWorth"),
                format_money(primary_worth, currency, lang),
                pal.text,
                if others.is_empty() { String::new() } else { format!("+ {}", others.join(" · ")) },
            ),
            (
                tr("incomeThisMonth"),
                format_money(this.income, currency, lang),
                pal.income,
                income_change.map_or_else(String::new, |c| format!("{} {vs}", change_text(c))),
            ),
            (
                tr("expenseThisMonth"),
                format_money(this.expense, currency, lang),
                pal.expense,
                expense_change.map_or_else(String::new, |c| format!("{} {vs}", change_text(c))),
            ),
            (
                tr("savedThisMonth"),
                format_money(saved, currency, lang),
                if saved < 0.0 { pal.expense } else { pal.text },
                this.savings_rate().map_or_else(String::new, |rate| {
                    tr_with("savingsRate", &[("rate", &format_percent(rate, lang))])
                }),
            ),
        ];
        for chunk in kpis.chunks(columns) {
            ui.columns(columns, |cols| {
                for (col, (label, value, color, sub)) in cols.iter_mut().zip(chunk) {
                    card(col, pal, |ui| {
                        muted(ui, pal, label.as_str());
                        ui.add_space(4.0);
                        ui.label(RichText::new(value).font(Weight::SemiBold.font_id(24.0)).color(*color));
                        muted(ui, pal, if sub.is_empty() { " " } else { sub.as_str() });
                    });
                }
            });
            ui.add_space(12.0);
        }
    }

    fn pending_banner(&mut self, ui: &mut Ui, pal: &Palette, count: usize) {
        banner(ui, pal.brand, |ui| {
            // El texto tiene un ancho fijo que deja sitio al botón, así se
            // recorta en vez de meterse debajo de él en ventanas estrechas.
            ui.horizontal(|ui| {
                ui.label(RichText::new(glyph::PENDING_ACTIONS.to_string()).size(22.0).color(pal.brand));
                let text_width = (ui.available_width() - 120.0).max(60.0);
                ui.vertical(|ui| {
                    ui.set_width(text_width);
                    ui.add(
                        egui::Label::new(
                            RichText::new(tr_with("pendingCount", &[("count", &count.to_string())]))
                                .font(Weight::SemiBold.font_id(14.0)),
                        )
                        .truncate(),
                    );
                    ui.add(
                        egui::Label::new(RichText::new(tr("pendingReviewHint")).color(pal.muted).size(12.5))
                            .truncate(),
                    );
                });
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if ui.add(Button::new(tr("review"))).clicked() {
                        self.show_transactions_with(|query| query.only_pending = true);
                    }
                });
            });
        });
    }

    fn cashflow_panel(&mut self, ui: &mut Ui, pal: &Palette, months: &[MonthTotals], currency: &str) {
        card(ui, pal, |ui| {
            ui.horizontal(|ui| {
                section_title(ui, &tr("cashflow"));
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    legend(ui, pal.expense, &tr("expense"));
                    ui.add_space(8.0);
                    legend(ui, pal.income, &tr("income"));
                });
            });
            muted(ui, pal, format!("{} · {currency}", tr("last12Months")));
            ui.add_space(8.0);
            cashflow_chart(ui, pal, months, currency);
        });
    }

    fn categories_panel(
        &mut self,
        ui: &mut Ui,
        pal: &Palette,
        store: &CloudStore,
        currency: &str,
        now: DateTime<Local>,
    ) {
        card(ui, pal, |ui| {
            section_title(ui, &tr("spendingByCategory"));
            muted(ui, pal, tr("thisMonth"));
            ui.add_space(6.0);
            let Some(range) = Period::ThisMonth.range_at(now) else { return };
            let spend = category_breakdown(store.transactions().iter().map(|r| r.as_ref()), currency, &range);
            if spend.is_empty() {
                empty(ui, pal, "noData");
                return;
            }
            for (name, uuid, icon, amount, share) in category_rows(store, &spend) {
                let response = ui
                    .horizontal(|ui| {
                        theme::avatar(ui, 28.0, &icon, uuid.as_deref(), &name);
                        ui.vertical(|ui| {
                            ui.horizontal(|ui| {
                                ui.label(RichText::new(&name).font(Weight::Medium.font_id(13.5)));
                                crate::ui::common::right(ui, |ui| {
                                    ui.label(format_money(amount, currency, i18n::lang()));
                                });
                            });
                            let (rect, _) =
                                ui.allocate_exact_size(vec2(ui.available_width(), 6.0), Sense::hover());
                            ui.painter().rect_filled(rect, CornerRadius::same(3), pal.soft);
                            let mut fill = rect;
                            fill.set_width((rect.width() * share as f32).max(3.0));
                            ui.painter().rect_filled(
                                fill,
                                CornerRadius::same(3),
                                theme::entity_color(uuid.as_deref()),
                            );
                        });
                    })
                    .response;
                if response.interact(Sense::click()).on_hover_cursor(egui::CursorIcon::PointingHand).clicked()
                {
                    let target = uuid.clone().unwrap_or_else(|| analytics::NO_CATEGORY.to_owned());
                    self.show_transactions_with(move |query| query.category_uuid = Some(target));
                }
                ui.add_space(6.0);
            }
        });
    }

    fn recent_panel(&mut self, ui: &mut Ui, pal: &Palette, store: &CloudStore, now: DateTime<Local>) {
        card(ui, pal, |ui| {
            ui.horizontal(|ui| {
                section_title(ui, &tr("recentActivity"));
                crate::ui::common::right(ui, |ui| {
                    if ui.add(Button::ghost(tr("seeAll")).small()).clicked() {
                        self.show_transactions_with(|_| {});
                    }
                });
            });
            ui.add_space(4.0);
            if store.transactions().is_empty() {
                empty(ui, pal, "noTransactions");
                return;
            }
            let recent: Vec<Row> = store.transactions().iter().take(8).cloned().collect();
            for tx in recent {
                let response = recent_row(ui, pal, store, &tx, now);
                if response.clicked() {
                    self.open_edit_transaction(&tx.uuid);
                }
            }
        });
    }

    fn accounts_panel(&mut self, ui: &mut Ui, pal: &Palette, store: &CloudStore) {
        card(ui, pal, |ui| {
            ui.horizontal(|ui| {
                section_title(ui, &tr("accounts"));
                crate::ui::common::right(ui, |ui| {
                    if ui.add(Button::ghost(tr("seeAll")).small()).clicked() {
                        self.page = Page::Accounts;
                    }
                });
            });
            ui.add_space(4.0);
            for account in store.active_accounts() {
                ui.horizontal(|ui| {
                    theme::avatar(
                        ui,
                        28.0,
                        account.str("iconCode").unwrap_or(""),
                        Some(&account.uuid),
                        account.name(),
                    );
                    ui.label(account.name());
                    crate::ui::common::right(ui, |ui| {
                        signed_money(ui, pal, store.balance_of(&account.uuid), account.currency());
                    });
                });
                ui.add_space(4.0);
            }
        });
    }
}

/// Las filas de la tarjeta de categorías: las 6 mayores y «Otras».
fn category_rows(
    store: &CloudStore,
    spend: &[CategorySpend],
) -> Vec<(String, Option<String>, String, f64, f64)> {
    let total: f64 = spend.iter().map(|s| s.amount).sum();
    let share = |amount: f64| if total > 0.0 { amount / total } else { 0.0 };
    let mut rows = Vec::new();
    for item in spend.iter().take(6) {
        let category = store.live("category", item.category_uuid.as_deref());
        let name = category.map_or_else(|| tr("noCategory"), |c| c.name().to_owned());
        let icon = category.and_then(|c| c.str("iconCode")).unwrap_or("").to_owned();
        rows.push((name, item.category_uuid.clone(), icon, item.amount, share(item.amount)));
    }
    if spend.len() > 6 {
        let rest: f64 = spend.iter().skip(6).map(|s| s.amount).sum();
        rows.push((tr("other"), None, String::new(), rest, share(rest)));
    }
    rows
}

fn legend(ui: &mut Ui, color: Color32, label: &str) {
    ui.label(label);
    let (rect, _) = ui.allocate_exact_size(vec2(10.0, 10.0), Sense::hover());
    ui.painter().rect_filled(rect, CornerRadius::same(3), color);
}

fn recent_row(
    ui: &mut Ui,
    pal: &Palette,
    store: &CloudStore,
    tx: &Row,
    now: DateTime<Local>,
) -> egui::Response {
    let inner = ui.horizontal(|ui| {
        let category = store.live("category", tx.category_uuid());
        let name = category.map_or_else(String::new, |c| c.name().to_owned());
        theme::avatar(
            ui,
            30.0,
            category.and_then(|c| c.str("iconCode")).unwrap_or(""),
            tx.category_uuid(),
            if name.is_empty() { tx.title() } else { &name },
        );
        ui.vertical(|ui| {
            let title = if tx.title().is_empty() { tr("noCategory") } else { tx.title().to_owned() };
            ui.label(RichText::new(title).font(Weight::Medium.font_id(13.5)));
            let account = store.live("account", tx.account_uuid()).map_or("", |a| a.name());
            let date = format_short_date(&tx.transaction_date(), &now, i18n::lang());
            let pending = if tx.is_pending() { format!(" · {}", tr("pending")) } else { String::new() };
            muted(ui, pal, format!("{account} · {date}{pending}"));
        });
        crate::ui::common::right(ui, |ui| signed_money(ui, pal, tx.amount(), tx.currency()));
    });
    ui.add_space(4.0);
    inner.response.interact(Sense::click()).on_hover_cursor(egui::CursorIcon::PointingHand)
}

/// Las barras de ingresos y gastos de cada mes.
fn cashflow_chart(ui: &mut Ui, pal: &Palette, months: &[MonthTotals], currency: &str) {
    let height = 210.0;
    let (rect, _) = ui.allocate_exact_size(vec2(ui.available_width(), height), Sense::hover());
    let painter = ui.painter_at(rect);
    let label_height = 22.0;
    let axis_width = 54.0;
    let plot = egui::Rect::from_min_max(
        rect.min + vec2(axis_width, 6.0),
        egui::pos2(rect.max.x, rect.max.y - label_height),
    );
    let max = months.iter().map(|m| m.totals.income.max(m.totals.expense)).fold(0.0, f64::max);
    let step = nice_interval(max);
    let top = (max / step).ceil().max(1.0) * step;
    let lang = i18n::lang();
    let mut value = 0.0;
    while value <= top + step * 0.01 {
        let y = plot.bottom() - (value / top) as f32 * plot.height();
        painter.line_segment(
            [egui::pos2(plot.left(), y), egui::pos2(plot.right(), y)],
            Stroke::new(1.0, pal.border.gamma_multiply(0.6)),
        );
        painter.text(
            egui::pos2(plot.left() - 8.0, y),
            Align2::RIGHT_CENTER,
            crate::format::format_number(value, 0, lang),
            FontId::proportional(11.0),
            pal.muted,
        );
        value += step;
    }
    let slot = plot.width() / months.len().max(1) as f32;
    let bar = (slot * 0.28).clamp(4.0, 16.0);
    for (index, month) in months.iter().enumerate() {
        let center = plot.left() + slot * (index as f32 + 0.5);
        let income = (month.totals.income / top) as f32 * plot.height();
        let expense = (month.totals.expense / top) as f32 * plot.height();
        let base = plot.bottom();
        painter.rect_filled(
            egui::Rect::from_min_max(
                egui::pos2(center - bar - 1.0, base - income),
                egui::pos2(center - 1.0, base),
            ),
            CornerRadius { nw: 3, ne: 3, sw: 0, se: 0 },
            pal.income,
        );
        painter.rect_filled(
            egui::Rect::from_min_max(
                egui::pos2(center + 1.0, base - expense),
                egui::pos2(center + bar + 1.0, base),
            ),
            CornerRadius { nw: 3, ne: 3, sw: 0, se: 0 },
            pal.expense,
        );
        painter.text(
            egui::pos2(center, rect.bottom() - 4.0),
            Align2::CENTER_BOTTOM,
            month_short(month.month, lang),
            FontId::proportional(11.0),
            pal.muted,
        );
        let hit = egui::Rect::from_min_max(
            egui::pos2(center - slot / 2.0, plot.top()),
            egui::pos2(center + slot / 2.0, rect.bottom()),
        );
        let response = ui.interact(hit, ui.scope_id().with(("month", index)), Sense::hover());
        response.on_hover_ui(|ui| {
            ui.label(RichText::new(format!("{} {}", month_short(month.month, lang), month.year)).strong());
            ui.colored_label(
                pal.income,
                format!("{}: {}", tr("income"), format_money(month.totals.income, currency, lang)),
            );
            ui.colored_label(
                pal.expense,
                format!("{}: {}", tr("expense"), format_money(month.totals.expense, currency, lang)),
            );
            ui.label(format!("{}: {}", tr("net"), format_money(month.totals.net(), currency, lang)));
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nice_intervals_are_one_two_five_times_a_power_of_ten() {
        assert_eq!(nice_interval(0.0), 1.0);
        assert_eq!(nice_interval(100.0), 50.0);
        assert_eq!(nice_interval(400.0), 100.0);
        assert_eq!(nice_interval(1000.0), 500.0);
        assert_eq!(nice_interval(9.0), 5.0);
    }

    #[test]
    fn change_text_has_a_sign() {
        crate::i18n::set_lang(crate::i18n::Lang::En);
        assert_eq!(change_text(0.12), "+12%");
        assert_eq!(change_text(-0.5), "-50%");
    }
}
