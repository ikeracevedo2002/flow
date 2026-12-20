// Run with: node --test supabase/functions/_shared/rate_email.test.ts
import assert from "node:assert/strict";
import { test } from "node:test";

import { matchYields, parseRateEmail } from "./rate_email.ts";

// Text of Nu Colombia's monthly e-mail (May 2026), as Gmail's plain body
const NU = {
  from: "Nu <nu@nu.com.co>",
  subject: "IKER FERNANDO, ¡El rendimiento en tus Cajitas se mantiene!",
  text: `Hola, IKER FERNANDO.
Te contamos las últimas noticias, novedades y tips para que le saques el
mejor provecho a tus productos Nu en mayo.
Tus Cajitas mantienen su rendimiento
Durante todo el mes de mayo, la tasa de tus Cajitas de Ahorro se
mantiene en 9,25% E.A.
¡Tenemos noticias! Los CDTs ahora tienen un nuevo plazo de
360 días y tasas de hasta 12,20% E.A. para hacer crecer tu
dinero. Mira los detalles en la app.
Beneficio 4x1000 en CDTs Nu
Del 5 al 9 de mayo, trae tu dinero a Nu, inviértelo en un CDT y te
regresamos como beneficio el 4x1000 que te cobraron por traerlo.`,
};

const cajitas = {
  accountUuid: "nu-cajitas",
  keywords: ["nu.com.co", "Cajitas"],
};
const cdt = { accountUuid: "nu-cdt", keywords: ["nu.com.co", "CDT"] };
const lulo = { accountUuid: "lulo", keywords: ["lulobank.com"] };

test("Nu: the Cajitas rate, not the CDT ceiling", () => {
  const [change, ...others] = parseRateEmail(NU, [cajitas, lulo]);
  assert.equal(others.length, 0);
  assert.equal(change?.accountUuid, "nu-cajitas");
  assert.equal(change?.annualRate, 9.25);
  assert.match(
    change!.excerpt,
    /Cajitas de Ahorro se mantiene en 9,25% E\.A\./,
  );
});

test("every Cajita gets the rate; a CDT account doesn't take it", () => {
  const casa = { ...cajitas, accountUuid: "casa" };
  const moto = { ...cajitas, accountUuid: "moto" };
  const changes = parseRateEmail(NU, [casa, moto, cdt]);
  assert.deepEqual(
    changes.map((c) => [c.accountUuid, c.annualRate]),
    [["casa", 9.25], ["moto", 9.25]],
  );
});

test("the CDT account picks the CDT rate when it's a plain rate", () => {
  const email = {
    ...NU,
    subject: "Nuevas tasas",
    text:
      "Tu CDT a 360 días ahora renta 11,5% E.A. Tus Cajitas siguen en 9,25% E.A.",
  };
  assert.deepEqual(
    parseRateEmail(email, [cdt, cajitas]).map((
      c,
    ) => [c.accountUuid, c.annualRate]),
    [["nu-cdt", 11.5], ["nu-cajitas", 9.25]],
  );
});

test("keywords must all appear", () => {
  assert.deepEqual(matchYields(NU, [lulo]), []);
  assert.deepEqual(matchYields(NU, [{ accountUuid: "x", keywords: [] }]), []);
  // Only the sender: takes the rate unless a named product is closer to it
  const anyNu = { accountUuid: "any-nu", keywords: ["nu.com.co"] };
  assert.equal(parseRateEmail(NU, [anyNu])[0]?.annualRate, 9.25);
  assert.deepEqual(
    parseRateEmail(NU, [anyNu, cajitas]).map((c) => c.accountUuid),
    ["nu-cajitas"],
  );
});

test("other formats", () => {
  const english = {
    from: "Bank <hello@bank.example>",
    subject: "Your savings rate is changing",
    text:
      "From June 1, your Easy Saver interest rate will be 4.10% AER (variable).",
  };
  assert.equal(
    parseRateEmail(english, [{
      accountUuid: "a",
      keywords: ["bank.example"],
    }])[0]?.annualRate,
    4.1,
  );
  const lowered = {
    from: "Lulo Bank <hola@lulobank.com>",
    subject: "Actualizamos la tasa de tu Lulo Pro",
    text:
      "A partir del 1 de julio la tasa de interés de tu cuenta será del 8,5% efectivo anual.",
  };
  assert.equal(parseRateEmail(lowered, [lulo])[0]?.annualRate, 8.5);
});

test("payment and promo e-mails aren't rate changes", () => {
  const payment = {
    from: "Nu <nu@nu.com.co>",
    subject: "Compra aprobada",
    text: "Compraste $45.000 en Rappi con tu tarjeta Nu. Cajitas: 2% cashback.",
  };
  assert.deepEqual(parseRateEmail(payment, [cajitas]), []);
  const promo = {
    from: "Nu <nu@nu.com.co>",
    subject: "Descuentos en Cajitas",
    text: "Hasta 30% de descuento en comercios aliados.",
  };
  assert.deepEqual(parseRateEmail(promo, [cajitas]), []);
});
