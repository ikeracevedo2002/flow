// Accounts with a yield: settings, rate history and rate-change e-mails.
// Interest itself is added by the database (accrue_yields, daily).
import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import { htmlToText } from "./email_parser.ts";
import { parseRateEmail, type YieldMatcher } from "./rate_email.ts";

export interface YieldInfo {
  accountUuid: string;
  enabled: boolean;
  emailKeywords: string[];
  /** Current percent E.A., null before the first rate. */
  annualRate: number | null;
  rateSince: string | null;
  rateSource: string | null;
}

export type RateSource = "manual" | "email" | "mcp";

export async function loadYields(
  db: SupabaseClient,
  userId: string,
): Promise<YieldInfo[]> {
  const [{ data: yields, error }, { data: rates, error: ratesError }] =
    await Promise.all([
      db.from("account_yields")
        .select("account_uuid, enabled, email_keywords")
        .eq("user_id", userId),
      db.from("yield_rates")
        .select("account_uuid, annual_rate, effective_from, source")
        .eq("user_id", userId)
        .lte("effective_from", new Date().toISOString().slice(0, 10))
        .order("effective_from", { ascending: false }),
    ]);
  if (error) throw error;
  if (ratesError) throw ratesError;
  return (yields ?? []).map((y) => {
    const current = (rates ?? []).find((r) =>
      r.account_uuid === y.account_uuid
    );
    return {
      accountUuid: y.account_uuid as string,
      enabled: y.enabled as boolean,
      emailKeywords: (y.email_keywords as string[]) ?? [],
      annualRate: current ? Number(current.annual_rate) : null,
      rateSince: (current?.effective_from as string) ?? null,
      rateSource: (current?.source as string) ?? null,
    };
  });
}

/** Creates or updates an account's yield; [rate] starts on [effectiveFrom]. */
export async function saveYield(
  db: SupabaseClient,
  userId: string,
  accountUuid: string,
  changes: {
    annualRate?: number;
    effectiveFrom?: string;
    emailKeywords?: string[];
    enabled?: boolean;
    source: RateSource;
    note?: string;
  },
): Promise<void> {
  const settings: Record<string, unknown> = {
    user_id: userId,
    account_uuid: accountUuid,
    updated_at: new Date().toISOString(),
  };
  if (changes.emailKeywords) settings.email_keywords = changes.emailKeywords;
  if (changes.enabled !== undefined) settings.enabled = changes.enabled;
  const { error } = await db.from("account_yields")
    .upsert(settings, { onConflict: "user_id,account_uuid" });
  if (error) throw error;

  if (changes.annualRate === undefined) return;
  const { error: rateError } = await db.from("yield_rates").upsert({
    user_id: userId,
    account_uuid: accountUuid,
    annual_rate: changes.annualRate,
    effective_from: changes.effectiveFrom ??
      new Date().toISOString().slice(0, 10),
    source: changes.source,
    note: changes.note ?? null,
  }, { onConflict: "user_id,account_uuid,effective_from" });
  if (rateError) throw rateError;
}

/** Sets the real balance; see reconcile_account_balance in the migration. */
export async function reconcileBalance(
  db: SupabaseClient,
  userId: string,
  accountUuid: string,
  balance: number,
  asInterest?: boolean,
): Promise<Record<string, unknown>> {
  const { data, error } = await db.rpc("reconcile_account_balance", {
    p_user: userId,
    p_account: accountUuid,
    p_balance: balance,
    p_as_interest: asInterest ?? null,
  });
  if (error) throw new Error(error.message);
  return data as Record<string, unknown>;
}

const formatRate = (rate: number) =>
  `${rate.toLocaleString("es", { maximumFractionDigits: 3 })} % E.A.`;

/**
 * If [email] announces the rate of one of the user's yields, saves it and
 * logs it; returns the summary, or null when it isn't such an e-mail.
 */
export async function ingestRateEmail(
  db: SupabaseClient,
  userId: string,
  email: {
    messageId?: string;
    from?: string;
    subject?: string;
    text?: string;
    html?: string;
    date?: string;
  },
): Promise<string | null> {
  const { data, error } = await db.from("account_yields")
    .select("account_uuid, email_keywords")
    .eq("user_id", userId)
    .eq("enabled", true);
  if (error) throw error;
  const matchers: YieldMatcher[] = (data ?? []).map((y) => ({
    accountUuid: y.account_uuid as string,
    keywords: (y.email_keywords as string[]) ?? [],
  }));
  if (!matchers.some((m) => m.keywords.length)) return null;

  const text = email.text?.trim() ? email.text : htmlToText(email.html ?? "");
  const change = parseRateEmail(
    { from: email.from, subject: email.subject, text },
    matchers,
  );
  if (!change) return null;

  const received = new Date(email.date ?? Date.now());
  const effectiveFrom =
    (Number.isNaN(received.getTime()) ? new Date() : received)
      .toISOString().slice(0, 10);
  const previous = (await loadYields(db, userId))
    .find((y) => y.accountUuid === change.accountUuid)?.annualRate ?? null;
  await saveYield(db, userId, change.accountUuid, {
    annualRate: change.annualRate,
    effectiveFrom,
    source: "email",
    note: change.excerpt,
  });

  const { data: account } = await db.from("sync_entities")
    .select("data")
    .eq("user_id", userId)
    .eq("entity_type", "account")
    .eq("uuid", change.accountUuid)
    .maybeSingle();
  const name = (account?.data as { name?: string } | null)?.name ?? "";
  const summary = previous === null || previous === change.annualRate
    ? `Tasa de ${name}: ${formatRate(change.annualRate)}`
    : `Tasa de ${name}: ${formatRate(previous)} → ${
      formatRate(change.annualRate)
    }`;

  await db.from("ingest_events").insert({
    user_id: userId,
    source: "email",
    external_id: email.messageId ?? null,
    status: "imported",
    summary,
    parsed: {
      kind: "rate",
      account: change.accountUuid,
      annual_rate: change.annualRate,
      effective_from: effectiveFrom,
      excerpt: change.excerpt,
      from: email.from,
      subject: email.subject,
    },
  });
  return summary;
}
