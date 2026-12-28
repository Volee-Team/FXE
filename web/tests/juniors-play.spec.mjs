// Juniors phase 2 for parents on the members' site (decision 0063): a
// child's school-year sessions, Register for Session, Request Drop-In, Can't
// Attend and the family's bookings. Against a freshly reset local stack.
//
// The parents are the seeded member Dana and the seeded non-member Rob.
// Children, the junior waiver and its signature, saved cards and sessions
// are made as service_role; everything a parent does is done through the
// page. Every session here has a title starting "Spec ", so this file's
// cleanUp and juniors-sessions.spec.mjs's both remove it. Expected values
// come from the rules (decision 0063 and its migrations), worked out by hand
// below, not from reading play.js.
import { test, expect } from "@playwright/test";
import { execSync } from "node:child_process";

// Inside Red Dot's "Ages 3-6" every year the suite runs (4 or 5): the
// sessions here are Red Dot, and a child outside a program's ages does
// not see it (decision 0065).
const RED_DOT_BIRTHDAY = `${new Date().getUTCFullYear() - 5}-03-03`;

const PW = "password";
const DANA = { email: "dana@fxe.test", first: "Dana", last: "Okonkwo", account: "66666666-6666-6666-6666-666666666666" };
const ROB = { email: "rob@fxe.test", first: "Rob", account: "44444444-4444-4444-4444-444444444444" };
const TARA = { email: "tara@fxe.test" };
const WAIVER = "spec-junior-play";
// Tara's cap on the test sessions. A number no date, time or price on these
// pages contains, so finding it anywhere in the page text is a leak.
const CAP = 93;

let envCache;
function stackEnv() {
  envCache ??= Object.fromEntries(execSync("supabase status -o env", { cwd: "..", stdio: ["ignore", "pipe", "ignore"] })
    .toString().split("\n").filter(l => l.includes("="))
    .map(l => { const i = l.indexOf("="); return [l.slice(0, i), l.slice(i + 1).replace(/^"|"$/g, "")]; }));
  return envCache;
}
function service(request) {
  const env = stackEnv();
  const headers = { apikey: env.SERVICE_ROLE_KEY, Authorization: `Bearer ${env.SERVICE_ROLE_KEY}`,
                    "Content-Type": "application/json", Prefer: "return=representation" };
  const go = async (method, path, body) => {
    const res = await request.fetch(`${env.API_URL}/rest/v1/${path}`, { method, headers, data: body });
    if (!res.ok()) throw new Error(`${method} ${path}: ${res.status()} ${await res.text()}`);
    return res.status() === 204 ? null : res.json();
  };
  return {
    insert: async (table, row) => (await go("POST", table, row))[0],
    patch: (path, body) => go("PATCH", path, body),
    del: (path) => go("DELETE", path),
    get: (path) => go("GET", path),
  };
}
// Tara's own call, as her laptop makes it: signed in, through PostgREST.
async function asTara(request, fn, args) {
  const env = stackEnv();
  const tok = await request.fetch(`${env.API_URL}/auth/v1/token?grant_type=password`, {
    method: "POST", headers: { apikey: env.ANON_KEY, "Content-Type": "application/json" },
    data: { email: TARA.email, password: PW } });
  const jwt = (await tok.json()).access_token;
  const res = await request.fetch(`${env.API_URL}/rest/v1/rpc/${fn}`, {
    method: "POST", headers: { apikey: env.ANON_KEY, Authorization: `Bearer ${jwt}`, "Content-Type": "application/json" },
    data: args });
  if (!res.ok()) throw new Error(`${fn}: ${res.status()} ${await res.text()}`);
  return res.json();
}

// Dates on New York's calendar, as YYYY-MM-DD, and arithmetic on them.
const nyToday = () => new Intl.DateTimeFormat("en-CA", { timeZone: "America/New_York" }).format(new Date());
const addDays = (iso, n) => new Date(Date.parse(iso + "T12:00:00Z") + n * 86_400_000).toISOString().slice(0, 10);
const weekdayOf = (iso) => new Date(iso + "T12:00:00Z").getUTCDay();
function futureMonday() {
  let d = addDays(nyToday(), 7);
  while (weekdayOf(d) !== 1) d = addDays(d, 1);
  return d;
}
// "Mon, Jan 11": a class date is a New York calendar date, so it is written
// from the date itself and no laptop zone can move it.
const dayWords = (iso) => new Date(iso + "T12:00:00Z").toLocaleDateString("en-US",
  { timeZone: "UTC", weekday: "short", month: "short", day: "numeric" });
const monthDay = (iso) => new Date(iso + "T12:00:00Z").toLocaleDateString("en-US",
  { timeZone: "UTC", month: "short", day: "numeric" });

async function program(db, name) {
  return (await db.get(`junior_programs?name=eq.${encodeURIComponent(name)}&select=*`))[0];
}
async function publishJuniorWaiver(db) {
  const had = await db.get(`waivers?version=eq.${WAIVER}&select=version`);
  if (!had.length) await db.insert("waivers", { version: WAIVER, kind: "junior", title: "Junior Waiver For Tests",
    organizer: "FXE Tennis", body: "1  Made by juniors-play.spec.mjs\n\nNothing here is real." });
  const set = await db.get("app_settings?key=eq.junior_waiver_version&select=key");
  if (set.length) await db.patch("app_settings?key=eq.junior_waiver_version", { value: WAIVER });
  else await db.insert("app_settings", { key: "junior_waiver_version", value: WAIVER });
}
// A child on a parent's account, made the way add_my_child would leave it,
// with the junior waiver signed for it unless told otherwise.
async function child(db, parent, first, { signed = true, dob = RED_DOT_BIRTHDAY } = {}) {
  await db.patch(`accounts?id=eq.${parent.account}`, { account_type: "both" });
  const kid = await db.insert("players", { account_id: parent.account, kind: "junior", first_name: first,
    last_name: "Specfamily", date_of_birth: dob });
  if (signed) {
    await publishJuniorWaiver(db);
    await db.insert("junior_waiver_acceptances", { player_id: kid.id, account_id: parent.account, version: WAIVER,
      legal_name: "Spec Parent", email: "spec@fxe.test", child_first_name: first, child_last_name: "Specfamily",
      child_date_of_birth: dob });
  }
  return kid;
}
const giveCard = (db, parent) => db.patch(`accounts?id=eq.${parent.account}`,
  { stripe_customer_id: "cus_spec_play", card_last4: "4242", card_brand: "visa" });

// A published Red Dot session on Mondays, four weeks, the second Monday a
// day off: classes on the first, third and fourth Mondays. Open to everyone
// since last week unless told otherwise.
//   member:     $200 the session, $25 a drop-in
//   non-member: $240 the session, $30 a drop-in
async function session(db, over = {}, { dayOff = true } = {}) {
  const red = await program(db, "Red Dot");
  const first = over.first_date ?? futureMonday();
  const s = await db.insert("junior_sessions", {
    program_id: red.id, title: "Spec Winter Mondays", first_date: first, last_date: addDays(first, 21),
    start_time: "16:00", end_time: "17:00", capacity: CAP,
    member_price_cents: 20000, nonmember_price_cents: 24000,
    dropin_member_price_cents: 2500, dropin_nonmember_price_cents: 3000,
    member_opens_at: new Date(Date.now() - 7 * 86_400_000).toISOString(),
    public_opens_at: new Date(Date.now() - 6 * 86_400_000).toISOString(),
    status: "published", published_at: new Date().toISOString(), ...over });
  if (dayOff) await db.insert("junior_session_skips", { session_id: s.id, skip_date: addDays(first, 7) });
  return s;
}

// The same on Junior Elite, a program that needs Tara's approval: every
// drop-in date waits for her (decision 0070). Its ages are blank, so any
// child sees it.
async function askingSession(db, over = {}, opts = {}) {
  const je = await program(db, "Junior Elite");
  return session(db, { program_id: je.id, ...over }, opts);
}

async function cleanUp(db) {
  const ss = await db.get("junior_sessions?title=like.Spec*&select=id");
  const ids = ss.map(s => s.id).join(",");
  if (ids) {
    const sg = (await db.get(`junior_session_signups?session_id=in.(${ids})&select=id`)).map(x => x.id).join(",");
    const dr = (await db.get(`junior_dropins?session_id=in.(${ids})&select=id`)).map(x => x.id).join(",");
    if (sg) await db.del(`payments?junior_signup_id=in.(${sg})`);
    if (dr) await db.del(`payments?junior_dropin_id=in.(${dr})`);
    if (sg) await db.del(`junior_session_absences?signup_id=in.(${sg})`);
    await db.del(`junior_dropins?session_id=in.(${ids})`);
    await db.del(`junior_session_signups?session_id=in.(${ids})`);
    await db.del(`junior_session_skips?session_id=in.(${ids})`);
    await db.del(`junior_sessions?id=in.(${ids})`);
  }
  for (const parent of [DANA, ROB]) {
    const kids = await db.get(`players?account_id=eq.${parent.account}&kind=eq.junior&select=id`);
    for (const k of kids) {
      await db.del(`notifications?entity_id=eq.${k.id}`);
      await db.del(`program_approvals?player_id=eq.${k.id}`);
      await db.del(`junior_waiver_acceptances?player_id=eq.${k.id}`);
      await db.del(`players?id=eq.${k.id}`);
    }
    await db.patch(`accounts?id=eq.${parent.account}`,
      { account_type: "adult", stripe_customer_id: null, card_last4: null, card_brand: null });
  }
  await db.del("app_settings?key=eq.junior_waiver_version");
  await db.del("app_settings?key=eq.tara_text_phone");
  await db.del(`waivers?version=eq.${WAIVER}`);
}

async function signInPlay(page, who) {
  await page.goto("/play/");
  await page.getByLabel("Email").fill(who.email);
  await page.getByLabel("Password").fill(PW);
  await page.getByRole("button", { name: "Sign In" }).click();
  await expect(page.locator("h2.display")).toContainText(`, ${who.first}!`);
}
async function openChild(page, kid) {
  await page.goto(`/play/#/child/${kid.id}`);
  await expect(page.locator("h2.display")).toHaveText(`${kid.first_name} Specfamily`);
}
const card = (page, s) => page.locator(`[data-session="${s.id}"]`);

test.beforeEach(async ({ request }) => cleanUp(service(request)));
test.afterEach(async ({ request }) => cleanUp(service(request)));

test.describe("a program's ages and colour (decision 0065)", () => {
  // Tara, 2026-12-06: "Shae is 10 and can see the red dot as an option ...
  // she shouldn't see red bc of her age"; "label the orange dot ... with an
  // orange line/bar/background color behind the words ... hide description
  // ... w 'ages' being but larger".
  test("a child outside Red Dot's ages sees neither it nor its session; Orange Dot wears orange, details folded", async ({ page, request }) => {
    const db = service(request);
    const year = new Date().getUTCFullYear();
    const kid = await child(db, DANA, "Specolder", { dob: `${year - 9}-03-03` });   // 8 or 9
    const s = await session(db);
    const orangeDot = await program(db, "Orange Dot");
    await db.patch(`junior_programs?id=eq.${orangeDot.id}`, { description: "Spec orange description." });
    try {
      await signInPlay(page, DANA);
      await openChild(page, kid);
      await expect(page.locator(`[data-program]`).first()).toBeVisible();
      await expect(card(page, s)).toHaveCount(0);
      await expect(page.locator(".band", { hasText: /^Red Dot$/ })).toHaveCount(0);
      const orange = page.locator(`[data-program="${orangeDot.id}"]`);
      await expect(orange.locator(".band")).toHaveText("Orange Dot");
      await expect(orange.locator(".band")).toHaveClass(/\borange\b/);
      await expect(orange.locator(".ages")).toHaveText("Ages 6-10");
      await expect(orange.getByText("Spec orange description.")).toBeHidden();
      await orange.locator(".program-details summary").click();
      await expect(orange.getByText("Spec orange description.")).toBeVisible();
    } finally {
      await db.patch(`junior_programs?id=eq.${orangeDot.id}`, { description: orangeDot.description });
    }
  });

  test("before the server has the per-child list, the page falls back to every program", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specfallback");
    const red = await program(db, "Red Dot");
    // What PostgREST answers for a function that is not deployed yet.
    await page.route("**/rest/v1/rpc/junior_programs_for_child", route => route.fulfill({
      status: 404, contentType: "application/json",
      body: JSON.stringify({ code: "PGRST202", message: "Could not find the function", details: null, hint: null }) }));
    await signInPlay(page, DANA);
    await openChild(page, kid);
    await expect(page.locator(`[data-program="${red.id}"] .band`)).toHaveText("Red Dot");
    await expect(page.locator("#c-error")).toHaveText("");
  });

  test("the same session for a child inside the ages, with Red Dot in red", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specava");
    const s = await session(db);
    const red = await program(db, "Red Dot");
    await signInPlay(page, DANA);
    await openChild(page, kid);
    await expect(card(page, s)).toHaveCount(1);
    await expect(page.locator(`[data-program="${red.id}"] .band`)).toHaveClass(/\bred\b/);
  });
});

test.describe("a parent's sessions on the members' site", () => {
  test("a member's child sees the session at the member price, its days and days off, and never the cap", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specava");
    const s = await session(db);
    const first = s.first_date;
    await signInPlay(page, DANA);
    await openChild(page, kid);
    const c = card(page, s);
    await expect(c).toContainText("Red Dot");
    await expect(c).toContainText("Mondays");
    await expect(c).toContainText(`${monthDay(first)} to ${monthDay(addDays(first, 21))}`);
    await expect(c).toContainText("4:00 PM");
    await expect(c).toContainText("5:00 PM");
    await expect(c).toContainText(`Days off: ${monthDay(addDays(first, 7))}`);
    // Dana is a member (seed), so her child's prices are the member ones.
    await expect(c).toContainText("Session: $200");
    await expect(c).toContainText("Drop-in: $25");
    await expect(c).not.toContainText("$240");
    await expect(c).not.toContainText("$30");
    await expect(c.getByRole("button", { name: "Register for Session" })).toBeVisible();
    // Hard rule 1: no cap, no count, anywhere on the page.
    const text = await page.locator("main").innerText();
    expect(text).not.toContain(String(CAP));
    expect(text).not.toMatch(/spots?|left|capacity|registered|signed up|taking/i);
  });

  test("a non-member's child sees the non-member prices", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, ROB, "Specben");
    const s = await session(db);
    await signInPlay(page, ROB);
    await openChild(page, kid);
    await expect(card(page, s)).toContainText("Session: $240");
    await expect(card(page, s)).toContainText("Drop-in: $30");
    await expect(card(page, s)).not.toContainText("$200");
  });

  test("Register for Session signs the child up, and the page then says You're In!", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specava");
    await giveCard(db, DANA);
    const s = await session(db);
    await signInPlay(page, DANA);
    await openChild(page, kid);
    await card(page, s).getByRole("button", { name: "Register for Session" }).click();
    await page.locator("#confirm-yes").click();
    await expect(card(page, s)).toContainText("You're In!");
    await expect(card(page, s).getByRole("button", { name: "Register for Session" })).toHaveCount(0);
    const rows = await db.get(`junior_session_signups?session_id=eq.${s.id}&select=player_id,status,price_cents,source`);
    expect(rows).toEqual([{ player_id: kid.id, status: "in", price_cents: 20000, source: "parent" }]);
    // The family's bookings, on My Children.
    await page.goto("/play/#/children");
    await expect(page.locator(`[data-booking-session="${s.id}"]`)).toContainText("Specava");
    await expect(page.locator(`[data-booking-session="${s.id}"]`)).toContainText("Red Dot");
    await expect(page.locator(`[data-booking-session="${s.id}"]`)).toContainText("You're In!");
  });

  test("a full session is refused in words and nothing is saved", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specava");
    await giveCard(db, DANA);
    const other = await child(db, ROB, "Specben");
    const s = await session(db, { capacity: 1 });
    await db.insert("junior_session_signups", { session_id: s.id, player_id: other.id, account_id: ROB.account,
      status: "in", source: "parent", was_member: false, price_cents: 24000 });
    await signInPlay(page, DANA);
    await openChild(page, kid);
    // The page cannot know it is full (no count reaches it): the server says so.
    await card(page, s).getByRole("button", { name: "Register for Session" }).click();
    await page.locator("#confirm-yes").click();
    await expect(card(page, s).locator(".notice")).toHaveText("That session is full now.");
    expect(await db.get(`junior_session_signups?session_id=eq.${s.id}&player_id=eq.${kid.id}&select=id`)).toEqual([]);
    // Drop-ins are still offered: Drop In, as Red Dot needs no approval (decision 0070).
    await expect(card(page, s).getByRole("button", { name: "Drop In" })).toBeVisible();
  });

  test("a session not open yet says when it opens, in New York time, and offers no Register", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specava");
    const opens = new Date(Date.now() + 5 * 86_400_000);
    opens.setUTCHours(13, 0, 0, 0);
    const s = await session(db, { member_opens_at: opens.toISOString(),
      public_opens_at: new Date(opens.getTime() + 28 * 3_600_000).toISOString() });
    // Dana is a member: her opening is the member one.
    const words = new Intl.DateTimeFormat("en-US", { timeZone: "America/New_York", weekday: "short",
      month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }).format(opens);
    await signInPlay(page, DANA);
    await openChild(page, kid);
    await expect(card(page, s)).toContainText(`Registration opens ${words}`);
    await expect(card(page, s).getByRole("button", { name: "Register for Session" })).toHaveCount(0);
  });

  test("a drop-in only session says so and offers only drop-ins", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specava");
    const s = await session(db, { signup_open: false });
    await signInPlay(page, DANA);
    await openChild(page, kid);
    await expect(card(page, s)).toContainText("Drop-in only");
    await expect(card(page, s).getByRole("button", { name: "Register for Session" })).toHaveCount(0);
    await expect(card(page, s).getByRole("button", { name: "Drop In" })).toBeVisible();
  });
});

// Decision 0073 (Tara, 2026-12-27): "let them sign up and then allow me to
// say yes, they can come in or no, they cannot ... Tara will confirm your
// spot in the clinic momentarily."
test.describe("a program that needs Tara's approval: sign up first, she answers after", () => {
  const WAITING = "Tara will confirm your spot in the clinic momentarily.";
  const signups = (db, kid) => db.get(`junior_session_signups?player_id=eq.${kid.id}&select=id,status,price_cents&order=signed_up_at`);
  async function register(page, kid, s) {
    await card(page, s).getByRole("button", { name: "Register for Session" }).click();
    await expect(page.getByRole("dialog")).toContainText(`Register ${kid.first_name} for Junior Elite?`);
    await page.getByRole("dialog").getByRole("button", { name: "Register for Session" }).click();
  }

  test("Register shows her line on the card and in the bookings, never You're In! or Waitlist, and the parent can take it back", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specask");
    await giveCard(db, DANA);
    const s = await askingSession(db);
    await signInPlay(page, DANA);
    await openChild(page, kid);
    await register(page, kid, s);
    const c = card(page, s);
    await expect(c).toContainText(WAITING, { timeout: 15_000 });
    await expect(c).not.toContainText("You're In!");
    await expect(c.getByRole("button", { name: "Register for Session" })).toHaveCount(0);
    await expect(page.locator("body")).not.toContainText(/waitlist/i);
    await expect(page.locator("body")).not.toContainText(String(CAP));
    expect(await signups(db, kid)).toMatchObject([{ status: "requested", price_cents: 20000 }]);

    await page.goto("/play/#/children");
    const booking = page.locator(`[data-booking-session="${s.id}"]`);
    await expect(booking).toContainText("Specask, Junior Elite");
    await expect(booking).toContainText(WAITING);
    await expect(booking).not.toContainText("You're In!");

    await openChild(page, kid);
    await c.locator("[data-cancel-signup]").click();
    await expect(page.getByRole("dialog")).toContainText("Cancel Specask's sign-up for Junior Elite?");
    await page.getByRole("dialog").getByRole("button", { name: "Yes, cancel" }).click();
    await expect(c.getByRole("button", { name: "Register for Session" })).toBeVisible({ timeout: 15_000 });
    expect(await signups(db, kid)).toMatchObject([{ status: "canceled" }]);
  });

  test("her yes shows You're In!; her no says so and offers no Register", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specans");
    await giveCard(db, DANA);
    const yes = await askingSession(db), no = await askingSession(db, { title: "Spec Second", start_time: "17:00", end_time: "18:00" });
    await signInPlay(page, DANA);
    await openChild(page, kid);
    for (const s of [yes, no]) { await register(page, kid, s); await expect(card(page, s)).toContainText(WAITING, { timeout: 15_000 }); }
    const id = async (s) => (await db.get(`junior_session_signups?session_id=eq.${s.id}&select=id`))[0].id;
    await asTara(request, "admin_decide_signup", { p_signup: await id(yes), p_approve: true });
    await asTara(request, "admin_decide_signup", { p_signup: await id(no), p_approve: false });
    await page.reload();
    await expect(card(page, yes)).toContainText("You're In!");
    await expect(card(page, no)).toContainText("Specans's spot in Junior Elite wasn't approved.");
    await expect(card(page, no)).not.toContainText(WAITING);
    await expect(card(page, no).getByRole("button", { name: "Register for Session" })).toHaveCount(0);
  });

  test("Cancel after she has said yes changes nothing and shows the latest", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Speclate");
    await giveCard(db, DANA);
    const s = await askingSession(db);
    await signInPlay(page, DANA);
    await openChild(page, kid);
    await register(page, kid, s);
    await expect(card(page, s)).toContainText(WAITING, { timeout: 15_000 });
    await asTara(request, "admin_decide_signup", { p_signup: (await signups(db, kid))[0].id, p_approve: true });
    await card(page, s).locator("[data-cancel-signup]").click();
    await page.getByRole("dialog").getByRole("button", { name: "Yes, cancel" }).click();
    await expect(card(page, s)).toContainText("That just changed. Here's the latest.", { timeout: 15_000 });
    await expect(card(page, s)).toContainText("You're In!");
    expect(await signups(db, kid)).toMatchObject([{ status: "in" }]);
  });

  // Asked for the program before 2026-12-27, when that was the only way.
  for (const status of ["requested", "declined"]) test(`a child whose old program request is ${status} may register, and waits`, async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specold");
    await giveCard(db, DANA);
    const s = await askingSession(db);
    await db.insert("program_approvals", { player_id: kid.id, program_id: s.program_id, status, source: "parent",
      requested_by: DANA.account, requested_at: new Date().toISOString(), decided_at: status === "declined" ? new Date().toISOString() : null });
    await signInPlay(page, DANA);
    await openChild(page, kid);
    await register(page, kid, s);
    await expect(card(page, s)).toContainText(WAITING, { timeout: 15_000 });
    expect(await signups(db, kid)).toMatchObject([{ status: "requested" }]);
  });

  test("a child she approved before is in at once", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specpre");
    await giveCard(db, DANA);
    const s = await askingSession(db);
    await db.insert("program_approvals", { player_id: kid.id, program_id: s.program_id, status: "approved",
      source: "tara", decided_at: new Date().toISOString() });
    await signInPlay(page, DANA);
    await openChild(page, kid);
    await register(page, kid, s);
    await expect(card(page, s)).toContainText("You're In!", { timeout: 15_000 });
    expect(await signups(db, kid)).toMatchObject([{ status: "in" }]);
  });
});

test.describe("drop-ins", () => {
  // Decision 0070 (Tara, 2026-12-13): "The only players that need approval
  // is junior elite and elite. Not red dot." Red Dot needs no approval: the
  // button is Drop In, there is no "Tara will confirm each date.", and a
  // date with space (cap 93, nobody on it) is Approved at once: nothing to
  // Tara, and the parent gets her approval words as a record. Words John
  // approved 2026-12-13.
  test("Red Dot says Drop In without Tara's confirm line, and an open date is Approved at once", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specava");
    await giveCard(db, DANA);
    const s = await session(db);
    const d1 = s.first_date;
    await signInPlay(page, DANA);
    await openChild(page, kid);
    const c = card(page, s);
    await expect(c).toContainText("Drop-ins are only when there is space.");
    await expect(c).not.toContainText("Tara will confirm each date.");
    await expect(c.getByRole("button", { name: "Request Drop-In" })).toHaveCount(0);
    await c.locator("[data-show-dropins]").click();
    await c.locator(`[data-dropin-date="${d1}"]`).click();
    await c.getByRole("button", { name: "Drop In", exact: true }).click();
    await expect(c.locator(`[data-dropin-row="${d1}"]`)).toContainText("Approved");
    await expect(c).not.toContainText("Tara will confirm each date.");
    const rows = await db.get(`junior_dropins?session_id=eq.${s.id}&select=class_date,status,price_cents`);
    expect(rows).toEqual([{ class_date: d1, status: "approved", price_cents: 2500 }]);
    expect(await db.get(`notifications?entity_id=eq.${kid.id}&select=type,account_id`))
      .toEqual([{ type: "dropin_approved", account_id: DANA.account }]);
  });

  // A full Red Dot day still goes to Tara: Requested, and her confirm line
  // comes back on that card while it waits (decision 0070).
  test("a full Red Dot day under Drop In comes back Requested and shows Tara's confirm line", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specava");
    await giveCard(db, DANA);
    const other = await child(db, ROB, "Specben");
    const s = await session(db, { capacity: 1 });
    await db.insert("junior_session_signups", { session_id: s.id, player_id: other.id, account_id: ROB.account,
      status: "in", source: "parent", was_member: false, price_cents: 24000 });
    const d1 = s.first_date;
    await signInPlay(page, DANA);
    await openChild(page, kid);
    const c = card(page, s);
    await expect(c).not.toContainText("Tara will confirm each date.");
    await c.locator("[data-show-dropins]").click();
    await c.locator(`[data-dropin-date="${d1}"]`).click();
    await c.getByRole("button", { name: "Drop In", exact: true }).click();
    await expect(c.locator(`[data-dropin-row="${d1}"]`)).toContainText("Requested");
    await expect(c.locator("[data-dropin-confirm]")).toHaveText("Tara will confirm each date.");
    expect(await db.get(`junior_dropins?session_id=eq.${s.id}&player_id=eq.${kid.id}&select=status`))
      .toEqual([{ status: "requested" }]);
  });

  test("Junior Elite, which needs approval, keeps Request Drop-In and Tara's confirm line", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specava");
    const s = await askingSession(db);
    await signInPlay(page, DANA);
    await openChild(page, kid);
    const c = card(page, s);
    await expect(c).toContainText("Drop-ins are only when there is space.");
    await expect(c).toContainText("Tara will confirm each date.");
    await expect(c.getByRole("button", { name: "Request Drop-In" })).toBeVisible();
    await expect(c.getByRole("button", { name: "Drop In", exact: true })).toHaveCount(0);
  });

  test("two dates asked for show Requested; Tara approves one, the parent cancels the other", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specava");
    await giveCard(db, DANA);
    // Junior Elite needs Tara's approval: every date waits for her.
    const s = await askingSession(db);
    const d1 = s.first_date, d3 = addDays(s.first_date, 14), off = addDays(s.first_date, 7);
    await signInPlay(page, DANA);
    await openChild(page, kid);
    const c = card(page, s);
    // Tara's line (2026-12-01), beside the request, and that she confirms.
    await expect(c).toContainText("Drop-ins are only when there is space.");
    await expect(c).toContainText("Tara will confirm each date.");
    await expect(c.getByRole("button", { name: "Drop In", exact: true })).toHaveCount(0);
    // The day off is not a date to ask for.
    await expect(c.locator(`[data-dropin-date="${off}"]`)).toHaveCount(0);
    await c.locator("[data-show-dropins]").click();
    await c.locator(`[data-dropin-date="${d1}"]`).click();
    await c.locator(`[data-dropin-date="${d3}"]`).click();
    await c.getByRole("button", { name: "Request Drop-In" }).click();
    await expect(c.locator(`[data-dropin-row="${d1}"]`)).toContainText(dayWords(d1));
    await expect(c.locator(`[data-dropin-row="${d1}"]`)).toContainText("Requested");
    await expect(c.locator(`[data-dropin-row="${d3}"]`)).toContainText("Requested");
    const asked = await db.get(`junior_dropins?session_id=eq.${s.id}&select=id,class_date,status,price_cents&order=class_date`);
    expect(asked.map(x => [x.class_date, x.status, x.price_cents])).toEqual([[d1, "requested", 2500], [d3, "requested", 2500]]);

    // Tara approves the first, through her own call.
    await asTara(request, "admin_decide_dropin", { p_dropin: asked[0].id, p_approve: true });
    await page.reload();
    await expect(c.locator(`[data-dropin-row="${d1}"]`)).toContainText("Approved");
    await expect(c.locator(`[data-dropin-row="${d3}"]`)).toContainText("Requested");

    // The parent cancels the second, before class.
    await c.locator(`[data-dropin-row="${d3}"]`).getByRole("button", { name: "Cancel" }).click();
    await page.locator("#confirm-yes").click();
    await expect(c.locator(`[data-dropin-row="${d3}"]`)).toContainText("Canceled");
    await expect(c.locator(`[data-dropin-row="${d3}"]`).getByRole("button", { name: "Cancel" })).toHaveCount(0);
    const after = await db.get(`junior_dropins?session_id=eq.${s.id}&select=class_date,status&order=class_date`);
    expect(after).toEqual([{ class_date: d1, status: "approved" }, { class_date: d3, status: "canceled" }]);

    // The family's bookings list the approved date.
    await page.goto("/play/#/children");
    await expect(page.locator(`[data-booking-dropin="${asked[0].id}"]`)).toContainText("Approved");
    await expect(page.locator(`[data-booking-dropin="${asked[0].id}"]`)).toContainText(dayWords(d1));
    const text = await page.locator("main").innerText();
    expect(text).not.toContain(String(CAP));
  });
});

test.describe("Text Tara for Faster Approval (spec 02, John's B1 of 2026-12-11)", () => {
  test("no number, no button; with her number it texts her the dates still asking, and goes once none are", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specava");
    await giveCard(db, DANA);
    // A program that needs approval, so the dates wait for her (decision 0070).
    const s = await askingSession(db);
    const d1 = s.first_date, d3 = addDays(s.first_date, 14);
    await signInPlay(page, DANA);
    await openChild(page, kid);
    const c = card(page, s);
    await c.locator("[data-show-dropins]").click();
    await c.locator(`[data-dropin-date="${d1}"]`).click();
    await c.locator(`[data-dropin-date="${d3}"]`).click();
    await c.getByRole("button", { name: "Request Drop-In" }).click();
    await expect(c.locator(`[data-dropin-row="${d3}"]`)).toContainText("Requested");
    // Tara has not set her number: nothing to text.
    await expect(c.getByRole("link", { name: "Text Tara for Faster Approval" })).toHaveCount(0);

    await db.insert("app_settings", { key: "tara_text_phone", value: "7045550199" });
    await page.reload();
    // "Mon, Jan 11" without its comma, and the class's 4:00 PM.
    const short = (iso) => dayWords(iso).replace(",", "");
    const link = c.getByRole("link", { name: "Text Tara for Faster Approval" });
    await expect(link).toHaveAttribute("href", "sms:+17045550199&body=" + encodeURIComponent(
      `Hi Tara, I asked for Specava to drop in to Junior Elite on ${short(d1)} and ${short(d3)} at 4:00 PM.`));

    // Tara approves the first: the text names only the date still asking.
    const asked = await db.get(`junior_dropins?session_id=eq.${s.id}&select=id,class_date&order=class_date`);
    await asTara(request, "admin_decide_dropin", { p_dropin: asked[0].id, p_approve: true });
    await page.reload();
    await expect(link).toHaveAttribute("href", "sms:+17045550199&body=" + encodeURIComponent(
      `Hi Tara, I asked for Specava to drop in to Junior Elite on ${short(d3)} at 4:00 PM.`));
    // And the second: nothing is asking, so no button.
    await asTara(request, "admin_decide_dropin", { p_dropin: asked[1].id, p_approve: true });
    await page.reload();
    await expect(c.locator(`[data-dropin-row="${d3}"]`)).toContainText("Approved");
    await expect(link).toHaveCount(0);
  });
});

test.describe("Text Tara, a date already played", () => {
  test("a date whose class has started is left out of the text, and alone it shows no button", async ({ page, request }) => {
    // Spec 02: a request is open until the class starts. A session that
    // began two weeks ago: its first class is past, the one in two weeks is not.
    const db = service(request);
    const kid = await child(db, DANA, "Specava");
    const today = new Date().toLocaleDateString("sv-SE", { timeZone: "America/New_York" });
    const s = await session(db, { first_date: addDays(today, -14) }, { dayOff: false });
    const past = s.first_date, ahead = addDays(s.first_date, 28 - 7);
    await db.insert("junior_dropins", { session_id: s.id, player_id: kid.id, account_id: DANA.account,
      class_date: past, status: "requested", was_member: true, price_cents: 2500 });
    await db.insert("app_settings", { key: "tara_text_phone", value: "7045550199" });
    await signInPlay(page, DANA);
    await openChild(page, kid);
    const c = card(page, s);
    await expect(c.locator(`[data-dropin-row="${past}"]`)).toContainText("Requested");
    await expect(c.getByRole("link", { name: "Text Tara for Faster Approval" })).toHaveCount(0);

    await db.insert("junior_dropins", { session_id: s.id, player_id: kid.id, account_id: DANA.account,
      class_date: ahead, status: "requested", was_member: true, price_cents: 2500 });
    await page.reload();
    const short = (iso) => dayWords(iso).replace(",", "");
    await expect(c.getByRole("link", { name: "Text Tara for Faster Approval" })).toHaveAttribute("href",
      "sms:+17045550199&body=" + encodeURIComponent(`Hi Tara, I asked for Specava to drop in to Red Dot on ${short(ahead)} at 4:00 PM.`));
  });
});

test.describe("Can't Attend", () => {
  test("a signed-up child's date is reported and shown", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specava");
    const s = await session(db);
    const signup = await db.insert("junior_session_signups", { session_id: s.id, player_id: kid.id, account_id: DANA.account,
      status: "in", source: "parent", was_member: true, price_cents: 20000 });
    const d3 = addDays(s.first_date, 14);
    await signInPlay(page, DANA);
    await openChild(page, kid);
    const c = card(page, s);
    await expect(c).toContainText("You're In!");
    // A signed-up child does not also drop in (decision 0063 §3).
    await expect(c.locator("[data-request-dropins]")).toHaveCount(0);
    await c.getByLabel("Date").selectOption(d3);
    await c.getByRole("button", { name: "Can't Attend" }).click();
    await page.locator("#confirm-yes").click();
    await expect(c).toContainText(`Can't Attend: ${dayWords(d3)}`);
    expect(await db.get(`junior_session_absences?signup_id=eq.${signup.id}&select=class_date`)).toEqual([{ class_date: d3 }]);
  });
});

test.describe("no saved card", () => {
  test("Register for Session and Drop In both send the parent to the card step", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specava");
    const s = await session(db);
    await signInPlay(page, DANA);
    await openChild(page, kid);
    await card(page, s).getByRole("button", { name: "Register for Session" }).click();
    await page.locator("#confirm-yes").click();
    await expect(page.locator("#bar-title")).toHaveText("Add a card");
    await expect(page.locator(".notice")).toHaveText("Add a card on your Profile to register.");
    await expect(page.locator("#c-perm")).toBeVisible();
    // Tara's sentence for juniors (2026-12-02), not the clinic rule.
    await expect(page.locator("#card-policy")).toHaveText("Your card will be charged on the first day of your scheduled clinic(s) you have registered for");
    // Close goes back to the child, not to a clinic.
    await page.getByRole("link", { name: "Close" }).click();
    await expect(page.locator("h2.display")).toHaveText("Specava Specfamily");

    await card(page, s).locator("[data-show-dropins]").click();

    await card(page, s).locator(`[data-dropin-date="${s.first_date}"]`).click();
    await card(page, s).getByRole("button", { name: "Drop In" }).click();
    await expect(page.locator("#bar-title")).toHaveText("Add a card");
    expect(await db.get(`junior_session_signups?session_id=eq.${s.id}&select=id`)).toEqual([]);
    expect(await db.get(`junior_dropins?session_id=eq.${s.id}&select=id`)).toEqual([]);
  });
});

test.describe("a laptop in Los Angeles", () => {
  test("shows the class time and the opening in New York time", async ({ browser, request, baseURL }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specava");
    const opens = new Date(Date.now() + 5 * 86_400_000);
    opens.setUTCHours(13, 0, 0, 0);
    const s = await session(db, { member_opens_at: opens.toISOString(),
      public_opens_at: new Date(opens.getTime() + 28 * 3_600_000).toISOString() });
    const ny = new Intl.DateTimeFormat("en-US", { timeZone: "America/New_York", weekday: "short",
      month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }).format(opens);
    const la = new Intl.DateTimeFormat("en-US", { timeZone: "America/Los_Angeles", weekday: "short",
      month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }).format(opens);
    expect(la).not.toBe(ny);
    const context = await browser.newContext({ baseURL, timezoneId: "America/Los_Angeles" });
    const page = await context.newPage();
    await signInPlay(page, DANA);
    await openChild(page, kid);
    const c = card(page, s);
    await expect(c).toContainText("4:00 PM");
    await expect(c).not.toContainText("1:00 PM");
    await expect(c).toContainText(`Registration opens ${ny}`);
    await expect(c).not.toContainText(la);
    await expect(c.locator(`[data-dropin-date="${s.first_date}"]`)).toContainText(dayWords(s.first_date));
    await context.close();
  });
});

// Launch checklist J8 (decision 0063 §5): a child's Elite day on the child's
// page. Elite needs Tara's approval; with it the parent registers the child,
// the card says You're In!, and Cancel gives the spot back.
test.describe("Elite days", () => {
  test("approval first, then Register puts the child in and Cancel gives it back", async ({ page, request }) => {
    const db = service(request);
    const kid = await child(db, DANA, "Specelite", { dob: `${new Date().getUTCFullYear() - 13}-03-03` });
    await giveCard(db, DANA);
    const elite = await program(db, "Elite");
    const starts = Date.now() + 5 * 86_400_000;
    const clinic = await db.insert("clinics", {
      name: "Spec Elite Day", audience: "juniors", junior_program_id: elite.id, category: "Clinic",
      starts_at: new Date(starts).toISOString(), ends_at: new Date(starts + 90 * 60_000).toISOString(),
      duration_minutes: 90, internal_capacity: 12, status: "published", published_at: new Date().toISOString(),
      member_opens_at: new Date(Date.now() - 86_400_000).toISOString(),
      // Inside the members' window (Dana is a member): in while there is
      // room. After the public open a member waits too (decision 0050).
      public_opens_at: new Date(Date.now() + 86_400_000).toISOString(),
      member_price_cents: 2500, nonmember_price_cents: 3000 });
    const regs = () => db.get(`registrations?clinic_id=eq.${clinic.id}&player_id=eq.${kid.id}&select=status`);
    try {
      await signInPlay(page, DANA);
      await openChild(page, kid);
      const c = page.locator(`[data-jclinic="${clinic.id}"]`);
      await expect(c).toContainText("Spec Elite Day");
      await expect(c).toContainText("Ask Tara for approval first.");
      await expect(c.getByRole("button", { name: "Register" })).toHaveCount(0);

      await db.insert("program_approvals", { player_id: kid.id, program_id: elite.id, status: "approved",
        source: "tara", decided_at: new Date().toISOString() });
      await page.reload();
      await c.getByRole("button", { name: "Register" }).click();
      await expect(c).toContainText("You're In!", { timeout: 15_000 });
      expect(await regs()).toEqual([{ status: "in" }]);

      await c.getByRole("button", { name: "Cancel Registration" }).click();
      await page.getByRole("button", { name: "Yes, cancel my spot" }).click();
      await expect(c.getByRole("button", { name: "Register" })).toBeVisible({ timeout: 15_000 });
      expect(await regs()).toEqual([{ status: "canceled" }]);
    } finally {
      await db.del(`clinics?id=eq.${clinic.id}`);
    }
  });
});
