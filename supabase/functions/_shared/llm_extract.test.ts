// Run with: node --test supabase/functions/_shared/llm_extract.test.ts
// (Node >= 22.18 strips TypeScript types natively.)
import assert from "node:assert/strict";
import { afterEach, test } from "node:test";

import {
  clearCatalogCache,
  extractWithLlm,
  MODELS_URL,
  parseLlmAnswer,
  toModelInfo,
} from "./llm_extract.ts";

const realFetch = globalThis.fetch;
afterEach(() => {
  globalThis.fetch = realFetch;
  clearCatalogCache();
});

const email = {
  from: "alertas@banco.es",
  subject: "Compra con tarjeta",
  text: "Has pagado 12,50 EUR en MERCADONA con tu tarjeta ****1234",
  date: "2026-12-16T10:00:00Z",
};

const goodAnswer = JSON.stringify({
  is_payment: true,
  amount: 12.5,
  currency: "eur",
  merchant: "MERCADONA",
  card_last4: "****1234",
  type: "expense",
});

const config = { apiKey: "k" };

// A slice of https://opencode.ai/inference/go/v1/models
const catalog = {
  data: [
    {
      id: "deepseek-v4.1-flash",
      type: "chat",
      modalities: { input: ["text", "image/png"], output: ["text"] },
      capabilities: { reasoning: { effort: ["low", "high", "max"] } },
      api: { "chat-completions": {} },
    },
    {
      id: "muse-ember-1.1",
      type: "chat",
      modalities: { input: ["text", "image/png"], output: ["text"] },
      capabilities: { reasoning: { effort: ["low", "high"] } },
      api: { responses: {} },
    },
    {
      id: "text-only",
      type: "chat",
      modalities: { input: ["text"], output: ["text"] },
      api: { "chat-completions": {} },
    },
  ],
};

function responsesReply(text: string): Response {
  return new Response(JSON.stringify({
    status: "completed",
    output: [
      { type: "reasoning", summary: [] },
      { type: "message", content: [{ type: "output_text", text }] },
    ],
  }));
}

/** Serves the catalog, and the model answers through [answer]. */
function mockFetch(
  answer: (url: string, body: Record<string, unknown>) => Response,
) {
  const calls: { url: string; body: Record<string, unknown> }[] = [];
  globalThis.fetch = ((url: string, init?: RequestInit) => {
    if (url === MODELS_URL) {
      return Promise.resolve(new Response(JSON.stringify(catalog)));
    }
    const body = JSON.parse(String(init?.body));
    calls.push({ url, body });
    return Promise.resolve(answer(url, body));
  }) as typeof fetch;
  return calls;
}

function reply(content: string, status = 200): Response {
  return new Response(
    JSON.stringify({
      choices: [{ finish_reason: "stop", message: { content } }],
    }),
    { status },
  );
}

test("parseLlmAnswer validates and normalizes", () => {
  assert.deepEqual(parseLlmAnswer("```json\n" + goodAnswer + "\n```"), {
    is_payment: true,
    amount: 12.5,
    currency: "EUR",
    merchant: "MERCADONA",
    card_last4: "1234",
    type: "expense",
  });
  assert.equal(parseLlmAnswer("not json"), null);
  assert.equal(parseLlmAnswer('{"is_payment":true,"amount":"12"}'), null);
});

test("toModelInfo keeps only image-capable chat models", () => {
  assert.deepEqual(toModelInfo(catalog.data[1]), {
    id: "muse-ember-1.1",
    api: "responses",
    efforts: ["low", "high"],
  });
  assert.equal(toModelInfo(catalog.data[2]), null);
});

test("returns null without an API key", async () => {
  assert.equal(await extractWithLlm(email, null), null);
  assert.equal(await extractWithLlm(email, { apiKey: " " }), null);
});

test("uses the primary model with high reasoning and a JSON schema", async () => {
  const calls = mockFetch(() => reply(goodAnswer));

  const out = await extractWithLlm(email, config);
  assert.equal(out?.model, "deepseek-v4.1-flash");
  assert.equal(out?.payment?.amount, 12.5);
  assert.equal(out?.payment?.cardLast4, "1234");
  assert.equal(calls.length, 1);
  assert.equal(calls[0].body.reasoning_effort, "high");
  assert.equal(
    (calls[0].body.response_format as { type: string }).type,
    "json_schema",
  );
});

test("falls back to Muse Ember on the Responses API", async () => {
  const calls = mockFetch((_url, body) => {
    if (body.model === "deepseek-v4.1-flash") {
      return reply("I think it's a payment", 200);
    }
    return responsesReply(goodAnswer);
  });

  const out = await extractWithLlm(email, config);
  assert.deepEqual(calls.map((c) => c.body.model), [
    "deepseek-v4.1-flash",
    "muse-ember-1.1",
  ]);
  assert.match(calls[0].url, /\/chat\/completions$/);
  assert.match(calls[1].url, /\/responses$/);
  assert.deepEqual(calls[1].body.reasoning, { effort: "high" });
  assert.equal(
    (calls[1].body.text as { format: { type: string } }).format.type,
    "json_schema",
  );
  assert.equal(out?.model, "muse-ember-1.1");
  assert.equal(out?.payment?.merchant, "MERCADONA");

  mockFetch(() => reply("", 500));
  await assert.rejects(extractWithLlm(email, config), /All models failed/);
});

test("uses the user's models and skips ones that can't read images", async () => {
  const calls = mockFetch(() => responsesReply(goodAnswer));
  const out = await extractWithLlm(email, {
    apiKey: "k",
    model: "text-only",
    fallbackModel: "muse-ember-1.1",
  });
  assert.deepEqual(calls.map((c) => c.body.model), ["muse-ember-1.1"]);
  assert.equal(out?.model, "muse-ember-1.1");
});

test("not a payment gives a null payment", async () => {
  mockFetch(() =>
    reply(JSON.stringify({
      is_payment: false,
      amount: 0,
      currency: "",
      merchant: "",
      card_last4: "",
      type: "expense",
    }))
  );
  const out = await extractWithLlm(email, config);
  assert.equal(out?.payment, null);
});
