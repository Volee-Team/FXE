// Small helpers Tara's page and its modules share. The page is plain modules
// with no build step, so this is an import like any other.

export const esc = (s) => String(s ?? "").replace(/[&<>"']/g, m =>
  ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[m]));
// Cents as she reads them: "$18", or "$22.50".
export const money = (c) => c == null ? "" : "$" + (c % 100 === 0 ? c / 100 : (c / 100).toFixed(2));
// A phone as tel: and sms: links take it; null when it is not one.
export function dialable(phone) {
  const v = (phone || "").trim(), digits = v.replace(/\D/g, "");
  return digits.length >= 7 ? (v.startsWith("+") ? "+" : "") + digits : null;
}

// Every button that takes two clicks asks this first. "arm" on the first
// click, and the caller arms the button; "go" on a click of its own; "wait",
// which does nothing, on the second half of a double-click (event.detail > 1)
// or any click within 600 ms of arming (audit C1, 2026-12-21).
export function twoClick(el, e, flag = "armed") {
  if (el.dataset[flag] !== "1") { el.dataset[flag + "At"] = String(Date.now()); return "arm"; }
  if ((e && e.detail > 1) || Date.now() - Number(el.dataset[flag + "At"] || 0) < 600) return "wait";
  return "go";
}
// The usual two-click button: the first click asks `ask` for five seconds.
// True means go ahead.
export function askTwice(b, e, ask) {
  const step = twoClick(b, e);
  if (step === "arm") {
    const label = b.textContent;
    b.dataset.armed = "1"; b.textContent = ask; b.classList.add("danger");
    setTimeout(() => { if (b.isConnected) { b.dataset.armed = ""; b.textContent = label; b.classList.remove("danger"); } }, 5000);
  }
  return step === "go";
}

// A dialog can be closed and opened again for someone else while a save or a
// send is on its way. show() opens it; opened() gives a check that is true only
// while it is still that same opening, for the answer to ask before it closes
// the dialog or writes in it.
let openings = 0;
export function show(dialog) { dialog.dataset.opening = String(++openings); dialog.showModal(); }
export function opened(dialog) {
  const mine = dialog.dataset.opening;
  return () => dialog.open && dialog.dataset.opening === mine;
}

// Is this the refusal `code`? The whole word: searched as plain text,
// "name_required" also answered for "legal_name_required", and a parent who
// typed one name on the waiver was told to add the child's (2026-12-28).
export const says = (text, code) => new RegExp(`(^|[^a-z0-9_])${code}($|[^a-z0-9_])`).test(text);

// The refusals that mean the page was out of date.
const CHANGED = ["nothing_owed", "not_in_clinic", "already_in_round", "decline_not_open", "not_owed", "not_waivable",
  "account_changed", "invitation_already_answered", "invitation_no_longer_available", "not_in_pool", "not_draft",
  "registration_not_found", "clinic_not_found", "template_not_found", "payment_not_found", "guest_not_found",
  "message_template_not_found", "session_not_draft", "try_again"];
const changed = (m) => CHANGED.some(code => says(m, code));
// No answer at all, in Chrome's, Safari's and Firefox's words.
export const offline = (e) => /failed to fetch|load failed|networkerror when attempting/i.test(e?.message || String(e));

// Postgres raises named errors (not_authorized, capacity_full, ...). Show the
// human sentence, never the raw code.
export function friendly(e) {
  const m = (e?.message || String(e)).toLowerCase();
  // Supabase Auth allows 30 sign-ins and sign-ups per 5 minutes per IP, and a
  // room on one Wi-Fi is one IP (MVP audit 2026-09-27, item 15). A refusal is
  // HTTP 429 with over_request_rate_limit; the code can arrive empty, since a
  // cross-origin page may not read the header that carries its format. Email
  // and SMS send limits are also 429 but last up to an hour, so they keep
  // their own message rather than a promise that a minute is enough.
  // When the version header cannot be read, the code is empty and only the
  // message tells an hourly send limit from the per-minute one, so the
  // message is checked too (MVP fix round, 2026-09-27).
  const code = String(e?.code || "");
  const sendLimit = /^over_(email|sms)_send_rate_limit$/.test(code)
      || m.includes("email rate limit") || m.includes("sms");
  if (!sendLimit && (code === "over_request_rate_limit" || m.includes("request rate limit") || e?.status === 429))
    return "Too many attempts. Try again in a minute.";
  if (m.includes("jwt expired")) return "Sign in again.";
  if (says(m, "not_authorized") || m.includes("permission denied"))
    return "That account is not an administrator.";
  if (m.includes("invalid login")) return "That email or password didn't work.";
  if (says(m, "name_required")) return "A clinic needs a name.";
  if (says(m, "capacity_must_be_positive")) return "Max players must be at least 1.";
  if (says(m, "duration_must_be_positive")) return "Length must be more than 0 minutes.";
  if (says(m, "clinic_full")) return "That clinic is full now.";
  // Decision 0054: one person's price and the 105 rounds.
  if (says(m, "invalid_price")) return "Enter a price above $0.";
  if (says(m, "already_paid")) return "Already marked paid.";
  // Someone else, or another tab, got there first (hard rule 3). Whoever shows
  // this line reads the page again with it (`changed` below).
  if (changed(m)) return "That just changed. Here's the latest.";
  if (says(m, "message_too_long") || says(m, "note_too_long")) return "That is too long. Shorten it.";
  if (says(m, "request_not_pending")) return "Someone already handled that one.";
  if (says(m, "already_canceled")) return "That clinic is already canceled.";
  // 20260927100001/2: one fee per player per clinic, and Tara's late cancel.
  if (says(m, "charged_refund_first")) return "Already charged: refund it first.";
  if (says(m, "clinic_canceled")) return "That clinic is canceled.";
  if (says(m, "clinic_ended")) return "That clinic is over.";
  // A child on an adults' clinic, or an adult on a juniors one.
  if (says(m, "wrong_player_kind")) return "That player can't go in this clinic.";
  // 20260927300001/3: nothing before card payments; a held charge resolved once.
  if (says(m, "clinic_before_payments")) return "That clinic ended before card payments were on.";
  if (says(m, "payment_not_held")) return "That charge is no longer held.";
  if (says(m, "not_late_yet")) return "Not late yet.";
  if (says(m, "payments_disabled")) return "Payments are switched off.";
  if (says(m, "no_card_on_file")) return "No card on file for that player.";
  if (says(m, "already_charged")) return "That one is already charged.";
  if (says(m, "already_refunded")) return "That one is already refunded.";
  if (says(m, "card_required")) return "That player has no card on file.";
  if (says(m, "clinic_not_over")) return "The clinic hasn't ended yet.";
  if (says(m, "registration_not_in")) return "Only a You're In! player can be a no-show.";
  if (says(m, "not_refundable")) return "Only a paid charge can be refunded.";
  if (says(m, "stripe_not_configured")) return "Stripe isn't connected yet.";
  if (says(m, "stripe_unreachable") || says(m, "stripe_error")) return "Couldn't reach Stripe. Try again.";
  if (says(m, "label_required")) return "Give the link a label.";
  // 20260928600001: admin_set_pro. The page only offers the box where it
  // would work, so these are a stale page or a second tab.
  if (says(m, "cannot_change_an_admin")) return "That account is an administrator.";
  if (says(m, "cannot_change_own_role")) return "That is your own account.";
  if (says(m, "account_deleted")) return "That account was deleted.";
  if (says(m, "account_not_found")) return "Couldn't find that account.";
  if (offline(e)) return "Couldn't reach the server. Check your connection.";
  // A code nobody has worded yet is for the console, not for Tara.
  if (/^[a-z0-9]+(_[a-z0-9]+)+$/.test(m.trim())) { console.error(m); return "Something went wrong."; }
  return e?.message || "Something went wrong.";
}
