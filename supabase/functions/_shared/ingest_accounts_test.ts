// Run with: npx deno test supabase/functions/_shared/ingest_accounts_test.ts
// (Deno: ingest.ts loads supabase-js.)
import { assertEquals } from "jsr:@std/assert@1";

import {
  accountContextFor,
  type EntityRow,
  type IngestSettings,
  resolveAccount,
} from "./ingest.ts";

const accounts: EntityRow[] = [
  { uuid: "nu", data: { name: "Nubank", currency: "COP", sortOrder: 0 } },
  { uuid: "pp", data: { name: "People Pass", currency: "COP", sortOrder: 1 } },
  { uuid: "rc", data: { name: "RappiCard", currency: "COP", sortOrder: 2 } },
  { uuid: "hapi", data: { name: "Hapi", currency: "USD", sortOrder: 3 } },
];

const settings: IngestSettings = {
  default_account_uuid: "nu",
  mark_pending: true,
  dedupe_window_hours: 48,
  merchant_rules: [],
  card_accounts: {
    "1854": "RappiCard",
    "paycash.com.co": "People Pass",
  },
};

Deno.test("the card's last digits pick the account", () => {
  const account = resolveAccount(accounts, settings, {
    source: "email",
    amount: 4960,
    card: "1854",
  });
  assertEquals(account?.uuid, "rc");
});

Deno.test("a sender in Card → account picks the account", () => {
  const account = resolveAccount(accounts, settings, {
    source: "email",
    amount: 184680,
    card: "0000",
    sender: "PayCash <notificaciones@paycash.com.co>",
  });
  assertEquals(account?.uuid, "pp");
});

Deno.test("digits never match a sender; unknown mail falls back", () => {
  const account = resolveAccount(accounts, {
    ...settings,
    card_accounts: { "1854": "RappiCard" },
  }, {
    source: "email",
    amount: 10,
    sender: "Banco 1854 <x@banco.co>",
  });
  assertEquals(account?.uuid, "nu");
});

Deno.test("account context for the AI: names, hints, main currency", () => {
  const context = accountContextFor(accounts, settings);
  assertEquals(context?.mainCurrency, "COP");
  assertEquals(context?.accounts.length, 4);
  assertEquals(context?.hints, [
    { match: "1854", account: "RappiCard" },
    { match: "paycash.com.co", account: "People Pass" },
  ]);
});
