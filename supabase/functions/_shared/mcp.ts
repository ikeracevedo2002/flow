// Flow as an MCP server (https://modelcontextprotocol.io): lets Claude (or
// any MCP client) read and edit the user's synced Flow data. Stateless
// Streamable HTTP: every JSON-RPC request is a POST answered with JSON.
//
// Tools read and write `sync_entities` with the exact JSON the app writes,
// so changes show up on the web and on every synced device.
import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import {
  type EntityRow,
  findByNameOrUuid,
  type IngestSettings,
  type Json,
  loadEntities,
  loadSettings,
  normalize,
  resolveAccount,
  type TokenScope,
} from "./ingest.ts";
import {
  loadYields,
  reconcileBalance,
  saveYield,
  type YieldInfo,
} from "./yields.ts";

export const SERVER_INFO = { name: "flow", title: "Flow", version: "1.0.0" };
export const PROTOCOL_VERSIONS = ["2025-06-18", "2025-03-26", "2024-11-05"];

const INSTRUCTIONS =
  "Flow is the user's personal finance app. Amounts are signed: negative is " +
  "spending, positive is income; never add different currencies together. " +
  "Accounts and categories can be referred to by name or uuid; use " +
  "create_transfer to move money between the user's own accounts. Transactions " +
  "marked pending aren't counted in balances until confirmed. Prefer " +
  "search_transactions and spending_summary to answer questions, and ask " +
  "before changing many transactions at once.";

// ---- Data access ------------------------------------------------------------

/** What the tools need from the database (an in-memory one in tests). */
export interface FlowRepo {
  /** Non-deleted entities of a type. */
  entities(type: "account" | "category" | "transaction"): Promise<EntityRow[]>;
  settings(): Promise<IngestSettings>;
  insert(type: string, uuid: string, data: Json): Promise<void>;
  update(type: string, uuid: string, data: Json): Promise<void>;
  /** Accounts with a yield (interest), with their current rate. */
  yields(): Promise<YieldInfo[]>;
  saveYield(
    accountUuid: string,
    changes: Omit<Parameters<typeof saveYield>[3], "source">,
  ): Promise<void>;
  /** Sets the real balance (see reconcile_account_balance). */
  reconcile(
    accountUuid: string,
    balance: number,
    asInterest?: boolean,
  ): Promise<Json>;
}

export function supabaseRepo(db: SupabaseClient, userId: string): FlowRepo {
  return {
    entities: (type) => loadEntities(db, userId, type),
    settings: () => loadSettings(db, userId),
    async insert(type, uuid, data) {
      const { error } = await db.from("sync_entities").insert({
        user_id: userId,
        entity_type: type,
        uuid,
        data,
        updated_by: "mcp",
      });
      if (error) throw new Error(error.message);
    },
    async update(type, uuid, data) {
      const { error } = await db
        .from("sync_entities")
        .update({ data, updated_by: "mcp" })
        .eq("user_id", userId)
        .eq("entity_type", type)
        .eq("uuid", uuid);
      if (error) throw new Error(error.message);
    },
    yields: () => loadYields(db, userId),
    saveYield: (accountUuid, changes) =>
      saveYield(db, userId, accountUuid, { ...changes, source: "mcp" }),
    reconcile: (accountUuid, balance, asInterest) =>
      reconcileBalance(db, userId, accountUuid, balance, asInterest),
  };
}

// ---- Helpers ----------------------------------------------------------------

/** A mistake in the arguments, reported to the model as a tool error. */
export class ToolError extends Error {}

const str = (value: unknown) =>
  typeof value === "string" && value.trim() ? value.trim() : undefined;

const round2 = (value: number) => Math.round(value * 100) / 100;

function isTransfer(tx: Json): boolean {
  return String(tx.extra ?? "").includes("@flow/default-transfer");
}

function txDate(tx: Json): Date {
  return new Date(String(tx.transactionDate ?? 0));
}

/** "2026-12-01" → that day at 12:00 UTC (so no timezone moves the day). */
function parseDate(value: unknown, field: string): Date | undefined {
  const text = str(value);
  if (!text) return undefined;
  const date = /^\d{4}-\d{2}-\d{2}$/.test(text)
    ? new Date(`${text}T12:00:00Z`)
    : new Date(text);
  if (Number.isNaN(date.getTime())) {
    throw new ToolError(`${field} must be a date like 2026-12-01`);
  }
  return date;
}

/** Start of a day for "from" filters, end of it (exclusive) for "to". */
function dayBound(
  value: unknown,
  field: string,
  end: boolean,
): Date | undefined {
  const text = str(value);
  if (!text) return undefined;
  if (/^\d{4}-\d{2}-\d{2}$/.test(text)) {
    const start = new Date(`${text}T00:00:00Z`);
    return end ? new Date(start.getTime() + 86_400_000) : start;
  }
  return parseDate(text, field);
}

function monthStart(now: Date): Date {
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1));
}

function findOrThrow(rows: EntityRow[], key: unknown, what: string): EntityRow {
  const found = findByNameOrUuid(rows, str(key));
  if (!found) {
    const names = rows.map((r) => r.data.name).filter(Boolean).join(", ");
    throw new ToolError(
      `No ${what} called "${key}". Known ${what}s: ${names || "none"}`,
    );
  }
  return found;
}

interface Lookup {
  accounts: Map<string, EntityRow>;
  categories: Map<string, EntityRow>;
}

function describeTransaction(tx: EntityRow, lookup: Lookup) {
  const d = tx.data;
  return {
    uuid: tx.uuid,
    date: String(d.transactionDate ?? ""),
    title: String(d.title ?? ""),
    amount: Number(d.amount ?? 0),
    currency: String(d.currency ?? ""),
    account: lookup.accounts.get(String(d.accountUuid))?.data.name ?? null,
    category: lookup.categories.get(String(d.categoryUuid))?.data.name ?? null,
    pending: d.isPending === true,
    transfer: isTransfer(d),
    notes: str(d.description) ?? null,
  };
}

async function lookup(repo: FlowRepo): Promise<
  Lookup & {
    accountRows: EntityRow[];
    categoryRows: EntityRow[];
  }
> {
  const [accountRows, categoryRows] = await Promise.all([
    repo.entities("account"),
    repo.entities("category"),
  ]);
  return {
    accountRows,
    categoryRows,
    accounts: new Map(accountRows.map((r) => [r.uuid, r])),
    categories: new Map(categoryRows.map((r) => [r.uuid, r])),
  };
}

async function liveTransactions(repo: FlowRepo): Promise<EntityRow[]> {
  return (await repo.entities("transaction"))
    .filter((tx) => tx.data.isDeleted !== true)
    .sort((a, b) => txDate(b.data).getTime() - txDate(a.data).getTime());
}

// ---- Tools ------------------------------------------------------------------

interface Tool {
  name: string;
  title: string;
  description: string;
  scope: TokenScope;
  inputSchema: Json;
  annotations?: Json;
  run(repo: FlowRepo, args: Json, now: Date): Promise<unknown>;
}

const accountArg = {
  type: "string",
  description: "Account name or uuid",
};
const categoryArg = {
  type: "string",
  description: "Category name or uuid; empty string for no category",
};

const transactionSchema = {
  type: "object",
  properties: {
    title: { type: "string" },
    amount: {
      type: "number",
      description: "Positive amount; the direction comes from type",
    },
    type: { type: "string", enum: ["expense", "income"], default: "expense" },
    account: accountArg,
    category: categoryArg,
    date: {
      type: "string",
      description: "YYYY-MM-DD or ISO date-time; default now",
    },
    notes: { type: "string" },
    pending: { type: "boolean", default: false },
  },
  required: ["title", "amount"],
};

const TRANSFER_KEY = "@flow/default-transfer";
const ACCOUNT_TYPES = [
  "debit",
  "savings",
  "creditLine",
  "loan",
  "asset",
  "other",
];
const DEFAULT_ACCOUNT_EMOJI: Record<string, string> = {
  debit: "🏦",
  savings: "🐷",
  creditLine: "💳",
  loan: "📄",
  asset: "🏠",
};

function positiveAmount(value: unknown, field: string): number {
  const amount = round2(Math.abs(Number(value)));
  if (!Number.isFinite(amount) || amount === 0) {
    throw new ToolError(`${field} must be a number other than 0`);
  }
  return amount;
}

/** `CharacterFlowIcon:` for the first emoji in [value], else [fallback]. */
function emojiIconCode(value: unknown, fallback: string): string {
  const first = [
    ...new Intl.Segmenter().segment(String(value ?? "").trim()),
  ][0]?.segment;
  return `CharacterFlowIcon:${
    first && /\p{Extended_Pictographic}/u.test(first) ? first : fallback
  }`;
}

function describeYield(y: YieldInfo | undefined) {
  if (!y) return null;
  return {
    enabled: y.enabled,
    annual_rate_percent: y.annualRate,
    since: y.rateSince,
    rate_source: y.rateSource,
    email_keywords: y.emailKeywords,
  };
}

/** The other side of a transfer, if [tx] is one. */
function transferPartner(tx: Json): string | undefined {
  try {
    const extensions = JSON.parse(String(tx.extra ?? "[]")) as Json[];
    const transfer = extensions.find((e) => e.key === TRANSFER_KEY);
    return transfer ? String(transfer.relatedTransactionUuid) : undefined;
  } catch {
    return undefined;
  }
}

/** A transaction in the app's JSON, with defaults for what isn't given. */
function newTransaction(uuid: string, fields: Json): Json {
  return {
    uuid,
    isDeleted: false,
    deletedDate: null,
    title: "",
    description: null,
    location: null,
    isPending: false,
    subtype: null,
    extra: null,
    extraTags: ["flow:mcp"],
    tagsUuids: [],
    attachmentsUuids: [],
    categoryUuid: null,
    ...fields,
  };
}

/** Validates create_transaction's arguments into a transaction. */
async function expenseOrIncome(
  repo: FlowRepo,
  l: Lookup & { accountRows: EntityRow[]; categoryRows: EntityRow[] },
  args: Json,
  now: Date,
): Promise<Json> {
  if (!str(args.title)) throw new ToolError("title is required");
  const amount = positiveAmount(args.amount, "amount");
  const account = str(args.account)
    ? findOrThrow(l.accountRows, args.account, "account")
    : resolveAccount(l.accountRows, await repo.settings(), {
      source: "api",
      amount,
    });
  if (!account) {
    throw new ToolError(
      "The user has no accounts yet: create one with create_account first.",
    );
  }
  const category = str(args.category)
    ? findOrThrow(l.categoryRows, args.category, "category")
    : undefined;
  return newTransaction(crypto.randomUUID(), {
    createdDate: now.toISOString(),
    transactionDate: (parseDate(args.date, "date") ?? now).toISOString(),
    title: String(str(args.title)).slice(0, 256),
    description: str(args.notes) ?? null,
    amount: (args.type === "income" ? 1 : -1) * amount,
    isPending: args.pending === true,
    currency: account.data.currency,
    categoryUuid: category?.uuid ?? null,
    accountUuid: account.uuid,
  });
}

export const TOOLS: Tool[] = [
  {
    name: "list_accounts",
    title: "List accounts",
    description:
      "The user's accounts with their current balance (pending transactions excluded) and, for accounts with a yield, their interest rate (% E.A.).",
    scope: "mcp:read",
    inputSchema: {
      type: "object",
      properties: {
        include_archived: { type: "boolean", default: false },
      },
    },
    annotations: { readOnlyHint: true },
    async run(repo, args) {
      const [accounts, transactions, yields] = await Promise.all([
        repo.entities("account"),
        liveTransactions(repo),
        repo.yields(),
      ]);
      const balance = new Map<string, number>();
      for (const tx of transactions) {
        if (tx.data.isPending === true) continue;
        const key = String(tx.data.accountUuid);
        balance.set(key, (balance.get(key) ?? 0) + Number(tx.data.amount ?? 0));
      }
      return {
        accounts: accounts
          .filter((a) =>
            args.include_archived === true || a.data.archived !== true
          )
          .sort((a, b) =>
            Number(a.data.sortOrder ?? 0) - Number(b.data.sortOrder ?? 0)
          )
          .map((a) => ({
            uuid: a.uuid,
            name: a.data.name,
            type: a.data.type ?? "debit",
            currency: a.data.currency,
            balance: round2(balance.get(a.uuid) ?? 0),
            archived: a.data.archived === true,
            excluded_from_total: a.data.excludeFromTotalBalance === true,
            yield: describeYield(yields.find((y) => y.accountUuid === a.uuid)),
          })),
      };
    },
  },
  {
    name: "list_categories",
    title: "List categories",
    description: "The user's categories.",
    scope: "mcp:read",
    inputSchema: { type: "object", properties: {} },
    annotations: { readOnlyHint: true },
    async run(repo) {
      return {
        categories: (await repo.entities("category"))
          .map((c) => ({ uuid: c.uuid, name: c.data.name }))
          .sort((a, b) => String(a.name).localeCompare(String(b.name))),
      };
    },
  },
  {
    name: "get_import_settings",
    title: "Automatic import settings",
    description:
      "How Flow files payments it reads from e-mail, Apple Pay or receipts: the \"Card → account\" rules (a card's last digits, a card name or an e-mail sender → account), merchant → category rules, the default account and whether imports start as pending. Rules whose account no longer exists are flagged.",
    scope: "mcp:read",
    inputSchema: { type: "object", properties: {} },
    annotations: { readOnlyHint: true },
    async run(repo) {
      const [settings, accounts, categories] = await Promise.all([
        repo.settings(),
        repo.entities("account"),
        repo.entities("category"),
      ]);
      const accountName = (key: string | null | undefined) =>
        findByNameOrUuid(accounts, key ?? undefined)?.data.name ?? null;
      const categoryName = (key: string) =>
        findByNameOrUuid(categories, key)?.data.name ?? null;
      return {
        card_accounts: Object.entries(settings.card_accounts ?? {}).map((
          [match, key],
        ) => ({
          match,
          kind: /^\d+$/.test(match.trim())
            ? "card digits"
            : /[@.]/.test(match)
            ? "sender"
            : "card name",
          account: accountName(key),
          ...(accountName(key) ? {} : { problem: `No account "${key}"` }),
        })),
        merchant_rules: (settings.merchant_rules ?? []).map((r) => ({
          match: r.match,
          category: categoryName(r.category),
          ...(categoryName(r.category)
            ? {}
            : { problem: `No category "${r.category}"` }),
        })),
        default_account: accountName(settings.default_account_uuid),
        imports_start_pending: settings.mark_pending,
        dedupe_window_hours: settings.dedupe_window_hours,
      };
    },
  },
  {
    name: "search_transactions",
    title: "Search transactions",
    description:
      "Transactions, newest first, filtered by text (title, notes, category, account), dates, account, category, direction or pending state.",
    scope: "mcp:read",
    inputSchema: {
      type: "object",
      properties: {
        query: { type: "string", description: "Text to look for" },
        from: { type: "string", description: "First day, YYYY-MM-DD" },
        to: { type: "string", description: "Last day (inclusive), YYYY-MM-DD" },
        account: accountArg,
        category: categoryArg,
        type: { type: "string", enum: ["expense", "income", "any"] },
        pending_only: { type: "boolean" },
        limit: { type: "integer", minimum: 1, maximum: 500, default: 50 },
      },
    },
    annotations: { readOnlyHint: true },
    async run(repo, args) {
      const l = await lookup(repo);
      const from = dayBound(args.from, "from", false);
      const to = dayBound(args.to, "to", true);
      const account = str(args.account)
        ? findOrThrow(l.accountRows, args.account, "account")
        : undefined;
      const noCategory = args.category === "";
      const category = str(args.category)
        ? findOrThrow(l.categoryRows, args.category, "category")
        : undefined;
      const needle = str(args.query) ? normalize(String(args.query)) : "";
      const limit = Math.min(Math.max(Number(args.limit) || 50, 1), 500);

      const matches = (await liveTransactions(repo)).filter((tx) => {
        const d = tx.data;
        const date = txDate(d);
        if (from && date < from) return false;
        if (to && date >= to) return false;
        if (account && d.accountUuid !== account.uuid) return false;
        if (category && d.categoryUuid !== category.uuid) return false;
        if (noCategory && d.categoryUuid) return false;
        if (args.type === "expense" && Number(d.amount) >= 0) return false;
        if (args.type === "income" && Number(d.amount) < 0) return false;
        if (args.pending_only === true && d.isPending !== true) return false;
        if (!needle) return true;
        return normalize(
          [
            d.title,
            d.description,
            l.categories.get(String(d.categoryUuid))?.data.name,
            l.accounts.get(String(d.accountUuid))?.data.name,
          ].filter(Boolean).join(" "),
        ).includes(needle);
      });
      return {
        total_matches: matches.length,
        transactions: matches.slice(0, limit).map((tx) =>
          describeTransaction(tx, l)
        ),
      };
    },
  },
  {
    name: "spending_summary",
    title: "Spending summary",
    description:
      "Income, spending and net per currency for a period (default: this month), grouped by category, account or month. Transfers between own accounts are left out.",
    scope: "mcp:read",
    inputSchema: {
      type: "object",
      properties: {
        from: { type: "string", description: "First day, YYYY-MM-DD" },
        to: { type: "string", description: "Last day (inclusive), YYYY-MM-DD" },
        group_by: {
          type: "string",
          enum: ["category", "account", "month"],
          default: "category",
        },
        include_pending: { type: "boolean", default: true },
      },
    },
    annotations: { readOnlyHint: true },
    async run(repo, args, now) {
      const l = await lookup(repo);
      const from = dayBound(args.from, "from", false) ?? monthStart(now);
      const to = dayBound(args.to, "to", true) ?? new Date(now.getTime() + 1);
      const groupBy = args.group_by === "account" || args.group_by === "month"
        ? args.group_by
        : "category";

      type Totals = { income: number; spending: number; count: number };
      const byCurrency = new Map<string, {
        totals: Totals;
        groups: Map<string, Totals>;
      }>();
      for (const tx of await liveTransactions(repo)) {
        const d = tx.data;
        const date = txDate(d);
        if (date < from || date >= to || isTransfer(d)) continue;
        if (args.include_pending === false && d.isPending === true) continue;
        const currency = String(d.currency ?? "");
        const amount = Number(d.amount ?? 0);
        const group = groupBy === "month"
          ? date.toISOString().slice(0, 7)
          : groupBy === "account"
          ? String(l.accounts.get(String(d.accountUuid))?.data.name ?? "—")
          : String(
            l.categories.get(String(d.categoryUuid))?.data.name ??
              "(no category)",
          );
        const entry = byCurrency.get(currency) ??
          { totals: { income: 0, spending: 0, count: 0 }, groups: new Map() };
        byCurrency.set(currency, entry);
        const g = entry.groups.get(group) ??
          { income: 0, spending: 0, count: 0 };
        entry.groups.set(group, g);
        for (const t of [entry.totals, g]) {
          if (amount >= 0) t.income += amount;
          else t.spending -= amount;
          t.count++;
        }
      }
      return {
        from: from.toISOString().slice(0, 10),
        to: new Date(to.getTime() - 1).toISOString().slice(0, 10),
        group_by: groupBy,
        currencies: [...byCurrency].sort(([a], [b]) => a.localeCompare(b)).map((
          [currency, { totals, groups }],
        ) => ({
          currency,
          income: round2(totals.income),
          spending: round2(totals.spending),
          net: round2(totals.income - totals.spending),
          transactions: totals.count,
          groups: [...groups]
            .map(([name, t]) => ({
              name,
              income: round2(t.income),
              spending: round2(t.spending),
              transactions: t.count,
            }))
            .sort((a, b) =>
              groupBy === "month"
                ? a.name.localeCompare(b.name)
                : b.spending - a.spending || b.income - a.income
            ),
        })),
      };
    },
  },
  {
    name: "create_transaction",
    title: "Create transaction",
    description:
      "Adds an expense or income. The account's currency is used. Without an account, the default import account (or the first one) is used.",
    scope: "mcp:write",
    inputSchema: transactionSchema,
    annotations: { readOnlyHint: false, destructiveHint: false },
    async run(repo, args, now) {
      const l = await lookup(repo);
      const data = await expenseOrIncome(repo, l, args, now);
      await repo.insert("transaction", String(data.uuid), data);
      return {
        created: describeTransaction({ uuid: String(data.uuid), data }, l),
      };
    },
  },
  {
    name: "create_transactions",
    title: "Create several transactions",
    description:
      "Adds up to 100 expenses or incomes at once (same fields as create_transaction), e.g. from a bank statement. Invalid entries are skipped and reported; the rest are saved.",
    scope: "mcp:write",
    inputSchema: {
      type: "object",
      properties: {
        transactions: {
          type: "array",
          minItems: 1,
          maxItems: 100,
          items: transactionSchema,
        },
      },
      required: ["transactions"],
    },
    annotations: { readOnlyHint: false, destructiveHint: false },
    async run(repo, args, now) {
      const items = Array.isArray(args.transactions) ? args.transactions : [];
      if (items.length === 0 || items.length > 100) {
        throw new ToolError("Send between 1 and 100 transactions");
      }
      const l = await lookup(repo);
      const created: unknown[] = [];
      const errors: { index: number; error: string }[] = [];
      for (const [index, item] of items.entries()) {
        try {
          const data = await expenseOrIncome(repo, l, item as Json, now);
          await repo.insert("transaction", String(data.uuid), data);
          created.push(
            describeTransaction({ uuid: String(data.uuid), data }, l),
          );
        } catch (e) {
          if (!(e instanceof ToolError)) throw e;
          errors.push({ index, error: e.message });
        }
      }
      return { created_count: created.length, created, errors };
    },
  },
  {
    name: "create_transfer",
    title: "Create transfer",
    description:
      "Moves money between two of the user's accounts (two linked transactions, like the app's transfers; not counted as income or spending). Between currencies, give to_amount: what arrived.",
    scope: "mcp:write",
    inputSchema: {
      type: "object",
      properties: {
        from: { ...accountArg, description: "Account the money leaves" },
        to: { ...accountArg, description: "Account the money arrives at" },
        amount: {
          type: "number",
          description: "Positive amount, in the from account's currency",
        },
        to_amount: {
          type: "number",
          description:
            "Amount received, in the to account's currency (only when currencies differ)",
        },
        title: { type: "string", description: "Default: “From → To”" },
        date: {
          type: "string",
          description: "YYYY-MM-DD or ISO date-time; default now",
        },
        notes: { type: "string" },
        pending: { type: "boolean", default: false },
      },
      required: ["from", "to", "amount"],
    },
    annotations: { readOnlyHint: false, destructiveHint: false },
    async run(repo, args, now) {
      const l = await lookup(repo);
      const from = findOrThrow(l.accountRows, args.from, "account");
      const to = findOrThrow(l.accountRows, args.to, "account");
      if (from.uuid === to.uuid) {
        throw new ToolError("from and to must be different accounts");
      }
      const amount = positiveAmount(args.amount, "amount");
      const sameCurrency = from.data.currency === to.data.currency;
      const toAmount = args.to_amount === undefined || args.to_amount === null
        ? (sameCurrency ? amount : undefined)
        : positiveAmount(args.to_amount, "to_amount");
      if (toAmount === undefined) {
        throw new ToolError(
          `${from.data.name} is in ${from.data.currency} and ${to.data.name} in ${to.data.currency}: give to_amount, the amount that arrived`,
        );
      }
      if (sameCurrency && toAmount !== amount) {
        throw new ToolError(
          "Both accounts use the same currency: leave out to_amount",
        );
      }

      const fromUuid = crypto.randomUUID();
      const toUuid = crypto.randomUUID();
      const transfer = {
        uuid: crypto.randomUUID(),
        key: TRANSFER_KEY,
        fromAccountUuid: from.uuid,
        toAccountUuid: to.uuid,
        conversionRate: toAmount / amount,
      };
      const common = {
        createdDate: now.toISOString(),
        transactionDate: (parseDate(args.date, "date") ?? now).toISOString(),
        title: String(str(args.title) ?? `${from.data.name} → ${to.data.name}`)
          .slice(0, 256),
        description: str(args.notes) ?? null,
        isPending: args.pending === true,
      };
      const fromData = newTransaction(fromUuid, {
        ...common,
        amount: -amount,
        currency: from.data.currency,
        accountUuid: from.uuid,
        extra: JSON.stringify([{
          ...transfer,
          relatedTransactionUuid: toUuid,
        }]),
      });
      const toData = newTransaction(toUuid, {
        ...common,
        amount: toAmount,
        currency: to.data.currency,
        accountUuid: to.uuid,
        extra: JSON.stringify([{
          ...transfer,
          relatedTransactionUuid: fromUuid,
        }]),
      });
      await repo.insert("transaction", fromUuid, fromData);
      await repo.insert("transaction", toUuid, toData);
      return {
        created: [
          describeTransaction({ uuid: fromUuid, data: fromData }, l),
          describeTransaction({ uuid: toUuid, data: toData }, l),
        ],
      };
    },
  },
  {
    name: "create_account",
    title: "Create account",
    description:
      "Adds an account (name must be new). With initial_balance, an opening “balance update” transaction sets its balance.",
    scope: "mcp:write",
    inputSchema: {
      type: "object",
      properties: {
        name: { type: "string", maxLength: 48 },
        currency: {
          type: "string",
          description:
            "ISO 4217 code, e.g. EUR; default: the currency of the user's first account",
        },
        type: {
          type: "string",
          enum: ACCOUNT_TYPES,
          default: "debit",
          description:
            "debit: checking/cash; savings; creditLine: credit cards; loan; asset; other",
        },
        initial_balance: {
          type: "number",
          description: "Current balance; negative for debt",
        },
        emoji: { type: "string", description: "One emoji, e.g. 🏦" },
        exclude_from_total: { type: "boolean", default: false },
      },
      required: ["name"],
    },
    annotations: { readOnlyHint: false, destructiveHint: false },
    async run(repo, args, now) {
      const name = String(str(args.name) ?? "").slice(0, 48);
      if (!name) throw new ToolError("name is required");
      const accounts = await repo.entities("account");
      const existing = findByNameOrUuid(accounts, name);
      if (existing) {
        return {
          existing: {
            uuid: existing.uuid,
            name: existing.data.name,
            currency: existing.data.currency,
          },
        };
      }
      const currency = String(
        str(args.currency) ?? accounts[0]?.data.currency ?? "",
      ).toUpperCase();
      if (!/^[A-Z]{3}$/.test(currency)) {
        throw new ToolError("currency must be an ISO 4217 code like EUR");
      }
      const type = ACCOUNT_TYPES.includes(String(args.type))
        ? String(args.type)
        : "debit";
      const balance = args.initial_balance === undefined ||
          args.initial_balance === null
        ? 0
        : Number(args.initial_balance);
      if (!Number.isFinite(balance)) {
        throw new ToolError("initial_balance must be a number");
      }

      const uuid = crypto.randomUUID();
      const sortOrder = accounts.reduce(
        (max, a) => Math.max(max, Number(a.data.sortOrder ?? 0)),
        -1,
      ) + 1;
      await repo.insert("account", uuid, {
        uuid,
        createdDate: now.toISOString(),
        name,
        currency,
        creditLimit: null,
        sortOrder,
        type,
        excludeFromTotalBalance: args.exclude_from_total === true,
        archived: false,
        colorSchemeName: null,
        iconCode: emojiIconCode(
          args.emoji,
          DEFAULT_ACCOUNT_EMOJI[type] ?? "🏦",
        ),
      });
      if (round2(balance) !== 0) {
        const txUuid = crypto.randomUUID();
        await repo.insert(
          "transaction",
          txUuid,
          newTransaction(txUuid, {
            createdDate: now.toISOString(),
            transactionDate: now.toISOString(),
            title: "Balance",
            amount: round2(balance),
            currency,
            accountUuid: uuid,
            subtype: "updateBalance",
          }),
        );
      }
      return {
        created: { uuid, name, currency, type, balance: round2(balance) },
      };
    },
  },
  {
    name: "set_account_yield",
    title: "Set account yield",
    description:
      'Marks an account as interest-bearing (or updates it): its effective annual rate (E.A./APY), from when it applies, and words that identify the bank\'s rate e-mails (all must appear, e.g. ["nu.com.co", "Cajitas"]) so later rate changes are picked up automatically. Flow adds the interest daily, compounded, in one “Rendimientos” transaction per month.',
    scope: "mcp:write",
    inputSchema: {
      type: "object",
      properties: {
        account: accountArg,
        annual_rate_percent: {
          type: "number",
          minimum: 0,
          maximum: 99,
          description: "e.g. 9.25 for 9.25 % E.A.",
        },
        effective_from: {
          type: "string",
          description: "YYYY-MM-DD; default today",
        },
        email_keywords: { type: "array", items: { type: "string" } },
        enabled: {
          type: "boolean",
          description: "false stops adding interest",
        },
      },
      required: ["account"],
    },
    annotations: {
      readOnlyHint: false,
      destructiveHint: false,
      idempotentHint: true,
    },
    async run(repo, args) {
      const account = findOrThrow(
        await repo.entities("account"),
        args.account,
        "account",
      );
      const existing = (await repo.yields()).find((y) =>
        y.accountUuid === account.uuid
      );
      const rate = args.annual_rate_percent === undefined ||
          args.annual_rate_percent === null
        ? undefined
        : Number(args.annual_rate_percent);
      if (rate !== undefined && !(rate >= 0 && rate < 100)) {
        throw new ToolError("annual_rate_percent must be between 0 and 99");
      }
      if (!existing && rate === undefined) {
        throw new ToolError("Give annual_rate_percent for a new yield");
      }
      const effectiveFrom = str(args.effective_from);
      if (effectiveFrom && !/^\d{4}-\d{2}-\d{2}$/.test(effectiveFrom)) {
        throw new ToolError("effective_from must look like 2026-12-01");
      }
      await repo.saveYield(account.uuid, {
        annualRate: rate,
        effectiveFrom,
        emailKeywords: Array.isArray(args.email_keywords)
          ? args.email_keywords.map(String).map((k) => k.trim()).filter(Boolean)
          : undefined,
        enabled: typeof args.enabled === "boolean" ? args.enabled : undefined,
      });
      const saved = (await repo.yields()).find((y) =>
        y.accountUuid === account.uuid
      );
      return { account: account.data.name, yield: describeYield(saved) };
    },
  },
  {
    name: "set_account_balance",
    title: "Set real account balance",
    description:
      "Reconciles an account with its real balance (as shown by the bank). On an account with a yield, a positive difference is recorded as interest; otherwise (or with as_interest false) as a balance update.",
    scope: "mcp:write",
    inputSchema: {
      type: "object",
      properties: {
        account: accountArg,
        balance: { type: "number", description: "The real current balance" },
        as_interest: {
          type: "boolean",
          description: "Default: true for accounts with a yield",
        },
      },
      required: ["account", "balance"],
    },
    annotations: { readOnlyHint: false, destructiveHint: false },
    async run(repo, args) {
      const account = findOrThrow(
        await repo.entities("account"),
        args.account,
        "account",
      );
      const balance = Number(args.balance);
      if (!Number.isFinite(balance)) {
        throw new ToolError("balance must be a number");
      }
      const result = await repo.reconcile(
        account.uuid,
        balance,
        typeof args.as_interest === "boolean" ? args.as_interest : undefined,
      );
      return {
        account: account.data.name,
        currency: account.data.currency,
        ...result,
      };
    },
  },
  {
    name: "update_transaction",
    title: "Update transaction",
    description:
      "Changes fields of a transaction (only the ones given). Transfers can't be edited here.",
    scope: "mcp:write",
    inputSchema: {
      type: "object",
      properties: {
        uuid: { type: "string" },
        title: { type: "string" },
        amount: {
          type: "number",
          description:
            "Positive amount; keeps the direction unless type is given",
        },
        type: { type: "string", enum: ["expense", "income"] },
        account: {
          ...accountArg,
          description: "Account name or uuid (same currency)",
        },
        category: categoryArg,
        date: { type: "string" },
        notes: { type: "string" },
        pending: { type: "boolean" },
      },
      required: ["uuid"],
    },
    annotations: {
      readOnlyHint: false,
      destructiveHint: false,
      idempotentHint: true,
    },
    async run(repo, args) {
      const l = await lookup(repo);
      const tx = (await liveTransactions(repo)).find((t) =>
        t.uuid === args.uuid
      );
      if (!tx) throw new ToolError(`No transaction ${args.uuid}`);
      if (isTransfer(tx.data)) {
        throw new ToolError("Transfers can only be edited in the Flow app.");
      }
      const data: Json = { ...tx.data };
      if (str(args.title) !== undefined) data.title = String(args.title).trim();
      const current = Number(data.amount ?? 0);
      if (args.amount !== undefined || args.type !== undefined) {
        const magnitude = args.amount !== undefined
          ? Math.abs(Number(args.amount))
          : Math.abs(current);
        if (!Number.isFinite(magnitude) || magnitude === 0) {
          throw new ToolError("amount must be a number other than 0");
        }
        const income = args.type !== undefined
          ? args.type === "income"
          : current > 0;
        data.amount = (income ? 1 : -1) * round2(magnitude);
      }
      if (str(args.account)) {
        const account = findOrThrow(l.accountRows, args.account, "account");
        if (account.data.currency !== data.currency) {
          throw new ToolError(
            `${account.data.name} is in ${account.data.currency}, the transaction in ${data.currency}`,
          );
        }
        data.accountUuid = account.uuid;
      }
      if (args.category === "") data.categoryUuid = null;
      else if (str(args.category)) {
        data.categoryUuid =
          findOrThrow(l.categoryRows, args.category, "category").uuid;
      }
      const date = parseDate(args.date, "date");
      if (date) data.transactionDate = date.toISOString();
      if (typeof args.notes === "string") data.description = args.notes || null;
      if (typeof args.pending === "boolean") data.isPending = args.pending;
      await repo.update("transaction", tx.uuid, data);
      return { updated: describeTransaction({ uuid: tx.uuid, data }, l) };
    },
  },
  {
    name: "confirm_transactions",
    title: "Confirm pending transactions",
    description:
      "Marks pending transactions (e.g. imported from Apple Pay or e-mail) as reviewed, so they count in balances.",
    scope: "mcp:write",
    inputSchema: {
      type: "object",
      properties: {
        uuids: { type: "array", items: { type: "string" }, minItems: 1 },
      },
      required: ["uuids"],
    },
    annotations: {
      readOnlyHint: false,
      destructiveHint: false,
      idempotentHint: true,
    },
    async run(repo, args) {
      const wanted = new Set(
        Array.isArray(args.uuids) ? args.uuids.map(String) : [],
      );
      const confirmed: string[] = [];
      for (const tx of await liveTransactions(repo)) {
        if (!wanted.has(tx.uuid) || tx.data.isPending !== true) continue;
        await repo.update("transaction", tx.uuid, {
          ...tx.data,
          isPending: false,
        });
        confirmed.push(tx.uuid);
      }
      return {
        confirmed,
        not_pending_or_missing: [...wanted].filter((u) =>
          !confirmed.includes(u)
        ),
      };
    },
  },
  {
    name: "delete_transaction",
    title: "Delete transaction",
    description:
      "Moves a transaction to the trash (it can be restored from the Flow app). Deleting either side of a transfer deletes both.",
    scope: "mcp:write",
    inputSchema: {
      type: "object",
      properties: { uuid: { type: "string" } },
      required: ["uuid"],
    },
    annotations: { readOnlyHint: false, destructiveHint: true },
    async run(repo, args, now) {
      const tx = (await liveTransactions(repo)).find((t) =>
        t.uuid === args.uuid
      );
      if (!tx) throw new ToolError(`No transaction ${args.uuid}`);
      const all = await liveTransactions(repo);
      const other = transferPartner(tx.data);
      const doomed = [tx, ...all.filter((t) => other && t.uuid === other)];
      for (const row of doomed) {
        await repo.update("transaction", row.uuid, {
          ...row.data,
          isDeleted: true,
          deletedDate: now.toISOString(),
        });
      }
      return { deleted: doomed.map((t) => t.uuid), title: tx.data.title };
    },
  },
  {
    name: "create_category",
    title: "Create category",
    description:
      "Adds a category (name must be new), with an optional emoji icon.",
    scope: "mcp:write",
    inputSchema: {
      type: "object",
      properties: {
        name: { type: "string", maxLength: 48 },
        emoji: { type: "string", description: "One emoji, e.g. 🐾" },
      },
      required: ["name"],
    },
    annotations: { readOnlyHint: false, destructiveHint: false },
    async run(repo, args, now) {
      const name = String(str(args.name) ?? "").slice(0, 48);
      if (!name) throw new ToolError("name is required");
      const categories = await repo.entities("category");
      const existing = findByNameOrUuid(categories, name);
      if (existing) {
        return { existing: { uuid: existing.uuid, name: existing.data.name } };
      }
      const uuid = crypto.randomUUID();
      await repo.insert("category", uuid, {
        uuid,
        createdDate: now.toISOString(),
        name,
        iconCode: emojiIconCode(args.emoji, "🏷️"),
        colorSchemeName: null,
      });
      return { created: { uuid, name } };
    },
  },
];

// ---- JSON-RPC ---------------------------------------------------------------

interface RpcRequest {
  jsonrpc: "2.0";
  id?: string | number | null;
  method: string;
  params?: Json;
}

export interface McpContext {
  repo: FlowRepo;
  scopes: TokenScope[];
  now?: () => Date;
}

const rpcError = (id: RpcRequest["id"], code: number, message: string) => ({
  jsonrpc: "2.0",
  id: id ?? null,
  error: { code, message },
});

function visibleTools(scopes: TokenScope[]): Tool[] {
  return TOOLS.filter((tool) => scopes.includes(tool.scope));
}

/** Answers one JSON-RPC message; null for notifications. */
export async function handleRpc(
  message: unknown,
  context: McpContext,
): Promise<Json | null> {
  const request = message as RpcRequest;
  if (
    !request || typeof request !== "object" || request.jsonrpc !== "2.0" ||
    typeof request.method !== "string"
  ) {
    return rpcError(null, -32600, "Invalid request");
  }
  const isNotification = request.id === undefined;
  if (isNotification) return null;
  const { id } = request;

  switch (request.method) {
    case "initialize": {
      const asked = String(request.params?.protocolVersion ?? "");
      return {
        jsonrpc: "2.0",
        id,
        result: {
          protocolVersion: PROTOCOL_VERSIONS.includes(asked)
            ? asked
            : PROTOCOL_VERSIONS[0],
          capabilities: { tools: { listChanged: false } },
          serverInfo: SERVER_INFO,
          instructions: INSTRUCTIONS,
        },
      };
    }
    case "ping":
      return { jsonrpc: "2.0", id, result: {} };
    case "tools/list":
      return {
        jsonrpc: "2.0",
        id,
        result: {
          tools: visibleTools(context.scopes).map((tool) => ({
            name: tool.name,
            title: tool.title,
            description: tool.description,
            inputSchema: tool.inputSchema,
            annotations: { title: tool.title, ...tool.annotations },
          })),
        },
      };
    case "tools/call": {
      const name = String(request.params?.name ?? "");
      const tool = TOOLS.find((t) => t.name === name);
      if (!tool) return rpcError(id, -32602, `Unknown tool: ${name}`);
      if (!context.scopes.includes(tool.scope)) {
        return {
          jsonrpc: "2.0",
          id,
          result: {
            isError: true,
            content: [{
              type: "text",
              text:
                "This Flow token is read-only. Create a read & write token in Flow › Automatic payments to make changes.",
            }],
          },
        };
      }
      const args = (request.params?.arguments ?? {}) as Json;
      try {
        const output = await tool.run(
          context.repo,
          args && typeof args === "object" ? args : {},
          context.now?.() ?? new Date(),
        );
        return {
          jsonrpc: "2.0",
          id,
          result: {
            content: [{ type: "text", text: JSON.stringify(output) }],
            structuredContent: output,
          },
        };
      } catch (e) {
        const known = e instanceof ToolError;
        if (!known) console.error(`Tool ${name} failed`, e);
        return {
          jsonrpc: "2.0",
          id,
          result: {
            isError: true,
            content: [{
              type: "text",
              text: known ? e.message : `Flow error: ${(e as Error).message}`,
            }],
          },
        };
      }
    }
    default:
      return rpcError(id, -32601, `Method not found: ${request.method}`);
  }
}
