//! Cuentas y categorías sugeridas, iconos y monedas
//! (`lib/web/presets.dart`; mismos uuids que la configuración inicial de la app,
//! para que elegirlas en ambos lados no las duplique).

/// El `iconCode` de la app para un glifo de Material Symbols (redondeado).
pub fn glyph_icon_code(code_point: u32) -> String {
    format!("IconFlowIcon:MaterialSymbolsRounded,material_symbols_icons_flow,{code_point:x}")
}

/// El `iconCode` de la app para un emoji (el primer carácter de `emoji`).
pub fn emoji_icon_code(emoji: &str) -> Option<String> {
    emoji.chars().next().map(|c| format!("CharacterFlowIcon:{c}"))
}

/// Una cuenta sugerida.
#[derive(Clone, Copy, Debug)]
pub struct AccountPreset {
    /// Identificador compartido con la app.
    pub uuid: &'static str,
    /// Nombre en español.
    pub es: &'static str,
    /// Nombre en inglés.
    pub en: &'static str,
    /// Glifo de Material Symbols.
    pub icon: u32,
    /// Se excluye del patrimonio total.
    pub exclude_from_total: bool,
}

/// Una categoría sugerida.
#[derive(Clone, Copy, Debug)]
pub struct CategoryPreset {
    /// Identificador compartido con la app.
    pub uuid: &'static str,
    /// Nombre en español.
    pub es: &'static str,
    /// Nombre en inglés.
    pub en: &'static str,
    /// Glifo de Material Symbols.
    pub icon: u32,
}

impl AccountPreset {
    /// Nombre en el idioma dado.
    pub fn name(&self, lang: crate::i18n::Lang) -> &'static str {
        if lang == crate::i18n::Lang::Es { self.es } else { self.en }
    }
}

impl CategoryPreset {
    /// Nombre en el idioma dado.
    pub fn name(&self, lang: crate::i18n::Lang) -> &'static str {
        if lang == crate::i18n::Lang::Es { self.es } else { self.en }
    }
}

/// `lib/data/setup/default_accounts.dart`
pub const ACCOUNT_PRESETS: &[AccountPreset] = &[
    AccountPreset {
        uuid: "864df1dc-fe59-47e0-8423-98d8f86453b6",
        es: "Principal",
        en: "Main",
        icon: 0xe8a1,
        exclude_from_total: false,
    },
    AccountPreset {
        uuid: "d7ef9672-256b-4097-a55a-27a58c6f5ba5",
        es: "Efectivo",
        en: "Cash",
        icon: 0xef63,
        exclude_from_total: false,
    },
    AccountPreset {
        uuid: "c04e1cdd-842f-48c1-9c6c-d07fb2b09193",
        es: "Ahorros",
        en: "Savings",
        icon: 0xe2eb,
        exclude_from_total: true,
    },
];

/// `lib/data/setup/default_categories.dart`
pub const CATEGORY_PRESETS: &[CategoryPreset] = &[
    CategoryPreset {
        uuid: "f38b4e03-2ce6-4605-aeb9-a5e5fa6d01f5",
        es: "Comer fuera",
        en: "Eating out",
        icon: 0xe56c,
    },
    CategoryPreset {
        uuid: "9ee43092-34bb-4647-ba43-59b23ba69afe",
        es: "Compra",
        en: "Groceries",
        icon: 0xef97,
    },
    CategoryPreset {
        uuid: "fea4be2c-96cd-4844-a953-022a966985ee",
        es: "Bebidas",
        en: "Drinks & Beverages",
        icon: 0xeb44,
    },
    CategoryPreset {
        uuid: "dd3aacb3-35a9-4b04-b1f3-9fb3f58f1332",
        es: "Educación",
        en: "Education",
        icon: 0xe80c,
    },
    CategoryPreset { uuid: "39bfdc73-4cba-4980-ba0d-c200f903cc97", es: "Salud", en: "Health", icon: 0xe1d5 },
    CategoryPreset {
        uuid: "1a67735a-561a-48c0-bf86-f19dab4b95b5",
        es: "Transporte",
        en: "Transport",
        icon: 0xe570,
    },
    CategoryPreset { uuid: "92e5e684-0bbf-4456-b731-2ad945d5773b", es: "Gasolina", en: "Gas", icon: 0xe546 },
    CategoryPreset {
        uuid: "c04b893b-bea8-4df3-804c-8b14e3e65c6d",
        es: "Compras",
        en: "Shopping",
        icon: 0xe8cc,
    },
    CategoryPreset {
        uuid: "4c75d6c4-aed2-4f60-9d28-4b3ae55b4498",
        es: "Entretenimiento",
        en: "Entertainment",
        icon: 0xea26,
    },
    CategoryPreset {
        uuid: "9555eecf-7570-4118-89b0-e7343ece6572",
        es: "Suscripciones online",
        en: "Online subscriptions",
        icon: 0xe2be,
    },
    CategoryPreset { uuid: "e8cf1c76-cdf7-41e1-9343-923b86cd9ea2", es: "Regalos", en: "Gifts", icon: 0xef91 },
    CategoryPreset { uuid: "f442d114-b8c0-4f7e-befd-70844ad16fb4", es: "Alquiler", en: "Rent", icon: 0xf1b6 },
    CategoryPreset {
        uuid: "a535e3ac-2103-40d6-acb7-0c664eb3bf6e",
        es: "Suministros",
        en: "Utils",
        icon: 0xe224,
    },
    CategoryPreset {
        uuid: "4213e196-8974-41d4-8eb9-b4debf3118aa",
        es: "Impuestos",
        en: "Taxes",
        icon: 0xe84f,
    },
    CategoryPreset {
        uuid: "8bec1ea1-726f-4228-9d14-d210e86a9586",
        es: "Nómina",
        en: "Paycheck",
        icon: 0xf8ff,
    },
    CategoryPreset {
        uuid: "b2d86c68-ed70-46a1-b51c-40077324b99e",
        es: "Seguros",
        en: "Insurance",
        icon: 0xf0dc,
    },
    CategoryPreset {
        uuid: "2cc28276-fa02-4eb6-8eb0-fe1bfe88d78c",
        es: "Cuidado de mascotas",
        en: "Pet care",
        icon: 0xe91d,
    },
    CategoryPreset {
        uuid: "098fe2da-2db6-4308-a20c-2b22451b2563",
        es: "Cuidado de niños",
        en: "Child care",
        icon: 0xeb41,
    },
    CategoryPreset {
        uuid: "dc074312-1022-4474-8d39-192ba1822dd2",
        es: "Fitness",
        en: "Fitness",
        icon: 0xeb43,
    },
    CategoryPreset {
        uuid: "d113504d-8c79-411b-b09f-a14b34bdf307",
        es: "Dispositivos",
        en: "Gadgets",
        icon: 0xe337,
    },
    CategoryPreset {
        uuid: "0c3ea2b1-c90b-437d-a796-9eb02df5dc1a",
        es: "Servicios",
        en: "Services",
        icon: 0xf0e2,
    },
    CategoryPreset {
        uuid: "5466bcd6-df58-4555-a19e-f4f8f308e9ec",
        es: "Aperitivos",
        en: "Snacks",
        icon: 0xea53,
    },
    CategoryPreset {
        uuid: "deaa1e54-7507-47a3-ba3e-2cb6345494a6",
        es: "Papelería",
        en: "Stationery",
        icon: 0xf562,
    },
    CategoryPreset {
        uuid: "45220b1d-7575-4141-a810-87bb2d0721ce",
        es: "Higiene",
        en: "Hygiene",
        icon: 0xf21d,
    },
    CategoryPreset { uuid: "a91e03c8-ef94-4e7f-b82f-e97082a822d1", es: "Viajes", en: "Travel", icon: 0xe539 },
    CategoryPreset {
        uuid: "cd2a342e-c01d-46db-8897-980fe720e1fb",
        es: "Aficiones",
        en: "Hobby",
        icon: 0xea28,
    },
    CategoryPreset {
        uuid: "6fa81abb-5cfb-400b-8325-2f81adfa64d1",
        es: "Donaciones",
        en: "Donations",
        icon: 0xea70,
    },
    CategoryPreset {
        uuid: "e32462d9-9ade-4739-8acb-a437a69a4d5d",
        es: "Belleza",
        en: "Beauty",
        icon: 0xf86d,
    },
];

/// Iconos que se ofrecen al crear una cuenta.
pub const ACCOUNT_ICONS: &[u32] = &[
    0xe8a1, // credit_card_rounded
    0xe84f, // account_balance_rounded
    0xf8ff, // wallet_rounded
    0xef63, // payments_rounded
    0xe2eb, // savings_rounded
    0xe850, // account_balance_wallet_rounded
    0xea71, // contactless_rounded
    0xeb70, // currency_exchange_rounded
    0xe8e5, // trending_up_rounded
    0xe9b2, // home_rounded
    0xeff7, // directions_car_rounded
    0xe80c, // school_rounded
    0xe943, // work_rounded
    0xe8f6, // redeem_rounded
    0xead5, // diamond_rounded
    0xebc5, // currency_bitcoin_rounded
];

/// Iconos extra al crear una categoría (además de los de las categorías sugeridas).
pub const EXTRA_CATEGORY_ICONS: &[u32] = &[
    0xe54c, // local_mall_rounded
    0xf19e, // checkroom_rounded
    0xe684, // movie_rounded
    0xe405, // music_note_rounded
    0xe561, // restaurant_menu_rounded
    0xf2da, // phone_iphone_rounded
    0xe63e, // wifi_rounded
    0xea0b, // bolt_rounded
    0xe798, // water_drop_rounded
    0xe54f, // local_parking_rounded
    0xeff6, // directions_bus_rounded
    0xe559, // local_taxi_rounded
    0xf033, // medication_rounded
    0xeb4c, // spa_rounded
    0xea65, // celebration_rounded
    0xf05b, // sell_rounded
];

#[allow(dead_code)]
/// Monedas habituales primero en el selector; se puede escribir cualquier código ISO.
pub const COMMON_CURRENCIES: &[&str] = &[
    "EUR", "USD", "GBP", "MXN", "COP", "ARS", "CLP", "PEN", "BRL", "UYU", "BOB", "PYG", "VES", "DOP", "GTQ",
    "CRC", "HNL", "NIO", "PAB", "CAD", "CHF", "JPY", "CNY", "AUD", "SEK", "NOK", "DKK", "PLN", "CZK", "TRY",
    "INR", "KRW", "MNT",
];

/// Los iconos que ofrece el selector de categorías: los de las sugeridas y unos cuantos más.
pub fn category_icons() -> Vec<u32> {
    let mut icons: Vec<u32> = CATEGORY_PRESETS.iter().map(|p| p.icon).collect();
    icons.extend_from_slice(EXTRA_CATEGORY_ICONS);
    icons
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn icon_codes_match_the_app_format() {
        assert_eq!(
            glyph_icon_code(0xe8a1),
            "IconFlowIcon:MaterialSymbolsRounded,material_symbols_icons_flow,e8a1"
        );
        assert_eq!(emoji_icon_code("🍕x").as_deref(), Some("CharacterFlowIcon:🍕"));
        assert_eq!(emoji_icon_code(""), None);
    }

    #[test]
    fn presets_are_complete_and_unique() {
        assert_eq!(ACCOUNT_PRESETS.len(), 3);
        assert_eq!(CATEGORY_PRESETS.len(), 28);
        let mut uuids: Vec<_> =
            CATEGORY_PRESETS.iter().map(|p| p.uuid).chain(ACCOUNT_PRESETS.iter().map(|p| p.uuid)).collect();
        uuids.sort_unstable();
        uuids.dedup();
        assert_eq!(uuids.len(), 31);
        assert!(ACCOUNT_PRESETS[2].exclude_from_total);
    }
}
