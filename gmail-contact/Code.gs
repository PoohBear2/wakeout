/**
 * Wakeout — contact form relay (Google Apps Script).
 *
 * Receives a POST from the app's Contact form and emails the message to
 * YOU — the Google account that owns this script — for free, using Gmail.
 * Your email address is never stored in the app; the app only knows this
 * script's /exec URL.
 *
 * Deploy: see GMAIL_CONTACT_SETUP.md. Deploy as a Web app with
 *   • Execute as:  Me
 *   • Who has access:  Anyone
 * so it runs under your account (and `to` below resolves to your inbox).
 *
 * Abuse controls (the /exec URL is public — it ships inside the app binary):
 *   • Hard size caps on the message and email, so one request can't build a
 *     multi-megabyte email.
 *   • A honeypot field (`website`) the app always leaves EMPTY; bots that
 *     fill every field are dropped silently with a success response.
 *   • A per-sender throttle (3 messages per 10 minutes per email address)
 *     and a global throttle (60 per hour) via CacheService.
 *   • A daily-quota guard: stop before MailApp's quota is exhausted so a
 *     flood can't silently swallow real support mail for the rest of the day.
 */

var MAX_MESSAGE_CHARS = 2000;
var MAX_EMAIL_CHARS = 254;
var PER_SENDER_LIMIT = 3;          // per PER_SENDER_WINDOW_SEC
var PER_SENDER_WINDOW_SEC = 600;
var GLOBAL_LIMIT = 60;             // per GLOBAL_WINDOW_SEC
var GLOBAL_WINDOW_SEC = 3600;
var QUOTA_RESERVE = 5;             // keep this many sends in hand

function doPost(e) {
  try {
    var params = (e && e.parameter) ? e.parameter : {};
    var email = String(params.email || "").trim();
    var message = String(params.message || "").trim();
    var honeypot = String(params.website || "").trim();

    // Honeypot: real clients never send this field. Pretend it worked.
    if (honeypot) return ok_();

    if (!message) return fail_("Please include a message.");
    if (message.length > MAX_MESSAGE_CHARS) {
      return fail_("Your message is too long (max " + MAX_MESSAGE_CHARS + " characters).");
    }
    if (email.length > MAX_EMAIL_CHARS || (email && !isPlausibleEmail_(email))) {
      return fail_("Please enter a valid email address.");
    }

    if (!allow_("global", GLOBAL_LIMIT, GLOBAL_WINDOW_SEC)) {
      return fail_("We're receiving a lot of messages right now. Please try again later.");
    }
    if (email && !allow_("sender:" + email.toLowerCase(), PER_SENDER_LIMIT, PER_SENDER_WINDOW_SEC)) {
      return fail_("You've sent several messages recently. Please wait a few minutes.");
    }
    if (MailApp.getRemainingDailyQuota() <= QUOTA_RESERVE) {
      return fail_("Our inbox is full for today. Please try again tomorrow.");
    }

    var to = Session.getEffectiveUser().getEmail(); // your Gmail (script owner)
    var preview = message.replace(/\s+/g, " ").slice(0, 60);
    MailApp.sendEmail({
      to: to,
      subject: "Wakeout — message from a user: " + preview,
      replyTo: email || to,
      // Strip control characters so a crafted message can't inject headers
      // or terminal escapes into the mail body.
      body: "From: " + (email || "(no email provided)") + "\n\n" +
            message.replace(/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/g, "")
    });

    return ok_();
  } catch (err) {
    return fail_("Sorry, something went wrong. Please try again.");
  }
}

/** Lets you open the /exec URL in a browser to confirm it's live. */
function doGet() {
  return ContentService.createTextOutput("Wakeout contact endpoint is running.");
}

// ── helpers ────────────────────────────────────────────────────────────────

function ok_() {
  return json_({ ok: true });
}

/** Errors come back as HTTP 200 (Apps Script can't set status codes), so
 *  the JSON body carries the outcome; the app reads `ok` and `error`. */
function fail_(text) {
  return json_({ ok: false, error: text });
}

function json_(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj))
    .setMimeType(ContentService.MimeType.JSON);
}

function isPlausibleEmail_(s) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(s);
}

/** Sliding-window-ish counter in CacheService. Returns false once `limit`
 *  hits have been recorded inside `windowSec`. */
function allow_(key, limit, windowSec) {
  var cache = CacheService.getScriptCache();
  var k = "rl:" + key;
  var n = Number(cache.get(k) || 0) + 1;
  cache.put(k, String(n), windowSec);
  return n <= limit;
}
