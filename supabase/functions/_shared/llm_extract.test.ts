// Run with: node --test supabase/functions/_shared/llm_extract.test.ts
// (Node >= 22.18 strips TypeScript types natively.)
import assert from "node:assert/strict";
import { afterEach, test } from "node:test";

import { extractWithLlm, parseLlmAnswer } from "./llm_extract.ts";

const vars: Record<string, string> = {};
(globalThis as Record<string, unknown>).Deno = {
  env: { get: (name: string) => vars[name] },
};

const realFetch = globalThis.fetch;
afterEach(() => {
  globalThis.fetch = realFetch;
  for (const k of Object.keys(vars)) delete vars[k];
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

test("returns null without OPENCODE_API_KEY", async () => {
  assert.equal(await extractWithLlm(email), null);
});

test("uses the primary model with high reasoning and a JSON schema", async () => {
  vars.OPENCODE_API_KEY = "k";
  const bodies: Record<string, unknown>[] = [];
  globalThis.fetch = (async (_url: string, init: RequestInit) => {
    bodies.push(JSON.parse(String(init.body)));
    return reply(goodAnswer);
  }) as typeof fetch;

  const out = await extractWithLlm(email);
  assert.equal(out?.model, "deepseek-v4.1-flash");
  assert.equal(out?.payment?.amount, 12.5);
  assert.equal(out?.payment?.cardLast4, "1234");
  assert.equal(bodies.length, 1);
  assert.equal(bodies[0].reasoning_effort, "high");
  assert.equal(
    (bodies[0].response_format as { type: string }).type,
    "json_schema",
  );
});

test("falls back when the primary fails or answers badly", async () => {
  vars.OPENCODE_API_KEY = "k";
  const models: string[] = [];
  globalThis.fetch = (async (_url: string, init: RequestInit) => {
    const { model } = JSON.parse(String(init.body));
    models.push(model);
    return model === "deepseek-v4.1-flash"
      ? reply("I think it's a payment", 200)
      : reply(goodAnswer);
  }) as typeof fetch;

  const out = await extractWithLlm(email);
  assert.deepEqual(models, ["deepseek-v4.1-flash", "deepseek-v4.1-flash-fast"]);
  assert.equal(out?.model, "deepseek-v4.1-flash-fast");

  globalThis.fetch = (async () => reply("", 500)) as typeof fetch;
  await assert.rejects(extractWithLlm(email), /All models failed/);
});

test("not a payment gives a null payment", async () => {
  vars.OPENCODE_API_KEY = "k";
  globalThis.fetch = (async () =>
    reply(JSON.stringify({
      is_payment: false,
      amount: 0,
      currency: "",
      merchant: "",
      card_last4: "",
      type: "expense",
    }))) as typeof fetch;
  const out = await extractWithLlm(email);
  assert.equal(out?.payment, null);
});
