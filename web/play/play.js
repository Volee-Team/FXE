// The members' website: the iOS app's player side in a browser (roadmap
// v1.1, the call of 2026-10-19), for members on Android.
//
// The rules that keep it honest:
//   * Same Supabase project and the SAME reads and RPCs as the app
//     (FXETennis/Data/Repositories.swift), so information hiding holds by
//     construction (hard rule 1). This file never reads clinics,
//     registrations or any count. Display logic here is display only: the
//     server decides every registration (register_for_clinic and friends).
//   * Every word a player reads is the app's own, copied from the Swift view
//     named beside it (hard rule 13, docs/copy-approved.txt). Where the web
//     needed a word the app does not have, the line says so.
//   * Times are shown in the club's time zone, America/New_York.

import { createClient } from "../vendor/supabase-js.js";
import { CONFIG, ENV } from "../config.js";
import { CLUB } from "../club.js";
import { serviceWeekStart, weekLabel } from "../week.js";
import { says } from "../helpers.js";
import { keepFresh, typedWords, countedFetch } from "../fresh.js";
import { keepPlace } from "./place.js";
import { photosHtml, wirePhotos } from "./photos.js";

// implicit flow, like the admin: a reset emailed from here finishes on
// ../reset.html, and a reset started in the app finishes there too.
// Its own storage key: the admin site is the same origin, and with the
// default key one sign-in served both, so a browser signed in to the admin
// as Tara opened this page as Tara, and signing out of one signed out of the
// other (2026-10-25, tests/play.spec.mjs "Tara signed in on the admin site").
const sb = createClient(CONFIG.url, CONFIG.key, { auth: { flowType: "implicit", storageKey: "fxe-play-auth" }, global: { fetch: countedFetch } });
const view = document.getElementById("view");
keepPlace(view, document.getElementById("said"));
const loadPhotos = wirePhotos(sb, view, `Photo from ${CLUB.coach}`);
const TZ = "America/New_York";
const HORIZON_DAYS = 35;                       // ClinicRepository.upcoming
const NOTE_LIMIT = 300;                        // ClinicNote.limit
const CONTACT = `mailto:${CLUB.contactEmail}`;   // ProfileView "Contact Tara"
const PRIVACY = "../privacy.html";

// Locked terminology (Brand.Status). Never synonyms.
const STATUS = {
  in: { label: "You're In!", cls: "in" },
  pool: { label: "Waitlist", cls: "pool" },
  response_needed: { label: "Response Needed", cls: "resp" },
  canceled: { label: "Canceled", cls: "canc" },
};

// NTRPRating.displayOrdered and .label.
const RATINGS = [2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0];
const ratingLabel = (r) => (r >= 5 ? "5.0+" : Number(r).toFixed(1));

// Decision 0048. A clinic's level is the NTRP number in its name
// (clinics_public.min_rating); a player rated below it needs Tara's approval
// at that level or higher. The label follows Tara's two examples, "Ladies
// 3.0+" and "Men's 3.0+", by the player's own answer (level_approval_label).
const levelLabel = (level, gender) => {
  const x = `${Number(level).toFixed(1)}+`;
  return gender === "female" ? `Ladies ${x}` : gender === "male" ? `Men's ${x}` : x;
};
// Display only: the server refuses the registration itself
// (level_approval_required). Null rating or no level in the name: no gate.
function levelGate(c, approvals) {
  const r = S.player?.adult_rating, min = c.min_rating;
  if (r == null || min == null || Number(r) >= Number(min)) return null;
  if (!approvals) return null;
  if (approvals.some((a) => a.status === "approved" && Number(a.level) >= Number(min))) return null;
  const asked = approvals.some((a) => a.status === "requested" && Number(a.level) === Number(min));
  return { level: Number(min), asked };
}
// The player's own requests and approvals; null when the read failed. Then
// nothing is gated here and the server still decides: an empty list asked a
// member Tara had already approved to request it again (2026-12-28).
async function loadApprovals() {
  if (!S.player) return [];
  const { data, error } = await sb.from("level_approvals")
    .select("player_id,level,status,requested_at,approved_at").eq("player_id", S.player.id);
  return error ? null : data || [];   // quiet: null is "not known", and gates nothing
}

// Tara and Kat's permission sentence (PaymentsRepository.CardConsent.words).
const CARD_CONSENT = "I give permission for my card to be charged";

// Stripe decline codes in Tara's approved words (CardDecline + DeclineReason).
const DECLINE = {
  insufficient_funds: "Insufficient funds (NSF)", expired_card: "Card expired",
  card_declined: "Card declined", generic_decline: "Card declined",
  do_not_honor: "Card declined by bank", incorrect_cvc: "Wrong security code",
  incorrect_number: "Wrong card number", authentication_required: "Needs the cardholder to approve",
  processing_error: "Processing error, try again",
};
const TOLD_AS_DECLINED = new Set(["lost_card", "stolen_card", "fraudulent", "merchant_blacklist", "pickup_card"]);
const declineLine = (code) =>
  "Declined: " + ((code && !TOLD_AS_DECLINED.has(code) && DECLINE[code]) || "Card declined");

// ---------------------------------------------------------------- state ----

const S = {
  user: null, account: null, player: null, waiver: null,
  cardConsent: false, paymentsEnabled: false, cardRequired: false,
  clinics: [], regs: [], unread: 0,
  phase: null,      // loadProfile's answer; only "signedIn" may leave its page
  form: false,      // the page on screen is a form (route clears it)
};
const isMember = () => S.player?.is_member === true;
// SessionStore.genderNeeded (decision 0044): asked once, never of Tara or a pro.
const genderNeeded = () => !!S.player && S.player.gender == null && !skipsPlayerSteps();
const skipsPlayerSteps = () => S.account?.role === "admin" || S.account?.role === "pro";
// The waiver before the app, except for a parent who does not play: Tara,
// 2026-12-09 (question 191), "They do not need to sign adult waiver unless
// they play". Not playing saves no rating (decision 0067). Registering for a
// clinic themselves is refused (waiver_required), which opens the waiver.
const waiverWallDue = () => S.waiver === false && !skipsPlayerSteps()
  && (!S.player || S.player.adult_rating != null);

// ------------------------------------------------------------- helpers ----

const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) =>
  ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
const fmt = (iso, opts) => new Intl.DateTimeFormat("en-US", { timeZone: TZ, ...opts }).format(new Date(iso));
const dayLong = (iso) => fmt(iso, { weekday: "long", month: "short", day: "numeric" });
const dayFull = (iso) => fmt(iso, { weekday: "long", month: "long", day: "numeric" });
const dayShort = (iso) => fmt(iso, { weekday: "short", month: "short", day: "numeric" });
const time = (iso) => fmt(iso, { hour: "numeric", minute: "2-digit" });
const opensAt = (iso) => fmt(iso, { weekday: "short", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" });
const price = (cents) => (cents % 100 === 0 ? `$${cents / 100}` : `$${(cents / 100).toFixed(2)}`);
const priceFor = (c) => (isMember() ? c.member_price_cents : c.nonmember_price_cents);
const durationLine = (c) => (c.duration_minutes ? `${c.duration_minutes} min` : "Clinic");
const now = () => Date.now();
const t = (iso) => (iso ? new Date(iso).getTime() : null);

function chip(status) {
  const s = STATUS[status];
  return s ? `<span class="chip ${s.cls}">${s.label}</span>` : "";
}

// RequestFailure: no answer reads as no answer, never as a race.
function failureLine(e) {
  const m = (e?.message || String(e || "")).toLowerCase();
  if (e?.status === 429 || m.includes("rate limit")) return "Too many attempts. Try again in a minute.";
  if (e instanceof TypeError || m.includes("failed to fetch") || m.includes("networkerror") || m.includes("load failed"))
    return "Couldn't reach the server. Check your connection.";
  return null;
}
const raw = (e) => [e?.message, e?.details, e?.hint, e?.code].filter(Boolean).join(" ");

// Session.friendly
function authFriendly(e) {
  const line = failureLine(e);
  if (line) return line;
  const m = raw(e);
  if (/weak_password|password should/i.test(m)) {
    const found = m.match(/Password should[^.]*\./);
    return found ? found[0] : "Password should be at least 8 characters.";
  }
  if (/already registered/i.test(m)) return "That email already has an account. Sign in instead.";
  if (/invalid/i.test(m)) return "That email or password didn't work.";
  return "Something went wrong. Please try again.";
}

// ClinicDetailModel.outcome(for:)
function actionOutcome(e) {
  const m = raw(e);
  if (says(m, "card_required")) return { notice: "Add a card on your Profile to register.", reopens: "card" };
  if (says(m, "card_declined")) return { notice: declineLine(e?.hint), reopens: "card" };
  if (says(m, "waiver_required") || says(m, "junior_waiver_required")) return { notice: "Sign the waiver first.", reopens: "waiver" };
  if (says(m, "back_to_back_105")) return { notice: "Non-members can take one 105 a day until 48 hours before." };
  if (says(m, "clinic_canceled")) return { notice: "This clinic has been canceled." };
  if (says(m, "clinic_ended") || says(m, "registration_closed") || says(m, "clinic_already_started"))
    return { notice: "Registration has closed for this clinic." };
  if (says(m, "already_registered")) return { notice: null };
  if (says(m, "registration_not_open")) return { notice: "Registration isn't open yet." };
  if (says(m, "clinic_full")) return { notice: "That clinic is full now." };
  // level_approval_required (decision 0048): a page loaded before Tara
  // removed an approval. The reload shows the request button.
  if (says(m, "level_approval_required")) return { notice: `Ask ${CLUB.coach} for approval first.` };
  // audience_mismatch (decision 0044): a page loaded before the answer.
  // approval_not_needed (decision 0048): Tara approved, or the rating changed.
  // already_canceled, not_in_pool: a second cancel or Leave, from another tab.
  if (says(m, "clinic_not_found") || says(m, "audience_mismatch") || says(m, "approval_not_needed")
      || says(m, "already_canceled") || says(m, "not_in_pool")) return { notice: "That just changed. Here's the latest." };
  if (says(m, "note_not_editable") || says(m, "note_too_long")) return { notice: "Couldn't save your note." };
  const line = failureLine(e);
  if (line) return { notice: line };
  return { notice: "Sorry, someone beat you to the punch. Here's the latest!" };
}

// ClinicPublic.door(isMember:now:)
function door(c, at = now()) {
  if (c.status === "canceled" || at >= t(c.starts_at)) return { kind: "none" };
  if (c.closes_at && at >= t(c.closes_at)) return { kind: "askTara" };
  const opens = isMember() ? c.member_opens_at : c.public_opens_at;
  if (opens && at < t(opens)) return { kind: "opens", at: opens };
  return { kind: "register" };
}
const isOpen = (c, at = now()) => door(c, at).kind === "register";

// Each navigation bumps this; a page whose data arrives after the visitor
// has moved on draws nothing (found 2026-10-25: tapping tabs on a slow
// connection let an older page overwrite the current one).
let renderGen = 0;

const regFor = (clinicId) => S.regs.find((r) => r.clinic_id === clinicId && r.status !== "canceled") || null;

function confirmDialog(title, yes, no) {
  const d = document.getElementById("confirm");
  document.getElementById("confirm-title").textContent = title;
  document.getElementById("confirm-yes").textContent = yes;
  document.getElementById("confirm-no").textContent = no;
  return new Promise((resolve) => {
    const done = (v) => { d.close(); resolve(v); };
    document.getElementById("confirm-yes").onclick = () => done(true);
    document.getElementById("confirm-no").onclick = () => done(false);
    d.oncancel = () => resolve(false);
    d.showModal();
  });
}

// ---------------------------------------------------------- data reads ----

async function loadProfile() {
  const { data: { user }, error: uErr } = await sb.auth.getUser();
  // Only a refused session is signed out. No signal, a busy server or a rate
  // limit is not an answer: boot offers Try again.
  if (uErr && !(uErr.status >= 400 && uErr.status < 500 && uErr.status !== 429)) throw uErr;
  S.user = user;
  if (!user) return "signedOut";
  const { data: acct, error: aErr } = await sb.from("accounts").select("*").eq("id", user.id).maybeSingle();
  if (aErr) throw aErr;
  S.account = acct;
  if (!acct) return "needsProfile";
  // The account_id filter matters: without it an admin reads every player.
  const { data: players, error: pErr } = await sb.from("players").select("*").eq("account_id", user.id);
  if (pErr) throw pErr;
  S.player = (players || []).find((p) => p.kind === "adult") || (players || [])[0] || null;
  if (!S.player && !skipsPlayerSteps()) return "needsProfile";
  const [w, consent, settings] = await Promise.all([
    sb.rpc("my_waiver_accepted"),
    sb.rpc("my_card_consent"),
    sb.from("app_settings").select("key, value").in("key", ["payments_enabled", "card_required"]),
  ]);
  // A failed read of the switches would hide the card steps and say nothing.
  for (const r of [w, consent, settings]) if (r.error) throw r.error;
  S.waiver = w.data === true;
  S.cardConsent = consent.data === true;
  const on = Object.fromEntries((settings.data || []).map((r) => [r.key, r.value === "true"]));
  S.paymentsEnabled = !!on.payments_enabled;
  S.cardRequired = !!on.payments_enabled && !!on.card_required;
  return "signedIn";
}

async function refreshAccount() {
  const { data } = await sb.from("accounts").select("*").eq("id", S.user.id).maybeSingle();
  if (data) S.account = data;
  return !!data?.card_last4 && !data?.card_declined_at;
}

async function loadClinics() {
  const horizon = new Date(now() + HORIZON_DAYS * 86_400_000).toISOString();
  const [list, regs] = await Promise.all([
    sb.from("clinics_public").select("*").lte("starts_at", horizon).order("starts_at"),
    sb.from("my_registrations").select("*"),
  ]);
  if (list.error) throw list.error;
  if (regs.error) throw regs.error;
  S.regs = regs.data || [];
  let clinics = list.data || [];
  // A clinic she holds that is past the horizon still shows (ClinicsViewModel).
  const held = new Set(S.regs.filter((r) => r.status !== "canceled").map((r) => r.clinic_id));
  const known = new Set(clinics.map((c) => c.id));
  if ([...held].some((id) => !known.has(id))) {
    const far = await sb.from("clinics_public").select("*").gt("starts_at", horizon).order("starts_at").limit(200);
    if (!far.error) clinics = clinics.concat((far.data || []).filter((c) => held.has(c.id)));
  }
  // Ended clinics are not upcoming.
  S.clinics = clinics.filter((c) => t(c.ends_at) > now());
}

async function refreshUnread() {
  const { count, error } = await sb.from("notifications").select("id", { count: "exact", head: true }).is("read_at", null);
  if (error) return;   // the dot stays as it was: no answer is not "nothing new"
  S.unread = count || 0;
  document.getElementById("bell-dot").hidden = S.unread === 0;
  document.getElementById("bell").setAttribute("aria-label", S.unread ? `Notifications, ${S.unread} unread` : "Notifications");
}

// ------------------------------------------------------------ chrome ----

function chrome({ title = "", back = false, tab = null, bell = false, mark = !title }) {
  // No title on screen: the mark stands there, and its name is the heading.
  document.getElementById("bar-title").textContent = title || CLUB.name;
  document.getElementById("bar-title").classList.toggle("sr-only", !title);
  document.getElementById("mark").hidden = !mark;
  document.getElementById("back").hidden = !back;
  document.getElementById("bell").hidden = !bell;
  if (bell) refreshUnread().catch(() => {});
  const tabs = document.getElementById("tabs");
  tabs.hidden = !tab;
  for (const a of tabs.querySelectorAll("a")) {
    if (a.dataset.tab === tab) a.setAttribute("aria-current", "page"); else a.removeAttribute("aria-current");
  }
  document.title = title ? `${title} | ${CLUB.name}` : CLUB.name;
}
document.getElementById("back").onclick = () => (history.length > 1 ? history.back() : go("#/home"));
document.getElementById("bell").onclick = () => go("#/notifications");

const go = (hash) => { if (location.hash === hash) route(); else location.hash = hash; };

// --------------------------------------------------------------- views ----

// AuthView
function renderAuth(mode = "signIn", message = "", isError = true) {
  chrome({});
  const signUp = mode === "signUp";
  view.innerHTML = `
    <p class="tagline center" style="margin:12px 0 24px">Let's Play.</p>
    <form id="auth" class="stack" novalidate>
      <input type="email" id="email" autocomplete="email" placeholder="Email" aria-label="Email" required>
      <input type="password" id="password" autocomplete="${["current-password", "new-password"][signUp ? 1 : 0]}" placeholder="Password" aria-label="Password" required>
      ${signUp ? `<p class="caption" style="margin:0">At least 8 characters.</p>` : ""}
      <p id="auth-msg" class="${isError ? "error" : "muted"}" role="status">${esc(message)}</p>
      <button class="btn primary" id="auth-go">${signUp ? "Create Account" : "Sign In"}</button>
    </form>
    <p class="center"><button class="link" id="toggle">${signUp ? "Sign in" : "Create an account"}</button></p>
    ${signUp ? "" : `<p class="center"><button class="link" id="forgot">Forgot password?</button></p>`}`;
  // The app's line under this form is about its notifications; this page has
  // no push (the bell only), so the line is not repeated here.
  const msg = document.getElementById("auth-msg");
  const busy = (on) => { const b = document.getElementById("auth-go"); b.disabled = on; b.innerHTML = on ? `<span class="spinner"></span>` : (signUp ? "Create Account" : "Sign In"); };
  document.getElementById("toggle").onclick = () => renderAuth(signUp ? "signIn" : "signUp");
  if (!signUp) document.getElementById("forgot").onclick = async () => {
    const email = document.getElementById("email").value.trim();
    if (!email) { document.getElementById("email").focus(); return; }
    const { error } = await sb.auth.resetPasswordForEmail(email, { redirectTo: `${location.origin}/reset.html` });
    if (error && (String(error.code).startsWith("over_email") || /email rate limit/i.test(error.message))) {
      msg.className = "error"; msg.textContent = "Too many reset emails. Try again later.";
    } else if (error && failureLine(error)) {
      msg.className = "error"; msg.textContent = failureLine(error);
    } else {
      // Same answer whether or not the email has an account (no enumeration).
      msg.className = "muted"; msg.textContent = "Check your email for a reset link. It can take a few minutes.";
    }
  };
  document.getElementById("auth").onsubmit = async (ev) => {
    ev.preventDefault();
    const email = document.getElementById("email").value.trim();
    const password = document.getElementById("password").value;
    // Only a new password: an older, shorter one still signs in.
    if (signUp && password.length < 8) { msg.className = "error"; msg.textContent = "Password should be at least 8 characters."; return; }
    msg.textContent = ""; busy(true);
    const { data, error } = signUp
      ? await sb.auth.signUp({ email, password })
      : await sb.auth.signInWithPassword({ email, password });
    busy(false);
    if (error) { msg.className = "error"; msg.textContent = authFriendly(error); return; }
    // GoTrue answers an existing email's sign-up with a user and no identities.
    if (signUp && data?.user && (data.user.identities || []).length === 0) {
      msg.className = "error"; msg.textContent = "That email already has an account. Sign in instead."; return;
    }
    await boot();
  };
}

// CompleteProfileView
function renderCompleteProfile() {
  chrome({});
  S.form = true;   // the answers tapped here live nowhere else yet
  // notPlaying: a parent who does not play answers this instead of a rating
  // (Tara, 2026-12-07); it saves no rating.
  let member = null, rating = null, gender = null, notPlaying = false;
  view.innerHTML = `
    <h2 class="display">Almost there!</h2>
    <p class="muted" style="margin:0 0 20px">Members get early access to all clinics</p>
    <div class="stack">
      <label class="field">First Name<input type="text" id="first" autocomplete="given-name"></label>
      <label class="field">Last Name<input type="text" id="last" autocomplete="family-name"></label>
      <label class="field">Phone<input type="tel" id="phone" autocomplete="tel"></label>
      <p class="emph" style="margin:12px 0 0">Are you currently a ${esc(CLUB.memberOf)} member?</p>
      <div class="two">
        <button type="button" class="choice" data-member="true" aria-pressed="false">Yes</button>
        <button type="button" class="choice" data-member="false" aria-pressed="false">No</button>
      </div>
      ${genderChoices()}
      <p class="emph" style="margin:12px 0 0">Your tennis rating</p>
      <div class="pills" id="ratings">${RATINGS.map((r) =>
        `<button type="button" class="pill" data-rating="${r}" aria-pressed="false" aria-label="USTA ${ratingLabel(r)}">${ratingLabel(r)}</button>`).join("")}</div>
      <div class="pills"><button type="button" class="pill" id="not-playing" aria-pressed="false">I am not planning on playing myself</button></div>
      <p class="emph" style="margin:12px 0 0">Note for ${CLUB.coach} (optional)</p>
      <textarea id="level-note" placeholder="Just coming back from a back injury - probably a low 3.5" maxlength="${NOTE_LIMIT}"></textarea>
      <p class="caption" style="margin:0">Only ${CLUB.coach} sees this.</p>
      <p class="error" id="cp-error" role="status"></p>
      <button class="btn primary" id="cp-go" disabled>Continue</button>
      <p class="caption" id="cp-why">Add your name, phone number, and tennis rating. Please answer the membership and gender questions to continue</p>
    </div>
    ${exitFooter()}`;
  const v = (id) => document.getElementById(id).value.trim();
  const check = () => {
    const ok = v("first") && v("last") && v("phone") && member !== null && gender !== null && (rating !== null || notPlaying);
    document.getElementById("cp-go").disabled = !ok;
    document.getElementById("cp-why").hidden = !!ok;
  };
  for (const id of ["first", "last", "phone"]) document.getElementById(id).oninput = check;
  for (const b of view.querySelectorAll("[data-member]")) b.onclick = () => {
    member = b.dataset.member === "true";
    for (const o of view.querySelectorAll("[data-member]")) o.setAttribute("aria-pressed", String(o === b));
    check();
  };
  wireGenderChoices((g) => { gender = g; check(); });
  for (const b of view.querySelectorAll("[data-rating]")) b.onclick = () => {
    rating = rating === Number(b.dataset.rating) ? null : Number(b.dataset.rating);
    for (const o of view.querySelectorAll("[data-rating]")) o.setAttribute("aria-pressed", String(Number(o.dataset.rating) === rating));
    if (rating !== null) { notPlaying = false; document.getElementById("not-playing").setAttribute("aria-pressed", "false"); }
    check();
  };
  document.getElementById("not-playing").onclick = (e) => {
    notPlaying = !notPlaying;
    e.currentTarget.setAttribute("aria-pressed", String(notPlaying));
    if (notPlaying) { rating = null; for (const o of view.querySelectorAll("[data-rating]")) o.setAttribute("aria-pressed", "false"); }
    check();
  };
  document.getElementById("cp-go").onclick = async () => {
    const btn = document.getElementById("cp-go"), line = document.getElementById("cp-error");
    btn.disabled = true; btn.textContent = "Saving…"; line.textContent = "";
    const note = v("level-note");
    const { data: playerId, error } = await sb.rpc("create_my_account", {
      p_first_name: v("first"), p_last_name: v("last"), p_phone: v("phone") || null,
      p_is_member: member, p_adult_rating: rating, p_level_note: note || null,
    });
    if (error) { line.textContent = authFriendly(error); btn.disabled = false; btn.textContent = "Continue"; return; }
    // The answer from the same form (decision 0044). If it does not save,
    // the one-time question asks again before Home.
    if (playerId) await sb.rpc("set_my_gender", { p_player: playerId, p_gender: gender });
    await boot();
  };
  wireExitFooter();
}

// The gender question (decision 0044), on the profile form and on its own
// page. Plain chrome, the app's words (CompleteProfileView, GenderQuestionView).
function genderChoices(heading = `<p class="emph" style="margin:12px 0 0">Gender</p>`) {
  return `${heading}
      <div class="two">
        <button type="button" class="choice" data-gender="female" aria-pressed="false">Female</button>
        <button type="button" class="choice" data-gender="male" aria-pressed="false">Male</button>
      </div>`;
}
function wireGenderChoices(onPick) {
  for (const b of view.querySelectorAll("[data-gender]")) b.onclick = () => {
    for (const o of view.querySelectorAll("[data-gender]")) o.setAttribute("aria-pressed", String(o === b));
    onPick(b.dataset.gender);
  };
}

// GenderQuestionView: asked once of a player who signed up before the
// question existed. Answered, it never comes back (only Tara changes it).
function renderGenderQuestion(error = "") {
  S.form = true;
  chrome({});
  let gender = null;
  view.innerHTML = `
    <div class="stack">
      ${genderChoices(`<h2 class="display">Gender</h2>`)}
      <p class="error" id="g-error">${esc(error)}</p>
      <button class="btn primary" id="g-go" disabled>Continue</button>
    </div>
    ${exitFooter()}`;
  wireGenderChoices((g) => { gender = g; document.getElementById("g-go").disabled = false; });
  document.getElementById("g-go").onclick = async () => {
    const btn = document.getElementById("g-go");
    btn.disabled = true; btn.textContent = "Saving…";
    const { error: e } = await sb.rpc("set_my_gender", { p_player: S.player.id, p_gender: gender });
    // Already answered (another device, or Tara): the reload settles it.
    if (e && !says(raw(e), "gender_already_set")) {
      renderGenderQuestion(failureLine(e) || "Something went wrong. Please try again.");
      return;
    }
    await boot();
  };
  wireExitFooter();
}

// AccountExitFooter: a way off every onboarding step that is not finishing it.
function exitFooter() {
  return `<div class="center" style="margin-top:28px">
      <button class="link underline" id="exit-signout">Sign out</button>
      <p class="caption" style="margin:0">Signs you out, you can finish later if needed</p>
      <button class="link danger" id="exit-delete">Delete my account</button>
      <p class="error" id="exit-error"></p>
    </div>`;
}
function wireExitFooter() {
  document.getElementById("exit-signout").onclick = signOut;
  document.getElementById("exit-delete").onclick = () => deleteAccount("exit-error");
}

async function signOut() {
  // This browser only: her phone stays signed in. A new password still signs
  // out everywhere (reset.html, decision 0017).
  await sb.auth.signOut({ scope: "local" });
  Object.assign(S, { user: null, account: null, player: null, clinics: [], regs: [], phase: null });
  location.hash = "";
  renderAuth();
}

// ProfileView / AccountExitFooter delete
async function deleteAccount(errorId) {
  const ok = await confirmDialog(
    "Delete your account? Your name, phone, email and card are removed and you are signed out. This can't be undone.",
    "Delete my account", "Keep my account");
  if (!ok) return;
  const { error } = await sb.functions.invoke("delete-account", { method: "POST" });
  if (error) { const el = document.getElementById(errorId); if (el) el.textContent = "Couldn't delete your account."; return; }
  await signOut();
}

// A waiver's text as the app sets it: blank lines between paragraphs, and a
// short numbered line or her two headings as a heading. Both waivers use it.
function waiverParagraphs(body) {
  return String(body || "").split("\n\n").map((p) => p.trim()).filter(Boolean).map((p) => {
    // Numbered (the adult waiver) or a short line ending without punctuation
    // (the junior waiver's "Emergency care"); a sentence always ends in one.
    const heading = p.length < 60 && (/^[0-9]+ {2}/.test(p) || p === "Participant Acknowledgment" || p.startsWith("IMPORTANT NOTICE")
      || !/[.:;!?,)]$/.test(p));
    return heading ? `<h3>${esc(p)}</h3>` : `<p>${esc(p)}</p>`;
  }).join("");
}

// WaiverView
async function renderWaiver(error = "") {
  S.form = true;
  const gen = renderGen;
  chrome({ title: "Waiver" });
  view.innerHTML = `<div class="placeholder"></div><div class="placeholder"></div>`;
  const { data, error: loadErr } = await sb.rpc("current_waiver");
  if (gen !== renderGen) return;
  const w = (data || [])[0];
  if (loadErr || !w) {
    view.innerHTML = `<p class="error">${esc(failureLine(loadErr) || "Couldn't load the waiver.")}</p>
      <button class="btn primary" id="w-retry">Try again</button>${exitFooter()}`;
    document.getElementById("w-retry").onclick = () => renderWaiver();
    wireExitFooter();
    return;
  }
  const paragraphs = waiverParagraphs(w.body);
  view.innerHTML = `
    <div class="waiver">
      <h2 class="display" style="font-size:1.5rem">${esc(w.title)}</h2>
      <p class="muted">${esc(w.organizer)}</p>
      ${paragraphs}
    </div>
    <div class="card stack">
      <label class="check"><input type="checkbox" id="w-agree"><span>I have read and agree to the Adult Tennis Participation Waiver and Release.</span></label>
      <label class="field">Full legal name<input type="text" id="w-name" autocomplete="name" placeholder="First and last name"></label>
      <p class="error" id="w-error">${esc(error)}</p>
      <button class="btn primary" id="w-sign" disabled>Agree and sign</button>
    </div>
    ${exitFooter()}`;
  const name = () => document.getElementById("w-name").value.trim();
  const check = () => {
    document.getElementById("w-sign").disabled =
      !(document.getElementById("w-agree").checked && name().length >= 3 && name().includes(" "));
  };
  document.getElementById("w-agree").onchange = check;
  document.getElementById("w-name").oninput = check;
  document.getElementById("w-sign").onclick = async () => {
    const btn = document.getElementById("w-sign"), line = document.getElementById("w-error");
    btn.disabled = true; btn.innerHTML = `<span class="spinner"></span>`; line.textContent = "";
    const { error: e } = await sb.rpc("accept_waiver", { p_version: w.version, p_legal_name: name(), p_app_version: "web" });
    if (!e) { S.waiver = true; go("#/home"); return; }
    const m = raw(e);
    // New words to read: only this one redraws the page.
    if (says(m, "waiver_version_stale")) { renderWaiver("The waiver was updated. Read it again and sign."); return; }
    btn.disabled = false; btn.textContent = "Agree and sign";
    if (says(m, "legal_name_required")) line.textContent = "Type your first and last name.";
    else if (says(m, "account_not_found") || says(m, "not_authenticated")) line.textContent = "Couldn't find your account. Sign out and sign in again.";
    else line.textContent = failureLine(e) || "Couldn't save your signature.";
  };
  wireExitFooter();
}

// A clinic as a list row (ClinicRow on Home, ClinicCard on Clinics).
function clinicCard(c) {
  const reg = regFor(c.id);
  const p = priceFor(c);
  let foot = "";
  if (c.status === "canceled") foot = "";
  else if (!reg) {
    const d = door(c);
    if (d.kind === "register") foot = `<div class="open-line">Registration open</div>`;
    else if (d.kind === "opens") foot = `<div class="line">Registration opens ${esc(fmt(d.at, { month: "short", day: "numeric" }))}</div>`;
  }
  const status = c.status === "canceled" ? chip("canceled") : reg ? chip(reg.status) : "";
  return `<a class="card" href="#/clinic/${c.id}">
      <div class="row"><span class="title grow">${esc(c.name)}</span>${status}</div>
      <div class="line">${icon("calendar")}<span>${esc(dayLong(c.starts_at))} at ${esc(time(c.starts_at))}</span></div>
      ${p != null ? `<div class="line">${icon("ball")}<span>${esc(durationLine(c))}, ${esc(price(p))}</span></div>` : ""}
      ${foot}
    </a>`;
}

function icon(name) {
  const paths = {
    calendar: `<rect x="3" y="5" width="18" height="16" rx="2"/><path d="m3 10h18M8 3v4M16 3v4"/>`,
    clock: `<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>`,
    ball: `<circle cx="12" cy="12" r="9"/><path d="m5.6 5.6c3.5 3.5 3.5 9.3 0 12.8M18.4 5.6c-3.5 3.5-3.5 9.3 0 12.8"/>`,
  };
  return `<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.7" aria-hidden="true">${paths[name]}</svg>`;
}

const greeting = () => {
  const h = Number(fmt(new Date().toISOString(), { hour: "numeric", hourCycle: "h23" }));
  return h < 12 ? "Good Morning" : h < 17 ? "Good Afternoon" : "Good Evening";
};

// HomeView
async function renderHome() {
  const gen = renderGen;
  chrome({ tab: "home", bell: true });
  const name = S.player?.first_name || S.account?.first_name || "";
  view.innerHTML = `<h2 class="display center" style="margin-top:8px">${esc(greeting())}, ${esc(name)}!</h2>
    <p class="tagline center">Let's Play.</p><div id="home-body"><div class="placeholder"></div><div class="placeholder"></div></div>`;
  let loadError = "";
  // The children's list is extra to this page: without it the rest still shows.
  const books = readBookings().catch(() => []);
  try { await loadClinics(); } catch (e) { loadError = failureLine(e) || "Couldn't load clinics."; }
  const children = familyBookings(await books, "My Children");
  if (gen !== renderGen) return;
  const mine = S.clinics.filter((c) => regFor(c.id) && c.status !== "canceled");
  const open = S.clinics.filter((c) => !regFor(c.id) && isOpen(c));
  let html = loadError ? `<p class="error">${esc(loadError)}</p>` : "";
  if (mine.length) html += `<p class="section">My Clinics</p>` + mine.map(clinicCard).join("");
  html += children;
  if (mine.length < 2) {
    if (!(open.length === 0 && loadError)) {
      html += `<p class="section">Open for Registration</p>` +
        (open.length ? open.map(clinicCard).join("") : `<p class="muted">No clinics currently open for registration</p>`);
    }
  } else {
    html += `<a class="btn primary" href="#/clinics" style="margin-top:16px">View Open Clinics</a>`;
  }
  document.getElementById("home-body").innerHTML = html;
}

// ClinicsView: grouped by service week, Sunday to Saturday in New York.
async function renderClinics() {
  const gen = renderGen;
  chrome({ title: "Clinics", tab: "clinics", bell: true });
  view.innerHTML = `<div class="placeholder"></div><div class="placeholder"></div><div class="placeholder"></div>`;
  try { await loadClinics(); } catch (e) {
    if (gen === renderGen) view.innerHTML = `<p class="error">${esc(failureLine(e) || "Couldn't load clinics.")}</p>`;
    return;
  }
  if (gen !== renderGen) return;
  if (!S.clinics.length) { view.innerHTML = `<p class="muted center">No clinics scheduled yet.</p>`; return; }
  const thisWeek = serviceWeekStart(new Date());
  const groups = new Map();
  for (const c of S.clinics) {
    const label = weekLabel(serviceWeekStart(new Date(c.starts_at)), thisWeek);
    if (!groups.has(label)) groups.set(label, []);
    groups.get(label).push(c);
  }
  view.innerHTML = [...groups].map(([label, list]) =>
    `<p class="section">${esc(label)}</p>${list.map(clinicCard).join("")}`).join("");
}

// ClinicDetailView: one clinic and the one action for this player's state.
async function renderClinic(id, notice = "") {
  const gen = renderGen;
  chrome({ back: true, bell: true, mark: true, tab: "clinics" });
  view.innerHTML = `<div class="placeholder"></div><div class="placeholder"></div>`;
  let c, messages = [], approvals = [];
  try {
    const [one, regs, msgs, levels] = await Promise.all([
      sb.from("clinics_public").select("*").eq("id", id).maybeSingle(),
      sb.from("my_registrations").select("*"),
      sb.from("my_clinic_messages").select("*").eq("clinic_id", id).order("sent_at"),
      loadApprovals(),
    ]);
    if (one.error) throw one.error;
    if (regs.error) throw regs.error;
    if (msgs.error) throw msgs.error;   // "no messages" would hide what Tara wrote
    c = one.data; S.regs = regs.data || []; messages = msgs.data || []; approvals = levels;
  } catch (e) {
    if (gen === renderGen) view.innerHTML = `<p class="error">${esc(failureLine(e) || "Couldn't load this clinic.")}</p>`;
    return;
  }
  if (gen !== renderGen) return;
  if (!c) { view.innerHTML = `<p class="muted says">That just changed. Here's the latest.</p>`; return; }
  const reg = regFor(c.id);
  const canceled = c.status === "canceled";
  const p = priceFor(c);
  const hasPlayer = !!S.player;
  const started = now() >= t(c.starts_at);
  const d = door(c);
  // Decision 0048: below the clinic's level with no approval, the request
  // takes the place of Register and of the closed clinic's Message Tara.
  const gate = !reg && (d.kind === "register" || d.kind === "askTara") ? levelGate(c, approvals) : null;

  let action = "";
  if (canceled || !hasPlayer) action = "";
  else if (reg) {
    if (reg.status === "in" && !started) action = `<button class="btn danger" id="a-cancel">Cancel Registration</button>`;
    // Decision 0064: the player's own place, in the order Tara moves people
    // in (my_registrations.waitlist_position); never the Waitlist's length.
    else if (reg.status === "pool") action = `${reg.waitlist_position ? `<p class="center emph" id="waitlist-position">You're #${esc(reg.waitlist_position)} on the Waitlist</p>` : ""}<button class="btn danger" id="a-leave">Leave Waitlist</button>`;
    else if (reg.status === "response_needed") action = `<div class="two">
        <button class="btn primary" id="a-accept">Accept</button>
        <button class="btn secondary" id="a-decline">Decline</button></div>`;
  } else if (gate && gate.asked) action = `<p class="muted center card says" id="level-asked">Request sent. ${CLUB.coach} will let you know.</p>`;
  else if (gate) {
    // Tara's words, verbatim (email of 2026-10-15, decision 0048).
    const label = levelLabel(gate.level, S.player.gender);
    action = `<div class="card stack" id="level">
        <p style="margin:0">You're currently rated ${esc(Number(S.player.adult_rating).toFixed(1))}. You can request approval from ${CLUB.coach} to attend ${esc(label)} clinics. Once approved, you can sign up without requesting again.</p>
        <button class="btn primary" id="a-level">Request Approval for ${esc(label)}</button></div>`;
  } else if (d.kind === "register") action = `<button class="btn primary" id="a-register">Register</button>`;
  else if (d.kind === "opens") action = `<p class="muted center card">Registration opens ${esc(opensAt(d.at))}</p>`;
  else if (d.kind === "askTara") action = `<div class="center stack" id="late">
        <p class="emph" style="margin:0">Registration has closed for this clinic.</p>
        <p class="muted" style="margin:0">You can still ask ${CLUB.coach} to fit you in.</p>
        <button class="btn primary" id="a-late">Message ${CLUB.coach}</button></div>`;

  // ClinicNote.offered
  const noteOffered = hasPlayer && !canceled && !started &&
    (reg ? ["in", "pool", "response_needed"].includes(reg.status) : d.kind === "register" && !gate);
  const saved = reg?.player_note || "";
  const noteArea = noteOffered ? `<div class="stack" style="gap:6px">
      <label for="note">Note for ${CLUB.coach} (optional)</label>
      <textarea id="note" maxlength="${NOTE_LIMIT}" placeholder="please put me on court with my friend Jane">${esc(saved)}</textarea>
      <span class="caption">Only ${CLUB.coach} sees this</span>
      ${reg ? `<button class="btn quiet" id="note-save" hidden>Save</button>` : ""}
    </div>` : "";
  const calendar = reg?.status === "in" && !started && !canceled
    ? `<button class="btn quiet" id="a-ics">Add to Calendar</button>` : "";

  view.innerHTML = `
    <h2 class="display">${esc(c.name)}</h2>
    ${canceled ? chip("canceled") : reg ? chip(reg.status) : ""}
    ${canceled ? `<p class="banner" style="margin-top:16px">This clinic has been canceled.</p>` : ""}
    <div class="card" style="margin-top:16px">
      <div class="line">${icon("calendar")}<span>${esc(dayFull(c.starts_at))}</span></div>
      <div class="line">${icon("clock")}<span>${esc(time(c.starts_at))} – ${esc(time(c.ends_at))}</span></div>
      ${p != null ? `<div class="line">${icon("ball")}<span>${esc(durationLine(c))}, ${esc(price(p))}</span></div>` : ""}
      ${c.description ? `<hr style="border:0;border-top:1px solid var(--fxe-hairline);margin:14px 0"><p style="margin:0">${esc(c.description)}</p>` : ""}
    </div>
    ${messages.length ? `<p class="section">FROM ${CLUB.coach.toUpperCase()}</p>${messages.map((m) => `<div class="card" style="border-radius:var(--fxe-radius-md)">
        <p style="margin:0">${esc(m.body)}</p>${photosHtml(m.photo_paths)}<span class="caption">${esc(fmt(m.sent_at, { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }))}</span></div>`).join("")}` : ""}
    ${notice ? `<p class="notice">${esc(notice)}</p>` : ""}
    <div class="stack" style="margin-top:16px">${noteArea}${action}${calendar}</div>
    <div id="late-cancel"></div>`;
  loadPhotos();

  const run = async (work) => {
    for (const b of view.querySelectorAll("button")) b.disabled = true;
    const { error } = await work();
    if (gen !== renderGen) return;          // she moved on meanwhile
    if (!error) { await renderClinic(id); return; }
    // No answer (no signal, rate limit): reloading would fail too and wipe
    // the page, so keep it and say so, as the app does (RequestFailure).
    const noAnswer = failureLine(error);
    if (noAnswer) {
      let line = view.querySelector(".notice");
      if (!line) { line = document.createElement("p"); line.className = "notice"; view.querySelector(".stack")?.before(line); }
      line.textContent = noAnswer;
      for (const b of view.querySelectorAll("button")) b.disabled = false;
      return;
    }
    const out = actionOutcome(error);
    if (out.reopens === "waiver") { S.waiver = false; await renderWaiver(); return; }
    if (out.reopens === "card") { await refreshAccount(); renderCardStep(id, out.notice); return; }
    await renderClinic(id, out.notice || "");
  };
  const noteValue = () => {
    const el = document.getElementById("note");
    const v = el ? el.value.replace(/\n/g, " ").trim() : "";
    return v ? v.slice(0, NOTE_LIMIT) : null;
  };
  const on = (bid, fn) => { const b = document.getElementById(bid); if (b) b.onclick = fn; };

  on("a-register", () => run(() => sb.rpc("register_for_clinic", { p_clinic: c.id, p_player: S.player.id, p_note: noteValue() }).single()));
  on("a-accept", () => run(() => sb.rpc("respond_to_invitation", { p_registration: reg.id, p_accept: true })));
  on("a-decline", () => run(() => sb.rpc("respond_to_invitation", { p_registration: reg.id, p_accept: false })));
  on("a-leave", async () => {
    if (await confirmDialog("Leave Waitlist", "Yes, leave the waitlist", "Keep my spot"))
      run(() => sb.rpc("leave_pool", { p_registration: reg.id }));
  });
  on("a-cancel", async () => {
    const { data: cutoff, error } = await sb.rpc("cancel_cutoff_hours");
    // Not known is not 3: a late cancel is charged, and has to say so first.
    if (error) { run(() => ({ error })); return; }
    const inside = () => t(c.starts_at) - now() < cutoff * 3600 * 1000;
    if (inside()) { lateCancelPanel(cutoff); return; }
    if (!(await confirmDialog("Cancel Registration", "Yes, cancel my spot", "Keep my spot"))) return;
    // The clock again at the confirm: late now means the note, never a silent fee.
    if (inside()) { lateCancelPanel(cutoff); return; }
    run(() => sb.rpc("cancel_registration", { p_registration: reg.id, p_note: null }));
  });
  on("a-late", async () => {
    const btn = document.getElementById("a-late"); btn.disabled = true;
    const { error } = await sb.rpc("request_late_spot", { p_clinic: c.id, p_player: S.player.id, p_message: null });
    if (gen !== renderGen) return;          // she moved on meanwhile
    if (error && !/23505|duplicate key/.test(raw(error))) {
      const out = actionOutcome(error);
      // A spot needs a working card however it is asked for, as at Register.
      if (out.reopens === "card") { await refreshAccount(); renderCardStep(id, out.notice); return; }
      // An adult with no waiver (20261210000002) signs, as at Register.
      if (out.reopens === "waiver") { S.waiver = false; await renderWaiver(); return; }
      renderClinic(id, out.notice); return;
    }
    document.getElementById("late").innerHTML = `<p class="emph says" style="margin:0">${CLUB.coach} has your message.</p>
      <p class="muted" style="margin:0">She will let you know as soon as possible if there is room in this clinic</p>`;
  });
  // Asks Tara; registers for nothing. A second tap changes nothing.
  on("a-level", () => run(() => sb.rpc("request_level_approval", { p_player: S.player.id, p_level: gate.level })));
  on("a-ics", () => downloadIcs(c));
  const noteEl = document.getElementById("note");
  if (noteEl && reg) noteEl.oninput = () => {
    document.getElementById("note-save").hidden = (noteValue() || "") === (saved.trim() || "");
  };
  on("note-save", () => run(() => sb.rpc("set_my_registration_note", { p_registration: reg.id, p_note: noteValue() || "" })));

  // LateCancelSheet: Tara's sentence, verbatim, and an optional note.
  function lateCancelPanel(hours) {
    const box = document.getElementById("late-cancel");
    box.innerHTML = `<div class="card stack" style="margin-top:16px">
        <p class="emph" style="margin:0">Cancel Registration</p>
        <p style="margin:0">This cancellation is within ${hours} hours of clinic and the full clinic fee will apply. If an emergency, please leave a note below.</p>
        <textarea id="lc-note" placeholder="Note for ${CLUB.coach} (optional)" aria-label="Note for ${CLUB.coach} (optional)"></textarea>
        <button class="btn solid-danger" id="lc-go">Cancel my spot</button>
        <button class="btn quiet" id="lc-keep">Keep my spot</button>
      </div>`;
    document.getElementById("lc-note").focus();
    document.getElementById("lc-keep").onclick = () => { box.innerHTML = ""; };
    document.getElementById("lc-go").onclick = () =>
      run(() => sb.rpc("cancel_registration", { p_registration: reg.id, p_note: document.getElementById("lc-note").value.trim() || null }));
  }
}

// Add to Calendar: the name and the times only, nothing about where
// (ClinicCalendarEvent, hard rule 1). An .ics opens the phone's calendar.
function downloadIcs(c) {
  const stamp = (iso) => new Date(iso).toISOString().replace(/[-:]/g, "").replace(/\.\d{3}/, "");
  const text = ["BEGIN:VCALENDAR", "VERSION:2.0", `PRODID:-//${CLUB.name}//EN`, "BEGIN:VEVENT",
    `UID:${c.id}@${CLUB.urlScheme}`, `DTSTAMP:${stamp(new Date().toISOString())}`,
    `DTSTART:${stamp(c.starts_at)}`, `DTEND:${stamp(c.ends_at)}`,
    `SUMMARY:${c.name.replace(/[,;\\]/g, (m) => "\\" + m)}`, "END:VEVENT", "END:VCALENDAR"].join("\r\n");
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([text], { type: "text/calendar" }));
  a.download = "clinic.ics";
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}

// CardStepView: opened when Register or Accept is refused for the card, or a
// child's sign-up or drop-in request (back is then the child's page).
function renderCardStep(returnTo = null, notice = "", back = returnTo ? `#/clinic/${returnTo}` : null, junior = false) {
  S.form = true;
  chrome({ title: "Add a card", back: true });
  view.innerHTML = `${notice ? `<p class="notice">${esc(notice)}</p>` : ""}<div id="card-area"></div>
    ${back ? `<a class="btn quiet" style="margin-top:16px" href="${esc(back)}" id="card-close">Close</a>` : ""}`;
  mountCardOnFile(document.getElementById("card-area"), false, junior);
  // The address never changed for this step, so a plain link to it fires no
  // hashchange and would leave the card step on screen: route by hand.
  const close = document.getElementById("card-close");
  if (close) close.onclick = (ev) => { ev.preventDefault(); go(back); };
}

// CardOnFileView, with Stripe's Payment Element in place of PaymentSheet.
// The card number goes to Stripe only; the webhook writes the summary.
// Tara, 2026-12-02, for a parent sent here from a junior session or drop-in.
const JUNIOR_CARD_LINE = "Your card will be charged on the first day of your scheduled clinic(s) you have registered for";
function mountCardOnFile(el, afterRedirect = false, junior = false) {
  const a = S.account || {};
  const hasCard = !!a.card_last4;
  el.innerHTML = `<div class="stack" style="gap:8px">
      <p class="emph" style="margin:0">Payment method</p>
      <p class="caption" style="margin:0" id="card-policy">${junior ? esc(JUNIOR_CARD_LINE) : "Your card will only be charged after a clinic you attended, a late cancellation or no-show. Cancel at least 3 hours before clinic and you will not be charged."}</p>
      <label class="check"><input type="checkbox" id="c-perm" ${S.cardConsent ? "checked" : ""}><span>${CARD_CONSENT}</span></label>
      <div class="card row" style="border-radius:var(--fxe-radius-md)">
        <div class="grow"><div>${hasCard ? `•••• ${esc(a.card_last4)}` : `<span class="muted">No card on file</span>`}</div>
          ${hasCard && a.card_declined_at ? `<div class="error" style="font-size:var(--fxe-text-caption)">${esc(declineLine(a.card_decline_code))}</div>` : ""}</div>
        <button class="link" id="c-add">${hasCard ? "Change card" : "Add a card"}</button>
      </div>
      <div id="stripe-element"></div>
      <p class="caption says" id="c-note"></p>
      <button class="link" id="c-refresh" hidden>Refresh</button>
    </div>`;
  const perm = document.getElementById("c-perm");
  const add = document.getElementById("c-add");
  const note = document.getElementById("c-note");
  const sync = () => { add.disabled = !perm.checked; add.style.opacity = perm.checked ? 1 : 0.4; };
  perm.onchange = sync; sync();

  // The webhook stamps card_added_at on every save, so a change of card is
  // over when the stamp moves, not when any card is there. After a bank's
  // check the page has reloaded and the old stamp is not known.
  const saved = async () => await refreshAccount().catch(() => false)
    && (afterRedirect || S.account.card_added_at !== a.card_added_at);
  const showSaved = () => {
    if (!el.isConnected) return;            // the visitor moved on meanwhile
    mountCardOnFile(el, false, junior); document.getElementById("c-note").textContent = "Saved.";
  };
  const waitForCard = async () => {
    note.textContent = "Saved. It may take a moment to show here.";
    for (let i = 0; i < 15; i++) {          // CardSavePoll: every 2 s, about 30 s
      await new Promise((r) => setTimeout(r, 2000));
      if (await saved()) { showSaved(); return; }
    }
    refresh.hidden = false;
  };
  const refresh = document.getElementById("c-refresh");
  refresh.onclick = async () => { if (await saved()) showSaved(); };
  if (afterRedirect) waitForCard();

  add.onclick = async () => {
    if (!perm.checked) return;
    S.form = true;      // leaving to read a card number must not close this
    add.disabled = true; note.textContent = "";
    if (!S.cardConsent) {
      const { error } = await sb.rpc("record_card_consent", { p_app_version: "web" });
      if (error) { note.textContent = "That didn't work. Check your connection and try again."; sync(); return; }
      S.cardConsent = true;
    }
    const { data, error } = await sb.functions.invoke("stripe-setup-intent", { method: "POST" });
    if (error) {
      const status = error.context?.status;
      const body = await error.context?.text?.().catch(() => "") ?? "";
      if (status === 503 || says(body, "stripe_not_configured")) note.textContent = "Cards aren't set up yet.";
      else if (status === 409 || says(body, "card_consent_required")) { S.cardConsent = false; note.textContent = "Check the box to continue"; }
      else note.textContent = "That didn't work. Check your connection and try again.";
      sync(); return;
    }
    if (!window.Stripe) { note.textContent = "That didn't work. Check your connection and try again."; sync(); return; }
    const stripe = window.Stripe(data.publishableKey);
    const elements = stripe.elements({ clientSecret: data.setupIntentClientSecret, appearance: { theme: "stripe", variables: { colorPrimary: CLUB.primary, borderRadius: "12px" } } });
    const payment = elements.create("payment");
    const box = document.getElementById("stripe-element");
    box.innerHTML = `<div id="pe"></div><button class="btn primary" id="c-save" style="margin-top:14px">Save</button>`;
    payment.mount("#pe");
    document.getElementById("c-save").onclick = async () => {
      const save = document.getElementById("c-save");
      save.disabled = true; save.innerHTML = `<span class="spinner"></span>`;
      // A bank's check (3-D Secure) may leave the page; it comes back here.
      const back = `${location.origin}${location.pathname}#/card-saved`;
      const { error: e } = await stripe.confirmSetup({ elements, confirmParams: { return_url: back }, redirect: "if_required" });
      if (e) { save.disabled = false; save.textContent = "Save"; note.textContent = `That didn't work. ${e.message || ""}`.trim(); return; }
      box.innerHTML = "";
      waitForCard();
    };
  };
}

// MyClinicsView: upcoming, then the past.
async function renderMyClinics() {
  const gen = renderGen;
  chrome({ title: "My Clinics", back: true, tab: "profile" });
  view.innerHTML = `<div class="placeholder"></div>`;
  let past = [];
  try {
    await loadClinics();
    const r = await sb.from("my_past_clinics").select("*").order("starts_at", { ascending: false });
    if (r.error) throw r.error;
    past = r.data || [];
  } catch (e) {
    if (gen === renderGen) view.innerHTML = `<p class="error">${esc(failureLine(e) || "Couldn't load clinics.")}</p>`;
    return;
  }
  if (gen !== renderGen) return;
  const mine = S.clinics.filter((c) => regFor(c.id));
  const outcome = (p) => {
    if (p.clinic_canceled) return "Canceled";
    if (p.status === "canceled") return p.late_cancel ? "Canceled late" : "Canceled";
    if (p.no_show) return "No-show";
    if (p.price_cents_charged != null) return `Played, ${price(p.price_cents_charged)}`;
    return "Played";
  };
  view.innerHTML = (mine.length ? mine.map(clinicCard).join("")
      : `<p class="muted center">You're not registered for any clinics this week</p>
         <a class="btn primary" href="#/clinics">View Open Clinics</a>`) +
    (past.length ? `<p class="section">PAST</p><div class="card">${past.map((p) => `<div class="list-row">
        <div class="grow"><div class="emph">${esc(p.name)}</div><div class="caption">${esc(dayShort(p.starts_at))}</div></div>
        <span class="chip plain" style="color:var(${outcome(p).startsWith("Played") ? "--fxe-status-in-ink" : "--fxe-status-canceled-ink"})">${esc(outcome(p))}</span>
      </div>`).join("")}</div>` : "");
}

// NotificationsView
async function renderNotifications(error = "") {
  const gen = renderGen;
  chrome({ title: "Notifications", back: true });
  const { data, error: e } = await sb.from("notifications")
    .select("id,type,entity_type,entity_id,body,created_at,read_at").order("created_at", { ascending: false }).limit(50);
  if (gen !== renderGen) return;
  if (e) { view.innerHTML = `<p class="error">${esc(failureLine(e) || "Couldn't load notifications.")}</p>`; return; }
  const items = data || [];
  if (!items.length) { view.innerHTML = `<p class="muted center">No notifications yet</p>`; return; }
  const unread = items.some((n) => !n.read_at);
  view.innerHTML = `${unread ? `<p style="text-align:right;margin:0"><button class="link" id="n-all">Mark all read</button></p>` : ""}
    ${error ? `<p class="error">${esc(error)}</p>` : ""}
    <div class="card">${items.map((n) => `<button class="list-row" data-n="${n.id}" style="width:100%;background:none;border:0;text-align:left;cursor:pointer;font:inherit">
        ${n.read_at ? "" : `<span class="sr-only">Unread. </span>`}
        <span style="width:9px;height:9px;border-radius:50%;flex:none;background:${n.read_at ? "transparent" : "var(--fxe-court)"}"></span>
        <span class="grow"><span style="display:block;${n.read_at ? "" : "font-weight:600"}">${esc(n.body)}</span>
        <span class="caption">${esc(fmt(n.created_at, { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }))}</span></span>
      </button>`).join("")}</div>`;
  const all = document.getElementById("n-all");
  if (all) all.onclick = async () => {
    const { error: me } = await sb.from("notifications").update({ read_at: new Date().toISOString() }, { returning: "minimal" }).is("read_at", null);
    renderNotifications(me ? "That didn't save. Check your connection and try again." : "");
  };
  for (const b of view.querySelectorAll("[data-n]")) b.onclick = async () => {
    const n = items.find((x) => x.id === b.dataset.n);
    if (!n.read_at) await sb.from("notifications").update({ read_at: new Date().toISOString() }, { returning: "minimal" }).eq("id", n.id);
    // A child's notice opens the child's page. NotificationRouter: a
    // registration points at its clinic.
    const kid = await noticeChild(n).catch(() => null);
    if (gen !== renderGen) return;
    if (kid) { go(`#/child/${kid}`); return; }
    let clinicId = null;
    if (n.entity_type === "clinic") clinicId = n.entity_id;
    else if (n.entity_type === "registration") {
      const { data: r } = await sb.from("my_registrations").select("clinic_id").eq("id", n.entity_id).maybeSingle();
      clinicId = r?.clinic_id || null;
    }
    if (clinicId) go(`#/clinic/${clinicId}`); else renderNotifications();
  };
}

// Which of this account's children a notification is about, or null. The row
// names the child, or a juniors clinic or registration, which clinics_public
// and my_registrations leave out.
async function noticeChild(n) {
  const kids = await readChildren();
  if (n.entity_type === "player") return kids.find((k) => k.id === n.entity_id)?.id || null;
  const key = { clinic: "clinic_id", registration: "registration_id" }[n.entity_type];
  if (!key) return null;
  for (const k of kids) {
    const { data } = await sb.rpc("junior_clinics_for_child", { p_child: k.id });
    if ((data || []).some((c) => c[key] === n.entity_id)) return k.id;
  }
  return null;
}

// ProfileView
function renderProfile() {
  const gen = renderGen;
  chrome({ title: "Profile", tab: "profile", bell: true });
  const a = S.account || {}, p = S.player;
  const name = p ? `${p.first_name} ${p.last_name}` : `${a.first_name || ""} ${a.last_name || ""}`;
  view.innerHTML = `
    <h2 class="display">${esc(name)}</h2>
    ${p ? `<p class="muted" style="margin:0 0 16px">${p.is_member ? `${esc(CLUB.shortName)} Member` : "Non-member"}</p>` : ""}
    <div class="card stack" style="gap:12px">
      <div><div class="caption">Email</div><div>${esc(a.email || S.user?.email || "")}</div></div>
      <div><div class="caption">Phone</div><div>${esc(a.phone || "")}</div></div>
      ${p ? `<div><div class="caption">Rating</div><div>${p.adult_rating != null ? esc(ratingLabel(p.adult_rating)) : ""}</div></div>` : ""}
      ${p ? `<div id="p-levels" hidden></div>` : ""}
    </div>
    ${S.paymentsEnabled && p ? `<div class="card" id="card-area"></div>` : ""}
    <div class="stack" style="margin-top:12px">
      ${p ? `<a class="btn quiet" href="#/my-clinics">My Clinics</a>` : ""}
      ${CLUB.features.juniors && a.role !== "admin" ? `<a class="btn quiet" href="#/children" id="p-children">My Children</a>` : ""}
      <button class="btn quiet" id="p-cal">Subscribe in Calendar</button>
      <p class="error" id="p-cal-error"></p>
      ${p ? `<a class="btn primary" href="#/edit">Edit details</a>` : ""}
    </div>
    <div class="center stack" style="margin-top:20px;gap:4px">
      <button class="link underline" id="p-signout">Sign Out</button>
      <a class="link" href="${CONTACT}">Contact ${CLUB.coach}</a>
      <a class="link" href="${PRIVACY}">Privacy Policy</a>
      <button class="link danger" id="p-delete">Delete my account</button>
      <p class="error" id="p-error"></p>
    </div>`;
  if (S.paymentsEnabled && p) mountCardOnFile(document.getElementById("card-area"));
  // Each approval in Tara's words (decision 0048), under the rating.
  if (p) loadApprovals().then((rows) => {
    const el = document.getElementById("p-levels");
    const approved = (rows || []).filter((r) => r.status === "approved").sort((x, y) => x.level - y.level);
    if (gen !== renderGen || !el || !approved.length) return;
    el.innerHTML = approved.map((r) => `<div data-approved="${esc(r.level)}">Approved to attend: ${esc(levelLabel(r.level, p.gender))}</div>`).join("");
    el.hidden = false;
  });
  document.getElementById("p-signout").onclick = async () => {
    if (await confirmDialog("Sign Out", "Sign Out", "Cancel")) signOut();
  };
  document.getElementById("p-delete").onclick = () => deleteAccount("p-error");
  // Subscribe in Calendar: the same feed the app hands iOS. Android's calendar
  // is Google Calendar, which subscribes to a feed by its address.
  document.getElementById("p-cal").onclick = async () => {
    const { data: token, error } = await sb.rpc("my_calendar_feed_token");
    if (error || !token) { document.getElementById("p-cal-error").textContent = failureLine(error) || "Couldn't load your calendar link."; return; }
    const host = new URL(CONFIG.url).host;
    const webcal = `webcal://${host}/functions/v1/calendar-feed?t=${token}`;
    const android = /android/i.test(navigator.userAgent);
    location.href = android ? `https://calendar.google.com/calendar/r?cid=${encodeURIComponent(webcal)}` : webcal;
  };
}

// EditProfileView
function renderEdit() {
  S.form = true;
  chrome({ title: "Edit details", back: true });
  const a = S.account, p = S.player;
  let rating = p.adult_rating;
  // The player sets their own rating (Tara, 2026-12-03, 20261204000001:
  // "players can change their rating"); it was read only from 2026-11-05.
  view.innerHTML = `<div class="stack">
      <label class="field">First Name<input type="text" id="e-first" value="${esc(p.first_name)}" autocomplete="given-name"></label>
      <label class="field">Last Name<input type="text" id="e-last" value="${esc(p.last_name)}" autocomplete="family-name"></label>
      <label class="field">Phone<input type="tel" id="e-phone" value="${esc(a.phone || "")}" autocomplete="tel"></label>
      <p class="emph" style="margin:12px 0 0">Your tennis rating</p>
      <div class="pills">${RATINGS.map((r) =>
        `<button type="button" class="pill" data-rating="${r}" aria-pressed="${Number(rating) === r}" aria-label="USTA ${ratingLabel(r)}">${ratingLabel(r)}</button>`).join("")}</div>
      <div class="pills"><button type="button" class="pill" id="e-not-playing" aria-pressed="${rating == null}">I am not planning on playing myself</button></div>
      <p class="emph" style="margin:12px 0 0">Note for ${CLUB.coach} (optional)</p>
      <textarea id="e-note" maxlength="${NOTE_LIMIT}" placeholder="Just coming back from a back injury - probably a low 3.5">${esc(p.level_note || "")}</textarea>
      <p class="caption" style="margin:0">Only ${CLUB.coach} sees this.</p>
      <!-- Membership is Tara's (decision 5); no caption (Tara, 2026-09-28, decision 0024). -->
      <div class="card" style="margin:8px 0 0;border-radius:var(--fxe-radius-md)">${p.is_member ? `${esc(CLUB.shortName)} Member` : "Non-member"}</div>
      <p class="error" id="e-error" role="status"></p>
      <button class="btn primary" id="e-save">Save</button>
      <a class="btn quiet" href="#/profile">Cancel</a>
    </div>`;
  for (const b of view.querySelectorAll("[data-rating]")) b.onclick = () => {
    rating = Number(b.dataset.rating);
    for (const o of view.querySelectorAll("[data-rating]")) o.setAttribute("aria-pressed", String(Number(o.dataset.rating) === rating));
    document.getElementById("e-not-playing").setAttribute("aria-pressed", "false");
  };
  // Not playing clears the rating (Tara, 2026-12-07); a second tap undoes it.
  const before = p.adult_rating;
  document.getElementById("e-not-playing").onclick = (e) => {
    const on = e.currentTarget.getAttribute("aria-pressed") !== "true";
    rating = on ? null : before;
    e.currentTarget.setAttribute("aria-pressed", String(on));
    for (const o of view.querySelectorAll("[data-rating]")) o.setAttribute("aria-pressed", String(Number(o.dataset.rating) === Number(rating) && rating != null));
  };
  document.getElementById("e-save").onclick = async () => {
    const v = (id) => document.getElementById(id).value.trim();
    const line = document.getElementById("e-error"); line.textContent = "";
    if (!v("e-first") || !v("e-last")) { line.textContent = "Add your first and last name."; return; }
    const btn = document.getElementById("e-save"); btn.disabled = true; btn.textContent = "Saving…";
    const contact = { first_name: v("e-first"), last_name: v("e-last"), phone: v("e-phone") || null };
    const one = await sb.from("accounts").update(contact).eq("id", a.id);
    const fields = { first_name: v("e-first"), last_name: v("e-last"), level_note: v("e-note") || null };
    // Always sent, null included, so "not playing" clears an old rating.
    fields.adult_rating = rating ?? null;
    const two = one.error ? one : await sb.from("players").update(fields).eq("id", p.id);
    if (one.error || two.error) {
      line.textContent = "That didn't save. Check your connection and try again.";
      btn.disabled = false; btn.textContent = "Save"; return;
    }
    // Saved. If the re-read fails, show what was saved, not the old values.
    Object.assign(a, contact); Object.assign(p, fields);
    await loadProfile().catch(() => {});
    go("#/profile");
  };
}

// ------------------------------------------------------------- juniors ----
//
// Juniors phase 1 (decision 0061, spec 01 "Profile → My Children → Add a
// Child"): a parent's children, the parent/guardian waiver for each child,
// Tara's programs and Elite approvals. Nothing here books a child (phase 2).
// Every read and write is a juniors function (my_children, add_my_child,
// update_my_child, remove_my_child, current_junior_waiver,
// accept_child_waiver, list_junior_programs, my_program_approvals,
// request_program_approval); the server decides who owns which child.
// Its words: docs/juniors/copy-for-john-phase1-web.md.

// A birthday is a calendar date with no time zone: read and shown as one.
const birthday = (ymd) => {
  const [y, m, d] = String(ymd).split("-").map(Number);
  return new Intl.DateTimeFormat("en-US", { timeZone: "UTC", month: "short", day: "numeric", year: "numeric" })
    .format(new Date(Date.UTC(y, m - 1, d)));
};
const todayNY = () => new Date().toLocaleDateString("en-CA", { timeZone: TZ });

// The juniors functions' refusals in words. One `return` each, so the copy
// gate (scripts/extract-copy.py) reads every line.
function juniorLine(e, fallback) {
  const f = failureLine(e); if (f) return f;
  const m = raw(e);
  if (says(m, "too_many_children")) return "An account can have up to 10 children.";
  if (says(m, "child_exists")) return "That child is already on your account.";
  if (says(m, "child_locked")) return `Only ${CLUB.coach} can change this child's name or birthday now.`;
  if (says(m, "child_has_upcoming")) return "This child has a clinic coming up, so they can't be removed yet.";
  if (says(m, "name_required")) return "Add the child's first and last name.";
  if (says(m, "invalid_birthday")) return "Check the year of the birthday.";
  if (says(m, "not_your_child")) return "Couldn't find that child.";
  if (says(m, "junior_waiver_not_available")) return "The waiver isn't available yet.";
  if (says(m, "waiver_version_stale")) return "The waiver was updated. Read it again and sign.";
  if (says(m, "legal_name_required")) return "Type your first and last name.";
  if (says(m, "approval_declined")) return `${CLUB.coach} declined this request.`;
  if (says(m, "approval_not_needed")) return "This program doesn't need approval.";
  if (says(m, "program_not_found")) return "That program isn't offered now.";
  if (says(m, "account_not_found") || says(m, "not_authenticated")) return "Couldn't find your account. Sign out and sign in again.";
  return fallback;
}

// The child's waiver in a few words (my_children.waiver_status).
function waiverStatusLine(status) {
  if (status === "signed") return "Waiver signed";
  if (status === "needed") return "Waiver not signed";
  return "";
}

// The same on the child's row in the list. Tara, 2026-12-10: "mention under
// their name, like Quinn Brown, it says waiver signed, register here."
function rowWaiverLine(status) {
  return status === "signed" ? "Waiver signed, register here" : waiverStatusLine(status);
}

async function readChildren() {
  const { data, error } = await sb.rpc("my_children");
  if (error) throw error;
  return data || [];
}

// MyChildrenView
async function renderChildren() {
  const gen = renderGen;
  chrome({ title: "My Children", back: true, tab: "profile" });
  view.innerHTML = `<div class="placeholder"></div>`;
  let kids, bookings;
  try { [kids, bookings] = await Promise.all([readChildren(), readBookings().catch(() => [])]); } catch (e) {
    if (gen === renderGen) view.innerHTML = `<p class="error">${esc(juniorLine(e, "Couldn't load your children."))}</p>`;
    return;
  }
  if (gen !== renderGen) return;
  // Tara, 2026-12-07: "Or maybe just say 'click on your child's name to
  // register your player'" (decision 0066).
  view.innerHTML = `
    ${kids.length ? `<p class="emph" id="c-register-hint">Click on your child's name to register your player.</p>` : ""}
    ${kids.length ? `<div class="card">${kids.map((k) => `<a class="list-row" href="#/child/${esc(k.id)}" data-child="${esc(k.id)}">
        <div class="grow"><div class="emph">${esc(k.first_name)} ${esc(k.last_name)}</div>
          <div class="caption">Age ${esc(k.age)}${rowWaiverLine(k.waiver_status) ? `, ${esc(rowWaiverLine(k.waiver_status))}` : ""}</div></div>
        <span aria-hidden="true">›</span>
      </a>`).join("")}</div>`
      : `<p class="muted center">No children added yet</p>`}
    <a class="btn primary" href="#/child/new" id="c-add">Add a Child</a>
    ${familyBookings(bookings)}`;
}

// AddChildView / EditChildView: first and last name and a birthday.
async function renderChildForm(id = null, error = "", values = null) {
  S.form = true;
  const gen = renderGen;
  chrome({ title: id ? "Edit details" : "Add a Child", back: true, tab: "profile" });
  let k = values;
  if (!k && id) {
    view.innerHTML = `<div class="placeholder"></div>`;
    let kids;
    try { kids = await readChildren(); } catch (e) {
      if (gen === renderGen) view.innerHTML = `<p class="error">${esc(juniorLine(e, "Couldn't load your children."))}</p>`;
      return;
    }
    if (gen !== renderGen) return;
    k = kids.find((x) => x.id === id);
    if (!k) { view.innerHTML = `<p class="error">Couldn't find that child.</p><a class="btn quiet" href="#/children">My Children</a>`; return; }
  }
  k = k || { first_name: "", last_name: "", date_of_birth: "" };
  view.innerHTML = `<div class="stack">
      <label class="field">First Name<input type="text" id="c-first" value="${esc(k.first_name)}" autocomplete="off"></label>
      <label class="field">Last Name<input type="text" id="c-last" value="${esc(k.last_name)}" autocomplete="off"></label>
      <label class="field">Birthday<input type="date" id="c-dob" value="${esc(k.date_of_birth || "")}" max="${todayNY()}"></label>
      <p class="error" id="c-error">${esc(error)}</p>
      <button class="btn primary" id="c-save">Save</button>
      <a class="btn quiet" href="${id ? `#/child/${esc(id)}` : "#/children"}">Cancel</a>
    </div>`;
  document.getElementById("c-save").onclick = async () => {
    const v = (x) => document.getElementById(x).value.trim();
    const typed = { first_name: v("c-first"), last_name: v("c-last"), date_of_birth: v("c-dob") };
    if (!typed.first_name || !typed.last_name) { renderChildForm(id, "Add the child's first and last name.", typed); return; }
    if (!typed.date_of_birth) { renderChildForm(id, "Add the child's birthday.", typed); return; }
    const btn = document.getElementById("c-save"); btn.disabled = true; btn.textContent = "Saving…";
    const args = { p_first_name: typed.first_name, p_last_name: typed.last_name, p_date_of_birth: typed.date_of_birth };
    const { data, error: e } = id
      ? await sb.rpc("update_my_child", { p_child: id, ...args })
      : await sb.rpc("add_my_child", args);
    if (e) { renderChildForm(id, juniorLine(e, "That didn't save. Check your connection and try again."), typed); return; }
    const saved = (data || [])[0];
    go(`#/child/${saved?.id || id}`);
  };
}

// A program's colour from its name (decision 0065; the app's ProgramColor):
// Tara's programs are named for the ball, so "Orange Dot Tuesdays" is orange.
// No colour in the name (the Elites, camps) is navy.
function programColor(name) {
  const words = new Set(String(name).toLowerCase().split(/[^a-z]+/));
  for (const c of ["red", "orange", "yellow", "green"]) if (words.has(c)) return c;
  return "plain";
}

// ChildView: the child, their waiver, their sessions and the programs.
// Programs: only those inside the child's ages, or that the child is already
// in (junior_programs_for_child, decision 0065).
// `flash` is one session card's line after an action: { session, notice }.
async function renderChild(id, error = "", flash = null) {
  const gen = renderGen;
  chrome({ title: "My Children", back: true, tab: "profile" });
  view.innerHTML = `<div class="placeholder"></div><div class="placeholder"></div>`;
  let kids, programs, approvals, sessions, bookings, days;
  try {
    const [k, g, a, s, b, j] = await Promise.all([
      readChildren(), sb.rpc("junior_programs_for_child", { p_child: id }), sb.rpc("my_program_approvals"),
      sb.rpc("junior_sessions_for_child", { p_child: id }), readBookings(),
      sb.rpc("junior_clinics_for_child", { p_child: id }),
      // Leniently: without it there is just no Text Tara button.
      sb.rpc("tara_text_phone").then((r) => { taraPhone = r.error ? null : r.data; })]);
    if (j.error && !says(raw(j.error), "not_your_child")) throw j.error;
    days = j.data || [];
    // Before 20261207000001 is live the function does not exist (PGRST202):
    // the full list stands in, so the deploy order cannot break this page.
    let g2 = g;
    if (g.error?.code === "PGRST202") g2 = await sb.rpc("list_junior_programs");
    if (g2.error && !says(raw(g2.error), "not_your_child")) throw g2.error;
    if (a.error) throw a.error;
    // A child who is not this account's never gets this far (not_your_child
    // is "Couldn't find that child." below).
    if (s.error && !says(raw(s.error), "not_your_child")) throw s.error;
    kids = k; programs = g2.data || []; approvals = a.data || []; sessions = s.data || []; bookings = b;
  } catch (e) {
    if (gen === renderGen) view.innerHTML = `<p class="error">${esc(juniorLine(e, "Couldn't load your children."))}</p>`;
    return;
  }
  if (gen !== renderGen) return;
  const k = kids.find((x) => x.id === id);
  if (!k) { view.innerHTML = `<p class="error">Couldn't find that child.</p><a class="btn quiet" href="#/children">My Children</a>`; return; }
  const mine = Object.fromEntries(approvals.filter((r) => r.player_id === id).map((r) => [r.program_id, r.status]));
  const approvalCell = (g) => {
    if (!g.needs_approval) return "";
    const s = mine[g.id];
    if (s === "approved") return `<span class="chip in" data-approval="${esc(g.id)}">Approved</span>`;
    if (s === "requested") return `<span class="chip pool" data-approval="${esc(g.id)}">Approval requested</span>`;
    if (s === "declined") return `<span class="chip canc" data-approval="${esc(g.id)}">Declined</span>`;
    return "";
  };
  // The button goes under the program's name, full width: beside it, at
  // phone width, it squeezed "Junior Elite" to two letters a line.
  const requestButton = (g) => g.needs_approval && !mine[g.id]
    ? `<div data-ask="${esc(g.id)}" class="stack" style="margin-top:8px" hidden>
         <label class="caption" for="note-${esc(g.id)}">Tell ${CLUB.coach} about ${esc(k.first_name)}'s tennis background.</label>
         <textarea id="note-${esc(g.id)}" rows="4" maxlength="1000" data-ask-note="${esc(g.id)}"></textarea>
         <button class="btn primary" style="min-height:44px" data-ask-send="${esc(g.id)}" disabled>Send</button>
       </div>
       <button class="btn secondary" style="min-height:44px;margin-top:8px;width:100%" data-request="${esc(g.id)}">Request Approval</button>`
    : "";
  const waiver = k.waiver_status === "signed"
    ? `<span class="chip in" id="c-waiver">Signed</span>`
    : k.waiver_status === "needed"
      ? `<div class="stack"><span class="muted" id="c-waiver">Not signed yet</span><a class="btn primary" href="#/child-waiver/${esc(id)}" id="c-sign">Sign the waiver</a></div>`
      : `<span class="muted" id="c-waiver">The waiver isn't available yet.</span>`;
  view.innerHTML = `
    <h2 class="display">${esc(k.first_name)} ${esc(k.last_name)}</h2>
    <div class="card stack" style="gap:12px">
      <div><div class="caption">Birthday</div><div>${esc(birthday(k.date_of_birth))}</div></div>
      <div><div class="caption">Age</div><div>${esc(k.age)}</div></div>
    </div>
    <p class="section">Waiver</p>
    <div class="card">${waiver}</div>
    <p class="section">Sessions</p>
    ${sessions.length ? sessions.map((s) => sessionCard(s, k, bookings, flash?.session === s.session_id ? flash.notice : "")).join("")
      : `<p class="muted">No sessions yet</p>`}
    ${days.length ? `<p class="section">Clinics</p>${days.map((c) => juniorClinicCard(c, flash?.jclinic === c.clinic_id ? flash.notice : "")).join("")}` : ""}
    <p class="section">Programs</p>
    <div class="card">${programs.length ? programs.map((g) => `<div class="list-row" data-program="${esc(g.id)}">
        <div class="grow"><div class="band ${programColor(g.name)}">${esc(g.name)}</div>
          ${g.age_guidance ? `<div class="ages">${esc(g.age_guidance)}</div>` : ""}
          ${g.description ? `<details class="program-details"><summary aria-label="Details">?</summary><div class="muted" style="white-space:pre-wrap">${esc(g.description)}</div></details>` : ""}
          ${requestButton(g)}</div>
        ${approvalCell(g)}
      </div>`).join("") : `<p class="muted">No programs yet</p>`}</div>
    <p class="error" id="c-error">${esc(error)}</p>
    <div class="stack" style="margin-top:12px">
      <a class="btn quiet" href="#/child-edit/${esc(id)}" id="c-edit">Edit details</a>
    </div>
    <div class="center" style="margin-top:20px">
      <button class="link danger" id="c-remove">Remove ${esc(k.first_name)}</button>
    </div>`;
  // Request Approval opens a note for Tara (decision 0066, her words: "a box
  // for parent to write message - about the child's background"); Send waits
  // for one.
  for (const b of view.querySelectorAll("[data-request]")) b.onclick = () => {
    const box = view.querySelector(`[data-ask="${b.dataset.request}"]`);
    box.hidden = false; b.hidden = true;
    box.querySelector("textarea").focus();
  };
  for (const t of view.querySelectorAll("[data-ask-note]")) t.oninput = () => {
    view.querySelector(`[data-ask-send="${t.dataset.askNote}"]`).disabled = !t.value.trim();
  };
  for (const b of view.querySelectorAll("[data-ask-send]")) b.onclick = async () => {
    b.disabled = true;
    const note = view.querySelector(`[data-ask-note="${b.dataset.askSend}"]`).value.trim();
    const { error: e } = await sb.rpc("request_program_approval", { p_child: id, p_program: b.dataset.askSend, p_note: note });
    if (gen !== renderGen) return;
    renderChild(id, e ? juniorLine(e, "Couldn't send the request.") : "");
  };
  wireSessionCards(id, k, sessions, bookings, gen);
  wireJuniorClinics(id, k, days, gen);
  document.getElementById("c-remove").onclick = async () => {
    const ok = await confirmDialog(`Remove ${k.first_name} from your account?`, "Remove", "Keep");
    if (!ok) return;
    const { error: e } = await sb.rpc("remove_my_child", { p_child: id });
    if (e) { renderChild(id, juniorLine(e, "Couldn't remove this child.")); return; }
    go("#/children");
  };
}

// ChildWaiverView: the parent/guardian waiver, signed by the parent for one
// child (accept_child_waiver). The adult waiver's mechanism (decision 0013):
// a checkbox, the signer's full legal name, the time recorded by the server.
async function renderChildWaiver(id, error = "") {
  S.form = true;
  const gen = renderGen;
  chrome({ title: "Waiver", back: true, tab: "profile" });
  view.innerHTML = `<div class="placeholder"></div><div class="placeholder"></div>`;
  let kids, w;
  try {
    const [k, r] = await Promise.all([readChildren(), sb.rpc("current_junior_waiver")]);
    if (r.error) throw r.error;
    kids = k; w = (r.data || [])[0];
  } catch (e) {
    if (gen === renderGen) view.innerHTML = `<p class="error">${esc(juniorLine(e, "Couldn't load the waiver."))}</p>`;
    return;
  }
  if (gen !== renderGen) return;
  const k = kids.find((x) => x.id === id);
  if (!k) { view.innerHTML = `<p class="error">Couldn't find that child.</p><a class="btn quiet" href="#/children">My Children</a>`; return; }
  if (!w) { view.innerHTML = `<p class="muted" id="cw-none">The waiver isn't available yet.</p><a class="btn quiet" href="#/child/${esc(id)}">Back</a>`; return; }
  if (k.waiver_status === "signed") { go(`#/child/${id}`); return; }
  view.innerHTML = `
    <div class="waiver">
      <h2 class="display" style="font-size:1.5rem">${esc(w.title)}</h2>
      <p class="muted">${esc(w.organizer)}</p>
      <p id="cw-participant"><strong>Participant</strong> ${esc(k.first_name)} ${esc(k.last_name)}</p>
      ${waiverParagraphs(w.body)}
    </div>
    <div class="card stack">
      <label class="check"><input type="checkbox" id="cw-agree"><span>I confirm that I am this child’s parent or legal guardian, that I have read and agree to this form, and that I intend my typed name and selection of Sign agreement to serve as my electronic signature.</span></label>
      <label class="field">Your full legal name<input type="text" id="cw-name" autocomplete="name" placeholder="First and last name"></label>
      <p class="error" id="cw-error">${esc(error)}</p>
      <button class="btn primary" id="cw-sign" disabled>Sign agreement</button>
    </div>`;
  const name = () => document.getElementById("cw-name").value.trim();
  const check = () => {
    document.getElementById("cw-sign").disabled =
      !(document.getElementById("cw-agree").checked && name().length >= 3 && name().includes(" "));
  };
  document.getElementById("cw-agree").onchange = check;
  document.getElementById("cw-name").oninput = check;
  document.getElementById("cw-sign").onclick = async () => {
    const btn = document.getElementById("cw-sign"), line = document.getElementById("cw-error");
    btn.disabled = true; btn.innerHTML = `<span class="spinner"></span>`; line.textContent = "";
    const { error: e } = await sb.rpc("accept_child_waiver",
      { p_child: id, p_version: w.version, p_legal_name: name(), p_app_version: "web" });
    if (!e) { go(`#/child/${id}`); return; }
    const words = juniorLine(e, "Couldn't save your signature.");
    // New words to read: only this one redraws the page.
    if (says(raw(e), "waiver_version_stale")) { renderChildWaiver(id, words); return; }
    line.textContent = words; btn.disabled = false; btn.textContent = "Sign agreement";
  };
}

// ---------------------------------------------------- juniors sessions ----
//
// Juniors phase 2 (decision 0063, spec 02): a child's school-year sessions,
// Register for Session, Request Drop-In, Can't Attend and the family's
// bookings. Reads: junior_sessions_for_child (this child's price and
// opening, never a cap or a count: hard rule 1) and my_junior_bookings.
// Writes: junior_sign_up, junior_cancel_signup (only while it waits for Tara,
// decision 0073), junior_request_dropins, junior_cancel_dropin and
// junior_cant_attend. The server decides every one; this page only shows.
// "Register for Session", "Request Drop-In" and "Can't Attend" are Tara's
// labels (spec of 2026-11-07); the space line is her 2026-12-01 text. "Drop
// In" (decision 0070) is John's of 2026-12-13. Every other word is chrome
// awaiting John (docs/copy-review.md).

const WEEKDAYS = ["Sundays", "Mondays", "Tuesdays", "Wednesdays", "Thursdays", "Fridays", "Saturdays"];
// A class date (date) and a class time (time, no zone) are New York's wall
// clock as stored: written as they are, so no laptop zone can move them.
const ymdWords = (ymd, opts) => {
  const [y, m, d] = String(ymd).split("-").map(Number);
  return new Intl.DateTimeFormat("en-US", { timeZone: "UTC", ...opts }).format(new Date(Date.UTC(y, m - 1, d)));
};
const classDay = (ymd) => ymdWords(ymd, { weekday: "short", month: "short", day: "numeric" });
const classMonthDay = (ymd) => ymdWords(ymd, { month: "short", day: "numeric" });

// Text Tara for Faster Approval (Tara's spec of 2026-11-07, section 02; the
// button and the text John approved 2026-12-11, B1): the parent's own texting
// app opens with the text written, and the parent presses Send. It confirms
// nothing. Shown while a date is still asking and Tara has set her number.
let taraPhone = null;
const shortDay = (ymd) => classDay(ymd).replace(",", "");
function textTaraBody(child, program, dates, startTime) {
  const days = [...dates].sort().map(shortDay);
  const joined = days.length < 2 ? (days[0] || "") : `${days.slice(0, -1).join(", ")} and ${days[days.length - 1]}`;
  return `Hi ${CLUB.coach}, I asked for ${child} to drop in to ${program} on ${joined} at ${wallTime(startTime).replace(/\s/g, " ")}.`;
}
function textTaraHref(phone, body) {
  const d = String(phone || "").replace(/\D/g, "");
  const to = d.length === 10 ? `+1${d}` : d.length === 11 && d[0] === "1" ? `+${d}` : "";
  // iPhone reads "&body=", Android "?body=" (each platform's documented form).
  const sep = /Android/i.test(navigator.userAgent) ? "?" : "&";
  return to ? `sms:${to}${sep}body=${encodeURIComponent(body)}` : "";
}
const wallTime = (hms) => {
  const [h, mi] = String(hms).split(":").map(Number);
  return new Intl.DateTimeFormat("en-US", { timeZone: "UTC", hour: "numeric", minute: "2-digit" })
    .format(new Date(Date.UTC(2000, 0, 1, h, mi)));
};
// Has a class started, on New York's clock? Display only: the server refuses
// a late Can't Attend, drop-in or cancel itself (class_started).
const nyWallNow = () => new Date().toLocaleString("sv-SE", { timeZone: TZ, hour12: false }).replace(" ", "T");
const classStarted = (ymd, hms) => `${ymd}T${String(hms).slice(0, 8)}` <= nyWallNow();

// A drop-in's state, always with its word (never colour alone).
const DROPIN = {
  requested: { label: "Requested", cls: "pool" },
  approved: { label: "Approved", cls: "in" },
  declined: { label: "Declined", cls: "canc" },
  canceled: { label: "Canceled", cls: "canc" },
};
const dropinChip = (status) => DROPIN[status] ? `<span class="chip ${DROPIN[status].cls}">${DROPIN[status].label}</span>` : "";

async function readBookings() {
  const { data, error } = await sb.rpc("my_junior_bookings");
  if (error) throw error;
  return data || [];
}

// The sessions functions' refusals in words. One `return` each, so the copy
// gate reads every line. `reopens` sends the parent where the fix is.
function sessionOutcome(e) {
  const m = raw(e);
  if (says(m, "card_required")) return { notice: "Add a card on your Profile to register.", reopens: "card" };
  if (says(m, "card_declined")) return { notice: declineLine(e?.hint), reopens: "card" };
  if (says(m, "junior_waiver_required")) return { notice: "Sign the waiver first.", reopens: "waiver" };
  if (says(m, "junior_waiver_not_available")) return { notice: "The waiver isn't available yet." };
  if (says(m, "session_full")) return { notice: "That session is full now." };
  if (says(m, "program_approval_required")) return { notice: `Ask ${CLUB.coach} for approval first.` };
  if (says(m, "age_out_of_range")) return { notice: "That's outside this program's ages." };
  if (says(m, "registration_not_open")) return { notice: "Registration isn't open yet." };
  if (says(m, "dropin_only")) return { notice: "This session is drop-in only." };
  if (says(m, "session_over")) return { notice: "Registration has closed for this session." };
  if (says(m, "session_canceled")) return { notice: "This session has been canceled." };
  if (says(m, "class_started")) return { notice: "That class has already started." };
  if (says(m, "dropin_declined")) return { notice: `${CLUB.coach} declined one of those dates.` };
  if (says(m, "already_signed_up")) return { notice: "" };
  if (says(m, "session_not_found") || says(m, "not_a_class_date") || says(m, "dropin_not_open") || says(m, "dropin_not_open_yet") || says(m, "not_signed_up")
      || says(m, "signup_not_open") || says(m, "signup_declined"))
    return { notice: "That just changed. Here's the latest." };
  return { notice: juniorLine(e, "That didn't save. Check your connection and try again.") };
}

// One drop-in row per date: a live one (asked for or approved) if there is
// one, else Declined, else Canceled. A date canceled and asked for again has
// two rows in my_junior_bookings; the live one is the one that matters.
function dropinsByDate(rows) {
  const rank = { requested: 0, approved: 0, declined: 1, canceled: 2 };
  const best = new Map();
  for (const r of rows) {
    const had = best.get(r.class_date);
    if (!had || rank[r.status] < rank[had.status]) best.set(r.class_date, r);
  }
  return [...best.values()].sort((a, b) => a.class_date.localeCompare(b.class_date));
}

function textTara(s, k, drops) {
  // Only a date whose class has not started: a request is open until then
  // (spec 02), and Tara's queue hides it after.
  const asking = drops.filter((x) => x.status === "requested" && !classStarted(x.class_date, s.start_time)).map((x) => x.class_date);
  const href = asking.length ? textTaraHref(taraPhone, textTaraBody(k.first_name, s.program_name, asking, s.start_time)) : "";
  return href ? `<a class="btn secondary" href="${esc(href)}" data-text-tara="${esc(s.session_id)}">Text ${CLUB.coach} for Faster Approval</a>` : "";
}

// The child's sessions whose drop-in days were opened, kept through a redraw.
const shownDays = new Set();

// One session on the child's page: when, the child's two prices, and the one
// thing the parent can do. Nothing here is a cap, a count or another child.
function sessionCard(s, k, bookings, notice) {
  const sid = esc(s.session_id);
  const signedUp = s.my_signup_status === "in";
  const mine = bookings.filter((b) => b.child_id === k.id && b.session_id === s.session_id);
  const signup = mine.find((b) => b.kind === "session" && b.id === s.my_signup_id);
  const drops = dropinsByDate(mine.filter((b) => b.kind === "dropin"));
  const dates = s.class_dates || [];
  const lastStarted = classStarted(s.last_date, s.start_time);

  let action;
  if (signedUp) {
    const reported = signup?.cant_attend || [];
    const ahead = dates.filter((d) => !classStarted(d, s.start_time) && !reported.includes(d));
    action = `<div>${chip("in")}</div>
      ${reported.map((d) => `<div class="caption" data-cant="${esc(d)}">Can't Attend: ${esc(classDay(d))}</div>`).join("")}
      ${ahead.length ? `<label class="field">Date<select data-cant-date="${sid}">${ahead.map((d) =>
        `<option value="${esc(d)}">${esc(classDay(d))}</option>`).join("")}</select></label>
        <button class="btn quiet" data-cant-attend="${sid}">Can't Attend</button>` : ""}`;
  } else if (s.my_signup_status === "requested") {
    // Signed up, and Tara has not answered (decision 0073). Her line, and the
    // parent may still take it back.
    action = `<p style="margin:0" data-signup-waiting="${sid}">${CLUB.coach} will confirm your spot in the clinic momentarily.</p>
      <button class="link danger" data-cancel-signup="${esc(s.my_signup_id)}">Cancel</button>`;
  } else if (s.my_signup_status === "declined")
    action = `<p style="margin:0" data-signup-declined="${sid}">${esc(k.first_name)}'s spot in ${esc(s.program_name)} wasn't approved.</p>`;
  else if (!s.signup_open) action = `<p class="muted" style="margin:0">Drop-in only</p>`;
  else if (s.signup_opens_at && now() < t(s.signup_opens_at))
    action = `<p class="muted" style="margin:0">Registration opens ${esc(opensAt(s.signup_opens_at))}</p>`;
  else if (lastStarted) action = `<p class="muted" style="margin:0">Registration has closed for this session.</p>`;
  else if (s.needs_approval && s.approval_status !== "approved") action = `<p class="muted" style="margin:0">Ask ${CLUB.coach} for approval first.</p>`;
  else action = `<button class="btn primary" data-register="${sid}">Register for Session</button>`;

  // Request Drop-In: any session, full or not, until a class starts. A child
  // signed up for the whole session does not also drop in (decision 0063 §3).
  // A program that needs no approval says Drop In: a date with space is
  // approved when asked (decision 0070). "Tara will confirm each date." shows
  // where she still confirms: a program that needs approval, or a date of
  // this child's here that waits for her (a full day).
  // While the session can be registered for, its days wait behind that button
  // (Tara, 2026-12-28: "confusion with people clicking on the days under
  // drop-in and not registering for the clinic").
  let dropins = "";
  const hideDays = action.includes("data-register") && !shownDays.has(k.id + s.session_id);
  const dropinWords = s.needs_approval ? "Request Drop-In" : "Drop In";
  if (!signedUp) {
    const taken = new Set(drops.filter((x) => x.status !== "canceled").map((x) => x.class_date));
    const pickable = dates.filter((d) => !classStarted(d, s.start_time) && !taken.has(d));
    const rows = drops.map((x) => `<div class="list-row" data-dropin-row="${esc(x.class_date)}">
        <div class="grow">${esc(classDay(x.class_date))}</div>${dropinChip(x.status)}
        ${["requested", "approved"].includes(x.status) && !classStarted(x.class_date, s.start_time)
          ? `<button class="link danger" data-cancel-dropin="${esc(x.id)}" data-date="${esc(x.class_date)}">Cancel</button>` : ""}
      </div>`).join("");
    // Before a week's drop-ins open (decision 0072, Tara's words): the server
    // says so, because the closed dates are not in class_dates.
    const later = s.dropins_open_later === true;
    if (pickable.length || rows || later) dropins = `<div class="stack" style="gap:8px;margin-top:16px" data-dropins="${sid}">
        ${later ? `<p style="margin:0" data-dropins-later>Drop-ins open Thursday at 8 AM for members and Friday at noon for everyone else.</p>` : ""}
        ${pickable.length || rows ? `<p style="margin:0">Drop-ins are only when there is space.</p>` : ""}
        ${!pickable.length && !rows ? "" : s.needs_approval || drops.some((x) => x.status === "requested")
          ? `<p class="caption" style="margin:0" data-dropin-confirm>${CLUB.coach} will confirm each date.</p>` : ""}
        ${pickable.length && hideDays ? `<button type="button" class="btn secondary" data-show-dropins="${sid}">${dropinWords}</button>` : ""}
        ${pickable.length ? `<div class="stack" style="gap:8px" data-dropin-days ${hideDays ? "hidden" : ""}><div class="pills">${pickable.map((d) =>
          `<button type="button" class="pill" data-dropin-date="${esc(d)}" aria-pressed="false">${esc(classDay(d))}</button>`).join("")}</div>
          <button class="btn secondary" data-request-dropins="${sid}" disabled>${dropinWords}</button></div>` : ""}
        ${rows ? `<div>${rows}</div>` : ""}
        ${textTara(s, k, drops)}
      </div>`;
  }

  const days = (s.days_off || []).map(classMonthDay).join(", ");
  return `<div class="card" data-session="${sid}">
      <div class="title">${esc(s.program_name)}</div>
      ${s.title && s.title !== s.program_name ? `<div class="caption">${esc(s.title)}</div>` : ""}
      <div class="line">${icon("calendar")}<span>${esc(WEEKDAYS[s.weekday] || "")}, ${esc(classMonthDay(s.first_date))} to ${esc(classMonthDay(s.last_date))}</span></div>
      <div class="line">${icon("clock")}<span>${esc(wallTime(s.start_time))} – ${esc(wallTime(s.end_time))}</span></div>
      ${days ? `<div class="caption" style="margin-top:6px">Days off: ${esc(days)}</div>` : ""}
      <div class="line">${icon("ball")}<span>Session: ${esc(price(s.price_cents))}, Drop-in: ${esc(price(s.dropin_price_cents))}</span></div>
      ${notice ? `<p class="notice">${esc(notice)}</p>` : ""}
      <div class="stack" style="gap:8px;margin-top:14px">${action}</div>
      ${dropins}
    </div>`;
}

// The buttons on every session card of one child's page.
function wireSessionCards(id, k, sessions, bookings, gen) {
  const run = async (sid, work) => {
    for (const b of view.querySelectorAll("button")) b.disabled = true;
    const { error } = await work();
    if (gen !== renderGen) return;          // the parent moved on meanwhile
    if (!error) { await renderChild(id); return; }
    const out = sessionOutcome(error);
    if (out.reopens === "card") { await refreshAccount(); renderCardStep(null, out.notice, `#/child/${id}`, true); return; }
    if (out.reopens === "waiver") { go(`#/child-waiver/${id}`); return; }
    await renderChild(id, "", { session: sid, notice: out.notice });
  };
  const byId = (sid) => sessions.find((s) => s.session_id === sid);

  for (const b of view.querySelectorAll("[data-register]")) b.onclick = async () => {
    const s = byId(b.dataset.register);
    if (!(await confirmDialog(`Register ${k.first_name} for ${s.program_name}?`, "Register for Session", "Cancel"))) return;
    run(s.session_id, () => sb.rpc("junior_sign_up", { p_session: s.session_id, p_child: id }));
  };

  for (const b of view.querySelectorAll("[data-cancel-signup]")) b.onclick = async () => {
    const s = byId(b.closest("[data-session]").dataset.session);
    if (!(await confirmDialog(`Cancel ${k.first_name}'s sign-up for ${s.program_name}?`, "Yes, cancel", "Keep it"))) return;
    run(s.session_id, () => sb.rpc("junior_cancel_signup", { p_signup: b.dataset.cancelSignup }));
  };

  for (const box of view.querySelectorAll("[data-dropins]")) {
    const ask = box.querySelector("[data-request-dropins]"), reveal = box.querySelector("[data-show-dropins]");
    if (reveal) reveal.onclick = () => {
      shownDays.add(id + box.dataset.dropins);
      box.querySelector("[data-dropin-days]").hidden = false;
      reveal.remove();
      box.querySelector("[data-dropin-date]")?.focus();   // the button that had it is gone
    };
    const picked = () => [...box.querySelectorAll("[data-dropin-date][aria-pressed=true]")].map((p) => p.dataset.dropinDate);
    for (const p of box.querySelectorAll("[data-dropin-date]")) p.onclick = () => {
      p.setAttribute("aria-pressed", String(p.getAttribute("aria-pressed") !== "true"));
      ask.disabled = picked().length === 0;
    };
    if (ask) ask.onclick = () => {
      const dates = picked();
      if (!dates.length) return;
      run(box.dataset.dropins, () => sb.rpc("junior_request_dropins",
        { p_session: box.dataset.dropins, p_child: id, p_dates: dates }));
    };
  }

  for (const b of view.querySelectorAll("[data-cancel-dropin]")) b.onclick = async () => {
    const sid = b.closest("[data-session]").dataset.session;
    if (!(await confirmDialog(`Cancel the drop-in on ${classDay(b.dataset.date)}?`, "Yes, cancel", "Keep it"))) return;
    run(sid, () => sb.rpc("junior_cancel_dropin", { p_dropin: b.dataset.cancelDropin }));
  };

  for (const b of view.querySelectorAll("[data-cant-attend]")) b.onclick = async () => {
    const sid = b.dataset.cantAttend;
    const date = view.querySelector(`[data-cant-date="${CSS.escape(sid)}"]`).value;
    const signup = byId(sid).my_signup_id;
    if (!(await confirmDialog(`${k.first_name} can't attend ${classDay(date)}?`, "Can't Attend", "Cancel"))) return;
    run(sid, () => sb.rpc("junior_cant_attend", { p_signup: signup, p_date: date }));
  };
}

// ------------------------------------------------- juniors clinics ----
//
// Elite days and any other juniors clinic tied to a program (decision 0063
// §5, launch checklist J8): registered like an adult clinic, for one child.
// Read: junior_clinics_for_child (this child's price, opening and own
// registration; never a cap, a count or another child: hard rule 1).
// Writes: register_for_clinic, respond_to_invitation, leave_pool and
// cancel_registration, with the child as the player. The server decides.

function juniorClinicCard(c, notice) {
  const cid = esc(c.clinic_id);
  const st = c.registration_status;
  const live = st && st !== "canceled";
  const canceled = c.clinic_status === "canceled";
  const started = now() >= t(c.starts_at);
  let action = "";
  if (canceled || started) action = "";
  else if (st === "in") action = `<button class="btn danger" data-jc-cancel="${cid}">Cancel Registration</button>`;
  else if (st === "pool") action = `<button class="btn danger" data-jc-leave="${cid}">Leave Waitlist</button>`;
  else if (st === "response_needed") action = `<div class="two">
      <button class="btn primary" data-jc-accept="${cid}">Accept</button>
      <button class="btn secondary" data-jc-decline="${cid}">Decline</button></div>`;
  else if (c.needs_approval && c.approval_status !== "approved") action = `<p class="muted" style="margin:0">Ask ${CLUB.coach} for approval first.</p>`;
  else if (c.opens_at && now() < t(c.opens_at)) action = `<p class="muted" style="margin:0">Registration opens ${esc(opensAt(c.opens_at))}</p>`;
  else if (c.closes_at && now() >= t(c.closes_at)) action = `<p class="muted" style="margin:0">Registration has closed for this clinic.</p>`;
  else action = `<button class="btn primary" data-jc-register="${cid}">Register</button>`;
  return `<div class="card" data-jclinic="${cid}">
      <div class="band ${programColor(c.program_name)}">${esc(c.program_name)}</div>
      <div class="title" style="margin-top:6px">${esc(c.name)}</div>
      ${canceled ? chip("canceled") : live ? chip(st) : ""}
      <div class="line">${icon("calendar")}<span>${esc(dayFull(c.starts_at))}</span></div>
      <div class="line">${icon("clock")}<span>${esc(time(c.starts_at))} – ${esc(time(c.ends_at))}</span></div>
      ${c.price_cents != null ? `<div class="line">${icon("ball")}<span>${esc(durationLine(c))}, ${esc(price(c.price_cents))}</span></div>` : ""}
      ${c.description ? `<p class="muted" style="margin:8px 0 0;white-space:pre-wrap">${esc(c.description)}</p>` : ""}
      ${notice ? `<p class="notice">${esc(notice)}</p>` : ""}
      <div class="stack" style="gap:8px;margin-top:14px">${action}</div>
    </div>`;
}

// A juniors refusal in the juniors words; anything else as an adult clinic's.
function juniorClinicOutcome(e) {
  const m = raw(e);
  if (["card_required", "card_declined", "junior_waiver_required", "junior_waiver_not_available", "program_approval_required", "age_out_of_range"].some((x) => says(m, x))) return sessionOutcome(e);
  return actionOutcome(e);
}

function wireJuniorClinics(id, k, days, gen) {
  const byId = (cid) => days.find((c) => c.clinic_id === cid);
  const run = async (cid, work) => {
    for (const b of view.querySelectorAll("button")) b.disabled = true;
    const { error } = await work();
    if (gen !== renderGen) return;
    if (!error) { await renderChild(id); return; }
    const out = juniorClinicOutcome(error);
    if (out.reopens === "card") { await refreshAccount(); renderCardStep(null, out.notice, `#/child/${id}`, true); return; }
    if (out.reopens === "waiver") { go(`#/child-waiver/${id}`); return; }
    await renderChild(id, "", { jclinic: cid, notice: out.notice || "" });
  };
  const each = (attr, fn) => { for (const b of view.querySelectorAll(`[${attr}]`)) b.onclick = () => fn(byId(b.getAttribute(attr))); };
  each("data-jc-register", (c) => run(c.clinic_id, () =>
    sb.rpc("register_for_clinic", { p_clinic: c.clinic_id, p_player: id, p_note: null }).single()));
  each("data-jc-accept", (c) => run(c.clinic_id, () => sb.rpc("respond_to_invitation", { p_registration: c.registration_id, p_accept: true })));
  each("data-jc-decline", (c) => run(c.clinic_id, () => sb.rpc("respond_to_invitation", { p_registration: c.registration_id, p_accept: false })));
  each("data-jc-leave", async (c) => {
    if (await confirmDialog("Leave Waitlist", "Yes, leave the waitlist", "Keep my spot"))
      run(c.clinic_id, () => sb.rpc("leave_pool", { p_registration: c.registration_id }));
  });
  // The adult cancel's rule and Tara's sentence (decision 0013): inside the
  // cutoff the full fee applies, and the parent is told before, never after.
  each("data-jc-cancel", async (c) => {
    const { data: cutoff, error } = await sb.rpc("cancel_cutoff_hours");
    if (error) { run(c.clinic_id, () => ({ error })); return; }
    const inside = () => t(c.starts_at) - now() < cutoff * 3600 * 1000;
    if (!inside() && !(await confirmDialog("Cancel Registration", "Yes, cancel my spot", "Keep my spot"))) return;
    // The clock again after that yes: late now means the fee's own question.
    if (inside() && !(await confirmDialog(`This cancellation is within ${cutoff} hours of clinic and the full clinic fee will apply.`, "Cancel my spot", "Keep my spot"))) return;
    run(c.clinic_id, () => sb.rpc("cancel_registration", { p_registration: c.registration_id, p_note: null }));
  });
}

// The family's bookings, on Home (Tara, 2026-12-28) and My Children: each child's sessions and each
// drop-in still to come. Nothing about anyone else's.
function familyBookings(rows, title = "Bookings") {
  // A session is over once its last class has started, as a drop-in is.
  const items = rows.filter((b) => (b.kind === "session" && ["requested", "in"].includes(b.status) && !(b.last_date && classStarted(b.last_date, b.start_time))) ||
    (b.kind === "dropin" && ["requested", "approved"].includes(b.status) && !classStarted(b.class_date, b.start_time)));
  if (!items.length) return "";
  return `<p class="section">${title}</p><div class="card">${items.map((b) => {
    const oneDay = b.first_date && b.first_date === b.last_date;
    const when = b.kind === "session" && !oneDay
      ? `${WEEKDAYS[b.weekday] || ""} at ${wallTime(b.start_time)}`
      : `${classDay(b.class_date || b.first_date)} at ${wallTime(b.start_time)}`;
    const attr = b.kind === "session" ? `data-booking-session="${esc(b.session_id)}"` : `data-booking-dropin="${esc(b.id)}"`;
    return `<a class="list-row" href="#/child/${esc(b.child_id)}" ${attr}>
        <div class="grow"><div class="emph">${esc(b.child_first_name)}, ${esc(b.program_name)}</div>
          <div class="caption">${esc(when)}</div>
          ${b.kind === "session" && b.status === "requested" ? `<div class="caption">${CLUB.coach} will confirm your spot in the clinic momentarily.</div>` : ""}</div>
        ${b.kind !== "session" ? dropinChip(b.status) : b.status === "in" ? chip("in") : ""}
      </a>`;
  }).join("")}</div>`;
}

// --------------------------------------------------------------- router ----

async function route() {
  // Half way through sign-up there is nowhere to go yet.
  if (S.phase !== "signedIn") return;
  S.form = false;
  renderGen++;
  if (waiverWallDue()) { renderWaiver(); return; }
  if (genderNeeded()) { renderGenderQuestion(); return; }
  const [, page, arg] = (location.hash || "#/home").split("/");
  window.scrollTo(0, 0);
  if (!CLUB.features.juniors && /^child/.test(page)) { go("#/profile"); return; }
  switch (page) {
    case "clinics": return renderClinics();
    case "clinic": return renderClinic(arg);
    case "profile": return renderProfile();
    case "my-clinics": return renderMyClinics();
    case "notifications": return renderNotifications();
    case "edit": return S.player ? renderEdit() : renderProfile();
    case "children": return renderChildren();
    case "child": return arg === "new" ? renderChildForm() : renderChild(arg);
    case "child-edit": return renderChildForm(arg);
    case "child-waiver": return renderChildWaiver(arg);
    case "card-saved": {
      // Back from the bank's check. Stripe says in the address whether it
      // passed; read once, so a reload does not say it again.
      const failed = new URLSearchParams(location.search).get("redirect_status") === "failed";
      history.replaceState(null, "", `${location.pathname}#/profile`);
      S.form = true;
      chrome({ title: "Add a card", back: true });
      view.innerHTML = `<div id="card-area"></div>`;
      mountCardOnFile(document.getElementById("card-area"), !failed);
      if (failed) document.getElementById("c-note").textContent = "That didn't work.";
      return;
    }
    default: return renderHome();
  }
}
// A newer site is live: this move loads it, at the address just picked.
window.addEventListener("hashchange", () => { if (!toNewVersion()) route(); });
// Coming back to the tab shows what changed meanwhile (reloadOnForeground).
document.addEventListener("visibilitychange", () => {
  if (document.visibilityState === "visible" && !halfDone()) route();
});
// Something a redraw would throw away: a form, an open question, photo or box,
// a picked date, typed words.
function halfDone() {
  return S.form || !!document.querySelector("dialog[open]")
    || !!view.querySelector("#late-cancel > *, [data-ask]:not([hidden]), [data-dropin-date][aria-pressed=true]")
    || [...view.querySelectorAll("input, textarea")].some((f) => f.value !== f.defaultValue || f.checked !== f.defaultChecked);
}
const toNewVersion = keepFresh({ busy: () => halfDone() || typedWords() });

async function boot() {
  view.innerHTML = `<div class="center" style="padding:48px"><span class="spinner"></span></div>`;
  S.phase = null;
  try { S.phase = await loadProfile(); } catch (e) {
    chrome({});
    view.innerHTML = `<p class="error">${esc(failureLine(e) || "Something went wrong. Please try again.")}</p>
      <button class="btn primary" id="retry">Try again</button>`;
    document.getElementById("retry").onclick = boot;
    return;
  }
  if (S.phase === "signedOut") return renderAuth();
  if (S.phase === "needsProfile") return renderCompleteProfile();
  route();
}

if (ENV === "local") window.__fxe = { sb, S };
boot();
