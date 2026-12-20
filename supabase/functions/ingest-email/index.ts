// POST /functions/v1/ingest-email
//
// Receives bank notification e-mails forwarded by the Gmail Apps Script
// (integrations/gmail/FlowGmailSync.gs), detects payments and stores them as
// Flow transactions.
//
// Headers: Authorization: Bearer flw_xxx
// Body: { messageId, from, subject, date, text?, html?,
//         images?: [{ mimeType, data (base64) }] }  (receipt attachments)
import { parsePaymentEmail } from "../_shared/email_parser.ts";
import {
  adminClient,
  aiCategorizer,
  authenticate,
  corsHeaders,
  httpStatusOf,
  ingestPayment,
  isAlreadyProcessed,
  jsonResponse,
  loadAccountContext,
  loadAiSettings,
  loadCategoryContext,
  recordIgnored,
} from "../_shared/ingest.ts";
import {
  type CategorySuggestion,
  extractWithLlm,
  type LlmImage,
  type MovementKind,
  OWN_MONEY_KINDS,
  readImages,
} from "../_shared/llm_extract.ts";
import { ingestRateEmail } from "../_shared/yields.ts";

const MIN_CONFIDENCE = 0.7;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") return jsonResponse({ error: "POST only" }, 405);

  const db = adminClient();
  const userId = await authenticate(db, req);
  if (!userId) return jsonResponse({ error: "Invalid token" }, 401);

  let email: Record<string, string | undefined>;
  let images: LlmImage[];
  try {
    const body = await req.json();
    images = readImages(body.images);
    email = body;
  } catch (e) {
    const message = e instanceof SyntaxError
      ? "Body must be JSON"
      : (e as Error).message;
    return jsonResponse({ error: message }, 400);
  }

  const externalId = email.messageId;
  if (await isAlreadyProcessed(db, userId, "email", externalId)) {
    return jsonResponse({ status: "duplicate", summary: "Already processed" });
  }

  // Rate announcements for accounts with a yield ("tu tasa es 9,25% E.A.")
  try {
    const rateSummary = await ingestRateEmail(db, userId, email);
    if (rateSummary) {
      return jsonResponse({ status: "imported", summary: rateSummary });
    }
  } catch (e) {
    console.error("Rate e-mail check failed, reading it as a payment", e);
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
  let categorySuggestion: CategorySuggestion | undefined;
  let account: string | undefined;
  let kind: MovementKind | undefined;
  const ai = await loadAiSettings(db, userId);

  // The rules are trusted only when they found everything; a payment without
  // a merchant (or a weak match) goes to the AI, which knows the accounts.
  const rulesUnsure = !parsed || parsed.confidence < MIN_CONFIDENCE ||
    !parsed.merchant;
  if (rulesUnsure && ai.capabilities.createTransactions) {
    try {
      const fromLlm = await extractWithLlm(
        input,
        ai.config,
        images,
        await loadCategoryContext(db, userId, ai),
        await loadAccountContext(db, userId),
      );
      if (fromLlm) {
        // The model saying "not a payment" overrides weak heuristics
        parsed = fromLlm.payment;
        parser = `llm:${fromLlm.model}`;
        categorySuggestion = fromLlm.category;
        account = fromLlm.account;
        kind = fromLlm.kind;
      }
    } catch (e) {
      console.warn("LLM extraction failed, keeping heuristics", e);
    }
  }

  // Moving the user's own money isn't spending: Flow records those as
  // transfers, which the user (or the MCP) creates with both accounts.
  if (parsed && kind && OWN_MONEY_KINDS.includes(kind)) {
    const result = await recordIgnored(db, userId, {
      source: "email",
      externalId,
      parsed: { ...parsed, parser, kind, account, subject: email.subject },
    }, `Own money (${kind}), not imported as spending: ${email.subject ?? ""}`);
    return jsonResponse(result);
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
    sender: email.from,
    account,
    date: parsed.date,
    parsed: {
      ...parsed,
      parser,
      kind,
      from: email.from,
      subject: email.subject,
      images: images.length,
      category: categorySuggestion,
    },
    categorySuggestion,
  }, {
    // Mails the rules read alone get categorized by the AI when allowed
    suggestCategory: categorySuggestion ? undefined : aiCategorizer(
      db,
      userId,
      ai,
      {
        merchant: parsed.merchant,
        amount: parsed.amount,
        type: parsed.type,
        text: email.subject,
      },
    ),
  });

  return jsonResponse(result, httpStatusOf(result));
});
