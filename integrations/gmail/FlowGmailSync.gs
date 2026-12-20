/**
 * Flow · Gmail → Flow Cloud
 *
 * Reads payment notifications that your bank / card / Apple sends to your
 * Gmail and forwards them to Flow Cloud, which detects the amount, merchant
 * and card, de-duplicates them against Apple Pay, and adds them to Flow.
 *
 * Runs inside YOUR Google account (script.google.com), so no third party ever
 * gets access to your mailbox and no Google app verification is needed.
 *
 * Setup
 *   1. script.google.com → New project → paste this file.
 *   2. Project Settings → Script properties:
 *        FLOW_ENDPOINT = https://<project>.supabase.co/functions/v1/ingest-email
 *        FLOW_TOKEN    = flw_...   (Flow app › Preferences › Flow Cloud, or the
 *                                   web app › Automatic payments › Create token)
 *        FLOW_QUERY    = (optional) Gmail search query, see DEFAULT_QUERY
 *        FLOW_START_DATE = (optional) first day to read on the first run,
 *                          e.g. 2026-12-01. Default: the last 3 days.
 *   3. Select `setup` and press Run once (authorize when asked).
 *      It installs a trigger that runs `syncPayments` every 5 minutes.
 *   4. Optional: run `testLastPayments` to see what would be sent.
 *
 * Incremental reading
 *   Each run remembers up to when it read (Script property FLOW_LAST_SYNC,
 *   managed by the script) and the next run only reads mail received after
 *   that moment. If Flow Cloud fails, the checkpoint stays at the last mail
 *   that was delivered, so nothing is skipped. Run `showSyncStatus` to see it
 *   and `resetSync` to read again from FLOW_START_DATE.
 */

const LABEL_NAME = "Flow/importado";

// Tune this to your banks to avoid sending unrelated mail, e.g.
// 'from:(bbva.com OR ing.es OR revolut.com OR no_reply@email.apple.com)'
// The date range is added by the script (see Incremental reading).
const DEFAULT_QUERY =
  '-in:spam -in:trash (subject:(compra OR pago OR cargo OR "has pagado" ' +
  'OR transacción OR movimiento OR "apple pay" OR purchase OR payment OR receipt OR recibo ' +
  'OR "you spent" OR "you paid" OR bizum OR devolución OR refund ' +
  // Rate changes of accounts with a yield (Flow › Accounts › yield)
  'OR tasa OR tasas OR rendimiento OR rendimientos OR intereses OR "interest rate"))';

function props_() {
  const props = PropertiesService.getScriptProperties();
  const endpoint = props.getProperty("FLOW_ENDPOINT");
  const token = props.getProperty("FLOW_TOKEN");
  if (!endpoint || !token) {
    throw new Error("Set FLOW_ENDPOINT and FLOW_TOKEN in Script properties");
  }
  return {
    endpoint: endpoint,
    token: token,
    query: props.getProperty("FLOW_QUERY") || DEFAULT_QUERY,
  };
}

function label_() {
  return GmailApp.getUserLabelByName(LABEL_NAME) ||
    GmailApp.createLabel(LABEL_NAME);
}

function setup() {
  ScriptApp.getProjectTriggers()
    .filter(function (t) { return t.getHandlerFunction() === "syncPayments"; })
    .forEach(function (t) { ScriptApp.deleteTrigger(t); });

  ScriptApp.newTrigger("syncPayments").timeBased().everyMinutes(5).create();
  label_();
  syncPayments();
}

// Image attachments (photos of receipts, screenshots) are sent too, so the AI
// configured in Flow can read them when the e-mail text isn't enough.
const MAX_IMAGES = 3;
const MAX_IMAGE_BYTES = 4 * 1024 * 1024;
// Smaller inline images are usually logos and icons
const MIN_IMAGE_BYTES = 15 * 1024;
const IMAGE_TYPES = ["image/jpeg", "image/png", "image/webp", "image/gif"];

function imagePayload_(message) {
  return message
    .getAttachments({ includeInlineImages: true })
    .filter(function (a) {
      return IMAGE_TYPES.indexOf(a.getContentType()) !== -1 && a.getSize() <= MAX_IMAGE_BYTES &&
        a.getSize() >= MIN_IMAGE_BYTES;
    })
    .slice(0, MAX_IMAGES)
    .map(function (a) {
      return { mimeType: a.getContentType(), data: Utilities.base64Encode(a.getBytes()) };
    });
}

function messagePayload_(message) {
  return {
    messageId: message.getId(),
    from: message.getFrom(),
    subject: message.getSubject(),
    date: message.getDate().toISOString(),
    text: message.getPlainBody().slice(0, 20000),
    // Some banks only send HTML; the server converts it to text
    html: message.getPlainBody() ? undefined : message.getBody().slice(0, 60000),
    images: imagePayload_(message),
  };
}

const LAST_SYNC_KEY = "FLOW_LAST_SYNC";
const FIRST_RUN_DAYS = 3;
// Gmail can index a mail a few minutes after its date: search a bit before
// the checkpoint. Re-sent mails are ignored (Flow de-duplicates by id).
const OVERLAP_MS = 15 * 60 * 1000;
const PAGE_SIZE = 50;
const MAX_THREADS = 500;
// Apps Script stops a run at 6 minutes; leave room to save the checkpoint
const TIME_BUDGET_MS = 4.5 * 60 * 1000;

/** The moment the previous run read up to (Date). */
function checkpoint_() {
  const props = PropertiesService.getScriptProperties();
  const saved = Number(props.getProperty(LAST_SYNC_KEY));
  if (saved > 0) return new Date(saved);

  const start = props.getProperty("FLOW_START_DATE");
  if (start) {
    const date = new Date(start.trim().length === 10 ? start.trim() + "T00:00:00" : start);
    if (isNaN(date.getTime())) throw new Error("FLOW_START_DATE must look like 2026-12-01");
    return date;
  }
  return new Date(Date.now() - FIRST_RUN_DAYS * 24 * 60 * 60 * 1000);
}

function saveCheckpoint_(date) {
  PropertiesService.getScriptProperties().setProperty(LAST_SYNC_KEY, String(date.getTime()));
}

/** Messages received after [since], oldest first. */
function messagesSince_(query, since) {
  // `after:` takes seconds since the epoch and is exact to the second
  const after = Math.floor((since.getTime() - OVERLAP_MS) / 1000);
  const search = query + " after:" + after;
  const messages = [];
  for (let start = 0; start < MAX_THREADS; start += PAGE_SIZE) {
    const threads = GmailApp.search(search, start, PAGE_SIZE);
    threads.forEach(function (thread) {
      // A thread found by the search may hold older messages too
      thread.getMessages().forEach(function (message) {
        if (message.getDate().getTime() > since.getTime() - OVERLAP_MS) {
          messages.push({ message: message, thread: thread });
        }
      });
    });
    if (threads.length < PAGE_SIZE) break;
  }
  messages.sort(function (a, b) {
    return a.message.getDate().getTime() - b.message.getDate().getTime();
  });
  return messages;
}

function syncPayments() {
  const startedAt = Date.now();
  // Mail that arrives while this run works is read by the next one
  const runStart = new Date(startedAt);
  const config = props_();
  const label = label_();
  const since = checkpoint_();
  const pending = messagesSince_(config.query, since);

  // The checkpoint only moves past mail that Flow Cloud has received
  let readUpTo = since;
  let complete = true;

  for (let i = 0; i < pending.length; i++) {
    if (Date.now() - startedAt > TIME_BUDGET_MS) {
      complete = false;
      console.warn("Time budget reached, the next run continues from " + readUpTo.toISOString());
      break;
    }
    const message = pending[i].message;
    const response = UrlFetchApp.fetch(config.endpoint, {
      method: "post",
      contentType: "application/json",
      headers: { Authorization: "Bearer " + config.token },
      payload: JSON.stringify(messagePayload_(message)),
      muteHttpExceptions: true,
    });

    const code = response.getResponseCode();
    // 409 = no accounts synced yet: keep the mail for later. 422 = understood
    // but rejected (not a payment, bad data); retrying wouldn't help.
    if (code === 409) {
      complete = false;
      console.warn("Flow Cloud has no accounts yet: open the Flow app and enable " +
        "Flow Cloud sync. Mail from " + readUpTo.toISOString() + " will be read again.");
      break;
    }
    if (code >= 500 || code === 401 || code === 429) {
      complete = false;
      console.warn("Flow Cloud " + code + ": " + response.getContentText() +
        " - will retry from " + readUpTo.toISOString());
      break;
    }
    console.log(message.getSubject() + " → " + response.getContentText());
    pending[i].thread.addLabel(label);
    if (message.getDate() > readUpTo) readUpTo = message.getDate();
  }

  const next = complete && runStart > readUpTo ? runStart : readUpTo;
  saveCheckpoint_(next);
  console.log(pending.length + " mails since " + since.toISOString() +
    "; next run reads from " + next.toISOString());
}

/** Logs up to when mail has been read. */
function showSyncStatus() {
  const saved = Number(PropertiesService.getScriptProperties().getProperty(LAST_SYNC_KEY));
  console.log(saved > 0
    ? "Read up to " + new Date(saved).toString()
    : "Not run yet; the first run reads from " + checkpoint_().toString());
}

/** Forgets the checkpoint: the next run reads from FLOW_START_DATE again. */
function resetSync() {
  PropertiesService.getScriptProperties().deleteProperty(LAST_SYNC_KEY);
  showSyncStatus();
}

/** Dry run: logs the payloads the next run would send (last 5) without sending. */
function testLastPayments() {
  const config = props_();
  messagesSince_(config.query, checkpoint_()).slice(-5).forEach(function (item) {
    const message = item.message;
    const payload = messagePayload_(message);
    console.log(JSON.stringify({
      subject: payload.subject,
      from: payload.from,
      date: payload.date,
      text: (payload.text || "").slice(0, 400),
      images: payload.images.map(function (i) { return i.mimeType; }),
    }, null, 2));
  });
}
