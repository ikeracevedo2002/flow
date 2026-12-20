// Shared ingestion pipeline: turns a detected payment (Apple Pay, e-mail,
// generic API call) into a Flow transaction stored in `sync_entities`, so it
// shows up on every synced device and on the web app.
import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";
import {
  type AccountContext,
  type AiCapabilities,
  categorizeWithLlm,
  type CategoryContext,
  categoryContextFor,
  type CategorySuggestion,
  type LlmConfig,
  readCapabilities,
} from "./llm_extract.ts";

export type IngestSource = "apple_pay" | "email" | "api" | "receipt";

export interface PaymentInput {
  source: IngestSource;
  /** Idempotency key: Gmail message id, Shortcut-provided id, ... */
  externalId?: string;
  /** Always positive; use [type] for direction */
  amount: number;
  type?: "expense" | "income";
  currency?: string;
  merchant?: string;
  /** Card / pass name or last 4 digits */
  card?: string;
  /** Who sent the notification ("PayCash <notificaciones@paycash.com.co>") */
  sender?: string;
  /** Account name or uuid */
  account?: string;
  /** Category name or uuid */
  category?: string;
  notes?: string;
  /** ISO 8601 */
  date?: string;
  parsed?: unknown;
  /** The AI's category choice, used when no merchant rule applies. */
  categorySuggestion?: CategorySuggestion;
}

export interface IngestOptions {
  /**
   * Asked for a category only when nothing else decided one (no explicit
   * category, no merchant rule, no suggestion), so the AI isn't called for
   * payments that are already categorized.
   */
  suggestCategory?: () => Promise<CategorySuggestion | null>;
}

export interface IngestResult {
  status: "imported" | "duplicate" | "ignored" | "error";
  transactionUuid?: string;
  summary: string;
  /** Set on errors worth retrying later, e.g. before any account synced. */
  code?: "no_accounts";
  /** Name of the category the AI created for this payment. */
  createdCategory?: string;
}

/** HTTP status for an ingest result: retryable errors get 409. */
export function httpStatusOf(result: IngestResult): number {
  if (result.status !== "error") return 200;
  return result.code === "no_accounts" ? 409 : 422;
}

class NoAccountsError extends Error {
  constructor() {
    super("No accounts synced yet. Open Flow and enable cloud sync first.");
  }
}

export type Json = Record<string, unknown>;

export interface EntityRow {
  uuid: string;
  data: Json;
}

export interface IngestSettings {
  default_account_uuid: string | null;
  mark_pending: boolean;
  dedupe_window_hours: number;
  merchant_rules: { match: string; category: string }[];
  card_accounts: Record<string, string>;
}

const DEFAULT_SETTINGS: IngestSettings = {
  default_account_uuid: null,
  mark_pending: true,
  dedupe_window_hours: 48,
  merchant_rules: [],
  card_accounts: {},
};

export const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-flow-token, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

export function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

export function adminClient(): SupabaseClient {
  return createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    { auth: { persistSession: false } },
  );
}

async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(value),
  );
  return Array.from(new Uint8Array(digest))
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

/** What a personal `flw_` token may be used for. */
export type TokenScope = "ingest" | "mcp:read" | "mcp:write";

export interface Caller {
  userId: string;
  /** What the token allows; a signed-in session may do everything. */
  scopes: TokenScope[];
}

/**
 * Identifies the caller from a personal `flw_` token (or, with
 * [allowSession], a Supabase session JWT). Returns null if the token is
 * unknown, revoked, or lacks [scope].
 */
export async function authenticateCaller(
  db: SupabaseClient,
  req: Request,
  { allowSession = false, scope = "ingest" as TokenScope } = {},
): Promise<Caller | null> {
  const header = req.headers.get("x-flow-token") ??
    req.headers.get("authorization")?.replace(/^Bearer\s+/i, "") ??
    "";
  const token = header.trim();
  if (!token) return null;

  if (!token.startsWith("flw_")) {
    if (!allowSession) return null;
    const { data, error } = await db.auth.getUser(token);
    const userId = error ? null : data.user?.id;
    return userId
      ? { userId, scopes: ["ingest", "mcp:read", "mcp:write"] }
      : null;
  }

  const { data, error } = await db
    .from("ingest_tokens")
    .select("id, user_id, scopes")
    .eq("token_hash", await sha256Hex(token))
    .eq("revoked", false)
    .maybeSingle();

  if (error || !data) return null;
  const scopes = ((data.scopes as string[] | null) ?? ["ingest"]) as TokenScope[];
  if (!scopes.includes(scope)) return null;

  await db
    .from("ingest_tokens")
    .update({ last_used_at: new Date().toISOString() })
    .eq("id", data.id);

  return { userId: data.user_id as string, scopes };
}

/** [authenticateCaller] for the ingestion endpoints: just the user id. */
export async function authenticate(
  db: SupabaseClient,
  req: Request,
  { allowSession = false } = {},
): Promise<string | null> {
  return (await authenticateCaller(db, req, { allowSession }))?.userId ?? null;
}

/** The user's OpenCode Go key and models, or null if they saved no key. */
export interface AiSettings {
  /** Null without an API key. */
  config: LlmConfig | null;
  capabilities: AiCapabilities;
}

/** The user's OpenCode Go key, models and AI capabilities. */
export async function loadAiSettings(
  db: SupabaseClient,
  userId: string,
): Promise<AiSettings> {
  const [{ data: credentials }, { data: settings }] = await Promise.all([
    db.from("llm_credentials").select("api_key").eq("user_id", userId)
      .maybeSingle(),
    db.from("ingest_settings")
      .select("llm_model, llm_fallback_model, ai_capabilities")
      .eq("user_id", userId).maybeSingle(),
  ]);
  return {
    config: credentials?.api_key
      ? {
        apiKey: credentials.api_key,
        model: settings?.llm_model ?? undefined,
        fallbackModel: settings?.llm_fallback_model ?? undefined,
      }
      : null,
    capabilities: readCapabilities(settings?.ai_capabilities),
  };
}

/** What the AI may do with categories, with the user's current ones. */
export async function loadCategoryContext(
  db: SupabaseClient,
  userId: string,
  ai: AiSettings,
): Promise<CategoryContext | null> {
  if (!ai.config || !ai.capabilities.assignCategories) return null;
  return categoryContextFor(
    ai.capabilities,
    await loadCategoryNames(db, userId),
  );
}

/**
 * [IngestOptions.suggestCategory] for a payment read without AI (Apple Pay,
 * confident e-mail rules), when the user lets the AI categorize.
 */
export function aiCategorizer(
  db: SupabaseClient,
  userId: string,
  ai: AiSettings,
  payment: { merchant?: string; amount: number; type?: string; text?: string },
): IngestOptions["suggestCategory"] {
  if (!ai.config || !ai.capabilities.assignCategories || !payment.merchant) {
    return undefined;
  }
  return async () =>
    categorizeWithLlm(
      payment,
      ai.config,
      await loadCategoryContext(db, userId, ai),
    );
}

/**
 * The user's accounts for the AI: names, currencies and which cards or
 * senders map to them, so it can tell where a payment went and whether it
 * only moved money between the user's own accounts.
 */
export async function loadAccountContext(
  db: SupabaseClient,
  userId: string,
): Promise<AccountContext | null> {
  const [accounts, settings] = await Promise.all([
    loadEntities(db, userId, "account"),
    loadSettings(db, userId),
  ]);
  return accountContextFor(accounts, settings);
}

export function accountContextFor(
  accounts: EntityRow[],
  settings: IngestSettings,
): AccountContext | null {
  const active = accounts.filter((row) => row.data.archived !== true);
  if (active.length === 0) return null;
  const nameOf = (key: string) =>
    findByNameOrUuid(accounts, key)?.data.name as string | undefined;
  const counts = new Map<string, number>();
  for (const row of active) {
    const currency = String(row.data.currency ?? "");
    if (currency) counts.set(currency, (counts.get(currency) ?? 0) + 1);
  }
  const defaultAccount = findByNameOrUuid(
    accounts,
    settings.default_account_uuid ?? undefined,
  );
  const mainCurrency = String(defaultAccount?.data.currency ?? "") ||
    [...counts.entries()].sort((a, b) => b[1] - a[1])[0]?.[0];
  return {
    accounts: active.map((row) => ({
      name: String(row.data.name ?? ""),
      currency: String(row.data.currency ?? ""),
      type: String(row.data.type ?? ""),
    })).filter((a) => a.name),
    hints: Object.entries(settings.card_accounts)
      .map(([pattern, key]) => ({ match: pattern, account: nameOf(key) ?? "" }))
      .filter((h) => h.account),
    mainCurrency,
  };
}

/** Names of the user's categories, for the AI to choose from. */
export async function loadCategoryNames(
  db: SupabaseClient,
  userId: string,
): Promise<string[]> {
  return (await loadEntities(db, userId, "category"))
    .map((row) => String(row.data.name ?? ""))
    .filter(Boolean);
}

export const normalize = (value: string) =>
  value.normalize("NFD").replace(/\p{Diacritic}/gu, "").trim().toLowerCase();

export function findByNameOrUuid(
  rows: EntityRow[],
  key: string | undefined,
  nameField = "name",
): EntityRow | undefined {
  if (!key?.trim()) return undefined;
  const wanted = normalize(key);
  return rows.find((row) => row.uuid === key.trim()) ??
    rows.find((row) => normalize(String(row.data[nameField] ?? "")) === wanted);
}

export async function loadEntities(
  db: SupabaseClient,
  userId: string,
  entityType: string,
): Promise<EntityRow[]> {
  const { data, error } = await db
    .from("sync_entities")
    .select("uuid, data")
    .eq("user_id", userId)
    .eq("entity_type", entityType)
    .eq("deleted", false);
  if (error) throw error;
  return (data ?? []) as EntityRow[];
}

export async function loadSettings(
  db: SupabaseClient,
  userId: string,
): Promise<IngestSettings> {
  const { data } = await db
    .from("ingest_settings")
    .select("*")
    .eq("user_id", userId)
    .maybeSingle();
  return { ...DEFAULT_SETTINGS, ...(data ?? {}) } as IngestSettings;
}

export function resolveAccount(
  accounts: EntityRow[],
  settings: IngestSettings,
  input: PaymentInput,
): EntityRow | undefined {
  const active = accounts.filter((row) => row.data.archived !== true);

  const explicit = findByNameOrUuid(accounts, input.account);
  if (explicit) return explicit;

  if (input.card) {
    const card = normalize(input.card);
    for (
      const [pattern, accountKey] of Object.entries(settings.card_accounts)
    ) {
      const p = normalize(pattern);
      if (p && (card.includes(p) || p.includes(card))) {
        const mapped = findByNameOrUuid(accounts, accountKey);
        if (mapped) return mapped;
      }
    }
    // A card called like an account ("BBVA") maps to that account
    const byCardName = findByNameOrUuid(active, input.card);
    if (byCardName) return byCardName;
  }

  // "Card → account" entries may also name who sends the mail
  // ("paycash.com.co" → People Pass): banks don't always show the card.
  if (input.sender) {
    const sender = normalize(input.sender);
    for (
      const [pattern, accountKey] of Object.entries(settings.card_accounts)
    ) {
      const p = normalize(pattern);
      if (p.length >= 3 && !/^\d+$/.test(p) && sender.includes(p)) {
        const mapped = findByNameOrUuid(accounts, accountKey);
        if (mapped) return mapped;
      }
    }
  }

  const fallback = findByNameOrUuid(
    accounts,
    settings.default_account_uuid ?? undefined,
  );
  if (fallback) return fallback;

  const sorted = [...active].sort(
    (a, b) => Number(a.data.sortOrder ?? 0) - Number(b.data.sortOrder ?? 0),
  );
  return sorted.find((row) =>
    input.currency && row.data.currency === input.currency
  ) ?? sorted[0];
}

function resolveCategory(
  categories: EntityRow[],
  settings: IngestSettings,
  input: PaymentInput,
): EntityRow | undefined {
  const explicit = findByNameOrUuid(categories, input.category);
  if (explicit) return explicit;
  if (!input.merchant) return undefined;

  const merchant = normalize(input.merchant);
  for (const rule of settings.merchant_rules) {
    if (rule.match && merchant.includes(normalize(rule.match))) {
      const category = findByNameOrUuid(categories, rule.category);
      if (category) return category;
    }
  }
  return undefined;
}

/** Creates a category as the app's `Category.toJson` writes it. */
async function createCategory(
  db: SupabaseClient,
  userId: string,
  categories: EntityRow[],
  wanted: { name: string; emoji: string },
): Promise<EntityRow> {
  const existing = findByNameOrUuid(categories, wanted.name);
  if (existing) return existing;
  const uuid = crypto.randomUUID();
  const data: Json = {
    uuid,
    createdDate: new Date().toISOString(),
    name: wanted.name.slice(0, 48),
    iconCode: `CharacterFlowIcon:${wanted.emoji}`,
    colorSchemeName: null,
  };
  const { error } = await db.from("sync_entities").insert({
    user_id: userId,
    entity_type: "category",
    uuid,
    data,
    updated_by: "ingest:ai",
  });
  if (error) throw error;
  const row: EntityRow = { uuid, data };
  categories.push(row);
  return row;
}

/**
 * The category for a payment: an explicit one or a merchant rule first (the
 * user's own rules always win), then the AI's suggestion, which may create
 * a new category.
 */
async function chooseCategory(
  db: SupabaseClient,
  userId: string,
  categories: EntityRow[],
  settings: IngestSettings,
  input: PaymentInput,
  options: IngestOptions,
): Promise<{ category?: EntityRow; created?: string }> {
  const fromRules = resolveCategory(categories, settings, input);
  if (fromRules) return { category: fromRules };

  let suggestion = input.categorySuggestion;
  if (!suggestion && options.suggestCategory) {
    try {
      suggestion = (await options.suggestCategory()) ?? undefined;
    } catch (e) {
      console.warn("AI categorization failed", e);
    }
  }
  if (suggestion?.existing) {
    return { category: findByNameOrUuid(categories, suggestion.existing) };
  }
  if (suggestion?.create) {
    const known = findByNameOrUuid(categories, suggestion.create.name);
    if (known) return { category: known };
    const category = await createCategory(
      db,
      userId,
      categories,
      suggestion.create,
    );
    return { category, created: String(category.data.name) };
  }
  return {};
}

const sourceTag = (source: IngestSource) => `ingest:source:${source}`;

const SOURCE_LABEL: Record<IngestSource, string> = {
  apple_pay: "Apple Pay",
  email: "Gmail",
  api: "API",
  receipt: "Receipt photo",
};

/**
 * The same purchase often arrives twice (Wallet notification and bank
 * e-mail). A transaction matches when it has the same amount and direction,
 * happened within the dedupe window, and wasn't already matched by this
 * source (so two identical coffees paid with Apple Pay stay two).
 */
async function findDuplicate(
  db: SupabaseClient,
  userId: string,
  input: PaymentInput,
  signedAmount: number,
  date: Date,
  windowHours: number,
): Promise<EntityRow | undefined> {
  const windowMs = windowHours * 3600 * 1000;
  const { data, error } = await db
    .from("sync_entities")
    .select("uuid, data")
    .eq("user_id", userId)
    .eq("entity_type", "transaction")
    .eq("deleted", false)
    .gte(
      "data->>transactionDate",
      new Date(date.getTime() - windowMs).toISOString(),
    )
    .lte(
      "data->>transactionDate",
      new Date(date.getTime() + windowMs).toISOString(),
    );
  if (error) throw error;

  const candidates = ((data ?? []) as EntityRow[]).filter(({ data: tx }) => {
    const tags = (tx.extraTags as string[] | undefined) ?? [];
    return tx.isDeleted !== true &&
      Math.abs(Number(tx.amount) - signedAmount) < 0.005 &&
      (!input.currency || tx.currency === input.currency) &&
      !tags.includes(sourceTag(input.source)) &&
      // Transfers are never purchases
      !String(tx.extra ?? "").includes("@flow/default-transfer");
  });

  const distance = (row: EntityRow) =>
    Math.abs(
      new Date(String(row.data.transactionDate)).getTime() - date.getTime(),
    );
  return candidates.sort((a, b) => distance(a) - distance(b))[0];
}

async function recordEvent(
  db: SupabaseClient,
  userId: string,
  input: PaymentInput,
  result: IngestResult,
  error?: string,
) {
  const { error: insertError } = await db.from("ingest_events").insert({
    user_id: userId,
    source: input.source,
    external_id: input.externalId ?? null,
    status: result.status,
    parsed: input.parsed ?? {
      amount: input.amount,
      currency: input.currency,
      merchant: input.merchant,
      card: input.card,
      date: input.date,
    },
    summary: result.summary,
    transaction_uuid: result.transactionUuid ?? null,
    error: error ?? null,
  });
  if (insertError) console.warn("Failed to record ingest event", insertError);
}

/**
 * Whether this payment was already handled. A previous attempt that failed
 * (e.g. before any account was synced) doesn't count: its record is removed
 * so the payment can be imported now.
 */
export async function isAlreadyProcessed(
  db: SupabaseClient,
  userId: string,
  source: IngestSource,
  externalId?: string,
): Promise<boolean> {
  if (!externalId) return false;
  const { data } = await db
    .from("ingest_events")
    .select("id, status")
    .eq("user_id", userId)
    .eq("source", source)
    .eq("external_id", externalId)
    .maybeSingle();
  if (data == null) return false;
  if (data.status !== "error") return true;

  await db.from("ingest_events").delete().eq("id", data.id);
  return false;
}

export async function recordIgnored(
  db: SupabaseClient,
  userId: string,
  input: Omit<PaymentInput, "amount"> & { amount?: number },
  summary: string,
): Promise<IngestResult> {
  const result: IngestResult = { status: "ignored", summary };
  await recordEvent(db, userId, { amount: 0, ...input }, result);
  return result;
}

export async function ingestPayment(
  db: SupabaseClient,
  userId: string,
  input: PaymentInput,
  options: IngestOptions = {},
): Promise<IngestResult> {
  if (await isAlreadyProcessed(db, userId, input.source, input.externalId)) {
    return { status: "duplicate", summary: "Already processed" };
  }

  try {
    if (!Number.isFinite(input.amount) || input.amount <= 0) {
      throw new Error("Invalid amount");
    }

    const [settings, accounts, categories] = await Promise.all([
      loadSettings(db, userId),
      loadEntities(db, userId, "account"),
      loadEntities(db, userId, "category"),
    ]);

    const account = resolveAccount(accounts, settings, input);
    if (!account) {
      throw new NoAccountsError();
    }

    const date = input.date && !Number.isNaN(Date.parse(input.date))
      ? new Date(input.date)
      : new Date();
    const signedAmount = (input.type === "income" ? 1 : -1) *
      Math.round(input.amount * 100) / 100;
    const accountCurrency = String(account.data.currency);
    const label = SOURCE_LABEL[input.source];

    const duplicate = await findDuplicate(
      db,
      userId,
      { ...input, currency: input.currency ?? accountCurrency },
      signedAmount,
      date,
      settings.dedupe_window_hours,
    );

    if (duplicate) {
      const tx = duplicate.data;
      const tags = new Set((tx.extraTags as string[] | undefined) ?? []);
      tags.add(sourceTag(input.source));
      const patched: Json = { ...tx, extraTags: [...tags] };
      if (!tx.title && input.merchant) patched.title = input.merchant;
      let created: string | undefined;
      if (!tx.categoryUuid) {
        const choice = await chooseCategory(
          db,
          userId,
          categories,
          settings,
          input,
          options,
        );
        if (choice.category) patched.categoryUuid = choice.category.uuid;
        created = choice.created;
      }

      const { error } = await db
        .from("sync_entities")
        .update({ data: patched, updated_by: `ingest:${input.source}` })
        .eq("user_id", userId)
        .eq("entity_type", "transaction")
        .eq("uuid", duplicate.uuid);
      if (error) throw error;

      const result: IngestResult = {
        status: "duplicate",
        transactionUuid: duplicate.uuid,
        summary: `${label}: matched existing "${
          tx.title ?? ""
        }" (${signedAmount})`,
        ...(created ? { createdCategory: created } : {}),
      };
      await recordEvent(db, userId, input, result);
      return result;
    }

    const { category, created } = await chooseCategory(
      db,
      userId,
      categories,
      settings,
      input,
      options,
    );
    const notes: string[] = [];
    if (input.notes) notes.push(input.notes);
    notes.push(`_Imported automatically from ${label}_`);
    if (input.card) notes.push(`Card: ${input.card}`);
    const foreignCurrency = input.currency &&
      input.currency !== accountCurrency;
    if (foreignCurrency) {
      notes.push(
        `⚠️ Original amount: ${input.amount} ${input.currency} — review the converted amount.`,
      );
    }

    const uuid = crypto.randomUUID();
    const transaction: Json = {
      uuid,
      createdDate: new Date().toISOString(),
      transactionDate: date.toISOString(),
      isDeleted: false,
      deletedDate: null,
      title: input.merchant?.slice(0, 256) ?? label,
      description: notes.join("\n\n"),
      location: null,
      amount: signedAmount,
      isPending: settings.mark_pending || Boolean(foreignCurrency),
      currency: accountCurrency,
      subtype: null,
      extra: null,
      extraTags: ["flow:ingest", sourceTag(input.source)],
      tagsUuids: [],
      attachmentsUuids: [],
      categoryUuid: category?.uuid ?? null,
      accountUuid: account.uuid,
    };

    const { error } = await db.from("sync_entities").insert({
      user_id: userId,
      entity_type: "transaction",
      uuid,
      data: transaction,
      updated_by: `ingest:${input.source}`,
    });
    if (error) throw error;

    const result: IngestResult = {
      status: "imported",
      transactionUuid: uuid,
      summary:
        `${label}: ${transaction.title} ${signedAmount} ${accountCurrency} → ${account.data.name}` +
        (category ? ` · ${category.data.name}` : "") +
        (created ? " (new category)" : ""),
      ...(created ? { createdCategory: created } : {}),
    };
    await recordEvent(db, userId, input, result);
    return result;
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    const result: IngestResult = {
      status: "error",
      summary: message,
      ...(e instanceof NoAccountsError ? { code: "no_accounts" as const } : {}),
    };
    await recordEvent(db, userId, input, result, message);
    return result;
  }
}
