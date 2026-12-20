// Run with: npx deno test supabase/functions/_shared/mcp_test.ts
// (Deno, not Node: mcp.ts imports ingest.ts, which loads supabase-js.)
import { assert, assertEquals, assertMatch } from "jsr:@std/assert@1";

import type { EntityRow, Json, TokenScope } from "./ingest.ts";
import { type FlowRepo, handleRpc, TOOLS } from "./mcp.ts";
import type { YieldInfo } from "./yields.ts";

const NOW = new Date("2026-12-20T10:00:00Z");

function memoryRepo(seed: Record<string, EntityRow[]>) {
  const tables: Record<string, EntityRow[]> = {
    account: [],
    category: [],
    transaction: [],
    ...structuredClone(seed),
  };
  const yields: YieldInfo[] = [];
  const reconciled: unknown[][] = [];
  const repo: FlowRepo = {
    entities: (type) => Promise.resolve(structuredClone(tables[type])),
    settings: () =>
      Promise.resolve({
        default_account_uuid: null,
        mark_pending: true,
        dedupe_window_hours: 48,
        merchant_rules: [],
        card_accounts: {},
      }),
    insert(type, uuid, data) {
      tables[type].push({ uuid, data });
      return Promise.resolve();
    },
    update(type, uuid, data) {
      const row = tables[type].find((r) => r.uuid === uuid);
      if (!row) return Promise.reject(new Error("missing"));
      row.data = data;
      return Promise.resolve();
    },
    yields: () => Promise.resolve(structuredClone(yields)),
    saveYield(accountUuid, changes) {
      let y = yields.find((y) => y.accountUuid === accountUuid);
      if (!y) {
        y = {
          accountUuid,
          enabled: true,
          emailKeywords: [],
          annualRate: null,
          rateSince: null,
          rateSource: null,
        };
        yields.push(y);
      }
      if (changes.emailKeywords) y.emailKeywords = changes.emailKeywords;
      if (changes.enabled !== undefined) y.enabled = changes.enabled;
      if (changes.annualRate !== undefined) {
        y.annualRate = changes.annualRate;
        y.rateSince = changes.effectiveFrom ?? "2026-12-20";
        y.rateSource = "mcp";
      }
      return Promise.resolve();
    },
    reconcile(accountUuid, balance, asInterest) {
      reconciled.push([accountUuid, balance, asInterest]);
      return Promise.resolve({ difference: 10, recorded_as: "interest" });
    },
  };
  return { repo, tables, reconciled };
}

const tx = (uuid: string, data: Json): EntityRow => ({
  uuid,
  data: {
    uuid,
    isDeleted: false,
    isPending: false,
    currency: "EUR",
    accountUuid: "acc-1",
    categoryUuid: null,
    ...data,
  },
});

const seed = () => ({
  account: [
    { uuid: "acc-1", data: { name: "BBVA", currency: "EUR", sortOrder: 0 } },
    { uuid: "acc-2", data: { name: "Revolut", currency: "USD", sortOrder: 1 } },
  ],
  category: [
    { uuid: "cat-food", data: { name: "Comida" } },
    { uuid: "cat-rent", data: { name: "Alquiler" } },
  ],
  transaction: [
    tx("t1", {
      title: "Mercadona",
      amount: -42.5,
      categoryUuid: "cat-food",
      transactionDate: "2026-12-03T18:00:00Z",
    }),
    tx("t2", {
      title: "Nómina",
      amount: 2000,
      transactionDate: "2026-12-01T09:00:00Z",
    }),
    tx("t3", {
      title: "Alquiler diciembre",
      amount: -800,
      categoryUuid: "cat-rent",
      transactionDate: "2026-12-02T09:00:00Z",
    }),
    tx("t4", {
      title: "Café pendiente",
      amount: -3,
      isPending: true,
      categoryUuid: "cat-food",
      transactionDate: "2026-12-19T09:00:00Z",
    }),
    tx("t5", {
      title: "Old",
      amount: -10,
      transactionDate: "2026-11-15T09:00:00Z",
    }),
    tx("t6", {
      title: "Deleted",
      amount: -99,
      isDeleted: true,
      transactionDate: "2026-12-05T09:00:00Z",
    }),
    tx("t7", {
      title: "Amazon",
      amount: -20,
      currency: "USD",
      accountUuid: "acc-2",
      transactionDate: "2026-12-10T09:00:00Z",
    }),
  ],
});

const ALL: TokenScope[] = ["mcp:read", "mcp:write"];

async function call(
  repo: FlowRepo,
  name: string,
  args: Json = {},
  scopes: TokenScope[] = ALL,
) {
  const answer = await handleRpc(
    {
      jsonrpc: "2.0",
      id: 1,
      method: "tools/call",
      params: { name, arguments: args },
    },
    { repo, scopes, now: () => NOW },
  );
  return (answer as { result: Json }).result as {
    isError?: boolean;
    structuredContent: Json;
    content: { text: string }[];
  };
}

Deno.test("initialize negotiates the protocol version", async () => {
  const { repo } = memoryRepo({});
  const answer = await handleRpc(
    {
      jsonrpc: "2.0",
      id: 0,
      method: "initialize",
      params: { protocolVersion: "2025-03-26" },
    },
    { repo, scopes: ALL },
  ) as { result: Json };
  assertEquals(answer.result.protocolVersion, "2025-03-26");
  assertEquals((answer.result.serverInfo as Json).name, "flow");

  const unknown = await handleRpc(
    {
      jsonrpc: "2.0",
      id: 0,
      method: "initialize",
      params: { protocolVersion: "1999-01-01" },
    },
    { repo, scopes: ALL },
  ) as { result: Json };
  assertEquals(unknown.result.protocolVersion, "2025-06-18");
});

Deno.test("notifications get no answer, unknown methods an error", async () => {
  const { repo } = memoryRepo({});
  const context = { repo, scopes: ALL };
  assertEquals(
    await handleRpc(
      { jsonrpc: "2.0", method: "notifications/initialized" },
      context,
    ),
    null,
  );
  const answer = await handleRpc(
    { jsonrpc: "2.0", id: 3, method: "resources/list" },
    context,
  ) as { error: Json };
  assertEquals(answer.error.code, -32601);
  const bad = await handleRpc({ hello: 1 }, context) as { error: Json };
  assertEquals(bad.error.code, -32600);
});

Deno.test("read-only tokens only see and run read tools", async () => {
  const { repo, tables } = memoryRepo(seed());
  const list = await handleRpc(
    { jsonrpc: "2.0", id: 1, method: "tools/list" },
    { repo, scopes: ["mcp:read"] },
  ) as { result: { tools: { name: string }[] } };
  const names = list.result.tools.map((t) => t.name);
  assert(names.includes("search_transactions"));
  assert(!names.includes("create_transaction"));

  const refused = await call(
    repo,
    "create_transaction",
    { title: "x", amount: 1 },
    ["mcp:read"],
  );
  assert(refused.isError);
  assertMatch(refused.content[0].text, /read-only/);
  assertEquals(tables.transaction.length, 7);

  const all = await handleRpc(
    { jsonrpc: "2.0", id: 1, method: "tools/list" },
    { repo, scopes: ALL },
  ) as { result: { tools: unknown[] } };
  assertEquals(all.result.tools.length, TOOLS.length);
});

Deno.test("list_accounts adds up confirmed transactions", async () => {
  const { repo } = memoryRepo(seed());
  const { structuredContent } = await call(repo, "list_accounts");
  const accounts = structuredContent.accounts as Json[];
  assertEquals(accounts.map((a) => a.name), ["BBVA", "Revolut"]);
  // -42.5 + 2000 - 800 - 10 (pending -3 and deleted -99 left out)
  assertEquals(accounts[0].balance, 1147.5);
  assertEquals(accounts[1].balance, -20);
});

Deno.test("search_transactions filters and resolves names", async () => {
  const { repo } = memoryRepo(seed());
  const food = await call(repo, "search_transactions", { query: "comida" });
  assertEquals(
    (food.structuredContent.transactions as Json[]).map((t) => t.uuid),
    ["t4", "t1"],
  );

  const accented = await call(repo, "search_transactions", { query: "nomina" });
  const [nomina] = accented.structuredContent.transactions as Json[];
  assertEquals(nomina.account, "BBVA");
  assertEquals(nomina.category, null);

  const december = await call(repo, "search_transactions", {
    from: "2026-12-01",
    to: "2026-12-03",
    type: "expense",
  });
  assertEquals(
    (december.structuredContent.transactions as Json[]).map((t) => t.uuid),
    ["t1", "t3"],
  );

  const pending = await call(repo, "search_transactions", {
    pending_only: true,
  });
  assertEquals(pending.structuredContent.total_matches, 1);

  const unknown = await call(repo, "search_transactions", { account: "ING" });
  assert(unknown.isError);
  assertMatch(unknown.content[0].text, /BBVA, Revolut/);
});

Deno.test("spending_summary defaults to this month, per currency", async () => {
  const { repo } = memoryRepo(seed());
  const { structuredContent } = await call(repo, "spending_summary");
  assertEquals(structuredContent.from, "2026-12-01");
  const [eur, usd] = structuredContent.currencies as Json[];
  assertEquals(eur.currency, "EUR");
  assertEquals(eur.income, 2000);
  assertEquals(eur.spending, 845.5);
  assertEquals(eur.net, 1154.5);
  assertEquals(
    (eur.groups as Json[]).map((g) => [g.name, g.spending]),
    [["Alquiler", 800], ["Comida", 45.5], ["(no category)", 0]],
  );
  assertEquals(usd.spending, 20);

  const byMonth = await call(repo, "spending_summary", {
    from: "2026-11-01",
    to: "2026-12-31",
    group_by: "month",
    include_pending: false,
  });
  const months = (byMonth.structuredContent.currencies as Json[])[0]
    .groups as Json[];
  assertEquals(months.map((m) => [m.name, m.spending]), [
    ["2026-11", 10],
    ["2026-12", 842.5],
  ]);
});

Deno.test("create_transaction writes the app's JSON", async () => {
  const { repo, tables } = memoryRepo(seed());
  const result = await call(repo, "create_transaction", {
    title: "Cena",
    amount: 35.456,
    category: "comida",
    date: "2026-12-18",
    notes: "con amigos",
  });
  assert(!result.isError, result.content[0].text);
  const row = tables.transaction.at(-1)!;
  assertEquals(row.data.amount, -35.46);
  assertEquals(row.data.currency, "EUR");
  assertEquals(row.data.accountUuid, "acc-1");
  assertEquals(row.data.categoryUuid, "cat-food");
  assertEquals(row.data.transactionDate, "2026-12-18T12:00:00.000Z");
  assertEquals(row.data.description, "con amigos");
  assertEquals(row.data.extraTags, ["flow:mcp"]);
  assertEquals(row.data.uuid, row.uuid);

  const income = await call(repo, "create_transaction", {
    title: "Venta",
    amount: 50,
    type: "income",
    account: "Revolut",
  });
  assertEquals((income.structuredContent.created as Json).amount, 50);
  assertEquals((income.structuredContent.created as Json).currency, "USD");

  const empty = memoryRepo({});
  const noAccounts = await call(empty.repo, "create_transaction", {
    title: "x",
    amount: 1,
  });
  assert(noAccounts.isError);
});

Deno.test("update, confirm and delete transactions", async () => {
  const { repo, tables } = memoryRepo(seed());
  const find = (uuid: string) =>
    tables.transaction.find((t) => t.uuid === uuid)!;

  await call(repo, "update_transaction", {
    uuid: "t1",
    amount: 40,
    category: "",
    title: "Mercadona Centro",
  });
  assertEquals(find("t1").data.amount, -40);
  assertEquals(find("t1").data.categoryUuid, null);
  assertEquals(find("t1").data.title, "Mercadona Centro");

  const wrongCurrency = await call(repo, "update_transaction", {
    uuid: "t1",
    account: "Revolut",
  });
  assert(wrongCurrency.isError);

  const confirmed = await call(repo, "confirm_transactions", {
    uuids: ["t4", "t1", "nope"],
  });
  assertEquals(confirmed.structuredContent.confirmed, ["t4"]);
  assertEquals(find("t4").data.isPending, false);

  await call(repo, "delete_transaction", { uuid: "t3" });
  assertEquals(find("t3").data.isDeleted, true);
  assertEquals(find("t3").data.deletedDate, NOW.toISOString());
  const search = await call(repo, "search_transactions", { query: "alquiler" });
  assertEquals(search.structuredContent.total_matches, 0);
});

Deno.test("create_category reuses names and keeps one emoji", async () => {
  const { repo, tables } = memoryRepo(seed());
  const existing = await call(repo, "create_category", { name: "comida" });
  assertEquals((existing.structuredContent.existing as Json).uuid, "cat-food");

  await call(repo, "create_category", { name: "Mascotas", emoji: "🐾 dog" });
  const row = tables.category.at(-1)!;
  assertEquals(row.data.name, "Mascotas");
  assertEquals(row.data.iconCode, "CharacterFlowIcon:🐾");

  await call(repo, "create_category", { name: "Otros", emoji: "x" });
  assertEquals(tables.category.at(-1)!.data.iconCode, "CharacterFlowIcon:🏷️");
});

Deno.test("create_transactions saves the valid ones and reports the rest", async () => {
  const { repo, tables } = memoryRepo(seed());
  const result = await call(repo, "create_transactions", {
    transactions: [
      { title: "Bus", amount: 1.5, category: "Transporte" },
      { title: "Libro", amount: 20, account: "Revolut", date: "2026-12-15" },
      { title: "Sin importe", amount: 0 },
      { title: "Sueldo extra", amount: 300, type: "income" },
    ],
  });
  // "Transporte" doesn't exist in the seed: that one fails too
  assertEquals(result.structuredContent.created_count, 2);
  assertEquals(
    (result.structuredContent.errors as Json[]).map((e) => e.index),
    [0, 2],
  );
  assertEquals(tables.transaction.length, 9);
  const libro = tables.transaction.find((t) => t.data.title === "Libro")!;
  assertEquals(libro.data.currency, "USD");
  assertEquals(libro.data.amount, -20);
});

Deno.test("create_transfer writes two linked sides like the app", async () => {
  const { repo, tables } = memoryRepo({
    ...seed(),
    account: [
      ...seed().account,
      { uuid: "acc-3", data: { name: "Efectivo", currency: "EUR" } },
    ],
  });
  const result = await call(repo, "create_transfer", {
    from: "BBVA",
    to: "efectivo",
    amount: 50,
    date: "2026-12-18",
  });
  assert(!result.isError, result.content[0].text);
  const [out, into] = tables.transaction.slice(-2);
  assertEquals(out.data.amount, -50);
  assertEquals(into.data.amount, 50);
  assertEquals(out.data.accountUuid, "acc-1");
  assertEquals(into.data.accountUuid, "acc-3");
  assertEquals(out.data.title, "BBVA → Efectivo");
  const [outExt] = JSON.parse(String(out.data.extra));
  const [inExt] = JSON.parse(String(into.data.extra));
  assertEquals(outExt.key, "@flow/default-transfer");
  assertEquals(outExt.uuid, inExt.uuid);
  assertEquals(outExt.fromAccountUuid, "acc-1");
  assertEquals(outExt.toAccountUuid, "acc-3");
  assertEquals(outExt.conversionRate, 1);
  assertEquals(outExt.relatedTransactionUuid, into.uuid);
  assertEquals(inExt.relatedTransactionUuid, out.uuid);

  // Transfers don't count as spending, and both sides go to the trash together
  const summary = await call(repo, "spending_summary");
  const eur = (summary.structuredContent.currencies as Json[])[0];
  assertEquals(eur.spending, 845.5);
  await call(repo, "delete_transaction", { uuid: into.uuid });
  assertEquals(out.data.isDeleted, true);
  assertEquals(into.data.isDeleted, true);
});

Deno.test("create_transfer between currencies needs to_amount", async () => {
  const { repo, tables } = memoryRepo(seed());
  const missing = await call(repo, "create_transfer", {
    from: "BBVA",
    to: "Revolut",
    amount: 100,
  });
  assert(missing.isError);
  assertMatch(missing.content[0].text, /to_amount/);

  await call(repo, "create_transfer", {
    from: "BBVA",
    to: "Revolut",
    amount: 100,
    to_amount: 104.5,
  });
  const [out, into] = tables.transaction.slice(-2);
  assertEquals(into.data.amount, 104.5);
  assertEquals(into.data.currency, "USD");
  assertEquals(JSON.parse(String(out.data.extra))[0].conversionRate, 1.045);

  const same = await call(repo, "create_transfer", {
    from: "BBVA",
    to: "BBVA",
    amount: 1,
  });
  assert(same.isError);
});

Deno.test("create_account with an opening balance", async () => {
  const { repo, tables } = memoryRepo(seed());
  const result = await call(repo, "create_account", {
    name: "Tarjeta Oro",
    type: "creditLine",
    initial_balance: -250.5,
  });
  const created = result.structuredContent.created as Json;
  assertEquals(created.currency, "EUR");
  const account = tables.account.at(-1)!;
  assertEquals(account.data.type, "creditLine");
  assertEquals(account.data.sortOrder, 2);
  assertEquals(account.data.iconCode, "CharacterFlowIcon:💳");
  const opening = tables.transaction.at(-1)!;
  assertEquals(opening.data.subtype, "updateBalance");
  assertEquals(opening.data.amount, -250.5);
  assertEquals(opening.data.accountUuid, account.uuid);

  const listed = await call(repo, "list_accounts");
  assertEquals(
    (listed.structuredContent.accounts as Json[]).at(-1)!.balance,
    -250.5,
  );

  const again = await call(repo, "create_account", { name: "tarjeta oro" });
  assertEquals((again.structuredContent.existing as Json).uuid, account.uuid);

  const bad = await call(repo, "create_account", {
    name: "X",
    currency: "euros",
  });
  assert(bad.isError);

  const empty = memoryRepo({});
  const first = await call(empty.repo, "create_account", { name: "Cash" });
  assert(first.isError, "no currency to default to");
  await call(empty.repo, "create_account", {
    name: "Cash",
    currency: "mxn",
    emoji: "💵",
  });
  assertEquals(empty.tables.account[0].data.currency, "MXN");
  assertEquals(empty.tables.account[0].data.iconCode, "CharacterFlowIcon:💵");
  assertEquals(empty.tables.transaction.length, 0);
});

Deno.test("set_account_yield and set_account_balance", async () => {
  const { repo, reconciled } = memoryRepo(seed());
  const missingRate = await call(repo, "set_account_yield", {
    account: "BBVA",
  });
  assert(missingRate.isError);

  const saved = await call(repo, "set_account_yield", {
    account: "bbva",
    annual_rate_percent: 9.25,
    email_keywords: [" nu.com.co ", "Cajitas", ""],
  });
  assert(!saved.isError, saved.content[0].text);
  assertEquals(
    (saved.structuredContent.yield as Json).annual_rate_percent,
    9.25,
  );
  assertEquals(
    (saved.structuredContent.yield as Json).email_keywords,
    ["nu.com.co", "Cajitas"],
  );

  // Updating only the keywords keeps the rate
  await call(repo, "set_account_yield", { account: "BBVA", enabled: false });
  const listed = await call(repo, "list_accounts");
  const [bbva, revolut] = listed.structuredContent.accounts as Json[];
  assertEquals((bbva.yield as Json).annual_rate_percent, 9.25);
  assertEquals((bbva.yield as Json).enabled, false);
  assertEquals(revolut.yield, null);

  const badRate = await call(repo, "set_account_yield", {
    account: "BBVA",
    annual_rate_percent: 120,
  });
  assert(badRate.isError);

  const balance = await call(repo, "set_account_balance", {
    account: "Revolut",
    balance: 1234.5,
  });
  assertEquals(balance.structuredContent.recorded_as, "interest");
  assertEquals(reconciled, [["acc-2", 1234.5, undefined]]);
});

Deno.test("get_import_settings names accounts and flags broken rules", async () => {
  const { repo } = memoryRepo({
    account: [
      { uuid: "pp", data: { name: "People Pass", currency: "COP" } },
      { uuid: "nu", data: { name: "Nubank", currency: "COP" } },
    ],
  });
  repo.settings = () =>
    Promise.resolve({
      default_account_uuid: "nu",
      mark_pending: false,
      dedupe_window_hours: 48,
      merchant_rules: [],
      card_accounts: { "7398": "pp", "paycash.com.co": "People Pass", "1854": "RappiCard" },
    });
  const out = (await call(repo, "get_import_settings")).structuredContent;
  assertEquals(out.default_account, "Nubank");
  assertEquals(out.card_accounts, [
    { match: "1854", kind: "card digits", account: null, problem: 'No account "RappiCard"' },
    { match: "7398", kind: "card digits", account: "People Pass" },
    { match: "paycash.com.co", kind: "sender", account: "People Pass" },
  ]);
});
