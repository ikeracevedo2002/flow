// POST /functions/v1/ingest-email
//
// Receives bank notification e-mails forwarded by the Gmail Apps Script
// (integrations/gmail/FlowGmailSync.gs), detects payments and stores them as
// Flow transactions.
//
// Headers: Authorization: Bearer flw_xxx
// Body: { messageId, from, subject, date, text?, html? }
import { parsePaymentEmail } from "../_shared/email_parser.ts";
import {
  adminClient,
  authenticate,
  corsHeaders,
  ingestPayment,
  isAlreadyProcessed,
  jsonResponse,
  recordIgnored,
} from "../_shared/ingest.ts";
import { extractWithLlm, type LlmConfig } from "../_shared/llm_extract.ts";
import type { SupabaseClient } from "npm:@supabase/supabase-js@2";

const MIN_CONFIDENCE = 0.7;

/** The user's OpenCode Go key and models, or null if they saved no key. */
async function llmConfig(
  db: SupabaseClient,
  userId: string,
): Promise<LlmConfig | null> {
  const [{ data: credentials }, { data: settings }] = await Promise.all([
    db.from("llm_credentials").select("api_key").eq("user_id", userId)
      .maybeSingle(),
    db.from("ingest_settings").select("llm_model, llm_fallback_model")
      .eq("user_id", userId).maybeSingle(),
  ]);
  if (!credentials?.api_key) return null;
  return {
    apiKey: credentials.api_key,
    model: settings?.llm_model,
    fallbackModel: settings?.llm_fallback_model,
  };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") return jsonResponse({ error: "POST only" }, 405);

  const db = adminClient();
  const userId = await authenticate(db, req);
  if (!userId) return jsonResponse({ error: "Invalid token" }, 401);

  let email: Record<string, string | undefined>;
  try {
    email = await req.json();
  } catch {
    return jsonResponse({ error: "Body must be JSON" }, 400);
  }

  const externalId = email.messageId;
  if (await isAlreadyProcessed(db, userId, "email", externalId)) {
    return jsonResponse({ status: "duplicate", summary: "Already processed" });
  }

  const input = {
    from: email.from,
    subject: email.subject,
    text: email.text,
    html: email.html,
    date: email.date,
  };

  let parsed = parsePaymentEmail(input);
  let parser = "rules";

  if (!parsed || parsed.confidence < MIN_CONFIDENCE) {
    try {
      const fromLlm = await extractWithLlm(input, await llmConfig(db, userId));
      if (fromLlm) {
        // The model saying "not a payment" overrides weak heuristics
        parsed = fromLlm.payment;
        parser = `llm:${fromLlm.model}`;
      }
    } catch (e) {
      console.warn("LLM extraction failed, keeping heuristics", e);
    }
  }

  if (!parsed) {
    const result = await recordIgnored(db, userId, {
      source: "email",
      externalId,
      parsed: { from: email.from, subject: email.subject },
    }, `Not a payment: ${email.subject ?? ""}`);
    return jsonResponse(result);
  }

  const result = await ingestPayment(db, userId, {
    source: "email",
    externalId,
    amount: parsed.amount,
    currency: parsed.currency,
    type: parsed.type,
    merchant: parsed.merchant,
    card: parsed.cardLast4,
    date: parsed.date,
    parsed: { ...parsed, parser, from: email.from, subject: email.subject },
  });

  return jsonResponse(result, result.status === "error" ? 422 : 200);
});
