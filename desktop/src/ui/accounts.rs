//! Cuentas y categorías: listas, alta y edición, saldos y puesta en marcha.

use crate::model::Row;
use egui::{RichText, Ui};
use fastframe_ui::{Button, Input, Tag, Toggle, Weight};

use crate::analytics::primary_currency;
use crate::format::format_rate;
use crate::i18n::{self, tr, tr_with};
use crate::presets::{ACCOUNT_PRESETS, CATEGORY_PRESETS};
use crate::store::CloudStore;
use crate::symbols::glyph;
use crate::theme::{self, Palette};
use crate::ui::common::{card, empty, muted, right, section_title, signed_money};
use crate::ui::dialogs::{AccountForm, BalanceForm, CategoryForm, Modal};
use crate::ui::main::{Main, Waiting};
use crate::worker::Job;

/// El estado de la tarjeta «Empieza creando tus cuentas».
#[derive(Clone, Debug)]
pub struct QuickSetup {
    /// Moneda de las cuentas.
    pub currency: String,
    /// Cuáles de las sugeridas se crean.
    pub accounts: Vec<bool>,
    /// Añadir también las categorías.
    pub categories: bool,
    /// Hay un trabajo en marcha.
    pub busy: bool,
}

impl Default for QuickSetup {
    fn default() -> Self {
        Self {
            currency: String::new(),
            accounts: vec![true; ACCOUNT_PRESETS.len()],
            categories: true,
            busy: false,
        }
    }
}

/// El estado de la pantalla de cuentas.
#[derive(Default)]
pub struct AccountsPage {
    /// La puesta en marcha.
    pub quick: QuickSetup,
}

impl Main {
    /// La tarjeta de primeros pasos (sin cuentas todavía).
    pub fn quick_setup_card(&mut self, ui: &mut Ui, pal: &Palette) {
        if self.accounts.quick.currency.is_empty() {
            let currency = primary_currency(&self.store);
            self.accounts.quick.currency = if currency.is_empty() { default_currency() } else { currency };
        }
        let lang = i18n::lang();
        ui.vertical_centered(|ui| {
            ui.set_max_width(640.0);
            card(ui, pal, |ui| {
                section_title(ui, &tr("setup.title"));
                muted(ui, pal, tr("setup.subtitle"));
                ui.add_space(10.0);
                ui.horizontal(|ui| {
                    ui.label(tr("currency"));
                    ui.add(Input::new(&mut self.accounts.quick.currency).char_limit(3).width(80.0));
                });
                ui.add_space(6.0);
                for (index, preset) in ACCOUNT_PRESETS.iter().enumerate() {
                    let mut on = self.accounts.quick.accounts[index];
                    if ui.add(Toggle::new(&mut on, preset.name(lang))).changed() {
                        self.accounts.quick.accounts[index] = on;
                    }
                }
                ui.add_space(6.0);
                ui.add(Toggle::new(&mut self.accounts.quick.categories, tr("quick.categories")));
                ui.add_space(10.0);
                ui.horizontal(|ui| {
                    let quick = self.accounts.quick.clone();
                    let currency = quick.currency.trim().to_uppercase();
                    let valid = currency.len() == 3 && currency.chars().all(|c| c.is_ascii_alphabetic());
                    let anything = quick.categories || quick.accounts.iter().any(|on| *on);
                    let create =
                        Button::primary(tr("setup.create")).disabled(quick.busy || !valid || !anything);
                    if ui.add(create).clicked() {
                        let accounts = ACCOUNT_PRESETS
                            .iter()
                            .zip(&quick.accounts)
                            .filter(|(_, on)| **on)
                            .map(|(preset, _)| preset.uuid.to_owned())
                            .collect();
                        self.accounts.quick.busy = true;
                        self.submit(
                            Job::QuickSetup { currency, accounts, categories: quick.categories, lang },
                            Waiting::Toast("quick.created"),
                        );
                    }
                    if ui.add(Button::ghost(tr("setup.manual"))).clicked() {
                        self.modal = Some(Modal::Account(Box::new(AccountForm::new_for(&self.store))));
                    }
                });
            });
        });
        if self.worker_idle() {
            self.accounts.quick.busy = false;
        }
    }

    fn worker_idle(&self) -> bool {
        self.waiting.is_empty()
    }

    /// La página Cuentas y categorías.
    pub fn accounts_page(&mut self, ui: &mut Ui, pal: &Palette) {
        let store = self.store.clone();
        if store.accounts().is_empty() {
            self.quick_setup_card(ui, pal);
            ui.add_space(16.0);
        }
        let wide = ui.available_width() >= 860.0;
        if wide {
            let gap = 16.0;
            let half = ((ui.available_width() - gap) / 2.0).floor();
            ui.horizontal_top(|ui| {
                ui.spacing_mut().item_spacing.x = gap;
                ui.vertical(|ui| {
                    ui.set_width(half);
                    self.accounts_card(ui, pal, &store);
                });
                ui.vertical(|ui| {
                    ui.set_width(half);
                    self.categories_card(ui, pal, &store);
                });
            });
        } else {
            self.accounts_card(ui, pal, &store);
            ui.add_space(16.0);
            self.categories_card(ui, pal, &store);
        }
    }

    fn accounts_card(&mut self, ui: &mut Ui, pal: &Palette, store: &CloudStore) {
        card(ui, pal, |ui| {
            ui.horizontal(|ui| {
                ui.vertical(|ui| {
                    section_title(ui, &tr("accounts"));
                    muted(ui, pal, tr("accountsHint"));
                });
                right(ui, |ui| {
                    if ui
                        .add(Button::primary(format!("{}  {}", glyph::ADD, tr("newAccount"))).small())
                        .clicked()
                    {
                        self.modal = Some(Modal::Account(Box::new(AccountForm::new_for(store))));
                    }
                });
            });
            ui.add_space(8.0);
            let accounts = store.accounts();
            if accounts.is_empty() {
                empty(ui, pal, "noAccountsYet");
            }
            for (group, members) in group_accounts(accounts) {
                if members.is_empty() {
                    continue;
                }
                ui.add_space(4.0);
                ui.horizontal(|ui| {
                    ui.label(RichText::new(tr(group.key())).font(Weight::SemiBold.font_id(13.0)));
                    right(ui, |ui| muted(ui, pal, subtotal_line(store, &members)));
                });
                ui.separator();
                for account in members {
                    ui.horizontal(|ui| {
                        let left = (ui.available_width() - 190.0).max(160.0);
                        ui.allocate_ui_with_layout(
                            egui::vec2(left, 0.0),
                            egui::Layout::left_to_right(egui::Align::Min),
                            |ui| {
                                theme::avatar(
                                    ui,
                                    36.0,
                                    account.str("iconCode").unwrap_or(""),
                                    Some(&account.uuid),
                                    account.name(),
                                );
                                ui.vertical(|ui| {
                                    ui.horizontal_wrapped(|ui| {
                                        ui.label(
                                            RichText::new(account.name())
                                                .font(Weight::SemiBold.font_id(14.0)),
                                        );
                                        ui.add(Tag::new(tr(&format!(
                                            "accountType.{}",
                                            account.str("type").unwrap_or("debit")
                                        ))));
                                        if account.flag("archived") {
                                            ui.add(Tag::new(tr("archived")));
                                        }
                                        if account.flag("excludeFromTotalBalance") {
                                            ui.add(Tag::new(tr("excludedFromTotal")));
                                        }
                                    });
                                    if let Some(line) = yield_line(store, &account.uuid) {
                                        muted(ui, pal, line);
                                    }
                                });
                            },
                        );
                        right(ui, |ui| {
                            if ui
                                .add(Button::ghost(glyph::EDIT.to_string()).small().tooltip(tr("edit")))
                                .clicked()
                            {
                                self.modal =
                                    Some(Modal::Account(Box::new(AccountForm::editing(store, &account))));
                            }
                            if ui
                                .add(
                                    Button::ghost(glyph::REFRESH.to_string())
                                        .small()
                                        .tooltip(tr("balance.update")),
                                )
                                .clicked()
                            {
                                self.modal =
                                    Some(Modal::Balance(Box::new(BalanceForm::new_for(store, &account))));
                            }
                            signed_money(ui, pal, shown_balance(store, &account), account.currency());
                        });
                    });
                    ui.add_space(6.0);
                    ui.separator();
                    ui.add_space(2.0);
                }
            }
        });
    }

    fn categories_card(&mut self, ui: &mut Ui, pal: &Palette, store: &CloudStore) {
        card(ui, pal, |ui| {
            ui.horizontal(|ui| {
                ui.vertical(|ui| {
                    section_title(ui, &tr("categories"));
                    muted(ui, pal, tr("categoriesHint"));
                });
                right(ui, |ui| {
                    if ui
                        .add(Button::primary(format!("{}  {}", glyph::ADD, tr("newCategory"))).small())
                        .clicked()
                    {
                        self.modal = Some(Modal::Category(Box::new(CategoryForm::new_blank())));
                    }
                });
            });
            ui.add_space(4.0);
            let missing = missing_suggested(store);
            if missing > 0 {
                let label = tr_with("addSuggestedCategories", &[("count", &missing.to_string())]);
                if ui.add(Button::ghost(label).small()).clicked() {
                    self.submit(Job::AddSuggestedCategories(i18n::lang()), Waiting::Toast("category.added"));
                }
            }
            ui.add_space(6.0);
            let categories = store.categories();
            if categories.is_empty() {
                empty(ui, pal, "noCategoriesYet");
            }
            for category in categories {
                ui.horizontal(|ui| {
                    theme::avatar(
                        ui,
                        30.0,
                        category.str("iconCode").unwrap_or(""),
                        Some(&category.uuid),
                        category.name(),
                    );
                    ui.label(category.name());
                    right(ui, |ui| {
                        if ui
                            .add(Button::ghost(glyph::EDIT.to_string()).small().tooltip(tr("edit")))
                            .clicked()
                        {
                            self.modal = Some(Modal::Category(Box::new(CategoryForm::editing(&category))));
                        }
                    });
                });
                ui.add_space(4.0);
            }
        });
    }
}

/// Cuántas categorías sugeridas aún no existen (ni por uuid ni por nombre).
pub fn missing_suggested(store: &CloudStore) -> usize {
    let lang = i18n::lang();
    CATEGORY_PRESETS
        .iter()
        .filter(|preset| {
            store.live("category", Some(preset.uuid)).is_none()
                && store.with_name("category", preset.name(lang), None).is_none()
        })
        .count()
}

/// «9,25 % · Desde el 2026-05-06 · leída de un correo» para cuentas con rendimiento.
fn yield_line(store: &CloudStore, account_uuid: &str) -> Option<String> {
    let info = store.yields.get(account_uuid).filter(|y| y.enabled)?;
    let rate = info.annual_rate.map(|r| format!("{} %", format_rate(r, i18n::lang())));
    let source = info.rate_source.as_deref().unwrap_or("null");
    let since = info.rate_since.as_deref().map(|date| {
        tr_with("yield.since", &[("date", date), ("source", &tr(&format!("yield.source.{source}")))])
    });
    let parts: Vec<String> = [Some(tr("yield.earns")), rate, since].into_iter().flatten().collect();
    Some(parts.join(" · "))
}

/// La moneda por defecto según la región del sistema (EUR si no se sabe).
pub fn default_currency() -> String {
    let region = sys_locale::get_locale().and_then(|l| l.split(['-', '_']).nth(1).map(str::to_uppercase));
    match region.as_deref() {
        Some("US" | "PR") => "USD",
        Some("GB") => "GBP",
        Some("MX") => "MXN",
        Some("CO") => "COP",
        Some("AR") => "ARS",
        Some("CL") => "CLP",
        Some("PE") => "PEN",
        Some("CH") => "CHF",
        _ => "EUR",
    }
    .to_owned()
}

/// Bloques en los que se agrupan las cuentas.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Group {
    Available,
    Savings,
    Credit,
}

impl Group {
    fn key(self) -> &'static str {
        match self {
            Group::Available => "accountGroup.available",
            Group::Savings => "accountGroup.savings",
            Group::Credit => "accountGroup.credit",
        }
    }

    fn of(account: &Row) -> Self {
        match account.str("type").unwrap_or("debit") {
            "savings" | "asset" => Group::Savings,
            "creditLine" | "loan" => Group::Credit,
            _ => Group::Available,
        }
    }
}

fn group_accounts(accounts: Vec<Row>) -> Vec<(Group, Vec<Row>)> {
    [Group::Available, Group::Savings, Group::Credit]
        .into_iter()
        .map(|group| (group, accounts.iter().filter(|a| Group::of(a) == group).cloned().collect()))
        .collect()
}

/// Saldo tal como se muestra: las deudas (crédito y préstamos) en positivo.
fn shown_balance(store: &CloudStore, account: &Row) -> f64 {
    let balance = store.balance_of(&account.uuid);
    if Group::of(account) == Group::Credit { -balance } else { balance }
}

/// Subtotal por moneda de un grupo («1.200 € · US$ 30,00»).
fn subtotal_line(store: &CloudStore, members: &[Row]) -> String {
    let lang = crate::i18n::lang();
    let mut totals: std::collections::BTreeMap<&str, f64> = std::collections::BTreeMap::new();
    for account in members.iter().filter(|a| !a.flag("excludeFromTotalBalance")) {
        *totals.entry(account.currency()).or_default() += shown_balance(store, account);
    }
    totals
        .into_iter()
        .map(|(currency, total)| crate::format::format_money(total, currency, lang))
        .collect::<Vec<_>>()
        .join(" · ")
}
