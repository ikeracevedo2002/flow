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

/** Accounts whose keywords all appear in [email]. */
export function matchYields(
  email: { from?: string; subject?: string; text: string },
  matchers: YieldMatcher[],
): YieldMatcher[] {
  const haystack = normalize(
    `${email.from ?? ""}\n${email.subject ?? ""}\n${email.text}`,
  );
  return matchers
    .filter((m) => m.keywords.some((k) => k.trim()))
    .filter((m) =>
      m.keywords.every((k) =>
        !k.trim() || haystack.includes(normalize(k.trim()))
      )
    );
}

/** Product keywords locate the right rate; the sender's domain doesn't. */
function anchorsOf(matcher: YieldMatcher): string[] {
  return matcher.keywords
    .map((k) => normalize(k.trim()))
    .filter((k) => k && !k.includes("@") && !/\.[a-z]{2,}$/.test(k));
}

interface RateMention {
  rate: number;
  at: number;
  /** Extra distance for mentions that probably aren't a plain rate. */
  penalty: number;
}

function rateMentions(plain: string): RateMention[] {
  const mentions: RateMention[] = [];
  for (const match of plain.matchAll(RATE)) {
    const at = match.index ?? 0;
    const rate = Number(match[1].replace(",", "."));
    if (!(rate > 0 && rate < 100)) continue;
    const annual = Boolean(match[2]);
    const nearRateWord = /\b(tasa|rendimiento|interes|rentabilidad|rate|apy)\b/
      .test(plain.slice(Math.max(0, at - 120), at));
    if (!annual && !nearRateWord) continue;
    const before = plain.slice(Math.max(0, at - 60), at);
    const after = plain.slice(at, at + 40);
    const notTheRate = NOT_THE_RATE.test(before) || NOT_THE_RATE.test(after);
    mentions.push({
      rate,
      at,
      penalty: (notTheRate ? 10_000 : 0) + (annual ? 0 : 500),
    });
  }
  return mentions;
}

/** How close [anchors] are to [mention]; 0 without anchors. */
function closeness(plain: string, anchors: string[], mention: RateMention) {
  return anchors.length === 0
    ? 0
    : Math.min(...anchors.map((a) => distanceTo(plain, a, mention.at)));
}

/**
 * The rates [email] announces for [matchers]' accounts. Every account whose
 * keywords all appear can get one (several Cajitas share a rate), but a rate
 * goes to the product named closest to it: a "CDT" account doesn't take the
 * Cajitas rate from an e-mail about both.
 */
export function parseRateEmail(
  email: { from?: string; subject?: string; text: string },
  matchers: YieldMatcher[],
): RateChange[] {
  const matching = matchYields(email, matchers);
  if (matching.length === 0) return [];

  const text = email.text.replace(/\s+/g, " ");
  const plain = normalize(text);
  if (!ABOUT_RATES.test(normalize(`${email.subject ?? ""} ${text}`))) {
    return [];
  }
  const mentions = rateMentions(plain);

  const changes: RateChange[] = [];
  for (const matcher of matching) {
    const anchors = anchorsOf(matcher);
    let best: { score: number; mention: RateMention } | undefined;
    for (const mention of mentions) {
      const score = closeness(plain, anchors, mention) + mention.penalty;
      if (!best || score < best.score) best = { score, mention };
    }
    if (!best) continue;

    // Another product named closer to this rate owns it. An account known
    // only by its sender yields to any account that names a product.
    const mine = anchors.length === 0
      ? Number.POSITIVE_INFINITY
      : closeness(plain, anchors, best.mention);
    const stolen = matching.some((other) => {
      const theirs = anchorsOf(other);
      return theirs.length > 0 && theirs.join() !== anchors.join() &&
        closeness(plain, theirs, best.mention) < mine;
    });
    if (stolen) continue;

    changes.push({
      accountUuid: matcher.accountUuid,
      annualRate: best.mention.rate,
      excerpt: sentenceAround(text, best.mention.at),
    });
  }
  return changes;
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
