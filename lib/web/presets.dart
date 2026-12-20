import "package:flow/web/web_strings.dart";
import "package:flutter/widgets.dart";
import "package:material_symbols_icons_flow/symbols.dart";

/// The app's `iconCode` for a font icon (same format as `IconFlowIcon`).
String iconCodeOf(IconData icon) =>
    "IconFlowIcon:${icon.fontFamily},${icon.fontPackage},"
    "${icon.codePoint.toRadixString(16)}";

/// The app's `iconCode` for an emoji (same format as `CharacterFlowIcon`).
String emojiIconCode(String emoji) =>
    "CharacterFlowIcon:${emoji.characters.first}";

/// One of the app's suggested accounts. Same uuids as the app's setup, so
/// choosing them on both sides gives one account, not two.
class AccountPreset {
  final String uuid;
  final (String, String) names;
  final IconData icon;
  final bool excludeFromTotalBalance;

  const AccountPreset(
    this.uuid,
    this.names,
    this.icon, {
    this.excludeFromTotalBalance = false,
  });

  String get name => S.isSpanish ? names.$1 : names.$2;
}

/// One of the app's suggested categories (same uuids as the app's setup).
class CategoryPreset {
  final String uuid;
  final (String, String) names;
  final IconData icon;

  const CategoryPreset(this.uuid, this.names, this.icon);

  String get name => S.isSpanish ? names.$1 : names.$2;
}

/// lib/data/setup/default_accounts.dart
const List<AccountPreset> accountPresets = [
  AccountPreset("864df1dc-fe59-47e0-8423-98d8f86453b6", (
    "Principal",
    "Main",
  ), Symbols.credit_card_rounded),
  AccountPreset("d7ef9672-256b-4097-a55a-27a58c6f5ba5", (
    "Efectivo",
    "Cash",
  ), Symbols.payments_rounded),
  AccountPreset(
    "c04e1cdd-842f-48c1-9c6c-d07fb2b09193",
    ("Ahorros", "Savings"),
    Symbols.savings_rounded,
    excludeFromTotalBalance: true,
  ),
];

/// lib/data/setup/default_categories.dart
const List<CategoryPreset> categoryPresets = [
  CategoryPreset("f38b4e03-2ce6-4605-aeb9-a5e5fa6d01f5", (
    "Comer fuera",
    "Eating out",
  ), Symbols.restaurant_rounded),
  CategoryPreset("9ee43092-34bb-4647-ba43-59b23ba69afe", (
    "Compra",
    "Groceries",
  ), Symbols.grocery_rounded),
  CategoryPreset("fea4be2c-96cd-4844-a953-022a966985ee", (
    "Bebidas",
    "Drinks & Beverages",
  ), Symbols.local_cafe_rounded),
  CategoryPreset("dd3aacb3-35a9-4b04-b1f3-9fb3f58f1332", (
    "Educación",
    "Education",
  ), Symbols.school_rounded),
  CategoryPreset("39bfdc73-4cba-4980-ba0d-c200f903cc97", (
    "Salud",
    "Health",
  ), Symbols.health_and_safety_rounded),
  CategoryPreset("1a67735a-561a-48c0-bf86-f19dab4b95b5", (
    "Transporte",
    "Transport",
  ), Symbols.train_rounded),
  CategoryPreset("92e5e684-0bbf-4456-b731-2ad945d5773b", (
    "Gasolina",
    "Gas",
  ), Symbols.local_gas_station_rounded),
  CategoryPreset("c04b893b-bea8-4df3-804c-8b14e3e65c6d", (
    "Compras",
    "Shopping",
  ), Symbols.shopping_cart_rounded),
  CategoryPreset("4c75d6c4-aed2-4f60-9d28-4b3ae55b4498", (
    "Entretenimiento",
    "Entertainment",
  ), Symbols.sports_basketball_rounded),
  CategoryPreset("9555eecf-7570-4118-89b0-e7343ece6572", (
    "Suscripciones online",
    "Online subscriptions",
  ), Symbols.cloud_circle_rounded),
  CategoryPreset(
    "e8cf1c76-cdf7-41e1-9343-923b86cd9ea2",
    ("Regalos", "Gifts"),
    Symbols.featured_seasonal_and_gifts_rounded,
  ),
  CategoryPreset("f442d114-b8c0-4f7e-befd-70844ad16fb4", (
    "Alquiler",
    "Rent",
  ), Symbols.request_quote_rounded),
  CategoryPreset("a535e3ac-2103-40d6-acb7-0c664eb3bf6e", (
    "Suministros",
    "Utils",
  ), Symbols.valve_rounded),
  CategoryPreset("4213e196-8974-41d4-8eb9-b4debf3118aa", (
    "Impuestos",
    "Taxes",
  ), Symbols.account_balance_rounded),
  CategoryPreset("8bec1ea1-726f-4228-9d14-d210e86a9586", (
    "Nómina",
    "Paycheck",
  ), Symbols.wallet_rounded),
  CategoryPreset("b2d86c68-ed70-46a1-b51c-40077324b99e", (
    "Seguros",
    "Insurance",
  ), Symbols.privacy_tip_rounded),
  CategoryPreset("2cc28276-fa02-4eb6-8eb0-fe1bfe88d78c", (
    "Cuidado de mascotas",
    "Pet care",
  ), Symbols.pets_rounded),
  CategoryPreset("098fe2da-2db6-4308-a20c-2b22451b2563", (
    "Cuidado de niños",
    "Child care",
  ), Symbols.child_care_rounded),
  CategoryPreset("dc074312-1022-4474-8d39-192ba1822dd2", (
    "Fitness",
    "Fitness",
  ), Symbols.fitness_center_rounded),
  CategoryPreset("d113504d-8c79-411b-b09f-a14b34bdf307", (
    "Dispositivos",
    "Gadgets",
  ), Symbols.devices_other_rounded),
  CategoryPreset("0c3ea2b1-c90b-437d-a796-9eb02df5dc1a", (
    "Servicios",
    "Services",
  ), Symbols.support_agent_rounded),
  CategoryPreset("5466bcd6-df58-4555-a19e-f4f8f308e9ec", (
    "Aperitivos",
    "Snacks",
  ), Symbols.bakery_dining_rounded),
  CategoryPreset("deaa1e54-7507-47a3-ba3e-2cb6345494a6", (
    "Papelería",
    "Stationery",
  ), Symbols.note_stack_rounded),
  CategoryPreset("45220b1d-7575-4141-a810-87bb2d0721ce", (
    "Higiene",
    "Hygiene",
  ), Symbols.sanitizer_rounded),
  CategoryPreset("a91e03c8-ef94-4e7f-b82f-e97082a822d1", (
    "Viajes",
    "Travel",
  ), Symbols.flight_rounded),
  CategoryPreset("cd2a342e-c01d-46db-8897-980fe720e1fb", (
    "Aficiones",
    "Hobby",
  ), Symbols.sports_esports_rounded),
  CategoryPreset("6fa81abb-5cfb-400b-8325-2f81adfa64d1", (
    "Donaciones",
    "Donations",
  ), Symbols.volunteer_activism_rounded),
  CategoryPreset("e32462d9-9ade-4739-8acb-a437a69a4d5d", (
    "Belleza",
    "Beauty",
  ), Symbols.self_care_rounded),
];

/// Emojis offered when creating an account.
const List<String> accountEmojis = [
  "💳",
  "🏦",
  "💵",
  "🐷",
  "📱",
  "💜",
  "🏠",
  "🚗",
  "🏍️",
  "📈",
  "✈️",
  "🎓",
];

/// Emojis offered when creating a category.
const List<String> categoryEmojis = [
  "🛒",
  "🍔",
  "☕",
  "🚕",
  "⛽",
  "🏠",
  "💡",
  "📺",
  "💊",
  "🎁",
  "👕",
  "🎮",
  "✈️",
  "🐶",
  "📚",
  "💼",
  "📈",
  "🎉",
];

/// Icons offered when creating an account.
const List<IconData> accountIcons = [
  Symbols.credit_card_rounded,
  Symbols.account_balance_rounded,
  Symbols.wallet_rounded,
  Symbols.payments_rounded,
  Symbols.savings_rounded,
  Symbols.account_balance_wallet_rounded,
  Symbols.contactless_rounded,
  Symbols.currency_exchange_rounded,
  Symbols.trending_up_rounded,
  Symbols.home_rounded,
  Symbols.directions_car_rounded,
  Symbols.school_rounded,
  Symbols.work_rounded,
  Symbols.redeem_rounded,
  Symbols.diamond_rounded,
  Symbols.currency_bitcoin_rounded,
];

/// Icons offered when creating a category: the presets' plus a few more.
final List<IconData> categoryIcons = [
  for (final CategoryPreset preset in categoryPresets) preset.icon,
  Symbols.local_mall_rounded,
  Symbols.checkroom_rounded,
  Symbols.movie_rounded,
  Symbols.music_note_rounded,
  Symbols.restaurant_menu_rounded,
  Symbols.phone_iphone_rounded,
  Symbols.wifi_rounded,
  Symbols.bolt_rounded,
  Symbols.water_drop_rounded,
  Symbols.local_parking_rounded,
  Symbols.directions_bus_rounded,
  Symbols.local_taxi_rounded,
  Symbols.medication_rounded,
  Symbols.spa_rounded,
  Symbols.celebration_rounded,
  Symbols.sell_rounded,
];

/// Common currencies first in the picker; any ISO code can be typed.
const List<String> commonCurrencies = [
  "EUR",
  "USD",
  "GBP",
  "MXN",
  "COP",
  "ARS",
  "CLP",
  "PEN",
  "BRL",
  "UYU",
  "BOB",
  "PYG",
  "VES",
  "DOP",
  "GTQ",
  "CRC",
  "HNL",
  "NIO",
  "PAB",
  "CAD",
  "CHF",
  "JPY",
  "CNY",
  "AUD",
  "SEK",
  "NOK",
  "DKK",
  "PLN",
  "CZK",
  "TRY",
  "INR",
  "KRW",
  "MNT",
];
