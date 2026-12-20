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

export const SERVER_INFO = { name: "flow", title: "Flow", version: "1.0.0" };
export const PROTOCOL_VERSIONS = ["2025-06-18", "2025-03-26", "2024-11-05"];

const INSTRUCTIONS =
  "Flow is the user's personal finance app. Amounts are signed: negative is " +
  "spending, positive is income; never add different currencies together. " +
  "Accounts and categories can be referred to by name or uuid. Transactions " +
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

export const TOOLS: Tool[] = [
  {
    name: "list_accounts",
    title: "List accounts",
    description:
      "The user's accounts with their current balance (pending transactions excluded).",
    scope: "mcp:read",
    inputSchema: {
      type: "object",
      properties: {
        include_archived: { type: "boolean", default: false },
      },
    },
    annotations: { readOnlyHint: true },
    async run(repo, args) {
      const [accounts, transactions] = await Promise.all([
        repo.entities("account"),
        liveTransactions(repo),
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
    inputSchema: {
      type: "object",
      properties: {
        title: { type: "string" },
        amount: {
          type: "number",
          description: "Positive amount; the direction comes from type",
        },
        type: {
          type: "string",
          enum: ["expense", "income"],
          default: "expense",
        },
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
    },
    annotations: { readOnlyHint: false, destructiveHint: false },
    async run(repo, args, now) {
      const amount = Math.abs(Number(args.amount));
      if (!Number.isFinite(amount) || amount === 0) {
        throw new ToolError("amount must be a number other than 0");
      }
      const l = await lookup(repo);
      const account = str(args.account)
        ? findOrThrow(l.accountRows, args.account, "account")
        : resolveAccount(l.accountRows, await repo.settings(), {
          source: "api",
          amount,
        });
      if (!account) {
        throw new ToolError(
          "The user has no accounts yet: create one in Flow first.",
        );
      }
      const category = str(args.category)
        ? findOrThrow(l.categoryRows, args.category, "category")
        : undefined;
      const uuid = crypto.randomUUID();
      const data: Json = {
        uuid,
        createdDate: now.toISOString(),
        transactionDate: (parseDate(args.date, "date") ?? now).toISOString(),
        isDeleted: false,
        deletedDate: null,
        title: String(str(args.title) ?? "").slice(0, 256),
        description: str(args.notes) ?? null,
        location: null,
        amount: (args.type === "income" ? 1 : -1) * round2(amount),
        isPending: args.pending === true,
        currency: account.data.currency,
        subtype: null,
        extra: null,
        extraTags: ["flow:mcp"],
        tagsUuids: [],
        attachmentsUuids: [],
        categoryUuid: category?.uuid ?? null,
        accountUuid: account.uuid,
      };
      await repo.insert("transaction", uuid, data);
      return { created: describeTransaction({ uuid, data }, l) };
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
      "Moves a transaction to the trash (it can be restored from the Flow app). Transfers can't be deleted here.",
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
      if (isTransfer(tx.data)) {
        throw new ToolError("Transfers can only be deleted in the Flow app.");
      }
      await repo.update("transaction", tx.uuid, {
        ...tx.data,
        isDeleted: true,
        deletedDate: now.toISOString(),
      });
      return { deleted: tx.uuid, title: tx.data.title };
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
      const emoji = [
        ...new Intl.Segmenter().segment(String(args.emoji ?? "").trim()),
      ][0]
        ?.segment;
      const uuid = crypto.randomUUID();
      await repo.insert("category", uuid, {
        uuid,
        createdDate: now.toISOString(),
        name,
        iconCode: emoji && /\p{Extended_Pictographic}/u.test(emoji)
          ? `CharacterFlowIcon:${emoji}`
          : "CharacterFlowIcon:🏷️",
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
