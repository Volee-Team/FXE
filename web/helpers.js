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
  if (m.includes("not_authorized") || m.includes("permission denied"))
    return "That account is not an administrator.";
  if (m.includes("invalid login")) return "That email or password didn't work.";
  if (m.includes("name_required")) return "A clinic needs a name.";
  if (m.includes("capacity_must_be_positive")) return "Max players must be at least 1.";
  if (m.includes("duration_must_be_positive")) return "Length must be more than 0 minutes.";
  if (m.includes("clinic_full")) return "That clinic is full now.";
  // Decision 0054: one person's price and the 105 rounds.
  if (m.includes("invalid_price")) return "Enter a price above $0.";
  if (m.includes("already_paid")) return "Already marked paid.";
  if (m.includes("nothing_owed") || m.includes("not_in_clinic") || m.includes("already_in_round")) return "That just changed. Here's the latest.";
  if (m.includes("request_not_pending")) return "Someone already handled that one.";
  if (m.includes("already_canceled")) return "That clinic is already canceled.";
  // 20260927100001/2: one fee per player per clinic, and Tara's late cancel.
  if (m.includes("charged_refund_first")) return "Already charged: refund it first.";
  if (m.includes("clinic_canceled")) return "That clinic is canceled.";
  // 20260927300001/3: nothing before card payments; a held charge resolved once.
  if (m.includes("clinic_before_payments")) return "That clinic ended before card payments were on.";
  if (m.includes("payment_not_held")) return "That charge is no longer held.";
  // 20260928700001: Resolved on a decline that went through, or was already
  // resolved, meanwhile. CLAUDE.md's own line for hard rule 3.
  if (m.includes("decline_not_open")) return "That just changed. Here's the latest.";
  if (m.includes("not_late_yet")) return "Not late yet.";
  if (m.includes("payments_disabled")) return "Payments are switched off.";
  if (m.includes("no_card_on_file")) return "No card on file for that player.";
  if (m.includes("already_charged")) return "That one is already charged.";
  if (m.includes("not_owed")) return "That just changed. Here's the latest.";
  if (m.includes("not_waivable")) return "That just changed. Here's the latest.";
  if (m.includes("already_refunded")) return "That one is already refunded.";
  if (m.includes("card_required")) return "That player has no card on file.";
  if (m.includes("clinic_not_over")) return "The clinic hasn't ended yet.";
  if (m.includes("registration_not_in")) return "Only a You're In! player can be a no-show.";
  if (m.includes("not_refundable")) return "Only a paid charge can be refunded.";
  if (m.includes("stripe_not_configured")) return "Stripe isn't connected yet.";
  if (m.includes("stripe_unreachable") || m.includes("stripe_error")) return "Couldn't reach Stripe. Try again.";
  if (m.includes("label_required")) return "Give the link a label.";
  // 20260928600001: admin_set_pro. The page only offers the box where it
  // would work, so these are a stale page or a second tab.
  if (m.includes("cannot_change_an_admin")) return "That account is an administrator.";
  if (m.includes("cannot_change_own_role")) return "That is your own account.";
  if (m.includes("account_deleted")) return "That account was deleted.";
  if (m.includes("account_not_found")) return "Couldn't find that account.";
  if (m.includes("account_changed")) return "That just changed. Here's the latest.";
  if (m.includes("failed to fetch")) return "Couldn't reach the server. Check your connection.";
  return e?.message || "Something went wrong.";
}
