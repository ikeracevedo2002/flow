//! Dinero, fechas y números como los muestra la web (`lib/web/format.dart`).
#![allow(dead_code)]

use chrono::{DateTime, Datelike, Local, Timelike};

use crate::i18n::Lang;

const MONTHS_ES: [&str; 12] = [
    "enero",
    "febrero",
    "marzo",
    "abril",
    "mayo",
    "junio",
    "julio",
    "agosto",
    "septiembre",
    "octubre",
    "noviembre",
    "diciembre",
];
const MONTHS_EN: [&str; 12] = [
    "January",
    "February",
    "March",
    "April",
    "May",
    "June",
    "July",
    "August",
    "September",
    "October",
    "November",
    "December",
];
const SHORT_ES: [&str; 12] =
    ["ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sept", "oct", "nov", "dic"];
const SHORT_EN: [&str; 12] =
    ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const DAYS_ES: [&str; 7] = ["lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"];
const DAYS_EN: [&str; 7] = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"];

/// Nombre completo del mes `month` (1–12).
pub fn month_name(month: u32, lang: Lang) -> &'static str {
    let table = if lang == Lang::Es { MONTHS_ES } else { MONTHS_EN };
    table[(month as usize).saturating_sub(1).min(11)]
}

/// Nombre corto del mes `month` (1–12), p. ej. «dic» o «Dec».
pub fn month_short(month: u32, lang: Lang) -> &'static str {
    let table = if lang == Lang::Es { SHORT_ES } else { SHORT_EN };
    table[(month as usize).saturating_sub(1).min(11)]
}

fn separators(lang: Lang) -> (char, char) {
    match lang {
        Lang::Es => ('.', ','),
        Lang::En => (',', '.'),
    }
}

/// Monedas sin decimales.
const ZERO_DECIMALS: [&str; 10] = ["COP", "JPY", "KRW", "CLP", "PYG", "VND", "ISK", "UGX", "XAF", "XOF"];

fn currency_symbol(code: &str, lang: Lang) -> String {
    match code {
        "EUR" => "€".into(),
        "USD" if lang == Lang::Es => "US$".into(),
        "USD" => "$".into(),
        "GBP" => "£".into(),
        "JPY" => if lang == Lang::Es { "JP¥" } else { "¥" }.into(),
        "CNY" => "CN¥".into(),
        "KRW" => "₩".into(),
        "INR" => "₹".into(),
        "BRL" => "R$".into(),
        "MXN" => "MX$".into(),
        "CAD" => "CA$".into(),
        "AUD" => "A$".into(),
        other => other.to_owned(),
    }
}

/// Agrupa en miles las cifras enteras. En español no se agrupa por debajo de
/// 10 000 (como hace el CLDR), p. ej. «1234,56» pero «12.345,67».
fn group_digits(digits: &str, lang: Lang, sep: char) -> String {
    let min_digits = if lang == Lang::Es { 5 } else { 4 };
    if digits.len() < min_digits {
        return digits.to_owned();
    }
    let mut out = String::new();
    for (i, c) in digits.chars().enumerate() {
        if i > 0 && (digits.len() - i).is_multiple_of(3) {
            out.push(sep);
        }
        out.push(c);
    }
    out
}

/// `1234.5` → «1.234,50» / «1,234.50», con `decimals` decimales.
pub fn format_number(value: f64, decimals: usize, lang: Lang) -> String {
    let (thousands, decimal) = separators(lang);
    let text = format!("{:.decimals$}", value.abs());
    let (int, frac) = text.split_once('.').unwrap_or((&text, ""));
    let mut out = group_digits(int, lang, thousands);
    if !frac.is_empty() {
        out.push(decimal);
        out.push_str(frac);
    }
    // «-0,00» no se muestra con signo.
    let is_zero = text.chars().all(|c| c == '0' || c == '.');
    if value < 0.0 && !is_zero {
        out.insert(0, '-');
    }
    out
}

/// Importe con su moneda: «1.234,56 €» en español, «€1,234.56» en inglés.
pub fn format_money(amount: f64, currency: &str, lang: Lang) -> String {
    let decimals = if ZERO_DECIMALS.contains(&currency) { 0 } else { 2 };
    let number = format_number(amount, decimals, lang);
    let sign = if number.starts_with('-') { "-" } else { "" };
    let number = number.trim_start_matches('-').to_owned();
    if currency.is_empty() {
        return format!("{sign}{number}");
    }
    if currency == "COP" {
        // «$ 60.535.522», sin céntimos, como en la web.
        return format!("{sign}$\u{a0}{number}");
    }
    let symbol = currency_symbol(currency, lang);
    match lang {
        Lang::Es => format!("{sign}{number}\u{a0}{symbol}"),
        Lang::En if symbol.chars().all(|c| c.is_ascii_uppercase()) => {
            format!("{sign}{symbol}\u{a0}{number}")
        }
        Lang::En => format!("{sign}{symbol}{number}"),
    }
}

/// `0.2` → «20 %» / «20%».
pub fn format_percent(ratio: f64, lang: Lang) -> String {
    let n = (ratio * 100.0).round() as i64;
    match lang {
        Lang::Es => format!("{n}\u{a0}%"),
        Lang::En => format!("{n}%"),
    }
}

/// 9.25 → «9,25» (español) o «9.25».
pub fn format_rate(rate: f64, lang: Lang) -> String {
    let text = format_number(rate, 3, lang);
    let (_, decimal) = separators(lang);
    if text.contains(decimal) {
        text.trim_end_matches('0').trim_end_matches(decimal).to_owned()
    } else {
        text
    }
}

fn weekday_index(date: &DateTime<Local>) -> usize {
    date.weekday().num_days_from_monday() as usize
}

/// «sábado, 19 de diciembre de 2026» / «Saturday, December 19, 2026».
pub fn format_day(date: &DateTime<Local>, lang: Lang) -> String {
    let month = date.month();
    match lang {
        Lang::Es => format!(
            "{}, {} de {} de {}",
            DAYS_ES[weekday_index(date)],
            date.day(),
            month_name(month, lang),
            date.year()
        ),
        Lang::En => format!(
            "{}, {} {}, {}",
            DAYS_EN[weekday_index(date)],
            month_name(month, lang),
            date.day(),
            date.year()
        ),
    }
}

fn day_month_year(date: &DateTime<Local>, lang: Lang, with_year: bool) -> String {
    let month = month_short(date.month(), lang);
    match (lang, with_year) {
        (Lang::Es, false) => format!("{} {month}", date.day()),
        (Lang::Es, true) => format!("{} {month} {}", date.day(), date.year()),
        (Lang::En, false) => format!("{month} {}", date.day()),
        (Lang::En, true) => format!("{month} {}, {}", date.day(), date.year()),
    }
}

/// «15 dic 2026, 14:05».
pub fn format_date_time(date: &DateTime<Local>, lang: Lang) -> String {
    format!("{}, {:02}:{:02}", day_month_year(date, lang, true), date.hour(), date.minute())
}

/// «15 dic» este año, «15 dic 2025» en otro; `today` es el día de hoy.
pub fn format_short_date(date: &DateTime<Local>, today: &DateTime<Local>, lang: Lang) -> String {
    day_month_year(date, lang, date.year() != today.year())
}

/// Lee un número como lo escribe la gente: «1.234,56», «1,234.56»,
/// «5.230.400», «9,25» o «9.25». Un único separador seguido de exactamente
/// tres dígitos se toma como de miles («5.230» son cinco mil doscientos treinta).
pub fn parse_user_number(input: &str) -> Option<f64> {
    let cleaned: String =
        input.trim().chars().filter(|c| !c.is_whitespace() && *c != '\'' && *c != '%').collect();
    let negative = cleaned.starts_with('-');
    let raw = cleaned.strip_prefix(['-', '+']).unwrap_or(&cleaned);
    if raw.is_empty() || !raw.chars().all(|c| c.is_ascii_digit() || c == '.' || c == ',') {
        return None;
    }

    let last_dot = raw.rfind('.');
    let last_comma = raw.rfind(',');
    let normalized = match (last_dot, last_comma) {
        (Some(dot), Some(comma)) => {
            let (decimal, thousands) = if dot > comma { ('.', ',') } else { (',', '.') };
            raw.replace(thousands, "").replace(decimal, ".")
        }
        _ => {
            let separator = if last_dot.is_some() { '.' } else { ',' };
            let count = raw.matches(separator).count();
            let first = raw.find(separator).unwrap_or(0);
            let thousands = count > 1 || (count == 1 && raw.len() - first - 1 == 3);
            if thousands { raw.replace(separator, "") } else { raw.replace(separator, ".") }
        }
    };
    let value: f64 = normalized.parse().ok()?;
    Some(if negative { -value } else { value })
}

#[cfg(test)]
mod tests {
    use chrono::TimeZone;

    use super::*;

    #[test]
    fn numbers_as_people_type_them() {
        assert_eq!(parse_user_number("9,25"), Some(9.25));
        assert_eq!(parse_user_number("9.25"), Some(9.25));
        assert_eq!(parse_user_number("5.230.400"), Some(5_230_400.0));
        assert_eq!(parse_user_number("5.230"), Some(5230.0));
        assert_eq!(parse_user_number("1.234,56"), Some(1234.56));
        assert_eq!(parse_user_number("1,234.56"), Some(1234.56));
        assert_eq!(parse_user_number(" -250,5 "), Some(-250.5));
        assert_eq!(parse_user_number("9,25 %"), Some(9.25));
        assert_eq!(parse_user_number("abc"), None);
        assert_eq!(parse_user_number(""), None);
        assert_eq!(parse_user_number("1.2.3,4"), Some(123.4));
        assert_eq!(parse_user_number("-"), None);
    }

    #[test]
    fn money_follows_the_language() {
        assert_eq!(format_money(1234.5, "EUR", Lang::Es), "1234,50\u{a0}€");
        assert_eq!(format_money(12345.5, "EUR", Lang::Es), "12.345,50\u{a0}€");
        assert_eq!(format_money(-1234.5, "EUR", Lang::En), "-€1,234.50");
        assert_eq!(format_money(5_230_400.0, "COP", Lang::En), "$\u{a0}5,230,400");
        assert_eq!(format_money(1500.0, "JPY", Lang::En), "¥1,500");
        assert_eq!(format_money(-0.001, "EUR", Lang::En), "€0.00");
        assert_eq!(format_money(0.0, "", Lang::En), "0.00");
    }

    #[test]
    fn rates_and_percentages() {
        assert_eq!(format_rate(9.25, Lang::Es), "9,25");
        assert_eq!(format_rate(9.5, Lang::En), "9.5");
        assert_eq!(format_rate(9.0, Lang::En), "9");
        assert_eq!(format_percent(0.2, Lang::En), "20%");
        assert_eq!(format_percent(-0.456, Lang::Es), "-46\u{a0}%");
    }

    #[test]
    fn dates() {
        let date = Local.with_ymd_and_hms(2026, 12, 19, 14, 5, 0).unwrap();
        let other_year = Local.with_ymd_and_hms(2025, 3, 2, 9, 0, 0).unwrap();
        assert_eq!(format_day(&date, Lang::Es), "sábado, 19 de diciembre de 2026");
        assert_eq!(format_day(&date, Lang::En), "Saturday, December 19, 2026");
        assert_eq!(format_date_time(&date, Lang::Es), "19 dic 2026, 14:05");
        assert_eq!(format_short_date(&date, &date, Lang::Es), "19 dic");
        assert_eq!(format_short_date(&other_year, &date, Lang::En), "Mar 2, 2025");
    }
}
