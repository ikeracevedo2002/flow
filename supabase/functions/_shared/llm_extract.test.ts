// Run with: node --test supabase/functions/_shared/llm_extract.test.ts
// (Node >= 22.18 strips TypeScript types natively.)
import assert from "node:assert/strict";
import { afterEach, test } from "node:test";

import {
  categorizeWithLlm,
  categoryContextFor,
  clearCatalogCache,
  DEFAULT_CAPABILITIES,
  extractReceiptWithLlm,
  extractWithLlm,
  MODELS_URL,
  parseLlmAnswer,
  parseReceiptAnswer,
  readAccountAnswer,
  readCapabilities,
  readCategoryAnswer,
  readImages,
  receiptDate,
  SCHEMA,
  toModelInfo,
  withAccountFields,
  withCategoryFields,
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

const receiptAnswer = JSON.stringify({
  is_receipt: true,
  total: 23.4,
  currency: "eur",
  merchant: "Bar Pepe",
  date: "2026-12-15",
  time: "9:05",
  card_last4: "",
  type: "expense",
  items: [{ name: "Menú", amount: 23.4 }, { name: 5, amount: "x" }],
});

const photo = { mimeType: "image/jpeg", data: "aGVsbG8=" };

test("readImages validates type, encoding and size", () => {
  assert.deepEqual(readImages([{ data: "data:image/jpg;base64,aGVs bG8=" }]), [
    { mimeType: "image/jpeg", data: "aGVsbG8=" },
  ]);
  assert.deepEqual(readImages(undefined), []);
  assert.throws(
    () => readImages([{ mimeType: "image/heic", data: "aGVsbG8=" }]),
    /unsupported type/,
  );
  assert.throws(
    () => readImages([{ mimeType: "image/png", data: "not base64!" }]),
    /base64/,
  );
  assert.throws(
    () => readImages([{ mimeType: "image/png", data: "A".repeat(8_000_000) }]),
    /5 MB/,
  );
  assert.equal(readImages([photo, photo, photo, photo]).length, 3);
});

test("parseReceiptAnswer normalizes and drops bad items", () => {
  const receipt = parseReceiptAnswer(receiptAnswer);
  assert.equal(receipt?.currency, "EUR");
  assert.equal(receipt?.time, "09:05");
  assert.deepEqual(receipt?.items, [{ name: "Menú", amount: 23.4 }]);
  assert.equal(
    parseReceiptAnswer('{"is_receipt":true,"total":1}'),
    null,
  );
  assert.equal(
    parseReceiptAnswer(receiptAnswer.replace('"2026-12-15"', '"15/12/2026"'))
      ?.date,
    "",
  );
});

test("receiptDate applies the device offset and rejects odd dates", () => {
  const now = new Date("2026-12-16T10:00:00Z");
  // 09:05 in Madrid (UTC+1) is 08:05 UTC
  assert.equal(
    receiptDate({ date: "2026-12-15", time: "09:05" }, 60, now),
    "2026-12-15T08:05:00.000Z",
  );
  assert.equal(
    receiptDate({ date: "2026-12-15", time: "" }, 0, now),
    "2026-12-15T12:00:00.000Z",
  );
  assert.equal(receiptDate({ date: "", time: "" }, 0, now), now.toISOString());
  assert.equal(
    receiptDate({ date: "2019-01-01", time: "" }, 0, now),
    now.toISOString(),
  );
});

test("sends the photo to chat models as an image_url part", async () => {
  const calls = mockFetch(() => reply(receiptAnswer));
  const out = await extractReceiptWithLlm(photo, config, "cena");

  assert.equal(out?.model, "deepseek-v4.1-flash");
  assert.equal(out?.receipt.total, 23.4);
  const messages = calls[0].body.messages as {
    content: { type: string; image_url?: { url: string } }[];
  }[];
  assert.deepEqual(messages[1].content[1], {
    type: "image_url",
    image_url: { url: "data:image/jpeg;base64,aGVsbG8=" },
  });
  assert.equal(
    (calls[0].body.response_format as { json_schema: { name: string } })
      .json_schema.name,
    "receipt",
  );
});

test("sends the photo to Responses models as an input_image", async () => {
  const calls = mockFetch((_url, body) =>
    body.model === "deepseek-v4.1-flash"
      ? reply("", 503)
      : responsesReply(receiptAnswer)
  );
  const out = await extractReceiptWithLlm(photo, config);

  assert.equal(out?.model, "muse-ember-1.1");
  const input = calls[1].body.input as {
    content: { type: string; image_url?: string }[];
  }[];
  assert.deepEqual(input[0].content[1], {
    type: "input_image",
    image_url: "data:image/jpeg;base64,aGVsbG8=",
  });
});

test("e-mails without images keep a plain text message", async () => {
  const calls = mockFetch(() => reply(goodAnswer));
  await extractWithLlm(email, config);
  const messages = calls[0].body.messages as { content: unknown }[];
  assert.equal(typeof messages[1].content, "string");

  const withImage = mockFetch(() => reply(goodAnswer));
  await extractWithLlm(email, config, [photo]);
  const parts = (withImage[0].body.messages as { content: unknown[] }[])[1]
    .content;
  assert.equal(parts.length, 2);
});

test("capabilities default and depend on each other", () => {
  assert.deepEqual(readCapabilities(null), DEFAULT_CAPABILITIES);
  assert.deepEqual(readCapabilities({ create_categories: true }), {
    createTransactions: true,
    assignCategories: true,
    createCategories: true,
  });
  // Creating categories needs categorizing
  assert.equal(
    readCapabilities({ assign_categories: false, create_categories: true })
      .createCategories,
    false,
  );
  assert.equal(
    readCapabilities({ create_transactions: "no" }).createTransactions,
    true,
  );
});

test("category context only when the AI may categorize", () => {
  const caps = readCapabilities({});
  assert.equal(
    categoryContextFor({ ...caps, assignCategories: false }, ["Food"]),
    null,
  );
  assert.equal(categoryContextFor(caps, []), null);
  assert.deepEqual(
    categoryContextFor({ ...caps, createCategories: true }, [" Food ", "Food"]),
    { names: ["Food"], allowCreate: true },
  );
});

test("schema gets the category fields the context allows", () => {
  const only = withCategoryFields(SCHEMA, {
    names: ["Food"],
    allowCreate: false,
  });
  assert.ok((only.required as string[]).includes("category"));
  assert.ok(!("new_category_name" in (only.properties as object)));
  const create = withCategoryFields(SCHEMA, { names: [], allowCreate: true });
  assert.ok((create.required as string[]).includes("new_category_emoji"));
  assert.equal(withCategoryFields(SCHEMA, null), SCHEMA);
});

test("category answers are validated against the user's categories", () => {
  const ctx = { names: ["Comer fuera", "Compras"], allowCreate: true };
  const answer = (o: object) => readCategoryAnswer(JSON.stringify(o), ctx);
  assert.deepEqual(answer({ category: "comer FUERA" }), {
    existing: "Comer fuera",
  });
  assert.deepEqual(
    answer({
      category: "",
      new_category_name: " Mascotas ",
      new_category_emoji: "🐶 dog",
    }),
    { create: { name: "Mascotas", emoji: "🐶" } },
  );
  // A "new" name that already exists is the existing one
  assert.deepEqual(answer({ category: "Nope", new_category_name: "compras" }), {
    existing: "Compras",
  });
  assert.deepEqual(
    answer({ new_category_name: "Gym", new_category_emoji: "x" }),
    { create: { name: "Gym", emoji: "🏷️" } },
  );
  // Without permission to create, proposals are dropped
  assert.equal(
    readCategoryAnswer(
      JSON.stringify({ category: "", new_category_name: "Gym" }),
      { ...ctx, allowCreate: false },
    ),
    undefined,
  );
  assert.equal(readCategoryAnswer("{}", null), undefined);
});

test("e-mail extraction sends categories and returns the choice", async () => {
  const calls = mockFetch(() =>
    reply(JSON.stringify({
      ...JSON.parse(goodAnswer),
      category: "",
      new_category_name: "Mascotas",
      new_category_emoji: "🐾",
    }))
  );
  const result = await extractWithLlm(email, config, [], {
    names: ["Compras"],
    allowCreate: true,
  });
  assert.deepEqual(result?.category, {
    create: { name: "Mascotas", emoji: "🐾" },
  });
  const sent = JSON.stringify(calls[0].body);
  assert.ok(sent.includes("Compras"));
  assert.ok(sent.includes("new_category_name"));
});

test("categorizeWithLlm picks an existing category", async () => {
  const calls = mockFetch(() => reply('{"category":"Compras"}'));
  const out = await categorizeWithLlm(
    { merchant: "Zara", amount: 30 },
    config,
    { names: ["Compras", "Comida"], allowCreate: false },
  );
  assert.deepEqual(out, { existing: "Compras" });
  assert.equal(calls.length, 1);
  assert.equal(
    await categorizeWithLlm({ merchant: "Zara", amount: 30 }, config, null),
    null,
  );
});

const accounts = {
  accounts: [
    { name: "Nubank", currency: "COP", type: "debit" },
    { name: "People Pass", currency: "COP", type: "debit" },
    { name: "RappiCard", currency: "COP", type: "other" },
  ],
  hints: [{ match: "7398", account: "People Pass" }],
  mainCurrency: "COP",
};

test("e-mail extraction tells the model the accounts and reads them back", async () => {
  const calls = mockFetch(() =>
    reply(JSON.stringify({
      ...JSON.parse(goodAnswer),
      account: "people pass",
      kind: "purchase",
    }))
  );
  const result = await extractWithLlm(email, config, [], null, accounts);
  assert.equal(result?.account, "People Pass");
  assert.equal(result?.kind, "purchase");
  const sent = JSON.stringify(calls[0].body);
  assert.ok(sent.includes("RappiCard"));
  assert.ok(sent.includes("7398"));
  assert.ok(sent.includes("bare"));
  assert.ok(sent.includes("own_transfer"));
});

test("account answers keep only the user's accounts and known kinds", () => {
  assert.deepEqual(
    readAccountAnswer('{"account":"Bancolombia","kind":"weird"}', accounts),
    {},
  );
  assert.deepEqual(
    readAccountAnswer('{"account":"nubank","kind":"own_transfer"}', accounts),
    { account: "Nubank", kind: "own_transfer" },
  );
  assert.deepEqual(readAccountAnswer('{"account":"Nubank"}', null), {});
});

test("schema gets account fields only with accounts", () => {
  assert.equal(withAccountFields(SCHEMA, null), SCHEMA);
  const schema = withAccountFields(SCHEMA, accounts) as {
    required: string[];
  };
  assert.ok(schema.required.includes("account"));
  assert.ok(schema.required.includes("kind"));
});
