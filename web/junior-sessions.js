// Tara's school-year sessions and drop-ins on the Juniors tab (juniors phase
// 2, decision 0063), and their two cards on This week's Action Needed.
//
// A session is one program on one weekday over a date range, with her cap,
// four prices and two opening times. On the laptop she makes, edits,
// publishes and cancels one, takes days off, opens it to see each class
// against the cap, the children signed up (add, remove, price, Charge) and
// the drop-ins (Approve or Decline, No-show, price, Charge).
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

// The second click of a two-click button counts only as a click of its own,
// as on This week (index.html's twoClick, the same rule; this module has its
// own copy). A double-click is two clicks about 100 ms apart, so until
// 2026-12-21 it armed Cancel session and canceled it in one gesture (audit
// C1). "arm" on the first click, and the caller arms the button; "go" on a
// click of its own; "wait", which does nothing, on the second half of a
// double-click (event.detail > 1) or any click within 600 ms of arming.
function twoClick(el, e) {
  if (el.dataset.armed !== "1") { el.dataset.armedAt = String(Date.now()); return "arm"; }
  if ((e && e.detail > 1) || Date.now() - Number(el.dataset.armedAt || 0) < 600) return "wait";
  return "go";
}

// A session's refusals in words, then the page's own friendly().
function sessionLine(e, friendly) {
  const m = (e?.message || String(e || "")).toLowerCase();
  if (m.includes("missing_required_field")) return "Fill in every field.";
  if (m.includes("invalid_session")) return "Check the dates, times and prices.";
  if (m.includes("program_not_found")) return "Couldn't find that program.";
  if (m.includes("session_not_found")) return "Couldn't find that session.";
  if (m.includes("session_canceled")) return "That session is canceled.";
  if (m.includes("session_not_draft")) return "That session is already published.";
  if (m.includes("session_has_bookings")) return "A session with children in it can't move to another program.";
  if (m.includes("date_has_dropins")) return "A drop-in is booked on that date.";
  if (m.includes("not_a_class_date")) return "That date isn't a class in this session.";
  if (m.includes("child_not_found")) return "Couldn't find that child.";
  if (m.includes("walkin_already_linked")) return "Someone already handled that one.";
  if (m.includes("walkin_already_added")) return "That child is already on this class.";
  if (m.includes("walkin_not_found")) return "That just changed. Here's the latest.";
  if (m.includes("already_signed_up")) return "That child is already signed up.";
  if (m.includes("invalid_price")) return "Enter a price of $0 or more.";
  if (m.includes("dropin_not_open")) return "Someone already handled that one.";
  if (m.includes("class_not_started")) return "The class hasn't started yet.";
  if (m.includes("class_not_over")) return "The class hasn't ended yet.";
  if (m.includes("skip_not_found") || m.includes("signup_not_found") || m.includes("not_signed_up")
      || m.includes("dropin_not_found") || m.includes("dropin_not_approved")) return "That just changed. Here's the latest.";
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
const dialable = (phone) => {
  const v = (phone || "").trim(), digits = v.replace(/\D/g, "");
  return digits.length >= 7 ? (v.startsWith("+") ? "+" : "") + digits : null;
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
  const { $, esc, friendly, note, money, toCents, toDollars, declineLabel, settleLedger, paymentsOn, reloadWeek, showJuniors } = d;
  let sessions = [], programs = [];
  let openId = null;
  let editing = null;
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
  const childName = (r) => `<span class="name">${esc(r.child_first_name + " " + r.child_last_name)}</span>${r.age != null ? ` <span class="muted">(age ${esc(r.age)})</span>` : ""}`;

  // ---------------------------------------------------------------- the list
  function sessionRow(s) {
    const [label, cls] = STATUS[s.status];
    const offs = (s.days_off || []).map(x => dateWords(x, false)).join(", ");
    return `<div class="row" data-session-row="${esc(s.id)}">
      <span class="grow"><span class="name">${esc(s.title || s.program_name)}</span> <span class="chip ${cls}">${label}</span><br>
        <span class="muted">${WEEKDAYS[s.weekday]}, ${timeWords(s.start_time)} to ${timeWords(s.end_time)}, ${dateWords(s.first_date, false)} to ${dateWords(s.last_date, false)}</span><br>
        <span class="muted">Max ${esc(s.capacity)}. Session ${money(s.member_price_cents)} member / ${money(s.nonmember_price_cents)} non-member. Drop-in ${money(s.dropin_member_price_cents)} member / ${money(s.dropin_nonmember_price_cents)} non-member.</span><br>
        <span class="muted">${s.signup_open ? "Sign-up open" : "Drop-in only"}. ${s.signed_up} signed up, ${s.dropins_requested} drop-ins waiting.${offs ? ` Days off: ${esc(offs)}.` : ""}</span></span>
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
    const [days, roster, drops] = await Promise.all([
      sb.rpc("admin_junior_session_days", { p_session: s.id }),
      sb.rpc("admin_junior_session_roster", { p_session: s.id }),
      sb.rpc("admin_junior_dropins", { p_session: s.id })]);
    if (gen !== seq) return;
    const err = days.error || roster.error || drops.error;
    if (err) { box.classList.remove("hide"); box.innerHTML = `<div class="err">${esc(sessionLine(err, friendly))}</div>`; return; }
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
        ${isIn && CHARGEABLE.has(r.fee_state)
          ? `<button class="small" data-jsprice="${esc(r.signup_id)}" data-kind="signup" data-cents="${r.price_cents}" data-who="${esc(r.child_first_name + " " + r.child_last_name)}">Set price</button>` : ""}
        ${owes ? `<button class="small charge" data-jscharge="${esc(r.signup_id)}">Charge ${money(r.price_cents)}</button>` : ""}
        ${isIn && live ? `<button class="small" data-jsremove="${esc(r.signup_id)}">Remove</button>` : ""}
      </div>`;
    }).join("") || `<p class="muted">Nobody is signed up yet.</p>`;

    const dropRows = (drops.data || []).map(r => {
      const started = now >= new Date(r.starts_at).getTime();
      const ended = now >= classEnds(r.class_date, s.end_time).getTime();
      const approved = r.status === "approved";
      const chargeable = CHARGEABLE.has(r.fee_state);
      const owes = approved && ended && paymentsOn() && r.price_cents > 0 && chargeable;
      return `<div class="row" data-dropin="${esc(r.dropin_id)}">
        <span class="grow">${childName(r)} <span class="muted">on ${esc(dateWords(r.class_date))}</span><br>
          <span class="muted">${parentLine(r)}</span><br>
          <span class="muted">${DROPIN[r.status]}. ${money(r.price_cents)}${r.price_set_by_admin ? ", set by you" : ""}${approved ? `. ${feeWords(r)}` : ""}${r.no_show ? ". No-show" : ""}.</span></span>
        ${r.status === "requested" ? `<button class="small primary" data-dropapprove="${esc(r.dropin_id)}">Approve</button><button class="small" data-dropdecline="${esc(r.dropin_id)}">Decline</button>` : ""}
        ${approved && started ? `<button class="small${r.no_show ? " danger" : ""}" data-dropnoshow="${esc(r.dropin_id)}" data-now="${r.no_show}">${r.no_show ? "No-show" : "Came"}</button>` : ""}
        ${(r.status === "requested" || approved) && chargeable ? `<button class="small" data-jsprice="${esc(r.dropin_id)}" data-kind="dropin" data-cents="${r.price_cents}" data-who="${esc(r.child_first_name + " " + r.child_last_name)}">Set price</button>` : ""}
        ${owes ? `<button class="small charge" data-dropcharge="${esc(r.dropin_id)}">Charge ${money(r.price_cents)}</button>` : ""}
      </div>`;
    }).join("") || `<p class="muted">No drop-ins yet.</p>`;

    box.classList.remove("hide");
    box.innerHTML = `<div class="row"><span class="grow name" id="js-detail-title">${esc(s.title || s.program_name)}</span>
        ${s.status === "published" ? `<button class="small" data-jsmessage="${esc(s.id)}" data-title="${esc(s.title || s.program_name)}">Message the group</button>` : ""}
        <button class="small" data-jsclose="1">Close</button></div>
      <p class="name" style="margin:14px 0 4px">Classes</p>${dayRows}${offRows}
      <p class="name" style="margin:14px 0 4px">Signed up</p>${signupRows}
      ${live ? `<div class="row" style="margin-top:10px">
        <input id="js-child-query" class="grow" placeholder="Search children to add" aria-label="Search children to add">
      </div><div id="js-child-results" style="margin-top:6px"></div>` : ""}
      <p class="name" style="margin:14px 0 4px">Drop-ins</p>${dropRows}`;
    $("js-child-query")?.addEventListener("input", () => { clearTimeout(childTimer); childTimer = setTimeout(searchChildren, 250); });
  }

  async function load() {
    const gen = ++seq;
    const [list, progs] = await Promise.all([sb.rpc("admin_junior_sessions"), sb.rpc("admin_junior_programs")]);
    if (gen !== seq) return;
    if (list.error || progs.error) return note($("js-msg"), sessionLine(list.error || progs.error, friendly));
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
    note($("session-msg"), "");
    $("session").showModal(); $("se-title").focus();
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
      p_signup_open: $("se-signup").checked } };
  }

  $("js-new").addEventListener("click", () => openDialog(null));
  $("js-show-canceled").addEventListener("change", drawList);
  $("se-cancel").addEventListener("click", () => $("session").close());
  $("se-save").addEventListener("click", async () => {
    const f = readForm();
    if (f.say) return note($("session-msg"), f.say);
    $("se-save").disabled = true;
    try {
      const { data, error } = await sb.rpc("admin_save_junior_session", f.args);
      if (error) throw error;
      $("session").close();
      if (!editing && data?.id) openId = data.id;
      await load();
    } catch (err) { note($("session-msg"), sessionLine(err, friendly)); }
    finally { $("se-save").disabled = false; }
  });

  // One child's price, on a sign-up or a drop-in.
  $("jp-cancel").addEventListener("click", () => $("jrprice").close());
  $("jp-save").addEventListener("click", async () => {
    const cents = toCents($("jp-amount").value);
    if (cents == null) return note($("jrprice-msg"), "Enter a price of $0 or more.");
    $("jp-save").disabled = true;
    try {
      const { error } = pricing.kind === "signup"
        ? await sb.rpc("admin_set_signup_price", { p_signup: pricing.id, p_price_cents: cents })
        : await sb.rpc("admin_set_dropin_price", { p_dropin: pricing.id, p_price_cents: cents });
      if (error) throw error;
      $("jrprice").close();
      await Promise.all([load(), reloadWeek()]);
    } catch (err) { note($("jrprice-msg"), sessionLine(err, friendly)); }
    finally { $("jp-save").disabled = false; }
  });

  // --------------------------------------------------------- every button
  const MINE = ["jsopen", "jsclose", "jsedit", "jspublish", "jscancel", "jsskip", "jsunskip", "jsadd", "jsremove",
                "jsprice", "jscharge", "dropapprove", "dropdecline", "dropnoshow", "dropcharge", "walkinopen", "walkinlink", "walkinremove"];
  document.addEventListener("click", async (e) => {
    const b = e.target.closest("button"); if (!b) return;
    const ds = b.dataset;
    if (!MINE.some(k => ds[k])) return;
    if (ds.jsopen) {
      openId = ds.jsopen;
      if (b.closest("#action")) showJuniors();
      await load();
      $("js-detail").scrollIntoView({ block: "start" });
      return;
    }
    if (ds.jsclose) { openId = null; return load(); }
    if (ds.walkinopen) {
      const box = document.querySelector(`[data-walkin-link="${ds.walkinopen}"]`);
      box.classList.toggle("hide");
      if (!box.classList.contains("hide")) box.querySelector("input").focus();
      return;
    }
    if (ds.jsedit) return openDialog(sessions.find(s => s.id === ds.jsedit));
    if (ds.jsprice) {
      pricing = { kind: ds.kind, id: ds.jsprice };
      $("jp-title").textContent = `Set price for ${ds.who}`;
      $("jp-amount").value = toDollars(Number(ds.cents));
      note($("jrprice-msg"), "");
      $("jrprice").showModal(); $("jp-amount").focus();
      return;
    }
    // Remove and Cancel session take a second click, as Remove and Cancel
    // clinic do on This week.
    if (ds.jsremove || ds.jscancel || ds.walkinremove) {
      const step = twoClick(b, e);
      if (step === "arm") {
        const label = b.textContent;
        ds.armed = "1"; b.textContent = ds.jscancel ? "Really cancel?" : "Really remove?"; b.classList.add("danger");
        setTimeout(() => { if (b.isConnected) { ds.armed = ""; b.textContent = label; b.classList.remove("danger"); } }, 5000);
      }
      if (step !== "go") return;
    }
    // Decision 0065: a child outside the program's ages is hidden from the
    // parent, and only Tara adds one, after saying so here. Her Add asks the
    // server first; outside the ages it becomes "Add anyway" until clicked.
    // If the check itself fails, the Add goes ahead: it never blocks her.
    if (ds.jsadd && ds.armed !== "1") {
      b.disabled = true;
      const { data, error } = await sb.rpc("admin_junior_age_check", { p_session: openId, p_child: ds.jsadd });
      b.disabled = false;
      const c = !error && (data || [])[0];
      if (c && c.fits === false) {
        const who = b.closest("[data-add-child]")?.querySelector(".name")?.textContent || "This child";
        ds.armed = "1"; b.textContent = "Add anyway"; b.classList.add("danger");
        note($("js-msg"), `${who} is ${c.age}, outside ${c.program_name}'s ages (${c.age_guidance}).`);
        return;
      }
    }
    const onWeek = !!b.closest("#action");
    const msg = onWeek ? $("msg") : $("js-msg");
    b.disabled = true;
    let said = "";
    try {
      let r;
      if (ds.jspublish) r = await sb.rpc("admin_publish_junior_session", { p_session: ds.jspublish });
      else if (ds.jscancel) r = await sb.rpc("admin_cancel_junior_session", { p_session: ds.jscancel });
      else if (ds.jsskip) r = await sb.rpc("admin_add_session_skip", { p_session: openId, p_date: ds.jsskip });
      else if (ds.jsunskip) r = await sb.rpc("admin_remove_session_skip", { p_session: openId, p_date: ds.jsunskip });
      else if (ds.jsadd) r = await sb.rpc("admin_add_to_session", { p_session: openId, p_child: ds.jsadd });
      else if (ds.jsremove) r = await sb.rpc("admin_cancel_signup", { p_signup: ds.jsremove });
      else if (ds.dropapprove || ds.dropdecline)
        r = await sb.rpc("admin_decide_dropin", { p_dropin: ds.dropapprove || ds.dropdecline, p_approve: !!ds.dropapprove });
      else if (ds.walkinlink) r = await sb.rpc("admin_link_walkin", { p_walkin: ds.walkinlink, p_child: ds.child });
      else if (ds.walkinremove) r = await sb.rpc("admin_remove_walkin", { p_walkin: ds.walkinremove });
      else if (ds.dropnoshow) r = await sb.rpc("admin_set_dropin_no_show", { p_dropin: ds.dropnoshow, p_no_show: ds.now !== "true" });
      // Her Charge: a pending row, then stripe-charge sends it, exactly as
      // the adult Charge on This week (decision 0063 §4). If Stripe cannot be
      // reached the fee waits as Processing and the next Charge sends it.
      else if (ds.jscharge || ds.dropcharge) {
        r = ds.jscharge
          ? await sb.rpc("admin_charge_junior_signup", { p_signup: ds.jscharge })
          : await sb.rpc("admin_charge_junior_dropin", { p_dropin: ds.dropcharge });
        if (!r.error) try { await settleLedger(); } catch (err) { said = sessionLine(err, friendly); }
      }
      if (r?.error) throw r.error;
    } catch (err) { said = sessionLine(err, friendly); }
    // Read everything again first: the week's reload clears its message line.
    await Promise.all([load(), reloadWeek()]);
    b.disabled = false;
    note(msg, said);
  });

  // --------------------------------------------------------- Action Needed
  // Drop-in requests waiting for her, and junior fees to follow up (held,
  // declined, disputed, a refund held or failed). Read leniently, like the
  // other Action Needed cards: an error shows nothing rather than a blank week.
  async function readAction() {
    const [drops, fees, walkins] = await Promise.all([sb.rpc("admin_junior_dropins"), sb.rpc("admin_junior_fees_to_follow_up"),
      sb.rpc("admin_junior_walkins")]);
    return {
      asks: (drops.data || []).filter(r => r.status === "requested"),
      fees: fees.data || [],
      walkins: walkins.data || [],
    };
  }

  function askRow(r) {
    return `<div class="row" data-dropin-request="${esc(r.dropin_id)}">
      <span class="grow">${childName(r)}<span class="muted"> asked to drop in to </span><span class="name">${esc(r.program_name)}</span>
        <span class="muted"> on ${esc(nyWhen(r.starts_at))}</span><br>
        <span class="muted">${parentLine(r)}</span></span>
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
    }[f.state];
    const buttons = {
      failed: `<button class="small" data-resolvedecline="${esc(f.payment_id)}">Resolved</button>`,
      held: `<button class="small" data-resolve="${esc(f.payment_id)}" data-outcome="succeeded">Went through</button><button class="small" data-resolve="${esc(f.payment_id)}" data-outcome="canceled">Did not go through</button>`,
      refund_held: `<button class="small" data-resolve="${esc(f.payment_id)}" data-outcome="succeeded">Went through</button><button class="small" data-resolve="${esc(f.payment_id)}" data-outcome="canceled">Did not go through</button>`,
      refund_failed: stripe,
      disputed: stripe,
    }[f.state];
    return `<div class="row" data-junior-fee="${esc(f.payment_id)}">
      <span class="grow">${line}</span>
      <span class="name">${money(f.amount_cents)}</span>
      ${open}${buttons}
    </div>`;
  }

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
        ${w.note ? `<br><span style="white-space:pre-wrap">${esc(w.note)}</span>` : ""}</span>
      <button class="small primary" data-walkinopen="${esc(w.walkin_id)}">Link to child</button>
      <button class="small" data-walkinremove="${esc(w.walkin_id)}">Remove</button>
    </div><div class="hide" data-walkin-link="${esc(w.walkin_id)}">
      <input data-walkin-query="${esc(w.walkin_id)}" placeholder="Search children by name" aria-label="Search children by name">
      <div data-walkin-results="${esc(w.walkin_id)}"></div>
    </div></div>`;
  }

  // Draws the three cards; says whether any has anything in it.
  function drawAction({ asks, fees, walkins = [] }) {
    const a = $("dropin-asks"), f = $("junior-fees"), w = $("junior-walkins");
    a.innerHTML = asks.length ? `<div class="name">Drop-in requests</div>` + asks.map(askRow).join("") : "";
    f.innerHTML = fees.length ? `<div class="name">Junior fees</div>` + fees.map(feeRow).join("") : "";
    w.innerHTML = walkins.length ? `<div class="name">Walk-ins: payment follow-up needed</div>` + walkins.map(walkinRow).join("") : "";
    a.classList.toggle("hide", !asks.length);
    f.classList.toggle("hide", !fees.length);
    w.classList.toggle("hide", !walkins.length);
    return asks.length + fees.length + walkins.length > 0;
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
