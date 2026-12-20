// POST /functions/v1/ingest
//
// Generic payment ingestion. Used by the iOS "Log Card Payment" intent (Apple
// Pay / Wallet automation in Shortcuts) and by anything else that can do an
// HTTP request.
//
// Headers: Authorization: Bearer flw_xxx   (personal token from Flow)
// Body (JSON):
//   amount     number | string   required ("12,34 €" is fine)
//   currency   string            optional ISO 4217
//   merchant   string            optional
//   card       string            optional, card/pass name ("BBVA Visa")
//   account    string            optional, Flow account name or uuid
//   category   string            optional, Flow category name or uuid
//   type       "expense"|"income" optional (default expense)
//   date       ISO 8601          optional (default now)
//   notes      string            optional
//   source     "apple_pay"|"api" optional (default api)
//   id         string            optional idempotency key
import { findAmounts, parseLocalizedNumber } from "../_shared/email_parser.ts";
import {
  adminClient,
  aiCategorizer,
  authenticate,
  corsHeaders,
  httpStatusOf,
  ingestPayment,
  jsonResponse,
  loadAiSettings,
} from "../_shared/ingest.ts";

function parseAmount(raw: unknown): { amount: number; currency?: string } {
  if (typeof raw === "number") return { amount: Math.abs(raw) };
  const text = String(raw ?? "");
  const [match] = findAmounts(text);
  if (match) return { amount: match.amount, currency: match.currency };
  return { amount: Math.abs(parseLocalizedNumber(text) ?? NaN) };
}

const str = (value: unknown) =>
  typeof value === "string" && value.trim() ? value.trim() : undefined;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") return jsonResponse({ error: "POST only" }, 405);

  const db = adminClient();
  const userId = await authenticate(db, req);
  if (!userId) return jsonResponse({ error: "Invalid token" }, 401);

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return jsonResponse({ error: "Body must be JSON" }, 400);
  }

  const { amount, currency } = parseAmount(body.amount);
  const type = body.type === "income" ? "income" : "expense";
  const ai = await loadAiSettings(db, userId);
  const result = await ingestPayment(db, userId, {
    source: body.source === "apple_pay" ? "apple_pay" : "api",
    externalId: str(body.id),
    amount,
    currency: str(body.currency)?.toUpperCase() ?? currency,
    type,
    merchant: str(body.merchant),
    card: str(body.card),
    account: str(body.account),
    category: str(body.category),
    notes: str(body.notes),
    date: str(body.date),
  }, {
    suggestCategory: aiCategorizer(db, userId, ai, {
      merchant: str(body.merchant),
      amount,
      type,
      text: str(body.notes),
    }),
  });

  return jsonResponse(result, httpStatusOf(result));
});
