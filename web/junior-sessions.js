// Tara's school-year sessions and drop-ins on the Juniors tab (juniors phase
// 2, decision 0063), and their two cards on This week's Action Needed.
//
// A session is one program on one weekday over a date range, with her cap,
// four prices and two opening times. On the laptop she makes, edits,
// publishes and cancels one, takes days off, opens it to see each class
// against the cap, the children signed up (add, remove, price, Charge,
// Refund) and the drop-ins (Approve or Decline, No-show, price, Charge, Refund).
//
// The server decides everything, as in juniors.js: who may be added, whether
// a request is still open, whether a fee is owed. Every button calls one
// admin_* RPC and then reads the tab and the week again; nothing patches the
// screen (hard rule 3). Counts and caps are Tara's to see: every read here is
// require_admin() inside, and parents' reads carry none of them (hard rule 1).
//
// Times: a session's start and end are wall-clock times in New York (`time`
// columns), passed through as typed. Its two opening moments are instants,
// typed and shown on New York's clock whatever zone the laptop is in
// (decision 0038, nyFromInput / nyInputValue in week.js).
import { nyInstant, nyFromInput, nyInputValue } from "./week.js";
import { readAll } from "./read.js";
import { esc, dialable, money, askTwice, twoClick, show, opened, friendly, says } from "./helpers.js";

// A session's refusals in words, then the page's own friendly().
function sessionLine(e) {
  const m = (e?.message || String(e || "")).toLowerCase();
  if (says(m, "missing_required_field")) return "Fill in every field.";
  if (says(m, "invalid_session")) return "Check the dates, times and prices.";
  if (says(m, "program_not_found")) return "Couldn't find that program.";
  if (says(m, "session_not_found")) return "Couldn't find that session.";
  if (says(m, "session_canceled")) return "That session is canceled.";
  if (says(m, "session_over")) return "That session is over.";
  if (says(m, "session_not_draft")) return "That session is already published.";
  if (says(m, "session_has_bookings")) return "A session with children in it can't move to another program.";
  if (says(m, "date_has_dropins")) return "A drop-in is booked on that date.";
  if (says(m, "not_a_class_date")) return "That date isn't a class in this session.";
  if (says(m, "child_not_found")) return "Couldn't find that child.";
  if (says(m, "walkin_already_linked")) return "Someone already handled that one.";
  if (says(m, "walkin_already_added")) return "That child is already on this class.";
  if (says(m, "walkin_not_found")) return "That just changed. Here's the latest.";
  if (says(m, "already_signed_up")) return "That child is already signed up.";
  if (says(m, "invalid_price")) return "Enter a price of $0 or more.";
  if (says(m, "dropin_not_open") || says(m, "signup_not_open")) return "Someone already handled that one.";
  if (says(m, "class_not_started")) return "The class hasn't started yet.";
  if (says(m, "class_not_over")) return "The class hasn't ended yet.";
  if (says(m, "skip_not_found") || says(m, "signup_not_found") || says(m, "not_signed_up")
      || says(m, "dropin_not_found") || says(m, "dropin_not_approved")) return "That just changed. Here's the latest.";
  return friendly(e);
}

const WEEKDAYS = ["Sundays", "Mondays", "Tuesdays", "Wednesdays", "Thursdays", "Fridays", "Saturdays"];
// A calendar date ("2027-01-11") is the same day everywhere: read at noon UTC
// and printed in UTC, so no laptop zone moves it.
const dateWords = (d, weekday = true) => new Date(d + "T12:00:00Z").toLocaleDateString("en-US",
  { timeZone: "UTC", month: "short", day: "numeric", ...(weekday ? { weekday: "short" } : {}) });
// A wall-clock time ("16:00:00") as "4:00 PM", without a Date.
const timeWords = (t) => {
  const [h, mi] = String(t || "").split(":").map(Number);
  return `${h % 12 || 12}:${String(mi).padStart(2, "0")} ${h < 12 ? "AM" : "PM"}`;
};
const nyWhen = (iso) => new Date(iso).toLocaleString("en-US",
  { timeZone: "America/New_York", weekday: "short", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" });
// The instant a class ends in New York, from its date and the session's end.
const classEnds = (date, endTime) => {
  const [y, m, d] = date.split("-").map(Number), [h, mi] = endTime.split(":").map(Number);
  return nyInstant(y, m, d, h, mi);
};
const STATUS = { draft: ["Draft", "done"], published: ["Published", "guest"], canceled: ["Canceled", "canc"] };
const DROPIN = { requested: "Asking", approved: "Approved", declined: "Declined", canceled: "Canceled" };
// junior_fee_state in words (20261203000003).
const FEE = {
  not_charged: "Not charged yet", processing: "Processing", held: "Held: check Stripe", paid: "Paid",
  failed: "Declined", resolved: "Declined, resolved", refund_pending: "Refund pending", refunded: "Refunded",
};
// States where her Charge makes a new fee: nothing live, nothing paid.
const CHARGEABLE = new Set(["not_charged", "failed", "resolved"]);

export function wireJuniorSessions(sb, d) {
  const { $, note, toCents, toDollars, declineLabel, settleLedger, paymentsOn, reloadWeek, showJuniors } = d;
  let sessions = [], programs = [];
  let waiting = [];       // sign-ups waiting for her yes or no (decision 0073)
  let openId = null;
  let sendQueued = false; // set by Open: a queued fee is sent once per opening
  let editing = null;
  let wasByWeek = false;  // the drop-ins switch as the server has it; null after a failed save, so unknown
  let pricing = null;     // { kind: "signup" | "dropin", id }
  let seq = 0;

  const parentLine = (r) => {
    const parent = [r.parent_first_name, r.parent_last_name].filter(Boolean).join(" ");
    const dial = dialable(r.parent_phone);
    const phone = r.parent_phone
      ? (dial ? ` <a href="tel:${esc(dial)}" style="white-space:nowrap">${esc(r.parent_phone)}</a>` : ` ${esc(r.parent_phone)}`) : "";
    return `Parent: ${esc(parent)}${phone}`;
  };
  const feeWords = (r) => FEE[r.fee_state] + (r.fee_state === "failed" && r.failure_code ? `: ${esc(declineLabel(r.failure_code))}` : "");
  // Set price, while nothing is live or paid. A refunded fee is chargeable
  // again once its price really changes; until then the server keeps it
  // Refunded and no Charge shows (20261223000001).
  const priceable = (r) => CHARGEABLE.has(r.fee_state) || r.fee_state === "refunded";
  // Paid money goes back from the row it was charged on: the Money tab lists
  // adults' payments only. A paid child is refunded first, then removed.
  const isPaid = (r) => r.fee_state === "paid" && !!r.payment_id;
  const refundButton = (r) => isPaid(r) && paymentsOn() ? `<button class="small" data-jsrefund="${esc(r.payment_id)}">Refund</button>` : "";
  const childName = (r) => `<span class="name">${esc(r.child_first_name + " " + r.child_last_name)}</span>${r.age != null ? ` <span class="muted">(age ${esc(r.age)})</span>` : ""}`;

  // ------------------------------------------------- sign-ups to approve
  // A child whose parent signed them up for a program that needs her approval
  // (decision 0073): not in, not counted and not charged until she says yes.
  // Requests first, oldest first, a page at a time (read.js).
  const readSignupRequests = (session = null) =>
    readAll(() => sb.rpc("admin_junior_signup_requests", { p_session: session })
      .order("status", { ascending: false }).order("requested_at").order("signup_id"));

  const drawnAsks = new Map();   // each one as last drawn, on either tab
  function signupAskRow(r) {
    drawnAsks.set(r.signup_id, r);
    return `<div class="row" data-signup-request="${esc(r.signup_id)}">
      <span class="grow">${childName(r)}<span class="muted"> signed up for </span><span class="name">${esc(r.program_name)}</span><br>
        <span class="muted">${WEEKDAYS[r.weekday]} at ${timeWords(r.start_time)}, starting ${dateWords(r.first_date, false)}${r.title && r.title !== r.program_name ? ` (${esc(r.title)})` : ""}. ${r.signed_up} of ${r.capacity} signed up.</span><br>
        <span class="muted">${parentLine(r)}, signed up ${esc(nyWhen(r.requested_at))}</span></span>
      ${answerButtons(r)}
    </div>`;
  }
  const answerButtons = (r) => `<button class="small primary" data-signupapprove="${esc(r.signup_id)}">Approve</button>
      <button class="small" data-signupdecline="${esc(r.signup_id)}">Decline</button>`;

  // How many, in the heading too: a folded list still says so.
  const askHeading = (n) => `Sign-ups to approve${n ? ` (${n})` : ""}`;
  function drawWaiting(error) {
    document.querySelector('h2[data-fold="signup-asks"] button').textContent = askHeading(waiting.length);
    $("js-waiting").innerHTML = error ? `<div class="err">${esc(sessionLine(error))}</div>`
      : waiting.length ? waiting.map(signupAskRow).join("") : `<p class="muted">No sign-ups waiting.</p>`;
  }

  // Full never stops her: she is asked, as for a clinic (goAheadIfFull).
  function yesPastFull(id) {
    const r = drawnAsks.get(id);
    if (!r || r.signed_up < r.capacity) return true;
    return confirm(`Are you sure you want to approve ${r.child_first_name} ${r.child_last_name}? This session is full (${r.signed_up}/${r.capacity}).`);
  }

  // ---------------------------------------------------------------- the list
  // Her four prices, in the list and again on the session she opens: from the
  // class dates alone she could not tell Elite had them (2026-12-27).
  const maxAndPrices = (s) => `Max ${esc(s.capacity)}. Session ${money(s.member_price_cents)} member / ${money(s.nonmember_price_cents)} non-member. Drop-in ${money(s.dropin_member_price_cents)} member / ${money(s.dropin_nonmember_price_cents)} non-member.`;
  function sessionRow(s) {
    const [label, cls] = STATUS[s.status] || [esc(s.status), "done"];   // one new status never empties her list
    const offs = (s.days_off || []).map(x => dateWords(x, false)).join(", ");
    const asks = waiting.filter(r => r.session_id === s.id).length;
    return `<div class="row" data-session-row="${esc(s.id)}">
      <span class="grow"><span class="name">${esc(s.title || s.program_name)}</span> <span class="chip ${cls}">${label}</span>${asks ? ` <span class="chip pool" data-to-approve>${asks} to approve</span>` : ""}<br>
        <span class="muted">${WEEKDAYS[s.weekday]}, ${timeWords(s.start_time)} to ${timeWords(s.end_time)}, ${dateWords(s.first_date, false)} to ${dateWords(s.last_date, false)}</span><br>
        <span class="muted">${maxAndPrices(s)}</span><br>
        <span class="muted">${s.signup_open ? "Sign-up open" : "Drop-in only"}. ${s.dropins_by_week ? "Drop-ins open week by week. " : ""}${s.signed_up} signed up, ${s.dropins_requested} drop-ins waiting.${offs ? ` Days off: ${esc(offs)}.` : ""}</span></span>
      <button class="small" data-jsopen="${esc(s.id)}">Open</button>
      ${s.status !== "canceled" ? `<button class="small" data-jsedit="${esc(s.id)}">Edit</button>` : ""}
      ${s.status === "draft" ? `<button class="small primary" data-jspublish="${esc(s.id)}">Publish</button>` : ""}
      ${s.status !== "canceled" ? `<button class="small" data-jscancel="${esc(s.id)}">Cancel session</button>` : ""}
    </div>`;
  }

  function drawList() {
    const shown = sessions.filter(s => $("js-show-canceled").checked || s.status !== "canceled");
    const groups = [];
    for (const s of shown) {
      let g = groups.find(x => x.id === s.program_id);
      if (!g) groups.push(g = { id: s.program_id, name: s.program_name, rows: [] });
      g.rows.push(s);
    }
    $("js-list").innerHTML = groups.length ? groups.map(g => `<div data-session-program="${esc(g.id)}">
        <p class="name" style="margin:14px 0 4px">${esc(g.name)}</p>${g.rows.map(sessionRow).join("")}</div>`).join("")
      : `<p class="muted">No sessions yet.</p>`;
  }

  // ------------------------------------------------------------- one session
  async function drawDetail(gen) {
    const box = $("js-detail");
    const s = sessions.find(x => x.id === openId);
    if (!s) { box.classList.add("hide"); box.innerHTML = ""; return; }
    const [days, roster, drops, asked] = await Promise.all([
      sb.rpc("admin_junior_session_days", { p_session: s.id }),
      sb.rpc("admin_junior_session_roster", { p_session: s.id }),
      sb.rpc("admin_junior_dropins", { p_session: s.id }),
      readSignupRequests(s.id)]);
    if (gen !== seq) return;
    const err = days.error || roster.error || drops.error || asked.error;
    if (err) { box.classList.remove("hide"); box.innerHTML = `<div class="err">${esc(sessionLine(err))}</div>`; return; }
    const live = s.status !== "canceled";
    const now = Date.now();

    const dayRows = (days.data || []).map(x => `<div class="row" data-class-date="${esc(x.class_date)}">
        <span class="grow"><span class="name">${esc(dateWords(x.class_date))}</span><br>
          <span class="muted">${x.signed_up} signed up, ${x.cant_attend} can't attend, ${x.dropins_approved} drop-ins, ${x.dropins_requested} asking. Max ${x.capacity}.</span></span>
        ${live ? `<button class="small" data-jsskip="${esc(x.class_date)}">Day off</button>` : ""}
      </div>`).join("") || `<p class="muted">No classes in this session.</p>`;
    const offRows = (s.days_off || []).map(x => `<div class="row" data-day-off="${esc(x)}">
        <span class="grow">${esc(dateWords(x))}, day off</span>
        ${live ? `<button class="small" data-jsunskip="${esc(x)}">Remove</button>` : ""}
      </div>`).join("");

    const signups = roster.data || [];
    const signupRows = signups.map(r => {
      const isIn = r.status === "in";
      const priceWhy = r.price_set_by_admin ? "set by you" : (r.was_member ? "member price" : "non-member price");
      const owes = isIn && paymentsOn() && r.price_cents > 0 && CHARGEABLE.has(r.fee_state);
      return `<div class="row" data-signup="${esc(r.signup_id)}">
        <span class="grow">${childName(r)}${isIn ? "" : ` <span class="chip canc">Canceled</span>`}<br>
          <span class="muted">${parentLine(r)}</span><br>
          <span class="muted">${money(r.price_cents)}, ${priceWhy}. ${feeWords(r)}.${(r.cant_attend || []).length ? ` Can't attend: ${esc(r.cant_attend.map(x => dateWords(x, false)).join(", "))}.` : ""}${(r.no_shows || []).length ? ` No-show: ${esc(r.no_shows.map(x => dateWords(x, false)).join(", "))}.` : ""}</span></span>
        ${isIn && priceable(r)
          ? `<button class="small" data-jsprice="${esc(r.signup_id)}" data-kind="signup" data-cents="${r.price_cents}" data-who="${esc(r.child_first_name + " " + r.child_last_name)}">Set price</button>` : ""}
        ${owes ? `<button class="small charge" data-jscharge="${esc(r.signup_id)}" data-cents="${r.price_cents}">Charge ${money(r.price_cents)}</button>` : ""}
        ${refundButton(r)}
        ${isIn && live && !isPaid(r) ? `<button class="small" data-jsremove="${esc(r.signup_id)}">Remove</button>` : ""}
      </div>`;
    }).join("") || `<p class="muted">Nobody is signed up yet.</p>`;

    // Waiting for her answer, then the ones she said no to. A child added
    // after a no is on the roster above, so that no is left out.
    const onRoster = new Set(signups.filter(r => r.status === "in").map(r => r.child_id));
    const askRows = (asked.data || []).filter(r => r.status === "requested" || !onRoster.has(r.child_id)).map(r => `<div class="row" data-signup-asked="${esc(r.signup_id)}">
        <span class="grow">${childName(r)}${r.status === "declined" ? ` <span class="chip canc">Declined</span>` : ""}<br>
          <span class="muted">${parentLine(r)}</span></span>
        ${r.status === "requested" && live ? answerButtons(r) : ""}
      </div>`).join("");

    const dropRows = (drops.data || []).map(r => {
      const started = now >= new Date(r.starts_at).getTime();
      const ended = now >= classEnds(r.class_date, s.end_time).getTime();
      const approved = r.status === "approved";
      const chargeable = CHARGEABLE.has(r.fee_state);
      const owes = approved && ended && paymentsOn() && r.price_cents > 0 && chargeable;
      return `<div class="row" data-dropin="${esc(r.dropin_id)}">
        <span class="grow">${childName(r)} <span class="muted">on ${esc(dateWords(r.class_date))}</span><br>
          <span class="muted">${parentLine(r)}</span><br>
          <span class="muted">${DROPIN[r.status]}. ${money(r.price_cents)}${r.price_set_by_admin ? ", set by you" : ""}${approved || r.payment_id ? `. ${feeWords(r)}` : ""}${r.no_show ? ". No-show" : ""}.</span>${walkinNote(r)}</span>
        ${r.status === "requested" ? `<button class="small primary" data-dropapprove="${esc(r.dropin_id)}">Approve</button><button class="small" data-dropdecline="${esc(r.dropin_id)}">Decline</button>` : ""}
        ${approved && started ? `<button class="small${r.no_show ? " danger" : ""}" data-dropnoshow="${esc(r.dropin_id)}" data-now="${r.no_show}">${r.no_show ? "No-show" : "Came"}</button>` : ""}
        ${(r.status === "requested" || approved) && priceable(r) ? `<button class="small" data-jsprice="${esc(r.dropin_id)}" data-kind="dropin" data-cents="${r.price_cents}" data-who="${esc(r.child_first_name + " " + r.child_last_name)}">Set price</button>` : ""}
        ${owes ? `<button class="small charge" data-dropcharge="${esc(r.dropin_id)}" data-cents="${r.price_cents}">Charge ${money(r.price_cents)}</button>` : ""}
        ${refundButton(r)}
        ${approved && !isPaid(r) ? `<button class="small" data-dropremove="${esc(r.dropin_id)}">Remove</button>` : ""}
      </div>`;
    }).join("") || `<p class="muted">No drop-ins yet.</p>`;

    box.classList.remove("hide");
    box.innerHTML = `<div class="row"><span class="grow name" id="js-detail-title">${esc(s.title || s.program_name)}</span>
        ${s.status === "published" ? `<button class="small" data-jsmessage="${esc(s.id)}" data-title="${esc(s.title || s.program_name)}">Message the group</button>` : ""}
        <button class="small" data-jsclose="1">Close</button></div>
      <p class="muted" style="margin:4px 0 0" id="js-detail-prices">${maxAndPrices(s)}</p>
      <p class="name" style="margin:14px 0 4px">Classes</p>${dayRows}${offRows}
      ${askRows ? `<p class="name" style="margin:14px 0 4px">Sign-ups to approve</p>${askRows}` : ""}
      <p class="name" style="margin:14px 0 4px">Signed up</p>${signupRows}
      ${live ? `<div class="row" style="margin-top:10px">
        <input id="js-child-query" class="grow" placeholder="Search children to add" aria-label="Search children to add">
      </div><div id="js-child-results" style="margin-top:6px"></div>` : ""}
      <p class="name" style="margin:14px 0 4px">Drop-ins</p>${dropRows}`;
    $("js-child-query")?.addEventListener("input", () => { clearTimeout(childTimer); childTimer = setTimeout(searchChildren, 250); });

    // A fee queued but not sent (Stripe was unreachable at the tap) has no
    // button of its own, so opening the session sends it. Sending again is
    // safe: one payment, one idempotency key. After the drawing, never before:
    // a slow Stripe must not leave an old Charge button on her screen.
    const queued = [...(roster.data || []), ...(drops.data || [])].some(r => r.fee_state === "processing");
    if (!sendQueued || !paymentsOn() || !queued) return;
    sendQueued = false;
    try { await settleLedger(); } catch { /* quiet: the row still says Processing, and the next Open or Charge sends it */ }
    if (gen === seq) await drawDetail(gen);
  }

  async function load() {
    const gen = ++seq;
    const [list, progs, asks] = await Promise.all([sb.rpc("admin_junior_sessions"), sb.rpc("admin_junior_programs"), readSignupRequests()]);
    if (gen !== seq) return;
    waiting = (asks.data || []).filter(r => r.status === "requested");
    drawWaiting(asks.error);
    if (list.error || progs.error) {
      const failed = sessionLine(list.error || progs.error);
      note($("js-msg"), failed);
      return failed;
    }
    sessions = list.data || [];
    programs = progs.data || [];
    drawList();
    await drawDetail(gen);
  }

  // Add a child: her search over children only, as Approve a child does.
  let childSeq = 0, childTimer;
  async function searchChildren() {
    const box = $("js-child-results"), q = ($("js-child-query")?.value || "").trim();
    if (!box) return;
    const gen = ++childSeq;
    if (q.length < 2) { box.innerHTML = ""; return; }
    const { data, error } = await sb.rpc("search_players", { p_query: q, p_include_inactive: false });
    if (gen !== childSeq) return;
    if (error) { box.innerHTML = `<div class="err">${esc(friendly(error))}</div>`; return; }
    const kids = (data || []).filter(p => p.kind === "junior");
    box.innerHTML = kids.length ? kids.map(k => `<div class="row" data-add-child="${esc(k.id)}">
        <span class="grow"><span class="name">${esc(k.first_name + " " + k.last_name)}</span> <span class="muted">(age ${esc(k.age)})</span></span>
        <button class="small primary" data-jsadd="${esc(k.id)}">Add</button>
      </div>`).join("") : `<p class="muted">No child by that name.</p>`;
  }

  // ----------------------------------------------------------- the dialog
  function openDialog(s) {
    editing = s ? s.id : null;
    $("se-title-h").textContent = s ? "Edit session" : "New session";
    const live = programs.filter(g => g.active || (s && g.id === s.program_id));
    $("se-program").innerHTML = live.map(g => `<option value="${esc(g.id)}">${esc(g.name)}</option>`).join("");
    if (s) $("se-program").value = s.program_id;
    $("se-title").value = s ? s.title : "";
    $("se-first").value = s ? s.first_date : "";
    $("se-last").value = s ? s.last_date : "";
    $("se-start").value = s ? s.start_time.slice(0, 5) : "";
    $("se-end").value = s ? s.end_time.slice(0, 5) : "";
    $("se-cap").value = s ? s.capacity : "";
    $("se-member").value = s ? toDollars(s.member_price_cents) : "";
    $("se-nonmember").value = s ? toDollars(s.nonmember_price_cents) : "";
    $("se-dmember").value = s ? toDollars(s.dropin_member_price_cents) : "";
    $("se-dnonmember").value = s ? toDollars(s.dropin_nonmember_price_cents) : "";
    $("se-mopens").value = s ? nyInputValue(s.member_opens_at) : "";
    $("se-popens").value = s ? nyInputValue(s.public_opens_at) : "";
    $("se-signup").checked = s ? s.signup_open : true;
    $("se-byweek").checked = wasByWeek = !!s?.dropins_by_week;
    note($("session-msg"), "");
    show($("session")); $("se-title").focus();
  }

  // What the form says before the server is asked; the server checks again.
  function readForm() {
    const v = (id) => $(id).value.trim();
    const need = ["se-program", "se-first", "se-last", "se-start", "se-end", "se-cap",
                  "se-member", "se-nonmember", "se-dmember", "se-dnonmember", "se-mopens", "se-popens"];
    if (need.some(id => !v(id))) return { say: "Fill in every field." };
    const days = (Date.parse(v("se-last")) - Date.parse(v("se-first"))) / 86_400_000;
    if (days < 0) return { say: "The last class can't be before the first." };
    if (days % 7 !== 0) return { say: "The last class must be on the same weekday as the first." };
    if (v("se-end") <= v("se-start")) return { say: "The class must end after it starts." };
    const cap = Number(v("se-cap"));
    if (!Number.isInteger(cap) || cap < 1) return { say: "Max children must be at least 1." };
    const cents = ["se-member", "se-nonmember", "se-dmember", "se-dnonmember"].map(id => toCents(v(id)));
    if (cents.some(c => c == null)) return { say: "Enter a price of $0 or more." };
    const mopens = nyFromInput(v("se-mopens")), popens = nyFromInput(v("se-popens"));
    if (!mopens || !popens) return { say: "Fill in every field." };
    if (popens < mopens) return { say: "Everyone else can't open before members." };
    return { args: {
      p_id: editing, p_program: v("se-program"), p_title: v("se-title"),
      p_first_date: v("se-first"), p_last_date: v("se-last"), p_start_time: v("se-start"), p_end_time: v("se-end"),
      p_capacity: cap, p_member_price_cents: cents[0], p_nonmember_price_cents: cents[1],
      p_dropin_member_price_cents: cents[2], p_dropin_nonmember_price_cents: cents[3],
      p_member_opens_at: mopens.toISOString(), p_public_opens_at: popens.toISOString(),
      p_signup_open: $("se-signup").checked,
      // Sent only when she changed it: the server keeps it otherwise, and a
      // page out before its migration can still save everything else.
      ...($("se-byweek").checked !== wasByWeek ? { p_dropins_by_week: $("se-byweek").checked } : {}) } };
  }

  let opening = 0;   // the last Edit or New clicked is the one that opens
  $("js-new").addEventListener("click", () => { opening++; openDialog(null); });
  $("js-show-canceled").addEventListener("change", drawList);
  $("se-cancel").addEventListener("click", () => $("session").close());
  $("se-save").addEventListener("click", async () => {
    const f = readForm();
    if (f.say) return note($("session-msg"), f.say);
    const still = opened($("session")), creating = !editing;
    $("se-save").disabled = true;
    try {
      const { data, error } = await sb.rpc("admin_save_junior_session", f.args);
      if (error) throw error;
      if (still()) $("session").close();
      if (creating && data?.id) openId = data.id;
      await load();
    } catch (err) {
      if (still()) wasByWeek = null;   // it may have saved before the answer was lost
      note(still() ? $("session-msg") : $("js-msg"), sessionLine(err));
    }
    finally { $("se-save").disabled = false; }
  });

  // One child's price, on a sign-up or a drop-in.
  $("jp-cancel").addEventListener("click", () => $("jrprice").close());
  $("jp-save").addEventListener("click", async () => {
    const cents = toCents($("jp-amount").value);
    if (cents == null) return note($("jrprice-msg"), "Enter a price of $0 or more.");
    const { kind, id } = pricing, still = opened($("jrprice"));
    $("jp-save").disabled = true;
    try {
      const { error } = kind === "signup"
        ? await sb.rpc("admin_set_signup_price", { p_signup: id, p_price_cents: cents })
        : await sb.rpc("admin_set_dropin_price", { p_dropin: id, p_price_cents: cents });
      if (error) throw error;
      if (still()) $("jrprice").close();
      await Promise.all([load(), reloadWeek()]);
    } catch (err) { note(still() ? $("jrprice-msg") : $("js-msg"), sessionLine(err)); }
    finally { $("jp-save").disabled = false; }
  });

  // Canceling a session gives no money back by itself, so say who has paid
  // while the button asks.
  async function sayPaid(session) {
    const [signups, drops] = await Promise.all([sb.rpc("admin_junior_session_roster", { p_session: session }),
      sb.rpc("admin_junior_dropins", { p_session: session })]);
    if (signups.error || drops.error) return note($("js-msg"), sessionLine(signups.error || drops.error));
    // A drop-in already played stays played, and stays paid.
    const n = (signups.data || []).filter(r => r.status === "in" && isPaid(r)).length
      + (drops.data || []).filter(r => r.status === "approved" && isPaid(r) && new Date(r.starts_at) > new Date()).length;
    if (n) note($("js-msg"), `${n} ${n === 1 ? "child has" : "children have"} paid. Refund each one after you cancel.`);
  }

  // --------------------------------------------------------- every button
  const MINE = ["signupmore", "jsopen", "jsclose", "jsedit", "jspublish", "jscancel", "jsskip", "jsunskip", "jsadd", "jsremove",
                "jsprice", "jscharge", "jsrefund", "signupapprove", "signupdecline", "dropapprove", "dropdecline", "dropnoshow", "dropcharge", "dropremove", "walkinopen", "walkinlink", "walkinremove"];
  document.addEventListener("click", async (e) => {
    const b = e.target.closest("button"); if (!b) return;
    const ds = b.dataset;
    if (!MINE.some(k => ds[k])) return;
    if (ds.jsopen) {
      openId = ds.jsopen;
      sendQueued = true;
      if (b.closest("#action")) showJuniors();
      await load();
      $("js-detail").scrollIntoView({ block: "start" });
      return;
    }
    if (ds.signupmore) { allAsks = true; return drawSignupAsks(); }
    if (ds.jsclose) { openId = null; return load(); }
    if (ds.walkinopen) {
      const box = document.querySelector(`[data-walkin-link="${ds.walkinopen}"]`);
      box.classList.toggle("hide");
      if (!box.classList.contains("hide")) box.querySelector("input").focus();
      return;
    }
    if (ds.jsedit) {
      // As it is now: Save sends every field back, and the list on screen can
      // be hours old.
      const mine = ++opening;
      b.disabled = true;
      const { data, error } = await sb.rpc("admin_junior_sessions");
      b.disabled = false;
      if (mine !== opening) return;
      const s = (data || []).find(x => x.id === ds.jsedit);
      return s ? openDialog(s) : note($("js-msg"), sessionLine(error || "session_not_found"));
    }
    if (ds.jsprice) {
      pricing = { kind: ds.kind, id: ds.jsprice };
      $("jp-title").textContent = `Set price for ${ds.who}`;
      $("jp-amount").value = toDollars(Number(ds.cents));
      note($("jrprice-msg"), "");
      show($("jrprice")); $("jp-amount").focus();
      return;
    }
    // Remove, Refund and Cancel session take a second click, as they do on
    // This week and Money. So does Decline on a sign-up: it is final for that
    // parent, and the rows move up as each one is answered.
    if (ds.signupdecline && !askTwice(b, e, "Really decline?")) return;
    if (ds.jsremove || ds.jscancel || ds.walkinremove || ds.jsrefund || ds.dropremove) {
      const first = ds.armed !== "1";
      // A draft was never shown to a parent, so canceling one tells nobody.
      const told = sessions.find(s => s.id === ds.jscancel)?.status === "published";
      if (!askTwice(b, e, ds.jscancel ? (told ? "Really cancel? Everyone is told." : "Really cancel?") : ds.jsrefund ? "Really refund?" : "Really remove?")) {
        if (first && ds.jscancel) sayPaid(ds.jscancel);
        return;
      }
    }
    if (ds.signupapprove && !yesPastFull(ds.signupapprove)) return;
    const session = openId;   // she may open another while this is on its way
    // Decision 0065: a child outside the program's ages is hidden from the
    // parent, and only Tara adds one, after saying so here. Her Add asks the
    // server first; outside the ages it becomes "Add anyway" until clicked.
    // If the check itself fails, the Add goes ahead: it never blocks her.
    if (ds.jsadd && ds.armed === "1" && twoClick(b, e) === "wait") return;
    if (ds.jsadd && ds.armed !== "1") {
      b.disabled = true;
      const { data, error } = await sb.rpc("admin_junior_age_check", { p_session: session, p_child: ds.jsadd });
      b.disabled = false;
      const c = !error && (data || [])[0];
      if (c && c.fits === false) {
        const who = b.closest("[data-add-child]")?.querySelector(".name")?.textContent || "This child";
        twoClick(b, null); ds.armed = "1"; b.textContent = "Add anyway"; b.classList.add("danger");
        note($("js-msg"), `${who} is ${c.age}, outside ${c.program_name}'s ages (${c.age_guidance}).`);
        return;
      }
    }
    // The answer goes beside the list she tapped in. Action Needed is hidden
    // once nothing is left in it: then the week's own line says it.
    const onWeek = !!b.closest("#action"), signupAsk = !!b.closest("#signup-asks"), inWaiting = !!b.closest("#js-waiting");
    const msg = () => inWaiting ? $("js-asks-msg") : !onWeek ? $("js-msg")
      : signupAsk && !$("action").classList.contains("hide") ? $("action-msg") : $("msg");
    if (inWaiting) note($("js-msg"), ""); else if (!onWeek) note($("js-asks-msg"), "");
    b.disabled = true;
    let said = "";
    try {
      let r;
      if (ds.jspublish) r = await sb.rpc("admin_publish_junior_session", { p_session: ds.jspublish });
      else if (ds.jscancel) r = await sb.rpc("admin_cancel_junior_session", { p_session: ds.jscancel });
      else if (ds.jsskip) r = await sb.rpc("admin_add_session_skip", { p_session: session, p_date: ds.jsskip });
      else if (ds.jsunskip) r = await sb.rpc("admin_remove_session_skip", { p_session: session, p_date: ds.jsunskip });
      else if (ds.jsadd) r = await sb.rpc("admin_add_to_session", { p_session: session, p_child: ds.jsadd });
      else if (ds.jsremove) r = await sb.rpc("admin_cancel_signup", { p_signup: ds.jsremove });
      else if (ds.signupapprove || ds.signupdecline)
        r = await sb.rpc("admin_decide_signup", { p_signup: ds.signupapprove || ds.signupdecline, p_approve: !!ds.signupapprove });
      else if (ds.dropapprove || ds.dropdecline)
        r = await sb.rpc("admin_decide_dropin", { p_dropin: ds.dropapprove || ds.dropdecline, p_approve: !!ds.dropapprove });
      else if (ds.dropremove) r = await sb.rpc("admin_cancel_dropin", { p_dropin: ds.dropremove });
      else if (ds.walkinlink) r = await sb.rpc("admin_link_walkin", { p_walkin: ds.walkinlink, p_child: ds.child });
      else if (ds.walkinremove) r = await sb.rpc("admin_remove_walkin", { p_walkin: ds.walkinremove });
      else if (ds.dropnoshow) r = await sb.rpc("admin_set_dropin_no_show", { p_dropin: ds.dropnoshow, p_no_show: ds.now !== "true" });
      // Her Charge: a pending row, then stripe-charge sends it, exactly as
      // the adult Charge on This week (decision 0063 §4). If Stripe cannot be
      // reached the fee waits as Processing and the next Charge sends it.
      else if (ds.jscharge || ds.dropcharge) {
        // Charge what the button says or nothing: the price can have changed
        // on the phone since this was drawn.
        const due = await sb.rpc(ds.jscharge ? "admin_junior_session_roster" : "admin_junior_dropins", { p_session: session });
        if (due.error) throw due.error;
        const now = (due.data || []).find(x => (ds.jscharge ? x.signup_id : x.dropin_id) === (ds.jscharge || ds.dropcharge));
        if (!now || now.price_cents !== Number(ds.cents) || !CHARGEABLE.has(now.fee_state)) throw new Error("not_owed");
        r = ds.jscharge
          ? await sb.rpc("admin_charge_junior_signup", { p_signup: ds.jscharge })
          : await sb.rpc("admin_charge_junior_dropin", { p_dropin: ds.dropcharge });
        sendQueued = false;   // this tap sends it, and anything queued with it
        if (!r.error) try { await settleLedger(); } catch (err) { said = sessionLine(err); }
      }
      else if (ds.jsrefund) {
        r = await sb.rpc("admin_refund_payment", { p_payment: ds.jsrefund });
        if (!r.error) try { await settleLedger(); } catch (err) { said = sessionLine(err); }
      }
      if (r?.error) throw r.error;
      if (ds.jscancel) openId = ds.jscancel;   // anyone who paid is on it, to refund
    } catch (err) { said = sessionLine(err); }
    // Read everything again first: the week's reload clears its message line.
    const [failed] = await Promise.all([load(), reloadWeek()]);
    b.disabled = false;
    // The week says its own failed reads on its line: leave those standing.
    if (said || !onWeek) note(msg(), said || failed || "");
  });

  // --------------------------------------------------------- Action Needed
  // Sign-ups and drop-in requests waiting for her, and junior fees to follow up (held,
  // declined, disputed, a refund held or failed, paid on a canceled session). Read leniently, like the
  // other Action Needed cards: an error shows nothing rather than a blank week.
  async function readAction() {
    const [drops, fees, notCharged, walkins, signups] = await Promise.all([
      readAll(() => sb.rpc("admin_junior_dropins").order("class_date").order("child_last_name").order("child_first_name").order("dropin_id")),
      sb.rpc("admin_junior_fees_to_follow_up"),
      sb.rpc("admin_junior_fees_not_charged"),
      sb.rpc("admin_junior_walkins"),
      readSignupRequests()]);
    return {
      signups: (signups.data || []).filter(r => r.status === "requested"),
      asks: (drops.data || []).filter(r => r.status === "requested"),
      fees: fees.data || [],
      notCharged: notCharged.data || [],
      walkins: walkins.data || [],
      error: drops.error || fees.error || notCharged.error || walkins.error || signups.error,
    };
  }

  // What the pro wrote when they added the child courtside.
  const walkinNote = (r) => r.walkin_note ? `<br><span style="white-space:pre-wrap">${esc(r.walkin_note)}</span>` : "";

  function askRow(r) {
    return `<div class="row" data-dropin-request="${esc(r.dropin_id)}">
      <span class="grow">${childName(r)}<span class="muted"> asked to drop in to </span><span class="name">${esc(r.program_name)}</span>
        <span class="muted"> on ${esc(nyWhen(r.starts_at))}</span><br>
        <span class="muted">${parentLine(r)}</span>${walkinNote(r)}</span>
      <button class="small primary" data-dropapprove="${esc(r.dropin_id)}">Approve</button>
      <button class="small" data-dropdecline="${esc(r.dropin_id)}">Decline</button>
    </div>`;
  }

  // Held and declined fees use This week's own buttons (data-resolve,
  // data-resolvedecline in index.html): admin_resolve_held_payment and
  // admin_resolve_decline take any payment id.
  function feeRow(f) {
    const who = esc(f.child_first_name + " " + f.child_last_name);
    const what = esc(f.program_name) + (f.class_date ? ` on ${esc(dateWords(f.class_date))}` : "");
    const open = `<button class="small" data-jsopen="${esc(f.session_id)}">Open</button>`;
    const stripe = `<a href="https://dashboard.stripe.com" target="_blank" rel="noopener">Manage payments in Stripe</a>`;
    const line = {
      failed: `${who}'s card was declined<br><span class="muted">${what}${f.failure_code ? ": " + esc(declineLabel(f.failure_code)) : ""}</span>`,
      held: `${who}<br><span class="muted">${what}: Check this charge in Stripe.</span>`,
      refund_held: `${who}<br><span class="muted">${what}: Check this refund in Stripe.</span>`,
      refund_failed: `${who}'s refund didn't go through<br><span class="muted">${what}</span>`,
      disputed: `${who} disputed a charge<br><span class="muted">${what}</span>`,
      paid_canceled: `${who}<br><span class="muted">${what}: Paid, session canceled</span>`,
    }[f.state] || `${who}<br><span class="muted">${what}</span>`;   // a state this page doesn't know yet
    const buttons = {
      failed: `<button class="small" data-resolvedecline="${esc(f.payment_id)}">Resolved</button>`,
      held: `<button class="small" data-resolve="${esc(f.payment_id)}" data-outcome="succeeded">Went through</button><button class="small" data-resolve="${esc(f.payment_id)}" data-outcome="canceled">Did not go through</button>`,
      refund_held: `<button class="small" data-resolve="${esc(f.payment_id)}" data-outcome="succeeded">Went through</button><button class="small" data-resolve="${esc(f.payment_id)}" data-outcome="canceled">Did not go through</button>`,
      refund_failed: stripe,
      disputed: stripe,
      paid_canceled: refundButton({ fee_state: "paid", payment_id: f.payment_id }),
    }[f.state] || "";
    return `<div class="row" data-junior-fee="${esc(f.payment_id)}">
      <span class="grow">${line}</span>
      <span class="name">${money(f.amount_cents)}</span>
      ${open}${buttons}
    </div>`;
  }

  // A class that is over with fees she has not charged, as an adult clinic says
  // it. Open is where each child's Charge button is.
  const notChargedRow = (r) => `<div class="row" data-junior-uncharged="${esc(r.session_id)}">
      <span class="grow"><span class="name">${esc(r.name)}</span><span class="muted"> on ${esc(dateWords(r.class_date))}</span><br>
        <span class="muted">Not charged yet: ${esc(r.children)}</span></span>
      <span class="name">${money(r.amount_cents)}</span>
      <button class="small" data-jsopen="${esc(r.session_id)}">Open</button>
    </div>`;

  // A child a pro added courtside who is not in the app yet (spec 05:
  // "Payment follow-up needed"). Link to child, once the parent has signed
  // up and added them, makes it that child's drop-in (question 194).
  function walkinRow(w) {
    const dial = dialable(w.parent_phone);
    const phone = dial ? ` <a href="tel:${esc(dial)}" style="white-space:nowrap">${esc(w.parent_phone)}</a>` : ` ${esc(w.parent_phone)}`;
    return `<div data-walkin="${esc(w.walkin_id)}"><div class="row">
      <span class="grow"><span class="name">${esc(w.child_first_name + " " + w.child_last_name)}</span>
        <span class="muted"> walked in to </span><span class="name">${esc(w.program_name)}</span>
        <span class="muted"> on ${esc(nyWhen(w.starts_at))}</span><br>
        <span class="muted">Parent: ${esc(w.parent_name)}${phone}${w.added_by_name ? `. Added by ${esc(w.added_by_name)}` : ""}</span>
        ${walkinNote({ walkin_note: w.note })}</span>
      <button class="small primary" data-walkinopen="${esc(w.walkin_id)}">Link to child</button>
      <button class="small" data-walkinremove="${esc(w.walkin_id)}">Remove</button>
    </div><div class="hide" data-walkin-link="${esc(w.walkin_id)}">
      <input data-walkin-query="${esc(w.walkin_id)}" placeholder="Search children by name" aria-label="Search children by name">
      <div data-walkin-results="${esc(w.walkin_id)}"></div>
    </div></div>`;
  }

  // The first five, so a busy day does not push her week off the screen, then
  // Show more for the rest, as on Money. The Juniors tab lists them all.
  const FIRST_ASKS = 5;
  let allAsks = false, weekAsks = [];
  function drawSignupAsks() {
    const g = $("signup-asks"), more = !allAsks && weekAsks.length > FIRST_ASKS;
    g.innerHTML = weekAsks.length ? `<div class="name">${askHeading(weekAsks.length)}</div>`
      + (more ? weekAsks.slice(0, FIRST_ASKS) : weekAsks).map(signupAskRow).join("")
      + (more ? `<div class="row"><span class="grow"></span><button class="small" data-signupmore="1">Show more</button></div>` : "") : "";
    g.classList.toggle("hide", !weekAsks.length);
  }

  // Draws the four cards; says whether any has anything in it.
  function drawAction({ asks, fees, notCharged = [], walkins = [], signups = [] }) {
    weekAsks = signups;
    drawSignupAsks();
    const a = $("dropin-asks"), f = $("junior-fees"), w = $("junior-walkins");
    a.innerHTML = asks.length ? `<div class="name">Drop-in requests</div>` + asks.map(askRow).join("") : "";
    f.innerHTML = fees.length + notCharged.length ? `<div class="name">Junior fees</div>` + fees.map(feeRow).join("") + notCharged.map(notChargedRow).join("") : "";
    w.innerHTML = walkins.length ? `<div class="name">Walk-ins: payment follow-up needed</div>` + walkins.map(walkinRow).join("") : "";
    a.classList.toggle("hide", !asks.length);
    f.classList.toggle("hide", !(fees.length + notCharged.length));
    w.classList.toggle("hide", !walkins.length);
    return signups.length + asks.length + fees.length + notCharged.length + walkins.length > 0;
  }

  // Link to child: her search over children, in the walk-in's own row.
  let walkinSeq = 0, walkinTimer;
  async function searchWalkinChildren(input) {
    const id = input.dataset.walkinQuery, box = document.querySelector(`[data-walkin-results="${id}"]`);
    const q = input.value.trim(), gen = ++walkinSeq;
    if (q.length < 2) { box.innerHTML = ""; return; }
    const { data, error } = await sb.rpc("search_players", { p_query: q, p_include_inactive: false });
    if (gen !== walkinSeq) return;
    if (error) { box.innerHTML = `<div class="err">${esc(friendly(error))}</div>`; return; }
    const kids = (data || []).filter(p => p.kind === "junior");
    box.innerHTML = kids.length ? kids.map(k => `<div class="row">
        <span class="grow"><span class="name">${esc(k.first_name + " " + k.last_name)}</span> <span class="muted">(age ${esc(k.age)})</span></span>
        <button class="small primary" data-walkinlink="${esc(id)}" data-child="${esc(k.id)}">Link</button>
      </div>`).join("") : `<p class="muted">No child by that name.</p>`;
  }
  document.addEventListener("input", (e) => {
    const input = e.target.closest?.("[data-walkin-query]");
    if (!input) return;
    clearTimeout(walkinTimer); walkinTimer = setTimeout(() => searchWalkinChildren(input), 250);
  });

  return { load, readAction, drawAction };
}
