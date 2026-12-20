//! Fuentes, tema y los pocos colores propios de Flow (ingresos, gastos y los
//! colores de las cuentas y categorías).

use std::sync::Arc;

use egui::{Color32, Context, FontData, FontId, Ui};
use fastframe_ui::{Look, Theme, set_look, tokens};

use crate::config::{Paths, ThemeChoice};

/// La fuente reducida de Material Symbols que va dentro del programa.
const SYMBOLS_SUBSET: &[u8] = include_bytes!("../assets/MaterialSymbolsRounded-subset.ttf");

/// Prepara las fuentes: Inter (fastframe), los símbolos de Material para los
/// iconos de la interfaz dentro de cualquier texto (códigos del plano privado
/// 15, ver [`crate::symbols`]) y una familia aparte, `symbols`, para los
/// iconos de cuentas y categorías con sus códigos originales. Si el usuario
/// dejó la fuente completa en la carpeta de configuración, esa familia usa la
/// completa en lugar de la reducida.
pub fn install(ctx: &Context, paths: &Paths) {
    let mut fonts = fastframe_fonts::FontSetup::default().definitions();
    let rendering = fastframe_text::detect();
    rendering.apply_to(&mut fonts);
    fonts.font_data.insert("symbols-ui".to_owned(), Arc::new(FontData::from_static(SYMBOLS_SUBSET)));
    // Justo detrás de la fuente principal de cada familia (también las de cada
    // peso de Inter, que usan los botones): las de respaldo del sistema pintan
    // los códigos privados como cajas con números.
    for family in fonts.families.values_mut() {
        family.insert(family.len().min(1), "symbols-ui".to_owned());
    }
    let full = std::fs::read(paths.symbols_font_file()).ok().filter(|bytes| bytes.len() > 1024);
    let bytes = full.map_or_else(|| FontData::from_static(SYMBOLS_SUBSET), FontData::from_owned);
    fonts.font_data.insert("symbols".to_owned(), Arc::new(bytes));
    fonts.families.insert(crate::symbols::family(), vec!["symbols".to_owned()]);
    ctx.set_fonts(fonts);
    ctx.all_styles_mut(|style| rendering.apply_to_visuals(&mut style.visuals));
    set_look(ctx, Look::fastframe().with_theme(Theme::violet()));
}

/// Aplica la apariencia elegida.
pub fn apply(ctx: &Context, choice: ThemeChoice) {
    ctx.set_theme(match choice {
        ThemeChoice::System => egui::ThemePreference::System,
        ThemeChoice::Light => egui::ThemePreference::Light,
        ThemeChoice::Dark => egui::ThemePreference::Dark,
    });
}

/// Colores de Flow que no vienen del tema de fastframe.
#[derive(Clone, Copy, Debug)]
pub struct Palette {
    /// Ingresos.
    pub income: Color32,
    /// Gastos.
    pub expense: Color32,
    /// Fondo de las tarjetas.
    pub card: Color32,
    /// Borde de las tarjetas.
    pub border: Color32,
    /// Texto atenuado.
    pub muted: Color32,
    /// Texto normal.
    pub text: Color32,
    /// Color de marca.
    pub brand: Color32,
    /// Fondo de la barra lateral.
    pub sidebar: Color32,
    /// Fondo de la ventana.
    pub background: Color32,
    /// Fondo suave (chips, relleno de barras).
    pub soft: Color32,
}

/// La paleta para el aspecto actual.
pub fn palette(ctx: &Context) -> Palette {
    let t = tokens(ctx);
    let dark = t.dark;
    Palette {
        income: if dark { Color32::from_rgb(0x32, 0xCC, 0x70) } else { Color32::from_rgb(0x15, 0x80, 0x3D) },
        expense: if dark { Color32::from_rgb(0xFF, 0x40, 0x40) } else { Color32::from_rgb(0xC4, 0x25, 0x25) },
        card: if dark { lift(t.background, 10) } else { Color32::WHITE },
        border: t.border,
        muted: t.muted_foreground,
        text: t.foreground,
        brand: if dark { Color32::from_rgb(0xF2, 0xC0, 0xFF) } else { Color32::from_rgb(0x86, 0x00, 0xA5) },
        sidebar: t.sidebar.background,
        background: t.background,
        soft: t.muted,
    }
}

/// El color del texto sobre el color de marca (oscuro si la marca es clara).
pub fn on_brand(pal: &Palette) -> Color32 {
    let b = pal.brand;
    let luma = 0.299 * f32::from(b.r()) + 0.587 * f32::from(b.g()) + 0.114 * f32::from(b.b());
    if luma > 150.0 { Color32::from_rgb(0x2A, 0x00, 0x33) } else { Color32::WHITE }
}

fn lift(color: Color32, amount: u8) -> Color32 {
    Color32::from_rgb(
        color.r().saturating_add(amount),
        color.g().saturating_add(amount),
        color.b().saturating_add(amount),
    )
}

/// Los colores de entidad de la app (misma paleta y mismo hash).
const ENTITY_COLORS: [u32; 12] = [
    0x8E44AD, 0x2E86DE, 0x16A085, 0xE67E22, 0xD35400, 0xC0392B, 0x27AE60, 0x2C3E50, 0xF39C12, 0x8E7CC3,
    0x1ABC9C, 0xE84393,
];

/// El color estable de una cuenta o categoría a partir de su uuid.
pub fn entity_color(uuid: Option<&str>) -> Color32 {
    let Some(uuid) = uuid else { return Color32::from_rgb(0x8A, 0x8A, 0x8A) };
    let mut hash: u32 = 0;
    for unit in uuid.encode_utf16() {
        hash = hash.wrapping_mul(31).wrapping_add(u32::from(unit)) & 0x7fff_ffff;
    }
    let rgb = ENTITY_COLORS[(hash % ENTITY_COLORS.len() as u32) as usize];
    Color32::from_rgb((rgb >> 16) as u8, (rgb >> 8) as u8, rgb as u8)
}

/// El icono de una entidad según su `iconCode`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Glyph {
    /// Un símbolo de Material.
    Symbol(char),
    /// Un emoji u otro texto.
    Emoji(String),
    /// Ninguno.
    None,
}

/// Interpreta un `iconCode` (`IconFlowIcon:…,<hex>` o `CharacterFlowIcon:<emoji>`).
pub fn parse_icon(code: &str) -> Glyph {
    if let Some(rest) = code.strip_prefix("IconFlowIcon:") {
        let hex = rest.rsplit(',').next().unwrap_or("");
        if let Some(c) = u32::from_str_radix(hex.trim(), 16).ok().and_then(char::from_u32) {
            return Glyph::Symbol(c);
        }
    } else if let Some(rest) = code.strip_prefix("CharacterFlowIcon:")
        && !rest.is_empty()
    {
        return Glyph::Emoji(rest.to_owned());
    }
    Glyph::None
}

/// Dibuja un avatar redondo con el icono de la entidad (o su inicial si la
/// fuente no tiene el glifo).
pub fn avatar(ui: &mut Ui, size: f32, icon_code: &str, uuid: Option<&str>, name: &str) {
    let (rect, _) = ui.allocate_exact_size(egui::vec2(size, size), egui::Sense::hover());
    paint_avatar(ui, rect, icon_code, uuid, name);
}

/// Dibuja un avatar en `rect`.
pub fn paint_avatar(ui: &Ui, rect: egui::Rect, icon_code: &str, uuid: Option<&str>, name: &str) {
    let color = entity_color(uuid);
    let painter = ui.painter();
    painter.circle_filled(rect.center(), rect.width() / 2.0, color.gamma_multiply(0.18));
    let font_size = rect.width() * 0.52;
    let initial = || name.chars().next().map_or_else(|| "?".to_owned(), |c| c.to_uppercase().to_string());
    let glyph = parse_icon(icon_code);
    let symbol_ok = matches!(&glyph, Glyph::Symbol(c) if has_glyph(ui.ctx(), *c));
    let text = match &glyph {
        Glyph::Symbol(c) if symbol_ok => c.to_string(),
        Glyph::Emoji(e) => e.clone(),
        _ => initial(),
    };
    let font = if matches!(glyph, Glyph::Symbol(_)) && symbol_ok {
        crate::symbols::font(font_size)
    } else {
        FontId::proportional(font_size)
    };
    painter.text(rect.center(), egui::Align2::CENTER_CENTER, text, font, color);
}

/// Si la fuente de símbolos tiene un glifo.
pub fn has_glyph(ctx: &Context, c: char) -> bool {
    ctx.fonts_mut(|fonts| fonts.has_glyph(&crate::symbols::font(14.0), c))
}

/// El logotipo, decodificado una vez y guardado como textura.
pub fn logo(ctx: &Context) -> Option<egui::TextureHandle> {
    let id = egui::Id::unique("flow-logo");
    if let Some(texture) = ctx.data(|data| data.get_temp::<egui::TextureHandle>(id)) {
        return Some(texture);
    }
    let image = decode_logo()?;
    let texture = ctx.load_texture("flow-logo", image, egui::TextureOptions::LINEAR);
    ctx.data_mut(|data| data.insert_temp(id, texture.clone()));
    Some(texture)
}

fn decode_logo() -> Option<egui::ColorImage> {
    let rgba = image::load_from_memory(LOGO_PNG).ok()?.to_rgba8();
    let size = [rgba.width() as usize, rgba.height() as usize];
    Some(egui::ColorImage::from_rgba_unmultiplied(size, rgba.as_raw()))
}

/// El icono de la ventana.
pub fn window_icon() -> Option<egui::IconData> {
    let rgba = image::load_from_memory(LOGO_PNG).ok()?.to_rgba8();
    Some(egui::IconData { width: rgba.width(), height: rgba.height(), rgba: rgba.into_raw() })
}

pub const LOGO_PNG: &[u8] = include_bytes!("../assets/flow.png");

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn icon_codes_parse() {
        assert_eq!(
            parse_icon("IconFlowIcon:MaterialSymbolsRounded,material_symbols_icons_flow,e850"),
            Glyph::Symbol('\u{e850}')
        );
        assert_eq!(parse_icon("CharacterFlowIcon:🍕"), Glyph::Emoji("🍕".into()));
        assert_eq!(parse_icon(""), Glyph::None);
    }

    #[test]
    fn entity_colors_are_stable_and_grey_without_uuid() {
        assert_eq!(entity_color(None), Color32::from_rgb(0x8A, 0x8A, 0x8A));
        assert_eq!(entity_color(Some("abc")), entity_color(Some("abc")));
        // "a" = 97 -> 97 % 12 = 1 -> 2E86DE
        assert_eq!(entity_color(Some("a")), Color32::from_rgb(0x2E, 0x86, 0xDE));
    }
}
