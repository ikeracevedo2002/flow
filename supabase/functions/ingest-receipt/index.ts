// POST /functions/v1/ingest-receipt
//
// Reads a photo of a receipt with the user's AI models (OpenCode Go, set in
// Flow Cloud settings) and stores it as a Flow transaction. A purchase that
// already arrived from Apple Pay or Gmail is matched instead of duplicated.
//
// Auth: the app/web session (Authorization: Bearer <JWT>) or a personal
// token (Bearer flw_xxx, e.g. from an iOS Shortcut).
// Body: {
//   image: { mimeType, data (base64) },   // or a data: URL in "data"
//   utcOffsetMinutes?: number,  // device offset, e.g. 60 in Madrid in winter
//   note?: string,              // optional hint, e.g. "dinner with friends"
//   account?: string            // account name or uuid
// }
import {
  adminClient,
  authenticate,
  corsHeaders,
  ingestPayment,
  jsonResponse,
  loadAiSettings,
  loadCategoryContext,
  recordIgnored,
} from "../_shared/ingest.ts";
import {
  type CategorySuggestion,
  extractReceiptWithLlm,
  type LlmImage,
  type LlmReceipt,
  readImages,
  receiptDate,
} from "../_shared/llm_extract.ts";

async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(value),
  );
  return [...new Uint8Array(digest)]
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

function receiptNotes(receipt: LlmReceipt, note?: string): string {
  const lines: string[] = [];
  if (note?.trim()) lines.push(note.trim().slice(0, 500));
  if (receipt.items.length > 0) {
    lines.push(
      receipt.items
        .map((item) => `- ${item.name}: ${item.amount}`)
        .join("\n"),
    );
  }
  return lines.join("\n\n");
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") return jsonResponse({ error: "POST only" }, 405);

  const db = adminClient();
  const userId = await authenticate(db, req, { allowSession: true });
  if (!userId) return jsonResponse({ error: "Invalid token" }, 401);

  let image: LlmImage;
  let body: Record<string, unknown>;
  try {
    body = await req.json();
    const [first] = readImages([body.image], 1);
    if (!first) throw new Error("image is required");
    image = first;
  } catch (e) {
    const message = e instanceof SyntaxError
      ? "Body must be JSON"
      : (e as Error).message;
    return jsonResponse({ error: message }, 400);
  }

  const ai = await loadAiSettings(db, userId);
  const config = ai.config;
  if (!ai.capabilities.createTransactions) {
    return jsonResponse({
      status: "error",
      error: "capability_disabled",
      summary:
        "Creating transactions with AI is turned off in the AI settings.",
    }, 403);
  }
  if (!config) {
    return jsonResponse({
      status: "error",
      error: "no_api_key",
      summary:
        "Add your OpenCode Go API key in Flow Cloud settings to read receipts.",
    }, 400);
  }

  const note = typeof body.note === "string" ? body.note : undefined;
  // Same photo twice → same id, so a retry doesn't create a second expense
  const externalId = `img:${await sha256Hex(image.data)}`;

  let receipt: LlmReceipt;
  let model: string;
  let category: CategorySuggestion | undefined;
  try {
    const result = await extractReceiptWithLlm(
      image,
      config,
      note,
      await loadCategoryContext(db, userId, ai),
    );
    if (!result) throw new Error("No API key");
    ({ receipt, model, category } = result);
  } catch (e) {
    console.warn("Receipt extraction failed", e);
    return jsonResponse({
      status: "error",
      error: "llm_failed",
      summary: (e as Error).message,
    }, 502);
  }

  if (!receipt.is_receipt || !(receipt.total > 0)) {
    // No externalId: the same photo may be retried with other models
    const result = await recordIgnored(db, userId, {
      source: "receipt",
      parsed: { model, receipt },
    }, "Not a readable receipt");
    return jsonResponse({ ...result, receipt });
  }

  const offset = Number(body.utcOffsetMinutes);
  const result = await ingestPayment(db, userId, {
    source: "receipt",
    externalId,
    amount: receipt.total,
    type: receipt.type,
    currency: /^[A-Z]{3}$/.test(receipt.currency)
      ? receipt.currency
      : undefined,
    merchant: receipt.merchant || undefined,
    card: receipt.card_last4 || undefined,
    account: typeof body.account === "string" ? body.account : undefined,
    date: receiptDate(
      receipt,
      Number.isFinite(offset) && Math.abs(offset) <= 14 * 60 ? offset : 0,
    ),
    notes: receiptNotes(receipt, note),
    parsed: { model, receipt, category },
    categorySuggestion: category,
  });

  return jsonResponse(
    { ...result, receipt },
    result.status === "error" ? 422 : 200,
  );
});
