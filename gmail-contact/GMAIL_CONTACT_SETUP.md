# Free contact form → your Gmail (Google Apps Script)

This sends messages from the app's Contact form straight
to your Gmail, for free, with no third-party form company and without exposing
your email in the app. Setup takes ~5 minutes, once.

## 1. Create the script
1. Go to **script.google.com** (sign in with the Gmail you want messages to land in).
2. Click **New project**.
3. Delete the sample code, paste in the contents of **Code.gs** (delivered
   alongside this file), and Save.

## 2. Deploy it as a Web App
1. Click **Deploy → New deployment**.
2. Click the gear → select **Web app**.
3. Set:
   - **Execute as:** Me (your account)
   - **Who has access:** Anyone
4. Click **Deploy**, then **Authorize access** and allow the permissions
   (it needs permission to send email as you).
5. Copy the **Web app URL** — it looks like:
   `https://script.google.com/macros/s/AKfycb.../exec`

## 3. Put the URL in the app
Paste that URL into **PushupAlarm/AppInfo.swift** → `contactFormEndpoint`.

## 3b. Re-deploying after editing Code.gs
Edits to Code.gs are NOT live until you publish a new version:
**Deploy → Manage deployments → ✎ (edit) → Version: New version → Deploy.**
The `/exec` URL stays the same, so the app needs no change.

## 4. Test
- Open the `/exec` URL in a browser — you should see "contact endpoint is running."
- In the app, send a test message → it should arrive in your Gmail within a
  minute, with the sender's email as the Reply-To.

## Notes
- **Abuse controls.** The `/exec` URL ships inside the app binary, so Code.gs
  caps message size (2,000 chars), rate-limits per sender (3 per 10 min) and
  globally (60 per hour), drops requests that fill the hidden `website`
  honeypot field, and refuses to send once fewer than 5 daily emails remain so
  a flood can't swallow real support mail. Responses are JSON:
  `{"ok":true}` or `{"ok":false,"error":"…"}` — the app shows `error` as-is.
- **Free.** Consumer Gmail allows ~100 emails/day from Apps Script (1,500/day on
  Google Workspace) — far more than support needs.
- Your email is **never in the app** — messages go to whichever account owns the
  script (`Session.getEffectiveUser()`), and the app only knows the opaque
  `/exec` URL.
- If you ever change the script, use **Deploy → Manage deployments → Edit → New
  version** so the same URL keeps working.
