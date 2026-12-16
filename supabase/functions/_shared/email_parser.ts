// Heuristic parser for bank / card payment notification e-mails.
//
// Pure TypeScript with no runtime-specific APIs so it can be unit tested with
// Node (`node --test`) as well as run inside Supabase Edge Functions (Deno).

export interface EmailInput {
  from?: string;
  subject?: string;
  text?: string;
  html?: string;
  date?: string;
}

export interface ParsedPayment {
  amount: number;
  currency?: string;
  merchant?: string;
  cardLast4?: string;
  /** expense (default) or income (refunds, incoming transfers) */
  type: "expense" | "income";
  date?: string;
  /** 0..1, how sure the heuristics are */
  confidence: number;
  isApplePay: boolean;
}

const CURRENCY_SYMBOLS: Record<string, string> = {
  "€": "EUR",
  "$": "USD",
  "US$": "USD",
  "£": "GBP",
  "¥": "JPY",
  "₮": "MNT",
  "R$": "BRL",
  "MX$": "MXN",
  "CHF": "CHF",
};

const CURRENCY_CODES = [
  "EUR", "USD", "GBP", "MXN", "ARS", "COP", "CLP", "PEN", "BRL", "CHF",
  "JPY", "CAD", "AUD", "MNT", "UYU", "DOP", "GTQ", "CRC", "BOB", "PYG",
];

const PAYMENT_KEYWORDS = [
  // Spanish
  "compra", "pago", "cargo", "has pagado", "has gastado", "operación",
  "operacion", "transacción", "transaccion", "movimiento", "adeudo",
  "tarjeta", "bizum", "domiciliación", "domiciliacion", "recibo",
  // English
  "purchase", "payment", "you spent", "you paid", "charged", "transaction",
  "card ending", "debit",
  // Wallets
  "apple pay", "google pay",
];

const INCOME_KEYWORDS = [
  "devolución", "devolucion", "reembolso", "abono", "has recibido",
  "te han enviado", "ingreso", "transferencia recibida", "refund",
  "you received", "credited", "money in",
];

const NON_PAYMENT_KEYWORDS = [
  "código de verificación", "codigo de verificacion", "verification code",
  "one-time password", "contraseña", "password", "oferta", "promoción",
  "promocion", "newsletter", "unsubscribe from marketing",
  "pago rechazado", "denegada", "declined", "payment failed",
];

const MERCHANT_PATTERNS: RegExp[] = [
  /(?:comercio|establecimiento|merchant|beneficiario|concepto|destinatario)\s*[:：]\s*\|?\s*([^\n|]{2,60})/i,
  /(?:compra|pago|cargo|purchase|payment|spent|paid)\b[^\n]{0,60}?\b(?:en|at|a|to)\s+([A-Z0-9][^\n,.|]{1,50}?)(?=\s+(?:con|with|por|for|el|on|de\s+\d|por\s+importe)\b|[\n,.|]|\s*$)/i,
  /(?:en|at)\s+([A-Z][A-Z0-9 &'*.\-]{2,40})(?=[\n,.|]|\s+(?:con|with|el|on)\b)/,
];

const CARD_PATTERNS: RegExp[] = [
  /(?:terminada|terminado|acabada|finalizada)\s+en\s+\D{0,4}(\d{4})/i,
  /(?:ending|ending in|ends in)\s+\D{0,4}(\d{4})/i,
  /[*•xX]{2,}\s?(\d{4})\b/,
];

export function htmlToText(html: string): string {
  return html
    .replace(/<(script|style)[^>]*>[\s\S]*?<\/\1>/gi, " ")
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<\/(p|div|tr|li|h\d|table)>/gi, "\n")
    .replace(/<\/t[dh]>/gi, " | ")
    .replace(/<[^>]+>/g, " ")
    .replace(/&nbsp;/gi, " ")
    .replace(/&euro;/gi, "€")
    .replace(/&amp;/gi, "&")
    .replace(/&#(\d+);/g, (_, code) => String.fromCharCode(Number(code)))
    .replace(/[ \t]+/g, " ")
    .replace(/\n\s*\n+/g, "\n")
    .trim();
}

/**
 * Parses "1.234,56", "1,234.56", "12,5", "12.50", "1 234,56" into a number.
 */
export function parseLocalizedNumber(raw: string): number | null {
  let value = raw.replace(/[\s ']/g, "");
  if (!/\d/.test(value)) return null;

  const lastComma = value.lastIndexOf(",");
  const lastDot = value.lastIndexOf(".");

  if (lastComma > -1 && lastDot > -1) {
    // Whichever separator comes last is the decimal one
    const decimal = lastComma > lastDot ? "," : ".";
    const thousands = decimal === "," ? "." : ",";
    value = value.split(thousands).join("").replace(decimal, ".");
  } else if (lastComma > -1) {
    const decimals = value.length - lastComma - 1;
    // "1,234" (thousands) vs "12,34" (decimal)
    value = decimals === 3 && value.indexOf(",") === lastComma
      ? value.replace(",", "")
      : value.replace(/,/g, (_m, offset) => (offset === lastComma ? "." : ""));
  } else if (lastDot > -1) {
    const decimals = value.length - lastDot - 1;
    const dotCount = value.split(".").length - 1;
    if (dotCount > 1 || decimals === 3) {
      value = value.replace(/\./g, "");
    }
  }

  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : null;
}

interface AmountMatch {
  amount: number;
  currency?: string;
  index: number;
}

function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

export function findAmounts(text: string): AmountMatch[] {
  const symbols = Object.keys(CURRENCY_SYMBOLS)
    .sort((a, b) => b.length - a.length)
    .map(escapeRegExp)
    .join("|");
  const codes = CURRENCY_CODES.join("|");
  const number = String.raw`\d{1,3}(?:[.,\s ]\d{3})*(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?`;

  const patterns: RegExp[] = [
    new RegExp(String.raw`(${symbols})\s?(-?)(${number})`, "g"),
    new RegExp(String.raw`(-?)(${number})\s?(${symbols})`, "g"),
    new RegExp(String.raw`\b(${codes})\s?(-?)(${number})`, "g"),
    new RegExp(String.raw`(-?)(${number})\s?(${codes})\b`, "g"),
  ];

  const results: AmountMatch[] = [];
  const seen = new Set<number>();

  patterns.forEach((pattern, patternIndex) => {
    for (const match of text.matchAll(pattern)) {
      const currencyFirst = patternIndex % 2 === 0;
      const currencyToken = currencyFirst ? match[1] : match[3];
      const numberToken = currencyFirst ? match[3] : match[2];
      const amount = parseLocalizedNumber(numberToken);
      if (amount === null || amount === 0) continue;
      if (seen.has(match.index!)) continue;
      seen.add(match.index!);

      const currency = CURRENCY_SYMBOLS[currencyToken] ??
        (CURRENCY_CODES.includes(currencyToken.toUpperCase())
          ? currencyToken.toUpperCase()
          : undefined);
      results.push({ amount: Math.abs(amount), currency, index: match.index! });
    }
  });

  return results.sort((a, b) => a.index - b.index);
}

function includesAny(haystack: string, needles: string[]): boolean {
  return needles.some((needle) => haystack.includes(needle));
}

function cleanMerchant(raw: string): string | undefined {
  const cleaned = raw
    .replace(/\s+/g, " ")
    .replace(/^[\s:–\-"'«]+|[\s:–\-"'».]+$/g, "")
    .trim();
  if (cleaned.length < 2) return undefined;
  if (/^\d+([.,]\d+)?$/.test(cleaned)) return undefined;
  if (/^(tu|su|la|el|your|the)\s+tarjeta/i.test(cleaned)) return undefined;
  return cleaned.slice(0, 60);
}

export function parsePaymentEmail(input: EmailInput): ParsedPayment | null {
  const body = input.text?.trim() || (input.html ? htmlToText(input.html) : "");
  const subject = input.subject ?? "";
  const full = `${subject}\n${body}`;
  const lower = full.toLowerCase();

  if (includesAny(lower, NON_PAYMENT_KEYWORDS) && !/apple pay/i.test(full)) {
    // Still allow obvious purchase receipts that mention "password" in footers
    if (!/(has pagado|compra de|purchase of|you spent)/i.test(full)) {
      return null;
    }
  }

  const looksLikePayment = includesAny(lower, PAYMENT_KEYWORDS);
  const amounts = findAmounts(full);
  if (amounts.length === 0) return null;

  // Prefer the amount closest to a payment keyword ("importe", "amount", ...)
  const keywordIndex = lower.search(
    /importe|cantidad|amount|total|has pagado|has gastado|you spent|you paid|cargo de|compra de|pago de/,
  );
  const amount = keywordIndex === -1
    ? amounts[0]
    : amounts.reduce((best, candidate) =>
      Math.abs(candidate.index - keywordIndex) <
          Math.abs(best.index - keywordIndex)
        ? candidate
        : best
    );

  let merchant: string | undefined;
  for (const pattern of MERCHANT_PATTERNS) {
    const match = full.match(pattern);
    if (match?.[1]) {
      merchant = cleanMerchant(match[1]);
      if (merchant) break;
    }
  }

  let cardLast4: string | undefined;
  for (const pattern of CARD_PATTERNS) {
    const match = full.match(pattern);
    if (match?.[1]) {
      cardLast4 = match[1];
      break;
    }
  }

  const isIncome = includesAny(lower, INCOME_KEYWORDS);

  let confidence = 0.3;
  if (looksLikePayment) confidence += 0.3;
  if (amount.currency) confidence += 0.15;
  if (merchant) confidence += 0.15;
  if (cardLast4) confidence += 0.1;

  return {
    amount: amount.amount,
    currency: amount.currency,
    merchant,
    cardLast4,
    type: isIncome ? "income" : "expense",
    date: input.date,
    confidence: Math.min(1, Number(confidence.toFixed(2))),
    isApplePay: /apple pay/i.test(full),
  };
}
