//! Transacciones: búsqueda, filtros, tabla ordenable con selección múltiple,
//! acciones en bloque y exportación a CSV.

use std::hash::{DefaultHasher, Hash, Hasher};
use std::sync::Arc;

use chrono::{DateTime, Local, NaiveDate};
use egui::{Id, RichText, Ui};
use fastframe_ui::{
    Button, Column, ColumnSort, Combobox, Input, Table, TableCell, TableDelegate, TableSort, TableState, Tag,
    Toggle, Weight,
};

use crate::analytics::{NO_CATEGORY, Period, SortColumn, TransactionQuery, midnight, transactions_csv};
use crate::format::{format_money, format_short_date};
use crate::i18n::{self, tr, tr_with};
use crate::model::Row;
use crate::store::CloudStore;
use crate::symbols::glyph;
use crate::theme::{self, Palette};
use crate::ui::common::{empty, muted};
use crate::ui::dialogs::Modal;
use crate::ui::main::{Main, Page, Waiting};
use crate::worker::Job;

/// Lo que recuerda la pantalla de transacciones.
pub struct TxPage {
    /// Filtros y orden.
    pub query: TransactionQuery,
    /// Periodo elegido.
    pub period: Period,
    /// Inicio del periodo personalizado.
    pub custom_from: String,
    /// Fin del periodo personalizado.
    pub custom_to: String,
    /// Orden y selección de la tabla.
    pub table: TableState,
    /// Hay que poner el cursor en el buscador.
    pub focus_search: bool,
    /// La categoría elegida para cambiar en bloque.
    pub bulk_category: Option<String>,
    cache: Option<Cache>,
}

struct Cache {
    store: usize,
    query: TransactionQuery,
    rows: Arc<Vec<Row>>,
}

impl Default for TxPage {
    fn default() -> Self {
        let mut table = TableState::default();
        table.sort = Some(TableSort { column: "date".into(), sort: ColumnSort::Descending });
        let mut page = Self {
            query: TransactionQuery::default(),
            period: Period::ThisMonth,
            custom_from: String::new(),
            custom_to: String::new(),
            table,
            focus_search: false,
            bulk_category: None,
            cache: None,
        };
        page.apply_period();
        page
    }
}

impl TxPage {
    /// Cambia de periodo y recalcula el rango.
    pub fn set_period(&mut self, period: Period) {
        self.period = period;
        self.apply_period();
    }

    fn apply_period(&mut self) {
        self.query.range = match self.period {
            Period::Custom => custom_range(&self.custom_from, &self.custom_to),
            other => other.range_at(Local::now()),
        };
    }

    /// Borra los filtros (no el periodo).
    pub fn clear_filters(&mut self) {
        let (range, sort_by, ascending) = (self.query.range, self.query.sort_by, self.query.ascending);
        self.query = TransactionQuery { range, sort_by, ascending, ..TransactionQuery::default() };
    }

    fn rows(&mut self, store: &Arc<CloudStore>) -> Arc<Vec<Row>> {
        let key = Arc::as_ptr(store) as usize;
        if let Some(cache) = &self.cache
            && cache.store == key
            && cache.query == self.query
        {
            return cache.rows.clone();
        }
        let rows = Arc::new(self.query.apply(store, store.transactions()));
        self.cache = Some(Cache { store: key, query: self.query.clone(), rows: rows.clone() });
        rows
    }
}

/// Lee `AAAA-MM-DD` ... `AAAA-MM-DD` (el final incluido) como rango.
pub fn custom_range(from: &str, to: &str) -> Option<crate::analytics::DateRange> {
    let parse = |text: &str| NaiveDate::parse_from_str(text.trim(), "%Y-%m-%d").ok();
    let start = parse(from).map(midnight);
    let end = parse(to).map(|d| midnight(d + chrono::Duration::days(1)));
    match (start, end) {
        (None, None) => None,
        (start, end) => Some(crate::analytics::DateRange {
            start: start.unwrap_or_else(|| midnight(NaiveDate::from_ymd_opt(1970, 1, 1).unwrap_or_default())),
            end: end.unwrap_or_else(|| midnight(NaiveDate::from_ymd_opt(2200, 1, 1).unwrap_or_default())),
        }),
    }
}

fn key_of(uuid: &str) -> u64 {
    let mut hasher = DefaultHasher::new();
    uuid.hash(&mut hasher);
    hasher.finish()
}

struct Rows<'a> {
    rows: &'a [Row],
    store: &'a CloudStore,
    pal: &'a Palette,
    now: DateTime<Local>,
}

impl TableDelegate for Rows<'_> {
    fn row_count(&self) -> usize {
        self.rows.len()
    }

    fn row_key(&self, row: usize) -> u64 {
        key_of(&self.rows[row].uuid)
    }

    fn cell(&mut self, ui: &mut Ui, cell: &TableCell<'_>) {
        let tx = &self.rows[cell.row];
        let lang = i18n::lang();
        match cell.key {
            "date" => {
                cell.label(ui, format_short_date(&tx.transaction_date(), &self.now, lang));
            }
            "title" => {
                let title = if tx.title().is_empty() { tr("noCategory") } else { tx.title().to_owned() };
                // Las etiquetas no pasan a la columna de al lado: se ponen solo
                // si caben, y lo demás se recorta en el borde de la celda.
                ui.shrink_clip_rect(cell.rect);
                cell.label(ui, RichText::new(title).font(Weight::Medium.font_id(13.5)));
                let mut tags = Vec::new();
                if tx.is_pending() {
                    tags.push(Tag::warning(tr("pending")));
                }
                if tx.is_transfer() {
                    tags.push(Tag::new(tr("transfer")));
                } else if tx.is_auto_imported() {
                    tags.push(Tag::new(source_label(tx)));
                }
                for tag in tags {
                    if ui.available_width() < 84.0 {
                        break;
                    }
                    ui.add(tag);
                }
            }
            "category" => {
                let category = self.store.live("category", tx.category_uuid());
                ui.horizontal(|ui| {
                    if let Some(category) = category {
                        theme::avatar(
                            ui,
                            20.0,
                            category.str("iconCode").unwrap_or(""),
                            Some(&category.uuid),
                            category.name(),
                        );
                        cell.label(ui, category.name());
                    } else {
                        cell.label(ui, RichText::new(tr("noCategory")).color(self.pal.muted));
                    }
                });
            }
            "account" => {
                let name = self.store.live("account", tx.account_uuid()).map_or("", |a| a.name());
                cell.label(ui, name);
            }
            _ => {
                let color = if tx.amount() < 0.0 { self.pal.expense } else { self.pal.income };
                ui.label(
                    RichText::new(format_money(tx.amount(), tx.currency(), lang))
                        .color(color)
                        .font(Weight::Medium.font_id(13.5)),
                );
            }
        }
    }
}

/// «Apple Pay», «E-mail» o «Importada».
fn source_label(tx: &crate::model::CloudRow) -> String {
    if tx.via_apple_pay() {
        tr("source.applePay")
    } else if tx.via_email() {
        tr("source.email")
    } else {
        tr("source.auto")
    }
}

impl Main {
    /// Va a Transacciones con los filtros por defecto y `adjust` aplicado.
    pub fn show_transactions_with(&mut self, adjust: impl FnOnce(&mut TransactionQuery)) {
        self.tx.clear_filters();
        self.tx.table.selection.clear();
        adjust(&mut self.tx.query);
        // Un filtro de categoría mira el mes; los demás, todo.
        let period = if self.tx.query.category_uuid.is_some() { Period::ThisMonth } else { Period::All };
        self.tx.set_period(period);
        self.page = Page::Transactions;
    }

    /// La página Transacciones.
    pub fn transactions_page(&mut self, ui: &mut Ui, pal: &Palette) {
        self.filter_bar(ui, pal);
        ui.add_space(8.0);
        let store = self.store.clone();
        let rows = self.tx.rows(&store);

        let selected: Vec<String> = {
            let keys: std::collections::HashSet<u64> = self.tx.table.selection.keys().collect();
            rows.iter().filter(|tx| keys.contains(&key_of(&tx.uuid))).map(|tx| tx.uuid.clone()).collect()
        };
        if selected.is_empty() {
            self.summary_line(ui, pal, &store, &rows);
        } else {
            self.bulk_bar(ui, pal, &store, &selected);
        }
        ui.add_space(6.0);

        if rows.is_empty() {
            empty(ui, pal, if store.transactions().is_empty() { "noTransactions" } else { "tx.noMatches" });
            return;
        }
        // Con poco ancho se esconden primero la cuenta y luego la categoría,
        // para que el importe se vea siempre.
        let width = ui.available_width();
        let mut columns = vec![
            Column::new("date", tr("date")).width(if width < 700.0 { 84.0 } else { 110.0 }).sortable(),
            Column::new("title", tr("title")).fill().min_width(180.0).sortable(),
        ];
        if width >= 640.0 {
            columns.push(Column::new("category", tr("category")).width(180.0).sortable());
        }
        if width >= 860.0 {
            columns.push(
                Column::new("account", tr("account"))
                    .width(if width >= 1100.0 { 170.0 } else { 140.0 })
                    .sortable(),
            );
        }
        columns.push(Column::new("amount", tr("amount")).width(130.0).text_right().sortable());
        let height = (ui.ctx().content_rect().height() - 250.0).max(320.0);
        let mut delegate = Rows { rows: &rows, store: &store, pal, now: Local::now() };
        let response = Table::new(&mut self.tx.table, &columns)
            .id_salt("transactions-table")
            .stripe(true)
            .multi_select(true)
            .max_height(height)
            .show(ui, &mut delegate);

        if response.sort_changed {
            self.apply_table_sort();
        }
        if let Some(row) = response.activated
            && let Some(tx) = rows.get(row)
        {
            let uuid = tx.uuid.clone();
            self.open_edit_transaction(&uuid);
        }
    }

    fn apply_table_sort(&mut self) {
        let (column, ascending) = match &self.tx.table.sort {
            Some(TableSort { column, sort }) => (column.as_str(), *sort != ColumnSort::Descending),
            None => ("date", false),
        };
        self.tx.query.sort_by = match column {
            "title" => SortColumn::Title,
            "category" => SortColumn::Category,
            "account" => SortColumn::Account,
            "amount" => SortColumn::Amount,
            _ => SortColumn::Date,
        };
        self.tx.query.ascending = ascending;
    }

    fn filter_bar(&mut self, ui: &mut Ui, pal: &Palette) {
        let search_id = Id::unique("transactions-search");
        if std::mem::take(&mut self.tx.focus_search) {
            Input::focus(ui.ctx(), search_id);
        }
        ui.horizontal_wrapped(|ui| {
            ui.spacing_mut().item_spacing.x = 8.0;
            ui.add(
                Input::search(&mut self.tx.query.text)
                    .id(search_id)
                    .placeholder(tr("searchHint"))
                    .cleanable(true)
                    .width(if ui.available_width() < 700.0 {
                        ui.available_width().min(260.0)
                    } else {
                        280.0
                    }),
            );
            let mut period = Some(self.tx.period);
            let changed = ui
                .add(
                    Combobox::new("tx-period", &mut period)
                        .items(Period::ALL.into_iter().map(|p| (p, tr(p.label_key()))))
                        .width(170.0),
                )
                .changed();
            if changed && let Some(period) = period {
                self.tx.set_period(period);
            }
            let accounts = self.store.accounts();
            ui.add(
                Combobox::new("tx-account", &mut self.tx.query.account_uuid)
                    .items(accounts.iter().map(|a| (a.uuid.clone(), a.name().to_owned())))
                    .placeholder(tr("allAccounts"))
                    .cleanable(true)
                    .width(180.0),
            );
            let mut categories: Vec<(String, String)> = vec![(NO_CATEGORY.to_owned(), tr("noCategory"))];
            categories.extend(self.store.categories().iter().map(|c| (c.uuid.clone(), c.name().to_owned())));
            ui.add(
                Combobox::new("tx-category", &mut self.tx.query.category_uuid)
                    .items(categories)
                    .placeholder(tr("allCategories"))
                    .cleanable(true)
                    .width(190.0),
            );
        });
        ui.add_space(4.0);
        ui.horizontal_wrapped(|ui| {
            ui.spacing_mut().item_spacing.x = 12.0;
            ui.add(Toggle::new(&mut self.tx.query.only_pending, tr("tx.pendingFilter")));
            ui.add(Toggle::new(&mut self.tx.query.only_automatic, tr("tx.autoFilter")));
            if self.tx.period == Period::Custom {
                let before = (self.tx.custom_from.clone(), self.tx.custom_to.clone());
                ui.label(RichText::new(tr("tx.from")).color(pal.muted));
                ui.add(
                    Input::new(&mut self.tx.custom_from).placeholder(tr("tx.dateHint")).small().width(110.0),
                );
                ui.label(RichText::new(tr("tx.to")).color(pal.muted));
                ui.add(
                    Input::new(&mut self.tx.custom_to).placeholder(tr("tx.dateHint")).small().width(110.0),
                );
                if before != (self.tx.custom_from.clone(), self.tx.custom_to.clone()) {
                    self.tx.apply_period();
                }
            }
            if self.tx.query.has_filters() && ui.add(Button::ghost(tr("clearFilters")).small()).clicked() {
                self.tx.clear_filters();
            }
        });
    }

    fn summary_line(&mut self, ui: &mut Ui, pal: &Palette, store: &CloudStore, rows: &[Row]) {
        ui.horizontal(|ui| {
            let total = store.transactions().len();
            let text = if rows.len() == total {
                tr_with("count", &[("count", &rows.len().to_string())])
            } else {
                tr_with("tx.showing", &[("shown", &rows.len().to_string()), ("total", &total.to_string())])
            };
            muted(ui, pal, text);
            crate::ui::common::right(ui, |ui| {
                let label = format!("{}  {}", glyph::DOWNLOAD, tr("exportCsv"));
                if ui.add(Button::ghost(label).small().disabled(rows.is_empty())).clicked() {
                    self.export_csv(store, rows);
                }
            });
        });
    }

    fn bulk_bar(&mut self, ui: &mut Ui, pal: &Palette, store: &CloudStore, selected: &[String]) {
        let pending: Vec<String> = selected
            .iter()
            .filter(|uuid| store.live("transaction", Some(uuid)).is_some_and(|tx| tx.is_pending()))
            .cloned()
            .collect();
        let editable = selected.len() == 1;
        ui.horizontal_wrapped(|ui| {
            ui.spacing_mut().item_spacing.x = 8.0;
            ui.label(
                RichText::new(tr_with("selected", &[("count", &selected.len().to_string())]))
                    .font(Weight::SemiBold.font_id(13.5)),
            );
            if editable && ui.add(Button::new(format!("{}  {}", glyph::EDIT, tr("edit"))).small()).clicked() {
                self.open_edit_transaction(&selected[0]);
            }
            if !pending.is_empty()
                && ui
                    .add(Button::primary(format!("{}  {}", glyph::CHECK, tr("confirmSelected"))).small())
                    .clicked()
            {
                self.submit(Job::ConfirmTransactions(pending), Waiting::Toast("tx.confirmed"));
                self.tx.table.selection.clear();
            }
            let mut choice = self.tx.bulk_category.clone();
            let mut categories: Vec<(String, String)> = vec![(NO_CATEGORY.to_owned(), tr("noCategory"))];
            categories.extend(store.categories().iter().map(|c| (c.uuid.clone(), c.name().to_owned())));
            let changed = ui
                .add(
                    Combobox::new("bulk-category", &mut choice)
                        .items(categories)
                        .placeholder(tr("changeCategory"))
                        .width(190.0),
                )
                .changed();
            if changed && let Some(choice) = choice {
                let category = (choice != NO_CATEGORY).then_some(choice);
                self.submit(
                    Job::SetCategory { uuids: selected.to_vec(), category },
                    Waiting::Toast("tx.categoryChanged"),
                );
                self.tx.table.selection.clear();
            }
            if ui
                .add(
                    Button::destructive(format!("{}  {}", glyph::DELETE_OUTLINE, tr("deleteSelected")))
                        .small(),
                )
                .clicked()
            {
                self.modal = Some(Modal::confirm_delete(selected.to_vec()));
            }
            if ui.add(Button::ghost(tr("deselect")).small()).clicked() {
                self.tx.table.selection.clear();
            }
        });
        let _ = pal;
    }

    fn export_csv(&mut self, store: &CloudStore, rows: &[Row]) {
        let csv = transactions_csv(store, rows);
        let name = format!("flow-transactions-{}.csv", Local::now().format("%Y-%m-%d"));
        let folder = downloads_dir();
        let path = folder.join(name);
        match std::fs::create_dir_all(&folder).and_then(|()| std::fs::write(&path, csv)) {
            Ok(()) => self.toast(tr_with("tx.exportedTo", &[("path", &path.display().to_string())])),
            Err(error) => self.toast_error(tr_with("tx.exportFailed", &[("error", &error.to_string())])),
        }
    }
}

/// La carpeta de descargas (o la personal, o la actual).
pub fn downloads_dir() -> std::path::PathBuf {
    let home =
        std::env::var_os("USERPROFILE").or_else(|| std::env::var_os("HOME")).map(std::path::PathBuf::from);
    match home {
        Some(home) => {
            let downloads = home.join("Downloads");
            if downloads.is_dir() { downloads } else { home }
        }
        None => std::path::PathBuf::from("."),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn custom_range_includes_the_last_day() {
        let range = custom_range("2026-12-01", "2026-12-31").expect("rango");
        let last = midnight(NaiveDate::from_ymd_opt(2026, 12, 31).unwrap()) + chrono::Duration::hours(23);
        assert!(range.contains(&last));
        assert!(!range.contains(&(last + chrono::Duration::hours(2))));
        assert!(custom_range("", "").is_none());
        assert!(custom_range("2026-12-01", "").is_some());
    }

    #[test]
    fn row_keys_are_stable() {
        assert_eq!(key_of("abc"), key_of("abc"));
        assert_ne!(key_of("abc"), key_of("abd"));
    }
}
