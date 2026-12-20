// Reads interest-rate announcements ("la tasa de tus Cajitas se mantiene en
// 9,25% E.A.") so accounts with a yield follow their bank's rate.
//
// Each yield has keywords that identify its e-mails (sender domain, product
// name); all must appear. Banks often mention several products, so the rate
// closest to a product keyword wins, and promotional ceilings ("tasas de
// hasta 12,20%") lose to plain rates.

export interface YieldMatcher {
  accountUuid: string;
  keywords: string[];
}

export interface RateChange {
  accountUuid: string;
  /** Percent effective annual: 9.25 */
  annualRate: number;
  /** The sentence the rate came from, for the activity log. */
  excerpt: string;
}

const normalize = (value: string) =>
  value.normalize("NFD").replace(/\p{Diacritic}/gu, "").toLowerCase();

// "9,25% E.A.", "9.25 % efectivo anual", "4.5% APY", "2,5 % TAE", "tasa de 9%"
const RATE =
  /(\d{1,2}(?:[.,]\d{1,3})?)\s?%\s?(e\.?\s?a\b\.?|efectivo anual|anual|apy|aer|tae|tin)?/gi;
const ABOUT_RATES =
  /\b(tasa|tasas|rendimiento|rendimientos|interes|intereses|rentabilidad|e\.a\.|apy|interest rate|yield)\b/;
// Words that make a percentage something other than the account's rate
const NOT_THE_RATE =
  /\b(hasta|up to|desde|cashback|descuento|discount|off|comision|fee|impuesto|retencion|4x1000|inflacion|ipc)\b/;

/** The account whose keywords all appear; the most specific one wins. */
export function matchYield(
  email: { from?: string; subject?: string; text: string },
  matchers: YieldMatcher[],
): YieldMatcher | undefined {
  const haystack = normalize(
    `${email.from ?? ""}\n${email.subject ?? ""}\n${email.text}`,
  );
  return matchers
    .filter((m) => m.keywords.some((k) => k.trim()))
    .filter((m) =>
      m.keywords.every((k) =>
        !k.trim() || haystack.includes(normalize(k.trim()))
      )
    )
    .sort((a, b) => b.keywords.length - a.keywords.length)[0];
}

/** Finds a rate announcement for one of [matchers], or null. */
export function parseRateEmail(
  email: { from?: string; subject?: string; text: string },
  matchers: YieldMatcher[],
): RateChange | null {
  const matcher = matchYield(email, matchers);
  if (!matcher) return null;

  const text = email.text.replace(/\s+/g, " ");
  const plain = normalize(text);
  if (!ABOUT_RATES.test(normalize(`${email.subject ?? ""} ${text}`))) {
    return null;
  }

  // Product keywords locate the right rate; the sender's domain doesn't
  const anchors = matcher.keywords
    .map((k) => normalize(k.trim()))
    .filter((k) => k && !k.includes("@") && !/\.[a-z]{2,}$/.test(k));

  let best: { score: number; rate: number; at: number } | undefined;
  for (const match of plain.matchAll(RATE)) {
    const at = match.index ?? 0;
    const rate = Number(match[1].replace(",", "."));
    if (!(rate > 0 && rate < 100)) continue;

    const before = plain.slice(Math.max(0, at - 60), at);
    const after = plain.slice(at, at + 40);
    const annual = Boolean(match[2]);
    const nearRateWord = /\b(tasa|rendimiento|interes|rentabilidad|rate|apy)\b/
      .test(plain.slice(Math.max(0, at - 120), at));
    if (!annual && !nearRateWord) continue;

    let score = anchors.length === 0 ? 0 : Math.min(
      ...anchors.map((anchor) => distanceTo(plain, anchor, at)),
    );
    if (NOT_THE_RATE.test(before) || NOT_THE_RATE.test(after)) score += 10_000;
    if (!annual) score += 500;
    if (!best || score < best.score) best = { score, rate, at };
  }
  if (!best) return null;

  return {
    accountUuid: matcher.accountUuid,
    annualRate: best.rate,
    excerpt: sentenceAround(text, best.at),
  };
}

/**
 * How far [word] is from the rate at [at]. Rates usually follow the product
 * they belong to ("tus Cajitas se mantienen en 9,25%"), so a mention after
 * the rate counts three times as far.
 */
function distanceTo(text: string, word: string, at: number): number {
  let nearest = Number.POSITIVE_INFINITY;
  for (let i = text.indexOf(word); i !== -1; i = text.indexOf(word, i + 1)) {
    const gap = i < at ? at - (i + word.length) : (i - at) * 3;
    nearest = Math.min(nearest, gap);
  }
  return nearest;
}

function sentenceAround(text: string, at: number): string {
  const start = Math.max(
    text.lastIndexOf(". ", at) + 1,
    text.lastIndexOf("! ", at) + 1,
    at - 160,
    0,
  );
  const end = text.indexOf(". ", at + 12);
  return text.slice(start, end === -1 ? at + 60 : end + 1).trim().slice(0, 240);
}
