//! Diálogos: transacción, cuenta, categoría, saldo, borrado y atajos.

use chrono::{Local, NaiveDate, NaiveTime, TimeZone};
use egui::{Context, RichText, Ui, vec2};
use fastframe_ui::{Button, Combobox, Dialog, Input, Kbd, Textarea, Toggle};
use serde_json::Value;

use crate::format::{format_money, format_rate, parse_user_number};
use crate::i18n::{self, tr, tr_with};
use crate::model::{CloudRow, Row};
use crate::presets::{ACCOUNT_ICONS, category_icons, emoji_icon_code, glyph_icon_code};
use crate::store::{AccountSpec, CloudStore, TransactionSpec};
use crate::theme::{self, Glyph, Palette, palette};
use crate::ui::automation::{CreatedToken, TokenForm};
use crate::ui::common::{error_text, field, muted};
use crate::ui::main::{Main, Waiting};
use crate::ui::password::PasswordForm;
use crate::worker::{Done, Job, YieldEdit};

/// Estado común de un formulario.
#[derive(Clone, Debug, Default)]
pub struct FormState {
    /// El último error.
    pub error: Option<String>,
    /// Hay un guardado en marcha.
    pub busy: bool,
}

/// El diálogo abierto.
pub enum Modal {
    /// Ayuda de atajos.
    Shortcuts,
    /// Confirmar el borrado de transacciones.
    ConfirmDelete(Vec<String>, FormState),
    /// Crear o editar una transacción.
    Transaction(Box<TxForm>),
    /// Crear o editar una cuenta.
    Account(Box<AccountForm>),
    /// Crear o editar una categoría.
    Category(Box<CategoryForm>),
    /// Actualizar el saldo de una cuenta.
    Balance(Box<BalanceForm>),
    /// Crear un token de acceso.
    CreateToken(Box<TokenForm>),
    /// Un token recién creado.
    TokenCreated(Box<CreatedToken>),
    /// Crear o cambiar la contraseña.
    Password(Box<PasswordForm>),
}

impl Modal {
    /// Confirmación de borrado.
    pub fn confirm_delete(uuids: Vec<String>) -> Self {
        Modal::ConfirmDelete(uuids, FormState::default())
    }

    /// Muestra un error en el diálogo y lo libera.
    pub fn fail(&mut self, text: String) {
        let state = match self {
            Modal::Shortcuts => return,
            Modal::ConfirmDelete(_, state) => state,
            Modal::Transaction(form) => &mut form.state,
            Modal::Account(form) => &mut form.state,
            Modal::Category(form) => &mut form.state,
            Modal::Balance(form) => &mut form.state,
            Modal::CreateToken(form) => &mut form.state,
            Modal::Password(form) => &mut form.state,
            Modal::TokenCreated(_) => return,
        };
        state.busy = false;
        state.error = Some(text);
    }
}

// ---- Transacción -----------------------------------------------------------

/// El formulario de una transacción.
#[derive(Clone, Debug)]
pub struct TxForm {
    /// uuid si se edita.
    pub uuid: Option<String>,
    /// Título.
    pub title: String,
    /// Importe en positivo, como lo escribe la persona.
    pub amount: String,
    /// Gasto (si no, ingreso).
    pub is_expense: bool,
    /// Cuenta.
    pub account: Option<String>,
    /// Categoría.
    pub category: Option<String>,
    /// `AAAA-MM-DD`.
    pub date: String,
    /// `HH:MM`.
    pub time: String,
    /// Notas.
    pub notes: String,
    /// Pendiente de confirmar.
    pub pending: bool,
    /// Estado.
    pub state: FormState,
}

impl TxForm {
    /// Un formulario para una transacción nueva.
    pub fn new_for(store: &CloudStore) -> Self {
        let now = Local::now();
        Self {
            uuid: None,
            title: String::new(),
            amount: String::new(),
            is_expense: true,
            account: store.active_accounts().first().map(|a| a.uuid.clone()),
            category: None,
            date: now.format("%Y-%m-%d").to_string(),
            time: now.format("%H:%M").to_string(),
            notes: String::new(),
            pending: false,
            state: FormState::default(),
        }
    }

    /// Un formulario para editar `tx`.
    pub fn editing(tx: &CloudRow) -> Self {
        let date = tx.transaction_date();
        Self {
            uuid: Some(tx.uuid.clone()),
            title: tx.title().to_owned(),
            amount: format!("{:.2}", tx.amount().abs()),
            is_expense: tx.amount() < 0.0,
            account: tx.account_uuid().map(str::to_owned),
            category: tx.category_uuid().map(str::to_owned),
            date: date.format("%Y-%m-%d").to_string(),
            time: date.format("%H:%M").to_string(),
            notes: tx.str("description").unwrap_or("").to_owned(),
            pending: tx.is_pending(),
            state: FormState::default(),
        }
    }

    /// Valida y construye lo que se guarda; el error es una clave de traducción.
    pub fn to_spec(&self) -> Result<TransactionSpec, &'static str> {
        let amount = parse_user_number(&self.amount).filter(|a| *a != 0.0).ok_or("invalidAmount")?;
        let account = self.account.clone().ok_or("tx.noAccountsToUse")?;
        let date = NaiveDate::parse_from_str(self.date.trim(), "%Y-%m-%d").map_err(|_| "tx.invalidDate")?;
        let time = NaiveTime::parse_from_str(self.time.trim(), "%H:%M").map_err(|_| "tx.invalidDate")?;
        let date = Local.from_local_datetime(&date.and_time(time)).earliest().ok_or("tx.invalidDate")?;
        let notes = self.notes.trim();
        Ok(TransactionSpec {
            uuid: self.uuid.clone(),
            title: self.title.trim().to_owned(),
            signed_amount: if self.is_expense { -amount.abs() } else { amount.abs() },
            account_uuid: account,
            category_uuid: self.category.clone(),
            date,
            description: (!notes.is_empty()).then(|| self.notes.clone()),
            is_pending: self.pending,
        })
    }
}

// ---- Cuenta ----------------------------------------------------------------

/// Los tipos de cuenta de la app.
pub const ACCOUNT_KINDS: [&str; 6] = ["debit", "savings", "creditLine", "loan", "asset", "other"];

/// El formulario de una cuenta.
#[derive(Clone, Debug)]
pub struct AccountForm {
    /// uuid si se edita.
    pub uuid: Option<String>,
    /// Nombre.
    pub name: String,
    /// Moneda.
    pub currency: String,
    /// Tipo.
    pub kind: Option<String>,
    /// `iconCode`.
    pub icon: String,
    /// Excluir del patrimonio.
    pub exclude: bool,
    /// Archivada.
    pub archived: bool,
    /// La moneda no se puede cambiar (ya hay transacciones).
    pub currency_locked: bool,
    /// Genera rendimientos.
    pub yields: bool,
    /// Si la base de datos admite rendimientos.
    pub yields_available: bool,
    /// Tasa escrita.
    pub rate: String,
    /// Palabras de los correos.
    pub keywords: String,
    /// Tenía rendimientos configurados.
    pub had_yield: bool,
    /// Tenía una tasa.
    pub had_rate: bool,
    /// Estado.
    pub state: FormState,
}

impl AccountForm {
    /// Una cuenta nueva con la moneda más usada.
    pub fn new_for(store: &CloudStore) -> Self {
        let currency = crate::analytics::primary_currency(store);
        Self {
            uuid: None,
            name: String::new(),
            currency: if currency.is_empty() { "EUR".to_owned() } else { currency },
            kind: Some("debit".to_owned()),
            icon: glyph_icon_code(ACCOUNT_ICONS[0]),
            exclude: false,
            archived: false,
            currency_locked: false,
            yields: false,
            yields_available: store.yields_available,
            rate: String::new(),
            keywords: String::new(),
            had_yield: false,
            had_rate: false,
            state: FormState::default(),
        }
    }

    /// Editar `account`.
    pub fn editing(store: &CloudStore, account: &CloudRow) -> Self {
        let existing = store.yields.get(&account.uuid);
        Self {
            uuid: Some(account.uuid.clone()),
            name: account.name().to_owned(),
            currency: account.currency().to_owned(),
            kind: Some(account.str("type").unwrap_or("debit").to_owned()),
            icon: account.str("iconCode").unwrap_or("").to_owned(),
            exclude: account.flag("excludeFromTotalBalance"),
            archived: account.flag("archived"),
            currency_locked: store.account_has_transactions(&account.uuid),
            yields: existing.is_some_and(|y| y.enabled),
            yields_available: store.yields_available,
            rate: existing
                .and_then(|y| y.annual_rate)
                .map(|r| format_rate(r, i18n::lang()))
                .unwrap_or_default(),
            keywords: existing.map(|y| y.email_keywords.join(", ")).unwrap_or_default(),
            had_yield: existing.is_some(),
            had_rate: existing.is_some_and(|y| y.annual_rate.is_some()),
            state: FormState::default(),
        }
    }

    /// Valida y construye el trabajo; el error es una clave de traducción.
    pub fn to_job(&self, store: &CloudStore) -> Result<Job, &'static str> {
        let name = self.name.trim();
        if name.is_empty() {
            return Err("nameRequired");
        }
        if store.with_name("account", name, self.uuid.as_deref()).is_some() {
            return Err("nameTaken");
        }
        let currency = self.currency.trim().to_uppercase();
        if currency.len() != 3 || !currency.chars().all(|c| c.is_ascii_alphabetic()) {
            return Err("invalidCurrency");
        }
        let kind = self.kind.clone().unwrap_or_else(|| "debit".to_owned());
        let mut spec = AccountSpec::new(name, &currency, &self.icon);
        if let Some(uuid) = &self.uuid {
            spec.uuid.clone_from(uuid);
        }
        spec.kind = kind;
        spec.exclude_from_total = self.exclude;
        spec.archived = self.archived;

        let yield_edit = if self.yields_available && (self.yields || self.had_yield) {
            let rate_text = self.rate.trim();
            let rate = if rate_text.is_empty() {
                None
            } else {
                Some(parse_user_number(rate_text).filter(|r| *r >= 0.0).ok_or("yield.invalidRate")?)
            };
            if self.yields && rate.is_none() && !self.had_rate {
                return Err("yield.invalidRate");
            }
            Some(YieldEdit {
                enabled: self.yields,
                annual_rate: rate,
                email_keywords: self
                    .keywords
                    .split(',')
                    .map(str::trim)
                    .filter(|w| !w.is_empty())
                    .map(str::to_owned)
                    .collect(),
            })
        } else {
            None
        };
        Ok(Job::SaveAccount { spec, yield_edit })
    }
}

// ---- Categoría -------------------------------------------------------------

/// El formulario de una categoría.
#[derive(Clone, Debug)]
pub struct CategoryForm {
    /// uuid si se edita.
    pub uuid: Option<String>,
    /// Nombre.
    pub name: String,
    /// `iconCode`.
    pub icon: String,
    /// Emoji escrito.
    pub emoji: String,
    /// Estado.
    pub state: FormState,
}

impl CategoryForm {
    /// Nueva categoría.
    pub fn new_blank() -> Self {
        Self {
            uuid: None,
            name: String::new(),
            icon: glyph_icon_code(category_icons().first().copied().unwrap_or(0xe72c)),
            emoji: String::new(),
            state: FormState::default(),
        }
    }

    /// Editar `category`.
    pub fn editing(category: &CloudRow) -> Self {
        let icon = category.str("iconCode").unwrap_or("").to_owned();
        let emoji = match theme::parse_icon(&icon) {
            Glyph::Emoji(e) => e,
            _ => String::new(),
        };
        Self {
            uuid: Some(category.uuid.clone()),
            name: category.name().to_owned(),
            icon,
            emoji,
            state: FormState::default(),
        }
    }

    /// Valida y construye el trabajo.
    pub fn to_job(&self, store: &CloudStore) -> Result<Job, &'static str> {
        let name = self.name.trim();
        if name.is_empty() {
            return Err("nameRequired");
        }
        if store.with_name("category", name, self.uuid.as_deref()).is_some() {
            return Err("nameTaken");
        }
        let icon = emoji_icon_code(&self.emoji).unwrap_or_else(|| self.icon.clone());
        Ok(Job::SaveCategory { uuid: self.uuid.clone(), name: name.to_owned(), icon_code: icon })
    }
}

// ---- Saldo -----------------------------------------------------------------

/// El formulario de «Actualizar saldo».
#[derive(Clone, Debug)]
pub struct BalanceForm {
    /// uuid de la cuenta.
    pub account: String,
    /// Nombre de la cuenta.
    pub name: String,
    /// Moneda.
    pub currency: String,
    /// Saldo que hay en Flow.
    pub current: f64,
    /// Saldo real escrito.
    pub balance: String,
    /// La cuenta genera rendimientos.
    pub has_yield: bool,
    /// La diferencia son rendimientos.
    pub as_interest: bool,
    /// Estado.
    pub state: FormState,
}

impl BalanceForm {
    /// Para `account`.
    pub fn new_for(store: &CloudStore, account: &CloudRow) -> Self {
        let current = store.balance_of(&account.uuid);
        Self {
            account: account.uuid.clone(),
            name: account.name().to_owned(),
            currency: account.currency().to_owned(),
            current,
            balance: format!("{current:.2}"),
            has_yield: store.yields.get(&account.uuid).is_some_and(|y| y.enabled),
            as_interest: true,
            state: FormState::default(),
        }
    }

    /// Valida y construye el trabajo.
    pub fn to_job(&self) -> Result<Job, &'static str> {
        let balance = parse_user_number(&self.balance).ok_or("balance.invalid")?;
        Ok(Job::SetBalance {
            account: self.account.clone(),
            balance,
            as_interest: self.has_yield.then_some(self.as_interest),
        })
    }
}

// ---- Dibujado --------------------------------------------------------------

impl Main {
    /// Abre el diálogo de nueva transacción.
    pub fn open_new_transaction(&mut self) {
        if self.store.active_accounts().is_empty() {
            return;
        }
        self.modal = Some(Modal::Transaction(Box::new(TxForm::new_for(&self.store))));
    }

    /// Abre el diálogo para editar una transacción (las transferencias no se editan).
    pub fn open_edit_transaction(&mut self, uuid: &str) {
        let Some(tx) = self.store.live("transaction", Some(uuid)).cloned() else { return };
        if tx.is_transfer() {
            Self::toast_info(&self.ctx, tr("transferReadOnly"));
            return;
        }
        self.modal = Some(Modal::Transaction(Box::new(TxForm::editing(&tx))));
    }

    fn toast_info(ctx: &Context, text: String) {
        fastframe_ui::Notifications::push(ctx, fastframe_ui::Notification::info(text));
    }

    /// El texto de lo hecho al actualizar un saldo.
    pub fn on_balance_done(&mut self, done: &Done, currency: &str) {
        let Done::Balance(result) = done else { return };
        let difference = result.get("difference").and_then(Value::as_f64).unwrap_or(0.0);
        let text = if difference == 0.0 {
            tr("balance.unchanged")
        } else {
            let recorded = result.get("recorded_as").and_then(Value::as_str).unwrap_or("balance_update");
            tr_with(
                &format!("balance.recorded.{recorded}"),
                &[("amount", &format_money(difference, currency, i18n::lang()))],
            )
        };
        self.toast(text);
    }

    /// Dibuja el diálogo abierto, si lo hay.
    pub fn show_modal(&mut self, ctx: &Context) {
        let Some(mut modal) = self.modal.take() else { return };
        let pal = palette(ctx);
        let keep = match &mut modal {
            Modal::Shortcuts => shortcuts_dialog(ctx, &pal),
            Modal::ConfirmDelete(uuids, state) => self.delete_dialog(ctx, uuids, state),
            Modal::Transaction(form) => self.transaction_dialog(ctx, &pal, form),
            Modal::Account(form) => self.account_dialog(ctx, &pal, form),
            Modal::Category(form) => self.category_dialog(ctx, &pal, form),
            Modal::Balance(form) => self.balance_dialog(ctx, &pal, form),
            Modal::CreateToken(form) => self.token_dialog(ctx, &pal, form),
            Modal::TokenCreated(created) => self.token_created_dialog(ctx, &pal, created),
            Modal::Password(form) => self.password_dialog(ctx, &pal, form),
        };
        // Si el diálogo abrió otro (o ya se cerró por una respuesta), manda el nuevo.
        if keep && self.modal.is_none() {
            self.modal = Some(modal);
        }
    }

    fn delete_dialog(&mut self, ctx: &Context, uuids: &[String], state: &mut FormState) -> bool {
        let mut open = true;
        let (mut cancel, mut confirm) = (false, false);
        let busy = state.busy;
        Dialog::new("delete-dialog")
            .title(tr("tx.confirmDeleteTitle"))
            .width(420.0)
            .footer(|ui| {
                confirm = ui.add(Button::destructive(tr("delete")).disabled(busy)).clicked();
                cancel = ui.add(Button::new(tr("cancel"))).clicked();
            })
            .show(ctx, &mut open, |ui| {
                ui.label(tr_with("deleteConfirm", &[("count", &uuids.len().to_string())]));
                if let Some(error) = &state.error {
                    ui.add_space(6.0);
                    error_text(ui, &palette(ui.ctx()), error);
                }
            });
        if confirm && !state.busy {
            state.busy = true;
            state.error = None;
            self.tx.table.selection.clear();
            self.submit(Job::DeleteTransactions(uuids.to_vec()), Waiting::Dialog("tx.deleted"));
        }
        open && !cancel
    }

    fn transaction_dialog(&mut self, ctx: &Context, pal: &Palette, form: &mut TxForm) -> bool {
        let store = self.store.clone();
        let mut open = true;
        let (mut cancel, mut save) = (false, false);
        let busy = form.state.busy;
        let title = tr(if form.uuid.is_some() { "editTransaction" } else { "newTransaction" });
        Dialog::new("transaction-dialog")
            .title(title)
            .width(500.0)
            .footer(|ui| {
                save = ui.add(Button::primary(tr("save")).disabled(busy)).clicked();
                cancel = ui.add(Button::new(tr("cancel"))).clicked();
            })
            .show(ctx, &mut open, |ui| tx_body(ui, pal, &store, form));
        save |= ctx.input(|i| i.modifiers.command && i.key_pressed(egui::Key::Enter));
        if save && !form.state.busy {
            match form.to_spec() {
                Ok(spec) => {
                    form.state = FormState { busy: true, error: None };
                    self.submit(Job::SaveTransaction(spec), Waiting::Dialog("tx.saved"));
                }
                Err(key) => form.state.error = Some(tr(key)),
            }
        }
        open && !cancel
    }

    fn account_dialog(&mut self, ctx: &Context, pal: &Palette, form: &mut AccountForm) -> bool {
        let mut open = true;
        let (mut cancel, mut save) = (false, false);
        let busy = form.state.busy;
        let title = tr(if form.uuid.is_some() { "editAccount" } else { "newAccount" });
        Dialog::new("account-dialog")
            .title(title)
            .width(520.0)
            .footer(|ui| {
                save = ui.add(Button::primary(tr("save")).disabled(busy)).clicked();
                cancel = ui.add(Button::new(tr("cancel"))).clicked();
            })
            .show(ctx, &mut open, |ui| account_body(ui, pal, form));
        save |= ctx.input(|i| i.modifiers.command && i.key_pressed(egui::Key::Enter));
        if save && !form.state.busy {
            match form.to_job(&self.store) {
                Ok(job) => {
                    form.state = FormState { busy: true, error: None };
                    self.submit(job, Waiting::Dialog("account.saved"));
                }
                Err(key) => form.state.error = Some(tr(key)),
            }
        }
        open && !cancel
    }

    fn category_dialog(&mut self, ctx: &Context, pal: &Palette, form: &mut CategoryForm) -> bool {
        let mut open = true;
        let (mut cancel, mut save) = (false, false);
        let busy = form.state.busy;
        let title = tr(if form.uuid.is_some() { "editCategory" } else { "newCategory" });
        Dialog::new("category-dialog")
            .title(title)
            .width(520.0)
            .footer(|ui| {
                save = ui.add(Button::primary(tr("save")).disabled(busy)).clicked();
                cancel = ui.add(Button::new(tr("cancel"))).clicked();
            })
            .show(ctx, &mut open, |ui| category_body(ui, pal, form));
        save |= ctx.input(|i| i.modifiers.command && i.key_pressed(egui::Key::Enter));
        if save && !form.state.busy {
            match form.to_job(&self.store) {
                Ok(job) => {
                    form.state = FormState { busy: true, error: None };
                    self.submit(job, Waiting::Dialog("category.saved"));
                }
                Err(key) => form.state.error = Some(tr(key)),
            }
        }
        open && !cancel
    }

    fn balance_dialog(&mut self, ctx: &Context, pal: &Palette, form: &mut BalanceForm) -> bool {
        let mut open = true;
        let (mut cancel, mut save) = (false, false);
        let busy = form.state.busy;
        Dialog::new("balance-dialog")
            .title(tr_with("account.balanceTitle", &[("name", &form.name)]))
            .width(460.0)
            .footer(|ui| {
                save = ui.add(Button::primary(tr("save")).disabled(busy)).clicked();
                cancel = ui.add(Button::new(tr("cancel"))).clicked();
            })
            .show(ctx, &mut open, |ui| {
                muted(
                    ui,
                    pal,
                    tr_with(
                        "balance.current",
                        &[
                            ("account", &form.name),
                            ("amount", &format_money(form.current, &form.currency, i18n::lang())),
                        ],
                    ),
                );
                ui.add_space(8.0);
                field(ui, pal, &tr("balance.real"), |ui| {
                    ui.add(
                        Input::new(&mut form.balance)
                            .end_text(form.currency.clone())
                            .width(ui.available_width()),
                    );
                });
                if form.has_yield {
                    ui.add(Toggle::new(&mut form.as_interest, tr("balance.asInterest")));
                    muted(ui, pal, tr("balance.asInterestHint"));
                }
                if let Some(error) = &form.state.error {
                    ui.add_space(6.0);
                    error_text(ui, pal, error);
                }
            });
        save |= ctx.input(|i| i.modifiers.command && i.key_pressed(egui::Key::Enter));
        if save && !form.state.busy {
            match form.to_job() {
                Ok(job) => {
                    form.state = FormState { busy: true, error: None };
                    self.submit(job, Waiting::Balance(form.currency.clone()));
                }
                Err(key) => form.state.error = Some(tr(key)),
            }
        }
        open && !cancel
    }
}

fn tx_body(ui: &mut Ui, pal: &Palette, store: &CloudStore, form: &mut TxForm) {
    ui.horizontal(|ui| {
        if ui.add(Button::new(tr("tx.expenseType")).selected(form.is_expense)).clicked() {
            form.is_expense = true;
        }
        if ui.add(Button::new(tr("tx.income")).selected(!form.is_expense)).clicked() {
            form.is_expense = false;
        }
    });
    ui.add_space(8.0);
    let currency =
        store.live("account", form.account.as_deref()).map(|a| a.currency().to_owned()).unwrap_or_default();
    field(ui, pal, &tr("amount"), |ui| {
        ui.add(
            Input::new(&mut form.amount).placeholder("0,00").end_text(currency).width(ui.available_width()),
        );
    });
    field(ui, pal, &tr("title"), |ui| {
        ui.add(
            Input::new(&mut form.title).placeholder(tr("tx.titlePlaceholder")).width(ui.available_width()),
        );
    });
    let mut accounts: Vec<Row> = store.active_accounts();
    if let Some(current) = store.live("account", form.account.as_deref())
        && !accounts.iter().any(|a| a.uuid == current.uuid)
    {
        accounts.push(current.clone());
    }
    field(ui, pal, &tr("account"), |ui| {
        ui.add(
            Combobox::new("tx-form-account", &mut form.account)
                .items(accounts.iter().map(|a| (a.uuid.clone(), format!("{} · {}", a.name(), a.currency()))))
                .width(ui.available_width()),
        );
    });
    field(ui, pal, &tr("category"), |ui| {
        ui.add(
            Combobox::new("tx-form-category", &mut form.category)
                .items(store.categories().iter().map(|c| (c.uuid.clone(), c.name().to_owned())))
                .placeholder(tr("noCategory"))
                .cleanable(true)
                .width(ui.available_width()),
        );
    });
    ui.horizontal(|ui| {
        ui.vertical(|ui| {
            field(ui, pal, &tr("date"), |ui| {
                ui.add(Input::new(&mut form.date).placeholder(tr("tx.dateHint")).width(150.0));
            });
        });
        ui.vertical(|ui| {
            field(ui, pal, &tr("tx.time"), |ui| {
                ui.add(Input::new(&mut form.time).placeholder("HH:MM").width(90.0));
            });
        });
    });
    field(ui, pal, &tr("notes"), |ui| {
        ui.add(Textarea::new(&mut form.notes).rows(2));
    });
    ui.add(Toggle::new(&mut form.pending, tr("pending")));
    muted(ui, pal, tr("pendingHint"));
    if let Some(error) = &form.state.error {
        ui.add_space(6.0);
        error_text(ui, pal, error);
    }
}

fn account_body(ui: &mut Ui, pal: &Palette, form: &mut AccountForm) {
    field(ui, pal, &tr("name"), |ui| {
        ui.add(Input::new(&mut form.name).width(ui.available_width()));
    });
    ui.horizontal(|ui| {
        ui.vertical(|ui| {
            field(ui, pal, &tr("type"), |ui| {
                ui.add(
                    Combobox::new("account-kind", &mut form.kind)
                        .items(ACCOUNT_KINDS.iter().map(|k| (k.to_string(), tr(&format!("accountType.{k}")))))
                        .width(200.0),
                );
            });
        });
        ui.vertical(|ui| {
            field(ui, pal, &tr("currency"), |ui| {
                ui.add(
                    Input::new(&mut form.currency).disabled(form.currency_locked).char_limit(3).width(100.0),
                );
            });
        });
    });
    if form.currency_locked {
        muted(ui, pal, tr("currencyLocked"));
    }
    ui.add_space(4.0);
    field(ui, pal, &tr("icon"), |ui| {
        let codes: Vec<u32> = ACCOUNT_ICONS.to_vec();
        if let Some(code) = icon_grid(ui, pal, &codes, &form.icon) {
            form.icon = code;
        }
    });
    ui.add(Toggle::new(&mut form.exclude, tr("excludeFromTotal")));
    ui.add_space(4.0);
    ui.add(Toggle::new(&mut form.archived, tr("archive")));
    muted(ui, pal, tr("archiveHint"));
    if form.yields_available {
        ui.add_space(8.0);
        ui.add(Toggle::new(&mut form.yields, tr("yield.earns")));
        muted(ui, pal, tr("yield.earnsHint"));
        if form.yields {
            ui.add_space(6.0);
            field(ui, pal, &tr("yield.rate"), |ui| {
                ui.add(Input::new(&mut form.rate).placeholder("9,25").end_text("%").width(160.0));
            });
            field(ui, pal, &tr("yield.keywords"), |ui| {
                ui.add(
                    Input::new(&mut form.keywords)
                        .placeholder(tr("account.keywordsPlaceholder"))
                        .width(ui.available_width()),
                );
            });
            muted(ui, pal, tr("yield.keywordsHint"));
        }
    }
    if let Some(error) = &form.state.error {
        ui.add_space(6.0);
        error_text(ui, pal, error);
    }
}

fn category_body(ui: &mut Ui, pal: &Palette, form: &mut CategoryForm) {
    field(ui, pal, &tr("name"), |ui| {
        ui.add(Input::new(&mut form.name).width(ui.available_width()));
    });
    field(ui, pal, &tr("icon"), |ui| {
        let mut codes: Vec<u32> = category_icons();
        codes.dedup();
        if let Some(code) = icon_grid(ui, pal, &codes, &form.icon) {
            form.icon = code;
            form.emoji.clear();
        }
    });
    field(ui, pal, &tr("emoji"), |ui| {
        ui.add(Input::new(&mut form.emoji).width(120.0));
    });
    if let Some(error) = &form.state.error {
        ui.add_space(6.0);
        error_text(ui, pal, error);
    }
}

/// Una cuadrícula de iconos; devuelve el `iconCode` si se pulsó uno.
fn icon_grid(ui: &mut Ui, pal: &Palette, codes: &[u32], selected: &str) -> Option<String> {
    let mut chosen = None;
    ui.horizontal_wrapped(|ui| {
        ui.spacing_mut().item_spacing = vec2(4.0, 4.0);
        for &code in codes {
            let Some(c) = char::from_u32(code) else { continue };
            if !theme::has_glyph(ui.ctx(), c) {
                continue;
            }
            let icon_code = glyph_icon_code(code);
            let (rect, response) = ui.allocate_exact_size(vec2(36.0, 36.0), egui::Sense::click());
            let active = icon_code == selected;
            let fill = if active {
                pal.brand.gamma_multiply(0.2)
            } else if response.hovered() {
                pal.soft
            } else {
                egui::Color32::TRANSPARENT
            };
            ui.painter().rect_filled(rect, 8, fill);
            if active {
                ui.painter().rect_stroke(
                    rect,
                    8,
                    egui::Stroke::new(1.5, pal.brand),
                    egui::StrokeKind::Inside,
                );
            }
            ui.painter().text(
                rect.center(),
                egui::Align2::CENTER_CENTER,
                c.to_string(),
                crate::symbols::font(22.0),
                if active { pal.brand } else { pal.text },
            );
            if response.clicked() {
                chosen = Some(icon_code);
            }
        }
    });
    chosen
}

fn shortcuts_dialog(ctx: &Context, pal: &Palette) -> bool {
    let mut open = true;
    Dialog::new("shortcuts-dialog").title(tr("shortcuts")).width(460.0).show(ctx, &mut open, |ui| {
        let rows = [
            ("N", tr("shortcut.new")),
            ("/", tr("shortcut.search")),
            ("1 – 3", tr("shortcut.navigate4")),
            ("?", tr("shortcut.help")),
            ("Ctrl + Enter", tr("shortcut.save")),
            ("Esc", tr("shortcut.close")),
        ];
        for (keys, label) in rows {
            ui.horizontal(|ui| {
                ui.set_min_height(28.0);
                ui.add(Kbd::new(keys));
                ui.add_space(8.0);
                ui.label(RichText::new(label).color(pal.text));
            });
        }
    });
    open
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::demo::{DemoRemote, demo_entities};
    use crate::model::CloudRow;

    fn store() -> CloudStore {
        let mut store = CloudStore::new();
        store.load(
            demo_entities(Local::now()).into_iter().enumerate().map(|(i, (kind, uuid, data))| CloudRow {
                kind,
                uuid,
                data,
                rev: i as i64 + 1,
                deleted: false,
            }),
        );
        store
    }

    #[test]
    fn transaction_form_builds_signed_amounts() {
        let store = store();
        let mut form = TxForm::new_for(&store);
        form.title = " Café ".into();
        form.amount = "3,50".into();
        let spec = form.to_spec().expect("válido");
        assert_eq!(spec.signed_amount, -3.5);
        assert_eq!(spec.title, "Café");
        form.is_expense = false;
        assert_eq!(form.to_spec().expect("válido").signed_amount, 3.5);
        form.amount = "0".into();
        assert_eq!(form.to_spec().err(), Some("invalidAmount"));
        form.amount = "5".into();
        form.date = "ayer".into();
        assert_eq!(form.to_spec().err(), Some("tx.invalidDate"));
        let _ = DemoRemote::empty();
    }

    #[test]
    fn account_form_validates() {
        let store = store();
        let mut form = AccountForm::new_for(&store);
        assert_eq!(form.to_job(&store).err(), Some("nameRequired"));
        form.name = "Cuenta nueva".into();
        form.currency = "eu".into();
        assert_eq!(form.to_job(&store).err(), Some("invalidCurrency"));
        form.currency = "usd".into();
        assert!(matches!(form.to_job(&store), Ok(Job::SaveAccount { .. })));
    }

    #[test]
    fn balance_form_parses_numbers() {
        let store = store();
        let account = store.active_accounts().into_iter().next().expect("cuenta");
        let mut form = BalanceForm::new_for(&store, &account);
        form.balance = "1.234,50".into();
        assert!(matches!(form.to_job(), Ok(Job::SetBalance { balance, .. }) if balance == 1234.5));
        form.balance = "abc".into();
        assert_eq!(form.to_job().err(), Some("balance.invalid"));
    }
}
