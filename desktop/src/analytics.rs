//! Cifras del resumen, flujo de caja y filtros de transacciones
//! (`lib/web/analytics.dart`).

#[cfg(test)]
use std::collections::BTreeMap;
use std::collections::HashMap;

use chrono::{DateTime, Datelike, Duration, Local, NaiveDate, TimeZone};

use crate::model::{CloudRow, Row};
use crate::store::CloudStore;

/// Ingresos y gastos de un conjunto de transacciones en una moneda. Los
/// gastos son positivos.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Totals {
    /// Ingresos.
    pub income: f64,
    /// Gastos (en positivo).
    pub expense: f64,
    /// Número de transacciones.
    pub count: usize,
}

impl Totals {
    /// Ingresos menos gastos.
    pub fn net(&self) -> f64 {
        self.income - self.expense
    }

    /// Parte de los ingresos que no se gastó; `None` sin ingresos.
    pub fn savings_rate(&self) -> Option<f64> {
        (self.income > 0.0).then(|| self.net() / self.income)
    }

    /// Suma un importe con signo.
    pub fn add(self, amount: f64) -> Self {
        if amount >= 0.0 {
            Self { income: self.income + amount, count: self.count + 1, ..self }
        } else {
            Self { expense: self.expense - amount, count: self.count + 1, ..self }
        }
    }
}

/// Si cuenta como ingreso o gasto real: no es una transferencia entre cuentas
/// propias, ni un interés de rendimiento (`flow:yield`), ni un ajuste de saldo.
pub fn counts_as_flow(tx: &CloudRow) -> bool {
    !tx.is_transfer()
        && tx.str("subtype") != Some("updateBalance")
        && !tx.extra_tags().contains(&"flow:yield")
}

/// Totales por moneda: nunca se suman monedas distintas.
#[cfg(test)]
pub fn totals_by_currency<'a>(
    transactions: impl IntoIterator<Item = &'a CloudRow>,
) -> BTreeMap<String, Totals> {
    let mut totals: BTreeMap<String, Totals> = BTreeMap::new();
    for tx in transactions.into_iter().filter(|tx| counts_as_flow(tx)) {
        let entry = totals.entry(tx.currency().to_owned()).or_default();
        *entry = entry.add(tx.amount());
    }
    totals
}

/// La moneda de la mayoría de las transacciones (las cuentas desempatan).
pub fn primary_currency(store: &CloudStore) -> String {
    let mut weight: HashMap<String, i64> = HashMap::new();
    for account in store.active_accounts() {
        *weight.entry(account.str("currency").unwrap_or("").to_owned()).or_default() += 1;
    }
    for tx in store.transactions() {
        *weight.entry(tx.currency().to_owned()).or_default() += 10;
    }
    // Empate: la primera por orden alfabético, para que sea estable.
    weight
        .into_iter()
        .max_by(|a, b| a.1.cmp(&b.1).then_with(|| b.0.cmp(&a.0)))
        .map(|(currency, _)| currency)
        .unwrap_or_default()
}

/// Un mes de [`monthly_totals`].
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct MonthTotals {
    /// Año.
    pub year: i32,
    /// Mes (1–12).
    pub month: u32,
    /// Ingresos y gastos del mes.
    pub totals: Totals,
}

/// Normaliza año y mes (el mes puede salirse de 1–12, como en `DateTime` de Dart).
pub fn month_add(year: i32, month: i32, delta: i32) -> (i32, u32) {
    let total = year * 12 + (month - 1) + delta;
    (total.div_euclid(12), total.rem_euclid(12) as u32 + 1)
}

/// Medianoche local de un día.
pub fn midnight(date: NaiveDate) -> DateTime<Local> {
    let naive = date.and_hms_opt(0, 0, 0).unwrap_or_default();
    Local
        .from_local_datetime(&naive)
        .earliest()
        // Medianoche inexistente por cambio de hora: la primera hora válida.
        .or_else(|| Local.from_local_datetime(&(naive + Duration::hours(1))).earliest())
        .unwrap_or_else(Local::now)
}

/// El primer instante del mes `month` (cualquier entero) del año `year`.
pub fn start_of_month(year: i32, month: i32) -> DateTime<Local> {
    let (y, m) = month_add(year, month, 0);
    midnight(NaiveDate::from_ymd_opt(y, m, 1).unwrap_or_default())
}

/// Ingresos y gastos de cada uno de los últimos `months` meses (el más
/// antiguo primero, el actual último), en `currency`.
pub fn monthly_totals<'a>(
    transactions: impl IntoIterator<Item = &'a CloudRow>,
    currency: &str,
    months: i32,
    now: DateTime<Local>,
) -> Vec<MonthTotals> {
    let keys: Vec<(i32, u32)> =
        (0..months).map(|i| month_add(now.year(), now.month() as i32 - months + 1, i)).collect();
    let mut by_month: HashMap<(i32, u32), Totals> = keys.iter().map(|k| (*k, Totals::default())).collect();
    for tx in transactions {
        if tx.currency() != currency || !counts_as_flow(tx) {
            continue;
        }
        let date = tx.transaction_date();
        if let Some(current) = by_month.get_mut(&(date.year(), date.month())) {
            *current = current.add(tx.amount());
        }
    }
    keys.into_iter()
        .map(|(year, month)| MonthTotals { year, month, totals: by_month[&(year, month)] })
        .collect()
}

/// Gasto de una categoría; `None` es «sin categoría».
#[derive(Clone, Debug, PartialEq)]
pub struct CategorySpend {
    /// La categoría.
    pub category_uuid: Option<String>,
    /// Cuánto se gastó (positivo).
    pub amount: f64,
}

/// Un rango de fechas con el final excluido.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct DateRange {
    /// Inicio (incluido).
    pub start: DateTime<Local>,
    /// Fin (excluido).
    pub end: DateTime<Local>,
}

impl DateRange {
    /// Si `date` cae en el rango.
    pub fn contains(&self, date: &DateTime<Local>) -> bool {
        *date >= self.start && *date < self.end
    }
}

/// Gastos en `currency` dentro de `range`, por categoría, de mayor a menor.
pub fn category_breakdown<'a>(
    transactions: impl IntoIterator<Item = &'a CloudRow>,
    currency: &str,
    range: &DateRange,
) -> Vec<CategorySpend> {
    let mut by_category: Vec<(Option<String>, f64)> = Vec::new();
    for tx in transactions {
        if tx.currency() != currency || !counts_as_flow(tx) || tx.amount() >= 0.0 {
            continue;
        }
        if !range.contains(&tx.transaction_date()) {
            continue;
        }
        let key = tx.category_uuid().map(str::to_owned);
        match by_category.iter_mut().find(|(k, _)| *k == key) {
            Some(entry) => entry.1 -= tx.amount(),
            None => by_category.push((key, -tx.amount())),
        }
    }
    by_category.sort_by(|a, b| b.1.total_cmp(&a.1));
    by_category.into_iter().map(|(category_uuid, amount)| CategorySpend { category_uuid, amount }).collect()
}

/// Cambio relativo de `previous` a `current`; `None` si no hay con qué comparar.
pub fn change(current: f64, previous: f64) -> Option<f64> {
    (previous.abs() >= 0.005).then(|| (current - previous) / previous.abs())
}

/// Periodos rápidos para filtrar transacciones.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Period {
    /// Este mes.
    ThisMonth,
    /// El mes pasado.
    LastMonth,
    /// Últimos 30 días.
    Last30Days,
    /// Últimos 90 días.
    Last90Days,
    /// Este año.
    ThisYear,
    /// Todo.
    All,
    /// Personalizado.
    Custom,
}

impl Period {
    /// Todos, en el orden del selector.
    pub const ALL: [Period; 7] = [
        Period::ThisMonth,
        Period::LastMonth,
        Period::Last30Days,
        Period::Last90Days,
        Period::ThisYear,
        Period::All,
        Period::Custom,
    ];

    /// La clave de traducción.
    pub fn label_key(self) -> &'static str {
        match self {
            Period::ThisMonth => "period.thisMonth",
            Period::LastMonth => "period.lastMonth",
            Period::Last30Days => "period.last30Days",
            Period::Last90Days => "period.last90Days",
            Period::ThisYear => "period.thisYear",
            Period::All => "period.all",
            Period::Custom => "period.custom",
        }
    }

    /// El rango que cubre en el día de `now`; `None` para «todo» y «personalizado».
    /// Los finales son exclusivos.
    pub fn range_at(self, now: DateTime<Local>) -> Option<DateRange> {
        let today = now.date_naive();
        let tomorrow = today + Duration::days(1);
        let (year, month) = (now.year(), now.month() as i32);
        match self {
            Period::ThisMonth => {
                Some(DateRange { start: start_of_month(year, month), end: start_of_month(year, month + 1) })
            }
            Period::LastMonth => {
                Some(DateRange { start: start_of_month(year, month - 1), end: start_of_month(year, month) })
            }
            Period::Last30Days => {
                Some(DateRange { start: midnight(today - Duration::days(29)), end: midnight(tomorrow) })
            }
            Period::Last90Days => {
                Some(DateRange { start: midnight(today - Duration::days(89)), end: midnight(tomorrow) })
            }
            Period::ThisYear => {
                Some(DateRange { start: start_of_month(year, 1), end: start_of_month(year + 1, 1) })
            }
            Period::All | Period::Custom => None,
        }
    }
}

/// Columnas por las que se ordena la tabla.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum SortColumn {
    /// Fecha.
    #[default]
    Date,
    /// Título.
    Title,
    /// Categoría.
    Category,
    /// Cuenta.
    Account,
    /// Importe.
    Amount,
}

/// Qué transacciones muestra la tabla.
#[derive(Clone, Debug, PartialEq)]
pub struct TransactionQuery {
    /// Texto buscado.
    pub text: String,
    /// Rango de fechas.
    pub range: Option<DateRange>,
    /// Cuenta.
    pub account_uuid: Option<String>,
    /// Una categoría, [`NO_CATEGORY`] o cualquiera.
    pub category_uuid: Option<String>,
    /// Solo pendientes.
    pub only_pending: bool,
    /// Solo importadas automáticamente.
    pub only_automatic: bool,
    /// Columna de orden.
    pub sort_by: SortColumn,
    /// Orden ascendente.
    pub ascending: bool,
}

/// Valor de `category_uuid` para «sin categoría».
pub const NO_CATEGORY: &str = "__none__";

impl Default for TransactionQuery {
    fn default() -> Self {
        Self {
            text: String::new(),
            range: None,
            account_uuid: None,
            category_uuid: None,
            only_pending: false,
            only_automatic: false,
            sort_by: SortColumn::Date,
            ascending: false,
        }
    }
}

impl TransactionQuery {
    /// Si hay algún filtro puesto (el rango y el orden no cuentan).
    pub fn has_filters(&self) -> bool {
        !self.text.trim().is_empty()
            || self.account_uuid.is_some()
            || self.category_uuid.is_some()
            || self.only_pending
            || self.only_automatic
    }

    /// Aplica los filtros y el orden.
    pub fn apply(&self, store: &CloudStore, transactions: &[Row]) -> Vec<Row> {
        let needle = self.text.trim().to_lowercase();
        let category_name =
            |tx: &CloudRow| store.row("category", tx.category_uuid()).map_or("", |c| c.name()).to_owned();
        let account_name =
            |tx: &CloudRow| store.row("account", tx.account_uuid()).map_or("", |a| a.name()).to_owned();

        let mut result: Vec<Row> = transactions
            .iter()
            .filter(|tx| {
                if self.range.is_some_and(|range| !range.contains(&tx.transaction_date())) {
                    return false;
                }
                if self.account_uuid.as_deref().is_some_and(|a| tx.account_uuid() != Some(a)) {
                    return false;
                }
                match self.category_uuid.as_deref() {
                    Some(NO_CATEGORY) if tx.category_uuid().is_some() => return false,
                    Some(NO_CATEGORY) | None => {}
                    Some(category) if tx.category_uuid() != Some(category) => return false,
                    Some(_) => {}
                }
                if self.only_pending && !tx.is_pending() {
                    return false;
                }
                if self.only_automatic && !tx.is_auto_imported() {
                    return false;
                }
                if needle.is_empty() {
                    return true;
                }
                [
                    tx.title().to_owned(),
                    tx.str("description").unwrap_or("").to_owned(),
                    category_name(tx),
                    account_name(tx),
                    format!("{:.2}", tx.amount().abs()),
                ]
                .iter()
                .any(|field| field.to_lowercase().contains(&needle))
            })
            .cloned()
            .collect();

        let compare = |a: &CloudRow, b: &CloudRow| match self.sort_by {
            SortColumn::Date => a.transaction_date().cmp(&b.transaction_date()),
            SortColumn::Title => a.title().to_lowercase().cmp(&b.title().to_lowercase()),
            SortColumn::Category => category_name(a).cmp(&category_name(b)),
            SortColumn::Account => account_name(a).cmp(&account_name(b)),
            SortColumn::Amount => a.amount().total_cmp(&b.amount()),
        };
        result.sort_by(|a, b| {
            let order = if self.ascending { compare(a, b) } else { compare(b, a) };
            order.then_with(|| b.transaction_date().cmp(&a.transaction_date()))
        });
        result
    }
}

/// Las transacciones como CSV (comas, comillas), para hojas de cálculo.
pub fn transactions_csv(store: &CloudStore, transactions: &[Row]) -> String {
    fn cell(value: &str) -> String {
        if value.contains(['"', ',', '\n', '\r']) {
            format!("\"{}\"", value.replace('"', "\"\""))
        } else {
            value.to_owned()
        }
    }
    let mut lines = vec!["date,title,amount,currency,category,account,pending,notes".to_owned()];
    for tx in transactions {
        let fields = [
            tx.transaction_date().format("%Y-%m-%dT%H:%M:%S%.3f").to_string(),
            tx.title().to_owned(),
            format!("{:.2}", tx.amount()),
            tx.currency().to_owned(),
            store.row("category", tx.category_uuid()).map_or(String::new(), |c| c.name().to_owned()),
            store.row("account", tx.account_uuid()).map_or(String::new(), |a| a.name().to_owned()),
            tx.is_pending().to_string(),
            tx.str("description").unwrap_or("").to_owned(),
        ];
        lines.push(fields.iter().map(|f| cell(f)).collect::<Vec<_>>().join(","));
    }
    format!("{}\r\n", lines.join("\r\n"))
}

#[cfg(test)]
mod tests {
    use chrono::{TimeZone, Utc};
    use serde_json::json;

    use super::*;
    use crate::model::CloudRow;

    fn local(y: i32, m: u32, d: u32) -> DateTime<Local> {
        Local.with_ymd_and_hms(y, m, d, 0, 0, 0).earliest().unwrap()
    }

    struct Tx<'a> {
        uuid: &'a str,
        amount: f64,
        date: DateTime<Local>,
        currency: &'a str,
        title: &'a str,
        account: Option<&'a str>,
        category: Option<&'a str>,
        pending: bool,
        transfer: bool,
        tags: &'a [&'a str],
    }

    fn tx<'a>(uuid: &'a str, amount: f64, date: DateTime<Local>) -> Tx<'a> {
        Tx {
            uuid,
            amount,
            date,
            currency: "EUR",
            title: "",
            account: Some("a1"),
            category: None,
            pending: false,
            transfer: false,
            tags: &[],
        }
    }

    impl Tx<'_> {
        fn row(&self) -> CloudRow {
            CloudRow {
                kind: "transaction".into(),
                uuid: self.uuid.into(),
                rev: 1,
                deleted: false,
                data: json!({
                    "uuid": self.uuid, "title": self.title, "amount": self.amount, "currency": self.currency,
                    "accountUuid": self.account, "categoryUuid": self.category,
                    "transactionDate": self.date.with_timezone(&Utc).format("%Y-%m-%dT%H:%M:%S%.3fZ").to_string(),
                    "isPending": self.pending,
                    "extra": if self.transfer { json!("{\"@flow/default-transfer\":{}}") } else { json!(null) },
                    "extraTags": self.tags,
                })
                .as_object()
                .cloned()
                .unwrap(),
            }
        }
    }

    fn entity(kind: &str, uuid: &str, name: &str) -> CloudRow {
        CloudRow {
            kind: kind.into(),
            uuid: uuid.into(),
            rev: 1,
            deleted: false,
            data: json!({"uuid": uuid, "name": name, "currency": "EUR"}).as_object().cloned().unwrap(),
        }
    }

    fn now() -> DateTime<Local> {
        Local.with_ymd_and_hms(2026, 12, 19, 12, 0, 0).earliest().unwrap()
    }

    #[test]
    fn totals_split_income_and_expense_and_skip_transfers() {
        let rows = [
            tx("1", 1000.0, now()).row(),
            tx("2", -250.0, now()).row(),
            tx("3", -50.0, now()).row(),
            Tx { transfer: true, ..tx("4", -400.0, now()) }.row(),
            Tx { currency: "USD", ..tx("5", 20.0, now()) }.row(),
        ];
        let totals = totals_by_currency(&rows);
        let eur = totals["EUR"];
        assert_eq!((eur.income, eur.expense, eur.net(), eur.count), (1000.0, 300.0, 700.0, 3));
        assert!((eur.savings_rate().unwrap() - 0.7).abs() < 1e-9);
        assert_eq!(totals["USD"].income, 20.0);
    }

    #[test]
    fn yields_and_balance_updates_are_not_income_or_spending() {
        let mut interest = tx("1", 5.0, now()).row();
        interest.data.insert("extraTags".into(), serde_json::json!(["flow:yield"]));
        let mut adjust = tx("2", -30.0, now()).row();
        adjust.data.insert("subtype".into(), serde_json::json!("updateBalance"));
        assert!(!counts_as_flow(&interest));
        assert!(!counts_as_flow(&adjust));
        assert!(counts_as_flow(&tx("3", 9.0, now()).row()));
    }

    #[test]
    fn savings_rate_is_none_without_income() {
        assert_eq!(Totals { expense: 10.0, ..Totals::default() }.savings_rate(), None);
    }

    #[test]
    fn change_compares_with_the_previous_value() {
        assert!((change(120.0, 100.0).unwrap() - 0.2).abs() < 1e-9);
        assert!((change(50.0, -100.0).unwrap() - 1.5).abs() < 1e-9);
        assert_eq!(change(10.0, 0.0), None);
    }

    #[test]
    fn monthly_totals_returns_12_months_ending_this_month_in_one_currency() {
        let rows = [
            tx("1", -30.0, local(2026, 12, 2)).row(),
            tx("2", 500.0, local(2026, 11, 30)).row(),
            tx("3", -10.0, local(2025, 12, 31)).row(), // hace 13 meses
            Tx { currency: "USD", ..tx("4", -99.0, local(2026, 12, 3)) }.row(),
        ];
        let months = monthly_totals(&rows, "EUR", 12, now());
        assert_eq!(months.len(), 12);
        assert_eq!((months[0].year, months[0].month), (2026, 1));
        assert_eq!((months[11].year, months[11].month), (2026, 12));
        assert_eq!(months[11].totals.expense, 30.0);
        assert_eq!(months[10].totals.income, 500.0);
        assert_eq!(months.iter().map(|m| m.totals.expense).sum::<f64>(), 30.0);
    }

    #[test]
    fn monthly_totals_cross_the_year_boundary() {
        let early = Local.with_ymd_and_hms(2026, 2, 10, 12, 0, 0).earliest().unwrap();
        let months = monthly_totals(&[] as &[CloudRow], "EUR", 12, early);
        assert_eq!((months[0].year, months[0].month), (2025, 3));
        assert_eq!((months[11].year, months[11].month), (2026, 2));
    }

    #[test]
    fn category_breakdown_groups_expenses_in_range_biggest_first() {
        let range = Period::ThisMonth.range_at(now()).unwrap();
        let rows = [
            Tx { category: Some("food"), ..tx("1", -30.0, local(2026, 12, 2)) }.row(),
            Tx { category: Some("food"), ..tx("2", -45.0, local(2026, 12, 5)) }.row(),
            Tx { category: Some("rent"), ..tx("3", -100.0, local(2026, 12, 6)) }.row(),
            tx("4", -5.0, local(2026, 12, 7)).row(),
            Tx { category: Some("food"), ..tx("5", 900.0, local(2026, 12, 8)) }.row(),
            Tx { category: Some("food"), ..tx("6", -70.0, local(2026, 11, 30)) }.row(),
        ];
        let breakdown = category_breakdown(&rows, "EUR", &range);
        let order: Vec<_> = breakdown.iter().map(|c| c.category_uuid.as_deref()).collect();
        assert_eq!(order, [Some("rent"), Some("food"), None]);
        assert_eq!(breakdown[1].amount, 75.0);
    }

    #[test]
    fn period_ranges_have_exclusive_ends() {
        let this_month = Period::ThisMonth.range_at(now()).unwrap();
        assert_eq!((this_month.start, this_month.end), (local(2026, 12, 1), local(2027, 1, 1)));
        let last_month = Period::LastMonth.range_at(now()).unwrap();
        assert_eq!((last_month.start, last_month.end), (local(2026, 11, 1), local(2026, 12, 1)));
        let last30 = Period::Last30Days.range_at(now()).unwrap();
        assert_eq!(last30.end, local(2026, 12, 20));
        assert_eq!(last30.start, local(2026, 11, 20));
        assert_eq!((last30.end - last30.start).num_days(), 30);
        let year = Period::ThisYear.range_at(now()).unwrap();
        assert_eq!((year.start, year.end), (local(2026, 1, 1), local(2027, 1, 1)));
        assert!(Period::All.range_at(now()).is_none());
        // En enero, «mes pasado» es diciembre del año anterior.
        let january = Local.with_ymd_and_hms(2027, 1, 5, 9, 0, 0).earliest().unwrap();
        assert_eq!(Period::LastMonth.range_at(january).unwrap().start, local(2026, 12, 1));
    }

    fn query_store() -> (CloudStore, Vec<Row>) {
        let mut store = CloudStore::new();
        store.load([
            entity("account", "a1", "Checking"),
            entity("account", "a2", "Savings"),
            entity("category", "food", "Food"),
            entity("category", "rent", "Rent"),
            Tx { title: "Bakery", category: Some("food"), ..tx("1", -12.5, local(2026, 12, 18)) }.row(),
            Tx { title: "Flat", category: Some("rent"), ..tx("2", -900.0, local(2026, 12, 1)) }.row(),
            Tx {
                title: "Supermarket",
                category: Some("food"),
                account: Some("a2"),
                pending: true,
                tags: &["flow:ingest", "ingest:source:apple_pay"],
                ..tx("3", -40.0, local(2026, 12, 10))
            }
            .row(),
            Tx { title: "Salary", ..tx("4", 2000.0, local(2026, 11, 28)) }.row(),
        ]);
        let txs = store.transactions().to_vec();
        (store, txs)
    }

    fn ids(query: &TransactionQuery) -> Vec<String> {
        let (store, txs) = query_store();
        query.apply(&store, &txs).iter().map(|t| t.uuid.clone()).collect()
    }

    #[test]
    fn query_defaults_to_newest_first() {
        assert_eq!(ids(&TransactionQuery::default()), ["1", "3", "2", "4"]);
    }

    #[test]
    fn query_searches_title_category_account_and_amount() {
        let q = |text: &str| TransactionQuery { text: text.into(), ..Default::default() };
        assert_eq!(ids(&q("bak")), ["1"]);
        assert_eq!(ids(&q("FOOD")), ["1", "3"]);
        assert_eq!(ids(&q("savings")), ["3"]);
        assert_eq!(ids(&q("900")), ["2"]);
    }

    #[test]
    fn query_filters_by_range_account_category_and_status() {
        let last_month = Period::LastMonth.range_at(now());
        assert_eq!(ids(&TransactionQuery { range: last_month, ..Default::default() }), ["4"]);
        assert_eq!(ids(&TransactionQuery { account_uuid: Some("a2".into()), ..Default::default() }), ["3"]);
        assert_eq!(
            ids(&TransactionQuery { category_uuid: Some("rent".into()), ..Default::default() }),
            ["2"]
        );
        assert_eq!(
            ids(&TransactionQuery { category_uuid: Some(NO_CATEGORY.into()), ..Default::default() }),
            ["4"]
        );
        assert_eq!(ids(&TransactionQuery { only_pending: true, ..Default::default() }), ["3"]);
        assert_eq!(ids(&TransactionQuery { only_automatic: true, ..Default::default() }), ["3"]);
    }

    #[test]
    fn query_sorts_by_any_column_both_ways() {
        let by = |sort_by, ascending| TransactionQuery { sort_by, ascending, ..Default::default() };
        assert_eq!(ids(&by(SortColumn::Amount, true)), ["2", "3", "1", "4"]);
        assert_eq!(ids(&by(SortColumn::Title, true)), ["1", "2", "4", "3"]);
        assert_eq!(ids(&by(SortColumn::Category, false))[0], "2");
    }

    #[test]
    fn has_filters_ignores_range_and_sort() {
        assert!(!TransactionQuery::default().has_filters());
        assert!(TransactionQuery { account_uuid: Some("a1".into()), ..Default::default() }.has_filters());
        assert!(
            !TransactionQuery {
                sort_by: SortColumn::Amount,
                range: Period::ThisYear.range_at(now()),
                ..Default::default()
            }
            .has_filters()
        );
    }

    #[test]
    fn primary_currency_is_the_most_used() {
        let mut store = CloudStore::new();
        store.load([
            entity("account", "a1", "A"),
            Tx { currency: "USD", ..tx("1", -1.0, now()) }.row(),
            Tx { currency: "USD", ..tx("2", -1.0, now()) }.row(),
            tx("3", -1.0, now()).row(),
        ]);
        assert_eq!(primary_currency(&store), "USD");
        assert_eq!(primary_currency(&CloudStore::new()), "");
    }

    #[test]
    fn csv_quotes_cells() {
        let mut store = CloudStore::new();
        store.load([Tx { title: "Café \"Sol\", centro", ..tx("9", -3.5, local(2026, 12, 1)) }.row()]);
        let csv = transactions_csv(&store, store.transactions());
        let lines: Vec<_> = csv.trim().split("\r\n").collect();
        assert!(lines[0].starts_with("date,title,amount"));
        assert!(lines[1].contains("\"Café \"\"Sol\"\", centro\",-3.50,EUR"));
    }
}
