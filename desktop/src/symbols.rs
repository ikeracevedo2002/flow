//! Glifos de Material Symbols (redondeado) para la interfaz, de la fuente reducida
//! `assets/MaterialSymbolsRounded-subset.ttf` (Apache-2.0, Google).
//!
//! Inter usa algunos códigos privados (U+E145…) para sus propios dibujos, así
//! que la fuente reducida repite cada glifo en el plano privado 15
//! (`U+F0000 + código`): las constantes de [`glyph`] usan esos códigos, que
//! pueden ir dentro de cualquier texto sin chocar con nada.
#![allow(dead_code)]

/// Los glifos de la interfaz.
pub mod glyph {
    /// `space_dashboard`
    pub const SPACE_DASHBOARD: char = '\u{fe66b}';
    /// `receipt_long`
    pub const RECEIPT_LONG: char = '\u{fef6e}';
    /// `account_balance_wallet`
    pub const ACCOUNT_BALANCE_WALLET: char = '\u{fe850}';
    /// `bolt`
    pub const BOLT: char = '\u{fea0b}';
    /// `add`
    pub const ADD: char = '\u{fe145}';
    /// `document_scanner`
    pub const DOCUMENT_SCANNER: char = '\u{fe5fa}';
    /// `keyboard`
    pub const KEYBOARD: char = '\u{fe312}';
    /// `password`
    pub const PASSWORD: char = '\u{ff042}';
    /// `logout`
    pub const LOGOUT: char = '\u{fe9ba}';
    /// `light_mode`
    pub const LIGHT_MODE: char = '\u{fe518}';
    /// `dark_mode`
    pub const DARK_MODE: char = '\u{fe51c}';
    /// `brightness_auto`
    pub const BRIGHTNESS_AUTO: char = '\u{fe1ab}';
    /// `delete_outline`
    pub const DELETE_OUTLINE: char = '\u{fe92e}';
    /// `edit`
    pub const EDIT: char = '\u{ff097}';
    /// `search`
    pub const SEARCH: char = '\u{fef7a}';
    /// `check`
    pub const CHECK: char = '\u{fe668}';
    /// `close`
    pub const CLOSE: char = '\u{fe5cd}';
    /// `trending_up`
    pub const TRENDING_UP: char = '\u{fe8e5}';
    /// `trending_down`
    pub const TRENDING_DOWN: char = '\u{fe8e3}';
    /// `north_east`
    pub const NORTH_EAST: char = '\u{ff1e1}';
    /// `south_east`
    pub const SOUTH_EAST: char = '\u{ff1e4}';
    /// `pending_actions`
    pub const PENDING_ACTIONS: char = '\u{ff1bb}';
    /// `refresh`
    pub const REFRESH: char = '\u{fe5d5}';
    /// `cloud_off`
    pub const CLOUD_OFF: char = '\u{fe2c1}';
    /// `content_copy`
    pub const CONTENT_COPY: char = '\u{fe14d}';
    /// `key`
    pub const KEY: char = '\u{fe73c}';
    /// `auto_awesome`
    pub const AUTO_AWESOME: char = '\u{fe65f}';
    /// `storefront`
    pub const STOREFRONT: char = '\u{fea12}';
    /// `credit_card`
    pub const CREDIT_CARD: char = '\u{fe8a1}';
    /// `check_circle`
    pub const CHECK_CIRCLE: char = '\u{ff0be}';
    /// `merge`
    pub const MERGE: char = '\u{feb98}';
    /// `do_not_disturb_on`
    pub const DO_NOT_DISTURB_ON: char = '\u{ff08f}';
    /// `error`
    pub const ERROR: char = '\u{ff8b6}';
    /// `download`
    pub const DOWNLOAD: char = '\u{ff090}';
    /// `expand_more`
    pub const EXPAND_MORE: char = '\u{fe5cf}';
    /// `filter_list`
    pub const FILTER_LIST: char = '\u{fe152}';
    /// `savings`
    pub const SAVINGS: char = '\u{fe2eb}';
    /// `account_balance`
    pub const ACCOUNT_BALANCE: char = '\u{fe84f}';
    /// `contactless`
    pub const CONTACTLESS: char = '\u{fea71}';
    /// `mail`
    pub const MAIL: char = '\u{fe159}';
    /// `settings`
    pub const SETTINGS: char = '\u{fe8b8}';
    /// `event`
    pub const EVENT: char = '\u{fe878}';
    /// `arrow_upward`
    pub const ARROW_UPWARD: char = '\u{fe5d8}';
    /// `arrow_downward`
    pub const ARROW_DOWNWARD: char = '\u{fe5db}';
    /// `cloud_done`
    pub const CLOUD_DONE: char = '\u{fe2bf}';
    /// `sync`
    pub const SYNC: char = '\u{fe627}';
    /// `info`
    pub const INFO: char = '\u{fe88e}';
    /// `visibility`
    pub const VISIBILITY: char = '\u{fe8f4}';
    /// `visibility_off`
    pub const VISIBILITY_OFF: char = '\u{fe8f5}';
    /// `chevron_right`
    pub const CHEVRON_RIGHT: char = '\u{fe5cc}';
    /// `category`
    pub const CATEGORY: char = '\u{fe72c}';
}

use egui::FontFamily;

/// El nombre de la familia que solo tiene Material Symbols (con los códigos
/// originales, los que guardan las categorías y cuentas).
pub const FAMILY: &str = "symbols";

/// La familia de Material Symbols.
pub fn family() -> FontFamily {
    FontFamily::Name(FAMILY.into())
}

/// El tipo de letra de los iconos de entidades, del tamaño dado.
pub fn font(size: f32) -> egui::FontId {
    egui::FontId::new(size, family())
}
