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
 *   3. Select `setup` and press Run once (authorize when asked).
 *      It installs a trigger that runs `syncPayments` every 5 minutes.
 *   4. Optional: run `testLastPayments` to see what would be sent.
 */

const LABEL_NAME = "Flow/importado";

// Tune this to your banks to avoid sending unrelated mail, e.g.
// 'from:(bbva.com OR ing.es OR revolut.com OR no_reply@email.apple.com) newer_than:3d'
const DEFAULT_QUERY =
  'newer_than:3d -in:spam -in:trash (subject:(compra OR pago OR cargo OR "has pagado" ' +
  'OR transacción OR movimiento OR "apple pay" OR purchase OR payment OR receipt OR recibo ' +
  'OR "you spent" OR "you paid" OR bizum OR devolución OR refund))';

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

function syncPayments() {
  const config = props_();
  const label = label_();
  const threads = GmailApp.search(config.query + " -label:" + LABEL_NAME.replace("/", "-"), 0, 50);

  threads.forEach(function (thread) {
    let allOk = true;

    thread.getMessages().forEach(function (message) {
      const response = UrlFetchApp.fetch(config.endpoint, {
        method: "post",
        contentType: "application/json",
        headers: { Authorization: "Bearer " + config.token },
        payload: JSON.stringify(messagePayload_(message)),
        muteHttpExceptions: true,
      });

      const code = response.getResponseCode();
      // 422 = understood but rejected (e.g. no accounts yet); don't retry forever
      if (code >= 500 || code === 401) {
        allOk = false;
        console.warn("Flow Cloud " + code + ": " + response.getContentText());
      } else {
        console.log(message.getSubject() + " → " + response.getContentText());
      }
    });

    // The server is idempotent per message id, labelling just saves quota
    if (allOk) thread.addLabel(label);
  });
}

/** Dry run: logs the payloads of the latest matching mails without sending. */
function testLastPayments() {
  const config = props_();
  GmailApp.search(config.query, 0, 5).forEach(function (thread) {
    const message = thread.getMessages().pop();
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
