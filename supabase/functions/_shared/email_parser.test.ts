// Run with: node --test supabase/functions/_shared/email_parser.test.ts
// (Node >= 22.18 strips TypeScript types natively.)
import assert from "node:assert/strict";
import { test } from "node:test";

import {
  findAmounts,
  parseLocalizedNumber,
  parsePaymentEmail,
} from "./email_parser.ts";

test("parses localized numbers", () => {
  assert.equal(parseLocalizedNumber("12,50"), 12.5);
  assert.equal(parseLocalizedNumber("12.50"), 12.5);
  assert.equal(parseLocalizedNumber("1.234,56"), 1234.56);
  assert.equal(parseLocalizedNumber("1,234.56"), 1234.56);
  assert.equal(parseLocalizedNumber("1 234,56"), 1234.56);
  assert.equal(parseLocalizedNumber("1.234"), 1234);
  assert.equal(parseLocalizedNumber("1,234"), 1234);
  assert.equal(parseLocalizedNumber("7"), 7);
});

test("finds amounts with symbols and codes", () => {
  assert.deepEqual(
    findAmounts("Importe: 23,45 €").map((a) => [a.amount, a.currency]),
    [[23.45, "EUR"]],
  );
  assert.deepEqual(
    findAmounts("You spent US$1,020.10 at Store").map((a) => [
      a.amount,
      a.currency,
    ]),
    [[1020.1, "USD"]],
  );
  assert.deepEqual(
    findAmounts("Cargo de EUR 9.99").map((a) => [a.amount, a.currency]),
    [[9.99, "EUR"]],
  );
});

test("Spanish card purchase notification", () => {
  const parsed = parsePaymentEmail({
    subject: "Compra con tu tarjeta",
    text:
      "Has realizado una compra de 23,45 € en MERCADONA SA con tu tarjeta terminada en 1234 el 15/12/2026.",
  });
  assert.ok(parsed);
  assert.equal(parsed.amount, 23.45);
  assert.equal(parsed.currency, "EUR");
  assert.equal(parsed.merchant, "MERCADONA SA");
  assert.equal(parsed.cardLast4, "1234");
  assert.equal(parsed.type, "expense");
  assert.ok(parsed.confidence >= 0.9);
});

test("table-style notification with labelled fields (HTML)", () => {
  const parsed = parsePaymentEmail({
    subject: "Aviso de operación",
    html: `<table>
      <tr><td>Comercio:</td><td>AMAZON EU SARL</td></tr>
      <tr><td>Importe:</td><td>1.049,90&nbsp;EUR</td></tr>
      <tr><td>Tarjeta:</td><td>**** 9876</td></tr>
    </table>`,
  });
  assert.ok(parsed);
  assert.equal(parsed.amount, 1049.9);
  assert.equal(parsed.currency, "EUR");
  assert.equal(parsed.merchant, "AMAZON EU SARL");
  assert.equal(parsed.cardLast4, "9876");
});

test("English Apple Pay receipt", () => {
  const parsed = parsePaymentEmail({
    subject: "You spent £4.20 at Pret A Manger",
    text: "Your card ending in 4242 was used with Apple Pay.",
  });
  assert.ok(parsed);
  assert.equal(parsed.amount, 4.2);
  assert.equal(parsed.currency, "GBP");
  assert.equal(parsed.merchant, "Pret A Manger");
  assert.equal(parsed.isApplePay, true);
});

test("refund is income", () => {
  const parsed = parsePaymentEmail({
    subject: "Devolución en tu tarjeta",
    text: "Te hemos abonado una devolución de 15,00 € de ZARA.",
  });
  assert.ok(parsed);
  assert.equal(parsed.type, "income");
  assert.equal(parsed.amount, 15);
});

test("ignores verification codes and mails without amounts", () => {
  assert.equal(
    parsePaymentEmail({
      subject: "Tu código de verificación",
      text: "Tu código es 123456",
    }),
    null,
  );
  assert.equal(
    parsePaymentEmail({ subject: "Hola", text: "Nos vemos mañana" }),
    null,
  );
});

test("a bare $ names no currency (peso in Latin America)", () => {
  assert.deepEqual(
    findAmounts("You spent $1,020.10 at Store").map((a) => [
      a.amount,
      a.currency,
      a.ambiguous,
    ]),
    [[1020.1, undefined, true]],
  );
});

test("PayCash (Peoplepass): merchant after the amount, masked card", () => {
  const parsed = parsePaymentEmail({
    from: "PayCash <notificaciones@paycash.com.co>",
    subject:
      "COMPRA NACIONAL Aprobada por $ 184.680,00 de TIENDAS ARA FLORIDABLANCACO",
    text:
      "¡Hola! IKER Te informamos que realizaste una COMPRA NACIONAL la cual fue " +
      "Aprobada el día 2026-12-20 a la hora 12:27:04 con tu producto Peoplepass " +
      "4525160*****7398 en TIENDAS ARA FLORIDABLANCACO por $ 184.680,00",
  });
  assert.equal(parsed?.amount, 184680);
  assert.equal(parsed?.currency, undefined);
  assert.equal(parsed?.ambiguousCurrency, true);
  assert.equal(parsed?.merchant, "TIENDAS ARA FLORIDABLANCACO");
  assert.equal(parsed?.cardLast4, "7398");
});

test("RappiCard: table layout without colons, single-star card", () => {
  const parsed = parsePaymentEmail({
    from: "RappiCard <noreply@rappicard.co>",
    subject: "RappiCard - Resumen de transacción",
    text:
      "¡Hola, IKER! Realizaste una compra con tu RappiCard. Detalle de tu " +
      "transacción: Monto $4.960 Método de pago *1854 No. de autorización " +
      "949580 Comercio Uber Trip Fecha de la transacción 20/12/2026",
  });
  assert.equal(parsed?.amount, 4960);
  assert.equal(parsed?.currency, undefined);
  assert.equal(parsed?.merchant, "Uber Trip");
  assert.equal(parsed?.cardLast4, "1854");
});

test("dates, times and prose are never merchants", () => {
  const parsed = parsePaymentEmail({
    subject: "Compra aprobada",
    text: "Compra el día 2026-12-20 a la hora 12:27:04 por $ 10.000",
  });
  assert.equal(parsed?.merchant, undefined);
});
