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
import { extractWithLlm, llmAvailable } from "../_shared/llm_extract.ts";

const MIN_CONFIDENCE = 0.7;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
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

  if ((!parsed || parsed.confidence < MIN_CONFIDENCE) && llmAvailable()) {
    try {
      const fromLlm = await extractWithLlm(input);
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
