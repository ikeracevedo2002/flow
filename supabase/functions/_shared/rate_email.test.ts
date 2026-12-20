// Run with: node --test supabase/functions/_shared/rate_email.test.ts
import assert from "node:assert/strict";
import { test } from "node:test";

import { matchYield, parseRateEmail } from "./rate_email.ts";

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
  const change = parseRateEmail(NU, [cajitas, lulo]);
  assert.equal(change?.accountUuid, "nu-cajitas");
  assert.equal(change?.annualRate, 9.25);
  assert.match(
    change!.excerpt,
    /Cajitas de Ahorro se mantiene en 9,25% E\.A\./,
  );
});

test("the CDT account picks the CDT rate when it's a plain rate", () => {
  const email = {
    ...NU,
    subject: "Nuevas tasas",
    text:
      "Tu CDT a 360 días ahora renta 11,5% E.A. Tus Cajitas siguen en 9,25% E.A.",
  };
  assert.equal(parseRateEmail(email, [cdt])?.annualRate, 11.5);
  assert.equal(parseRateEmail(email, [cajitas])?.annualRate, 9.25);
});

test("keywords must all appear; the most specific match wins", () => {
  assert.equal(matchYield(NU, [lulo]), undefined);
  assert.equal(
    matchYield(NU, [
      { accountUuid: "any-nu", keywords: ["nu.com.co"] },
      cajitas,
    ])
      ?.accountUuid,
    "nu-cajitas",
  );
  assert.equal(matchYield(NU, [{ accountUuid: "x", keywords: [] }]), undefined);
});

test("other formats", () => {
  const english = {
    from: "Bank <hello@bank.example>",
    subject: "Your savings rate is changing",
    text:
      "From June 1, your Easy Saver interest rate will be 4.10% AER (variable).",
  };
  assert.equal(
    parseRateEmail(english, [{ accountUuid: "a", keywords: ["bank.example"] }])
      ?.annualRate,
    4.1,
  );
  const lowered = {
    from: "Lulo Bank <hola@lulobank.com>",
    subject: "Actualizamos la tasa de tu Lulo Pro",
    text:
      "A partir del 1 de julio la tasa de interés de tu cuenta será del 8,5% efectivo anual.",
  };
  assert.equal(parseRateEmail(lowered, [lulo])?.annualRate, 8.5);
});

test("payment and promo e-mails aren't rate changes", () => {
  const payment = {
    from: "Nu <nu@nu.com.co>",
    subject: "Compra aprobada",
    text: "Compraste $45.000 en Rappi con tu tarjeta Nu. Cajitas: 2% cashback.",
  };
  assert.equal(parseRateEmail(payment, [cajitas]), null);
  const promo = {
    from: "Nu <nu@nu.com.co>",
    subject: "Descuentos en Cajitas",
    text: "Hasta 30% de descuento en comercios aliados.",
  };
  assert.equal(parseRateEmail(promo, [cajitas]), null);
});
