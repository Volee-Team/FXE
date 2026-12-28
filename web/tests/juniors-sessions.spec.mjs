// Juniors phase 2 on Tara's laptop (decision 0063): her school-year sessions
// and drop-ins on the Juniors tab, and their two cards on This week's Action
// Needed. Against a freshly reset local stack.
//
// Sessions the tests need ready-made are inserted as service_role; sessions
// Tara makes are made through the page. Every session a test makes has a
// title starting "Spec ", and cleanUp removes those and everything under
// them, then Dana's children, leaving the seed as it was. Payments are off
// in the seed (app_settings.payments_enabled false): the tests that charge
// switch them on for themselves and back off after, as admin.spec.mjs does.
// Locally no edge function runs, so a Charge leaves its fee pending, which
// is what those tests check.
//
// Expected values come from the rules (decision 0063, the juniors sessions
// migrations), worked out here, not from reading junior-sessions.js.
import { test, expect } from "@playwright/test";
import { execSync } from "node:child_process";

// Inside Red Dot's "Ages 3-6" every year the suite runs (4 or 5): the
// sessions here are Red Dot, and a child outside a program's ages does
// not see it (decision 0065).
const RED_DOT_BIRTHDAY = `${new Date().getUTCFullYear() - 5}-03-03`;

const PW = "password";
const TARA = { email: "tara@fxe.test" };
const DANA = { last: "Okonkwo", account: "66666666-6666-6666-6666-666666666666" };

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

// Dates on New York's calendar, as YYYY-MM-DD, and arithmetic on them.
const nyToday = () => new Intl.DateTimeFormat("en-CA", { timeZone: "America/New_York" }).format(new Date());
const addDays = (iso, n) => new Date(Date.parse(iso + "T12:00:00Z") + n * 86_400_000).toISOString().slice(0, 10);
const weekdayOf = (iso) => new Date(iso + "T12:00:00Z").getUTCDay();
// The first Monday at least a week out: a session wholly in the future.
function futureMonday() {
  let d = addDays(nyToday(), 7);
  while (weekdayOf(d) !== 1) d = addDays(d, 1);
  return d;
}
// "Mon, Jan 11", as the page writes a class date (decision 0038: New York's
// calendar, so no laptop zone moves it).
const dayWords = (iso) => new Date(iso + "T12:00:00Z").toLocaleDateString("en-US",
  { timeZone: "UTC", weekday: "short", month: "short", day: "numeric" });

async function program(db, name) {
  return (await db.get(`junior_programs?name=eq.${encodeURIComponent(name)}&select=*`))[0];
}
// A child on Dana's account, made the way add_my_child would leave it.
async function childOfDana(db, first, dob = RED_DOT_BIRTHDAY) {
  await db.patch(`accounts?id=eq.${DANA.account}`, { account_type: "both" });
  return db.insert("players", { account_id: DANA.account, kind: "junior", first_name: first, last_name: DANA.last, date_of_birth: dob });
}
// A published session, as admin_save_junior_session plus publish would leave it.
async function session(db, over = {}) {
  const red = await program(db, "Red Dot");
  const first = over.first_date ?? futureMonday();
  return db.insert("junior_sessions", {
    program_id: red.id, title: "Spec Session", first_date: first, last_date: addDays(first, 21),
    start_time: "16:00", end_time: "17:00", capacity: 20,
    member_price_cents: 20000, nonmember_price_cents: 24000,
    dropin_member_price_cents: 2500, dropin_nonmember_price_cents: 3000,
    member_opens_at: new Date(Date.now() - 7 * 86_400_000).toISOString(),
    public_opens_at: new Date(Date.now() - 6 * 86_400_000).toISOString(),
    status: "published", published_at: new Date().toISOString(), ...over });
}
async function dropin(db, s, kid, date, over = {}) {
  return db.insert("junior_dropins", { session_id: s.id, player_id: kid.id, account_id: DANA.account,
    class_date: date, status: "requested", was_member: true, price_cents: 2500, ...over });
}
const danasCard = (db) => db.patch(`accounts?id=eq.${DANA.account}`, { stripe_customer_id: "cus_spec_dana", card_brand: "visa", card_last4: "4242" });

async function cleanUp(db) {
  const ss = await db.get("junior_sessions?title=like.Spec*&select=id");
  const ids = ss.map(s => s.id).join(",");
  if (ids) {
    const sg = (await db.get(`junior_session_signups?session_id=in.(${ids})&select=id`)).map(x => x.id).join(",");
    const dr = (await db.get(`junior_dropins?session_id=in.(${ids})&select=id`)).map(x => x.id).join(",");
    if (sg) await db.del(`payments?junior_signup_id=in.(${sg})`);
    if (dr) await db.del(`payments?junior_dropin_id=in.(${dr})`);
    if (sg) await db.del(`junior_session_absences?signup_id=in.(${sg})`);
    if (sg) await db.del(`junior_session_no_shows?signup_id=in.(${sg})`);
    await db.del(`junior_walkins?session_id=in.(${ids})`);
    await db.del(`junior_dropins?session_id=in.(${ids})`);
    await db.del(`junior_session_signups?session_id=in.(${ids})`);
    await db.del(`junior_session_skips?session_id=in.(${ids})`);
    await db.del(`junior_sessions?id=in.(${ids})`);
  }
  const kids = await db.get(`players?account_id=eq.${DANA.account}&kind=eq.junior&select=id`);
  for (const k of kids) {
    await db.del(`notifications?entity_id=eq.${k.id}`);
    await db.del(`players?id=eq.${k.id}`);
  }
  await db.patch(`accounts?id=eq.${DANA.account}`, { account_type: "adult", stripe_customer_id: null, card_brand: null, card_last4: null });
  await db.patch("app_settings?key=eq.payments_enabled", { value: "false" });
}

async function signInAdmin(page) {
  await page.goto("/index.html");
  await page.getByLabel("Email").fill(TARA.email);
  await page.getByLabel("Password").fill(PW);
  await page.getByRole("button", { name: "Sign In" }).click();
  await expect(page.getByRole("tab", { name: "This week" })).toBeVisible({ timeout: 15_000 });
}
// A two-click guard's second click counts only as a click of its own: the
// page ignores one within 600 ms of the arming click, which is what the
// second half of a double-click is (audit C1, 2026-12-21). A person reads the
// new label before confirming; this waits 700 ms, deliberately, the same way.
async function confirmClick(locator) {
  await locator.page().waitForTimeout(700);
  await locator.click();
}
async function juniorsTab(page) {
  await page.getByRole("tab", { name: "Juniors" }).click();
  await expect(page.locator("#js-list")).not.toContainText("Loading", { timeout: 15_000 });
}
async function openSession(page, s) {
  await page.locator(`[data-session-row="${s.id}"]`).getByRole("button", { name: "Open" }).click();
  await expect(page.locator("#js-detail")).toBeVisible();
}

test.beforeEach(async ({ request }) => cleanUp(service(request)));
test.afterEach(async ({ request }) => cleanUp(service(request)));

test.describe("Tara's sessions", () => {
  test("An opened session says its prices: whole session and drop-in, member and non-member", async ({ page, request }) => {
    // Tara, 2026-12-27, looking at an opened Elite session: "Elite should be
    // package / session price and drop in price". It had both, one screen back.
    const db = service(request);
    const s = await session(db, { title: "Spec Prices", capacity: 12, member_price_cents: 28000, nonmember_price_cents: 32000,
                                  dropin_member_price_cents: 3800, dropin_nonmember_price_cents: 4200 });
    await signInAdmin(page);
    await juniorsTab(page);
    await openSession(page, s);
    await expect(page.locator("#js-detail")).toContainText("Session $280 member / $320 non-member. Drop-in $38 member / $42 non-member.");
  });

  test("makes a session in the dialog, publishes it, edits it, and cancels it on the second click", async ({ page, request }) => {
    const db = service(request);
    const red = await program(db, "Red Dot");
    const first = futureMonday(), last = addDays(first, 21);
    await signInAdmin(page);
    await juniorsTab(page);
    await page.getByRole("button", { name: "New session" }).click();
    const dialog = page.locator("dialog#session");
    // Nothing filled in: said in words, nothing saved.
    await dialog.getByRole("button", { name: "Save" }).click();
    await expect(dialog.locator("#session-msg")).toHaveText("Fill in every field.");

    await dialog.getByLabel("Session program", { exact: true }).selectOption({ label: "Red Dot" });
    await dialog.getByLabel("Title", { exact: true }).fill("Spec Made");
    await dialog.getByLabel("First class", { exact: true }).fill(first);
    // A Tuesday last class: not the first class's weekday.
    await dialog.getByLabel("Last class", { exact: true }).fill(addDays(last, 1));
    await dialog.getByLabel("Starts", { exact: true }).fill("16:00");
    await dialog.getByLabel("Ends", { exact: true }).fill("17:00");
    await dialog.getByLabel("Max children", { exact: true }).fill("20");
    await dialog.getByLabel("Member session price", { exact: true }).fill("200");
    await dialog.getByLabel("Non-member session price", { exact: true }).fill("240");
    await dialog.getByLabel("Member drop-in price", { exact: true }).fill("25");
    await dialog.getByLabel("Non-member drop-in price", { exact: true }).fill("30");
    await dialog.getByLabel("Members open", { exact: true }).fill(`${addDays(first, -4)}T08:00`);
    await dialog.getByLabel("Everyone else opens", { exact: true }).fill(`${addDays(first, -3)}T12:00`);
    await dialog.getByRole("button", { name: "Save" }).click();
    await expect(dialog.locator("#session-msg")).toHaveText("The last class must be on the same weekday as the first.");
    expect(await db.get("junior_sessions?title=like.Spec*&select=id")).toEqual([]);

    await dialog.getByLabel("Last class", { exact: true }).fill(last);
    await dialog.getByRole("button", { name: "Save" }).click();
    await expect(dialog).toBeHidden({ timeout: 15_000 });
    const [made] = await db.get("junior_sessions?title=eq.Spec%20Made&select=*");
    expect(made).toEqual(expect.objectContaining({
      program_id: red.id, first_date: first, last_date: last, weekday: 1, start_time: "16:00:00", end_time: "17:00:00",
      capacity: 20, member_price_cents: 20000, nonmember_price_cents: 24000,
      dropin_member_price_cents: 2500, dropin_nonmember_price_cents: 3000, signup_open: true, status: "draft" }));
    const row = page.locator(`[data-session-row="${made.id}"]`);
    await expect(row).toContainText("Draft");
    await expect(row).toContainText("Mondays, 4:00 PM to 5:00 PM");
    await expect(row).toContainText("Max 20. Session $200 member / $240 non-member. Drop-in $25 member / $30 non-member.");
    await expect(row).toContainText("Sign-up open. 0 signed up, 0 drop-ins waiting.");
    // Under its program's name.
    await expect(page.locator(`[data-session-program="${red.id}"]`)).toContainText("Red Dot");

    await row.getByRole("button", { name: "Publish" }).click();
    await expect(row).toContainText("Published");
    await expect(row.getByRole("button", { name: "Publish" })).toHaveCount(0);
    expect((await db.get(`junior_sessions?id=eq.${made.id}&select=status`))[0].status).toBe("published");

    // Edit: a smaller cap, drop-in only.
    await row.getByRole("button", { name: "Edit" }).click();
    await expect(dialog.getByLabel("Title", { exact: true })).toHaveValue("Spec Made");
    await expect(dialog.getByLabel("Starts", { exact: true })).toHaveValue("16:00");
    await dialog.getByLabel("Max children", { exact: true }).fill("12");
    await dialog.getByLabel("Sign-up for the whole session", { exact: true }).uncheck();
    await dialog.getByRole("button", { name: "Save" }).click();
    await expect(dialog).toBeHidden({ timeout: 15_000 });
    await expect(row).toContainText("Max 12.");
    await expect(row).toContainText("Drop-in only.");
    expect((await db.get(`junior_sessions?id=eq.${made.id}&select=capacity,signup_open,status`))[0])
      .toEqual({ capacity: 12, signup_open: false, status: "published" });

    // Cancel session: the first click only asks.
    await row.getByRole("button", { name: "Cancel session" }).click();
    await expect(row.getByRole("button", { name: "Really cancel?" })).toBeVisible();
    expect((await db.get(`junior_sessions?id=eq.${made.id}&select=status`))[0].status).toBe("published");
    await confirmClick(row.getByRole("button", { name: "Really cancel?" }));
    await expect(row).toBeHidden({ timeout: 15_000 });
    expect((await db.get(`junior_sessions?id=eq.${made.id}&select=status`))[0].status).toBe("canceled");
    await page.locator("#js-show-canceled").check();
    await expect(row).toContainText("Canceled");
    await expect(row.getByRole("button", { name: "Edit" })).toHaveCount(0);
  });

  // Audit C1, 2026-12-21: a double-click on Cancel session canceled it, and
  // every family in it with it, because the second click of a double-click
  // found the button already armed. Now it only arms; a click of its own,
  // later, still cancels.
  test("a double-click on Cancel session only asks", async ({ page, request }) => {
    const db = service(request);
    const s = await session(db, { title: "Spec Double" });
    let calls = 0;
    page.on("request", (r) => { if (r.url().includes("/rest/v1/rpc/admin_cancel_junior_session")) calls++; });
    await signInAdmin(page);
    await juniorsTab(page);
    const row = page.locator(`[data-session-row="${s.id}"]`);
    await row.getByRole("button", { name: "Cancel session" }).dblclick();
    await expect(row.getByRole("button", { name: "Really cancel?" })).toBeVisible();
    // Deliberate: past the 600 ms in which a stray second click is ignored,
    // so the database below has had time to show a cancel if one was sent.
    await page.waitForTimeout(700);
    expect(calls).toBe(0);
    expect((await db.get(`junior_sessions?id=eq.${s.id}&select=status`))[0].status).toBe("published");
    await row.getByRole("button", { name: "Really cancel?" }).click();
    await expect.poll(async () => (await db.get(`junior_sessions?id=eq.${s.id}&select=status`))[0].status,
      { timeout: 15_000 }).toBe("canceled");
    expect(calls).toBe(1);
  });

  test("takes a day off and puts it back, and a day with a drop-in on it is refused", async ({ page, request }) => {
    const db = service(request);
    const s = await session(db);
    const second = addDays(s.first_date, 7), third = addDays(s.first_date, 14);
    const kid = await childOfDana(db, "Dayoffkid");
    await dropin(db, s, kid, third);
    await signInAdmin(page);
    await juniorsTab(page);
    await openSession(page, s);
    const detail = page.locator("#js-detail");
    await expect(detail.locator("[data-class-date]")).toHaveCount(4);

    await detail.locator(`[data-class-date="${second}"]`).getByRole("button", { name: "Day off" }).click();
    await expect(detail.locator(`[data-day-off="${second}"]`)).toContainText(`${dayWords(second)}, day off`);
    await expect(detail.locator("[data-class-date]")).toHaveCount(3);
    await expect(page.locator(`[data-session-row="${s.id}"]`)).toContainText("Days off:");
    expect(await db.get(`junior_session_skips?session_id=eq.${s.id}&removed_at=is.null&select=skip_date`))
      .toEqual([{ skip_date: second }]);

    await detail.locator(`[data-class-date="${third}"]`).getByRole("button", { name: "Day off" }).click();
    await expect(page.locator("#js-msg")).toHaveText("A drop-in is booked on that date.");
    await expect(detail.locator(`[data-day-off="${third}"]`)).toHaveCount(0);

    await detail.locator(`[data-day-off="${second}"]`).getByRole("button", { name: "Remove" }).click();
    await expect(detail.locator(`[data-day-off="${second}"]`)).toHaveCount(0);
    await expect(detail.locator("[data-class-date]")).toHaveCount(4);
    // Archived, not deleted (hard rule 4).
    const rows = await db.get(`junior_session_skips?session_id=eq.${s.id}&select=skip_date,removed_at`);
    expect(rows).toEqual([{ skip_date: second, removed_at: expect.any(String) }]);
  });

  test("a laptop in Los Angeles saves a 4:00 PM session as 16:00 and its openings on Charlotte's clock", async ({ browser, request }) => {
    const db = service(request);
    const context = await browser.newContext({ timezoneId: "America/Los_Angeles" });
    const page = await context.newPage();
    const first = futureMonday();
    const opens = addDays(first, -4);
    await signInAdmin(page);
    await juniorsTab(page);
    await page.getByRole("button", { name: "New session" }).click();
    const dialog = page.locator("dialog#session");
    await dialog.getByLabel("Session program", { exact: true }).selectOption({ label: "Orange Dot" });
    await dialog.getByLabel("Title", { exact: true }).fill("Spec LA");
    await dialog.getByLabel("First class", { exact: true }).fill(first);
    await dialog.getByLabel("Last class", { exact: true }).fill(first);
    await dialog.getByLabel("Starts", { exact: true }).fill("16:00");
    await dialog.getByLabel("Ends", { exact: true }).fill("17:00");
    await dialog.getByLabel("Max children", { exact: true }).fill("8");
    for (const f of ["Member session price", "Non-member session price", "Member drop-in price", "Non-member drop-in price"]) {
      await dialog.getByLabel(f, { exact: true }).fill("10");
    }
    await dialog.getByLabel("Members open", { exact: true }).fill(`${opens}T08:00`);
    await dialog.getByLabel("Everyone else opens", { exact: true }).fill(`${opens}T12:00`);
    await dialog.getByRole("button", { name: "Save" }).click();
    await expect(dialog).toBeHidden({ timeout: 15_000 });

    const [made] = await db.get("junior_sessions?title=eq.Spec%20LA&select=*");
    expect([made.start_time, made.end_time]).toEqual(["16:00:00", "17:00:00"]);
    // 08:00 and 12:00 in New York that day: UTC-5 in winter, UTC-4 in summer,
    // whichever New York's own clock says.
    const atNY = (h) => [h + 5, h + 4].map(u => new Date(Date.parse(opens + "T00:00:00Z") + u * 3_600_000))
      .find(t => Number(new Intl.DateTimeFormat("en-US", { timeZone: "America/New_York", hour: "numeric", hourCycle: "h23" }).format(t)) === h);
    expect(new Date(made.member_opens_at).toISOString()).toBe(atNY(8).toISOString());
    expect(new Date(made.public_opens_at).toISOString()).toBe(atNY(12).toISOString());

    const row = page.locator(`[data-session-row="${made.id}"]`);
    await expect(row).toContainText("4:00 PM to 5:00 PM");
    await row.getByRole("button", { name: "Edit" }).click();
    await expect(dialog.getByLabel("Members open", { exact: true })).toHaveValue(`${opens}T08:00`);
    await expect(dialog.getByLabel("Starts", { exact: true })).toHaveValue("16:00");
    await context.close();
  });
});

test.describe("a session's roster", () => {
  // Decision 0065: John, 2026-12-06, "only make it so she specially adds
  // them or it will be like yo ts person is NOT at this lvl, pls confirm".
  test("a child outside the program's ages takes a second click, after saying so", async ({ page, request }) => {
    const db = service(request);
    const s = await session(db);   // Red Dot, "Ages 3-6"
    const year = new Date().getUTCFullYear();
    const kid = await childOfDana(db, "Olderkid", `${year - 9}-03-03`);   // 8 or 9
    await signInAdmin(page);
    await juniorsTab(page);
    await openSession(page, s);
    await page.getByLabel("Search children to add").fill("Olderkid");
    const add = page.locator(`[data-add-child="${kid.id}"]`).getByRole("button");
    await add.click();
    await expect(add).toHaveText("Add anyway");
    // Born March 3, nine years before this year: 9 from March 3 on, 8 before.
    const now = new Date();
    const age = now.getUTCMonth() > 2 || (now.getUTCMonth() === 2 && now.getUTCDate() >= 3) ? 9 : 8;
    await expect(page.locator("#js-msg")).toHaveText(`Olderkid ${DANA.last} is ${age}, outside Red Dot's ages (Ages 3-6).`);
    expect(await db.get(`junior_session_signups?session_id=eq.${s.id}&select=id`)).toEqual([]);
    await confirmClick(add);
    await expect(page.locator("#js-detail [data-signup]")).toHaveCount(1, { timeout: 15_000 });
    const rows = await db.get(`junior_session_signups?session_id=eq.${s.id}&select=player_id,source,status`);
    expect(rows).toEqual([{ player_id: kid.id, source: "tara", status: "in" }]);
  });

  test("a child inside the ages is added on the first click", async ({ page, request }) => {
    const db = service(request);
    const s = await session(db);
    const kid = await childOfDana(db, "Youngkid");
    await signInAdmin(page);
    await juniorsTab(page);
    await openSession(page, s);
    await page.getByLabel("Search children to add").fill("Youngkid");
    await page.locator(`[data-add-child="${kid.id}"]`).getByRole("button", { name: "Add" }).click();
    await expect(page.locator("#js-detail [data-signup]")).toHaveCount(1, { timeout: 15_000 });
  });

  test("a pro's No-show on a session child shows on her roster, and a date set back to Came does not", async ({ page, request }) => {
    // Launch checklist J11 (20261211000002): the roster lists the dates a pro
    // marked No-show, as it lists Can't Attend, by month and day.
    const db = service(request);
    const s = await session(db);
    const kid = await childOfDana(db, "Markedkid");
    const signup = await db.insert("junior_session_signups", { session_id: s.id, player_id: kid.id, account_id: DANA.account,
      status: "in", source: "tara", was_member: true, price_cents: 20000 });
    const second = addDays(s.first_date, 7);
    await db.insert("junior_session_no_shows", { signup_id: signup.id, class_date: s.first_date, no_show: true });
    await db.insert("junior_session_no_shows", { signup_id: signup.id, class_date: second, no_show: false });
    const md = (iso) => new Date(iso + "T12:00:00Z").toLocaleDateString("en-US", { timeZone: "UTC", month: "short", day: "numeric" });
    await signInAdmin(page);
    await juniorsTab(page);
    await openSession(page, s);
    const row = page.locator(`#js-detail [data-signup="${signup.id}"]`);
    await expect(row).toContainText(`No-show: ${md(s.first_date)}.`, { timeout: 15_000 });
    await expect(row).not.toContainText(md(second));
  });

  test("her texting number: a short one is refused in words, a real one is kept as digits, empty clears it", async ({ page, request }) => {
    // John's A1 (2026-12-11): the number parents text, typed once here.
    const db = service(request);
    await db.del("app_settings?key=eq.tara_text_phone");
    try {
      await signInAdmin(page);
      await juniorsTab(page);
      const box = page.getByLabel("Your texting number");
      await box.fill("555-0199");
      await page.locator("#tara-phone-save").click();
      await expect(page.locator("#tara-phone-msg")).toHaveText("Enter a 10-digit phone number.");
      expect(await db.get("app_settings?key=eq.tara_text_phone&select=value")).toEqual([]);
      await box.fill("(704) 555-0199");
      await page.locator("#tara-phone-save").click();
      await expect(page.locator("#tara-phone-msg")).toHaveText("Saved.");
      await expect(box).toHaveValue("7045550199");
      expect(await db.get("app_settings?key=eq.tara_text_phone&select=value")).toEqual([{ value: "7045550199" }]);
      await page.reload();
      await juniorsTab(page);
      await expect(page.getByLabel("Your texting number")).toHaveValue("7045550199");
      await page.getByLabel("Your texting number").fill("");
      await page.locator("#tara-phone-save").click();
      await expect(page.locator("#tara-phone-msg")).toHaveText("Saved.");
      expect(await db.get("app_settings?key=eq.tara_text_phone&select=value")).toEqual([{ value: "" }]);
    } finally {
      await db.del("app_settings?key=eq.tara_text_phone");
    }
  });

  test("Message the group reads back who it reaches, then tells the signed-up parent and the pro once each", async ({ page, request }) => {
    // John's C1 (2026-12-11): parents with a child signed up or an approved
    // drop-in still to come, and every pro. The seed's one pro is Casey; the
    // one family here is Dana's, so 2 people.
    const db = service(request);
    const s = await session(db);
    const kid = await childOfDana(db, "Groupkid");
    await db.insert("junior_session_signups", { session_id: s.id, player_id: kid.id, account_id: DANA.account,
      status: "in", source: "tara", was_member: true, price_cents: 20000 });
    const words = "Spec rained out. Makeup is Saturday at 9.";
    try {
      await signInAdmin(page);
      await juniorsTab(page);
      await openSession(page, s);
      await page.locator("#js-detail").getByRole("button", { name: "Message the group" }).click();
      await page.locator("#sm-body").fill(words);
      // The second click comes the moment the recap opens, so it sends nothing.
      await page.locator("#sessionmessage-send").evaluate(async (b) => {
        b.click();
        while (b.dataset.recapped !== "1" || b.disabled) await new Promise((r) => setTimeout(r, 5));
        b.click();
      });
      await expect(page.locator("#sessionmessage-recap")).toContainText("To the Spec Session group (2 people):");
      expect(await db.get(`notifications?body=eq.${encodeURIComponent(words)}&select=id`)).toEqual([]);
      await confirmClick(page.locator("#sessionmessage-send"));
      await expect(page.locator("#sessionmessage")).not.toBeVisible();
      const told = await db.get(`notifications?body=eq.${encodeURIComponent(words)}&select=account_id,type`);
      expect(told.map(x => x.account_id).sort()).toEqual([DANA.account, "77777777-7777-7777-7777-777777777777"].sort());
      expect(told.every(x => x.type === "clinic_message")).toBe(true);
    } finally {
      await db.del(`notifications?body=eq.${encodeURIComponent(words)}`);
    }
  });

  test("Message the group on a session canceled meanwhile says so in words and tells nobody", async ({ page, request }) => {
    const db = service(request);
    const s = await session(db);
    const words = "Spec canceled meanwhile.";
    try {
      await signInAdmin(page);
      await juniorsTab(page);
      await openSession(page, s);
      await page.locator("#js-detail").getByRole("button", { name: "Message the group" }).click();
      await db.patch(`junior_sessions?id=eq.${s.id}`, { status: "canceled", canceled_at: new Date().toISOString() });
      await page.locator("#sm-body").fill(words);
      await page.locator("#sessionmessage-send").click();
      await expect(page.locator("#sessionmessage-recap")).toBeVisible();
      await confirmClick(page.locator("#sessionmessage-send"));
      await expect(page.locator("#sessionmessage-msg")).toHaveText("That session isn't published anymore.");
      expect(await db.get(`notifications?body=eq.${encodeURIComponent(words)}&select=id`)).toEqual([]);
    } finally {
      await db.del(`notifications?body=eq.${encodeURIComponent(words)}`);
    }
  });

  test("adds a child at the family's price, sets one price, charges with her tap, and removes", async ({ page, request }) => {
    const db = service(request);
    const s = await session(db);
    const kid = await childOfDana(db, "Rosterkid");
    await signInAdmin(page);
    await juniorsTab(page);
    await openSession(page, s);
    const detail = page.locator("#js-detail");
    await expect(detail).toContainText("Nobody is signed up yet.");

    await page.getByLabel("Search children to add").fill("Rosterkid");
    await page.locator(`[data-add-child="${kid.id}"]`).getByRole("button", { name: "Add" }).click();
    await expect(detail.locator("[data-signup]")).toHaveCount(1, { timeout: 15_000 });
    // Dana is a member, so her child's price is the member session price.
    const signups = await db.get(`junior_session_signups?session_id=eq.${s.id}&select=id,status,source,price_cents,was_member`);
    expect(signups).toEqual([{ id: expect.any(String), status: "in", source: "tara", price_cents: 20000, was_member: true }]);
    const row = detail.locator(`[data-signup="${signups[0].id}"]`);
    await expect(row).toContainText("$200, member price. Not charged yet.");
    await expect(row).toContainText(`Parent: Dana ${DANA.last}`);
    await expect(detail.locator(`[data-class-date="${s.first_date}"]`)).toContainText("1 signed up, 0 can't attend, 0 drop-ins, 0 asking. Max 20.");
    // Payments are off in the seed: no Charge.
    await expect(row.getByRole("button", { name: /^Charge/ })).toHaveCount(0);

    await row.getByRole("button", { name: "Set price" }).click();
    const price = page.locator("dialog#jrprice");
    await expect(price.locator("#jp-title")).toHaveText(`Set price for Rosterkid ${DANA.last}`);
    await expect(price.getByLabel("Price")).toHaveValue("200");
    await price.getByLabel("Price").fill("abc");
    await price.getByRole("button", { name: "Save" }).click();
    await expect(price.locator("#jrprice-msg")).toHaveText("Enter a price of $0 or more.");
    await price.getByLabel("Price").fill("150");
    await price.getByRole("button", { name: "Save" }).click();
    await expect(price).toBeHidden({ timeout: 15_000 });
    await expect(row).toContainText("$150, set by you.");
    expect((await db.get(`junior_session_signups?id=eq.${signups[0].id}&select=price_cents,price_set_by_admin`))[0])
      .toEqual({ price_cents: 15000, price_set_by_admin: true });

    // Payments on: one Charge, one pending fee of her price.
    await db.patch("app_settings?key=eq.payments_enabled", { value: "true" });
    await page.reload();
    await juniorsTab(page);
    await openSession(page, s);
    // No saved card: said, and nothing queued.
    await row.getByRole("button", { name: "Charge $150" }).click();
    await expect(page.locator("#js-msg")).toContainText("No card on file for that player.");
    expect(await db.get(`payments?junior_signup_id=eq.${signups[0].id}&select=id`)).toEqual([]);
    await danasCard(db);
    await row.getByRole("button", { name: "Charge $150" }).click();
    await expect(row.getByRole("button", { name: /^Charge/ })).toHaveCount(0, { timeout: 15_000 });
    await expect(row).toContainText("Processing.");
    await expect(row.getByRole("button", { name: "Set price" })).toHaveCount(0);
    expect(await db.get(`payments?junior_signup_id=eq.${signups[0].id}&select=kind,amount_cents,status`))
      .toEqual([{ kind: "session_fee", amount_cents: 15000, status: "pending" }]);

    // Remove: asks first, then cancels the sign-up and its unsent fee.
    await row.getByRole("button", { name: "Remove" }).click();
    expect((await db.get(`junior_session_signups?id=eq.${signups[0].id}&select=status`))[0].status).toBe("in");
    await confirmClick(row.getByRole("button", { name: "Really remove?" }));
    await expect(row).toContainText("Canceled", { timeout: 15_000 });
    await expect(row.getByRole("button", { name: "Remove" })).toHaveCount(0);
    expect((await db.get(`junior_session_signups?id=eq.${signups[0].id}&select=status`))[0].status).toBe("canceled");
    expect(await db.get(`payments?junior_signup_id=eq.${signups[0].id}&select=status,failure_reason`))
      .toEqual([{ status: "canceled", failure_reason: "signup_canceled" }]);
  });
});

test.describe("drop-ins", () => {
  test("approve, decline, No-show after class, a price, and Charge after class", async ({ page, request }) => {
    const db = service(request);
    // Started three weeks ago, so the first class is over and two are to come.
    const first = addDays(nyToday(), -21);
    const s = await session(db, { first_date: first, last_date: addDays(first, 35) });
    const played = first, next = addDays(first, 28), later = addDays(first, 35);
    const kid = await childOfDana(db, "Dropkid");
    const ask = await dropin(db, s, kid, next);
    const no = await dropin(db, s, kid, later);
    const done = await dropin(db, s, kid, played, { status: "approved", decided_at: new Date().toISOString() });
    await signInAdmin(page);
    await juniorsTab(page);
    await openSession(page, s);
    const detail = page.locator("#js-detail");
    const row = (d) => detail.locator(`[data-dropin="${d.id}"]`);
    await expect(row(ask)).toContainText("Asking.");
    await expect(page.locator(`[data-session-row="${s.id}"]`)).toContainText("2 drop-ins waiting.");

    await row(ask).getByRole("button", { name: "Approve" }).click();
    await expect(row(ask)).toContainText("Approved.", { timeout: 15_000 });
    // Not started: nothing to mark yet.
    await expect(row(ask).getByRole("button", { name: /^(Came|No-show)$/ })).toHaveCount(0);
    await row(no).getByRole("button", { name: "Decline" }).click();
    await expect(row(no)).toContainText("Declined.", { timeout: 15_000 });
    await expect(row(no).getByRole("button")).toHaveCount(0);
    expect(await db.get(`junior_dropins?id=in.(${ask.id},${no.id})&select=id,status&order=class_date`))
      .toEqual([{ id: ask.id, status: "approved" }, { id: no.id, status: "declined" }]);
    // The approval told the parent (186), in the words John approved.
    expect((await db.get(`notifications?account_id=eq.${DANA.account}&type=eq.dropin_approved&select=body`)).map(n => n.body))
      .toEqual([expect.stringMatching(/^We have space on \w+, \w+ \d+ at 4pm! See you then$/)]);

    // The class that has been played: Came, then No-show; it still owes.
    await row(done).getByRole("button", { name: "Came" }).click();
    await expect(row(done).getByRole("button", { name: "No-show" })).toBeVisible({ timeout: 15_000 });
    expect((await db.get(`junior_dropins?id=eq.${done.id}&select=no_show`))[0].no_show).toBe(true);
    await expect(row(done).getByRole("button", { name: /^Charge/ })).toHaveCount(0);

    await row(done).getByRole("button", { name: "Set price" }).click();
    await page.locator("dialog#jrprice").getByLabel("Price").fill("20");
    await page.locator("dialog#jrprice").getByRole("button", { name: "Save" }).click();
    await expect(row(done)).toContainText("$20, set by you", { timeout: 15_000 });

    await db.patch("app_settings?key=eq.payments_enabled", { value: "true" });
    await danasCard(db);
    await page.reload();
    await juniorsTab(page);
    await openSession(page, s);
    // Only the played class can be charged; the approved one to come cannot.
    await expect(row(ask).getByRole("button", { name: /^Charge/ })).toHaveCount(0);
    await row(done).getByRole("button", { name: "Charge $20" }).click();
    await expect(row(done).getByRole("button", { name: /^Charge/ })).toHaveCount(0, { timeout: 15_000 });
    expect(await db.get(`payments?junior_dropin_id=eq.${done.id}&select=kind,amount_cents,status`))
      .toEqual([{ kind: "dropin_fee", amount_cents: 2000, status: "pending" }]);
  });
});

// Decision 0073. Tara, 2026-12-27: "it's not very easy on my end to see who
// has registered and needs approval for junior lead and elite."
test.describe("sign-ups to approve", () => {
  async function asking(db, over = {}) {
    const je = await program(db, "Junior Elite");
    return session(db, { program_id: je.id, title: "Spec Elite", ...over });
  }
  const waiting = (db, s, kid) => db.insert("junior_session_signups", { session_id: s.id, player_id: kid.id,
    account_id: DANA.account, status: "requested", source: "parent", was_member: true, price_cents: 20000 });
  const status = async (db, r) => (await db.get(`junior_session_signups?id=eq.${r.id}&select=status`))[0].status;

  test("the first thing on the Juniors tab, with who, which class and the parent; Approve puts the child in", async ({ page, request }) => {
    const db = service(request);
    const s = await asking(db);
    const kid = await childOfDana(db, "Waitkid"), other = await childOfDana(db, "Waitother");
    const r = await waiting(db, s, kid), r2 = await waiting(db, s, other);
    await signInAdmin(page);
    await juniorsTab(page);
    await expect(page.locator("#tab-juniors h2").first()).toHaveText("Sign-ups to approve (2)");
    // Folded, the heading still says how many.
    await page.locator("#tab-juniors h2 button.fold").first().click();
    await expect(page.locator("#js-waiting")).toBeHidden();
    await expect(page.locator("#tab-juniors h2").first()).toHaveText("Sign-ups to approve (2)");
    await page.locator("#tab-juniors h2 button.fold").first().click();
    const row = page.locator(`#js-waiting [data-signup-request="${r.id}"]`);
    await expect(row).toContainText(`Waitkid ${DANA.last}`);
    await expect(row).toContainText(/\(age [45]\)/);
    await expect(row).toContainText("signed up for Junior Elite");
    await expect(row).toContainText("Mondays at 4:00 PM");
    await expect(row).toContainText(`Parent: Dana ${DANA.last}`);
    await expect(row.locator("a[href^='tel:']")).toHaveCount(1);
    const list = page.locator(`[data-session-row="${s.id}"]`);
    await expect(list.locator("[data-to-approve]")).toHaveText("2 to approve");
    await expect(list).toContainText("0 signed up");
    // Open: both under Sign-ups to approve, neither under Signed up.
    await openSession(page, s);
    await expect(page.locator("#js-detail [data-signup-asked]")).toHaveCount(2);
    await expect(page.locator("#js-detail [data-signup]")).toHaveCount(0);

    await row.getByRole("button", { name: "Approve" }).click();
    await expect(row).toHaveCount(0, { timeout: 15_000 });
    await expect(list.locator("[data-to-approve]")).toHaveText("1 to approve");
    await expect(list).toContainText("1 signed up");
    await expect(page.locator(`#js-detail [data-signup="${r.id}"]`)).toContainText("Waitkid");
    expect(await status(db, r)).toBe("in");

    const no = page.locator(`#js-detail [data-signup-asked="${r2.id}"]`);
    await no.getByRole("button", { name: "Decline" }).click();
    expect(await status(db, r2)).toBe("requested");
    await confirmClick(no.getByRole("button", { name: "Really decline?" }));
    await expect(page.locator("#js-waiting")).toContainText("No sign-ups waiting.", { timeout: 15_000 });
    await expect(page.locator("#tab-juniors h2").first()).toHaveText("Sign-ups to approve");
    await expect(page.locator(`#js-detail [data-signup-asked="${r2.id}"]`)).toContainText("Declined");
    await expect(list.locator("[data-to-approve]")).toHaveCount(0);
    expect(await status(db, r2)).toBe("declined");
  });

  test("Approve on This week's Action Needed puts the child in and tells the parent", async ({ page, request }) => {
    const db = service(request);
    const s = await asking(db);
    const kid = await childOfDana(db, "Weekyes");
    const r = await waiting(db, s, kid);
    await signInAdmin(page);
    await expect(page.locator("#signup-asks")).toContainText("Sign-ups to approve (1)");
    await page.locator(`#signup-asks [data-signup-request="${r.id}"]`).getByRole("button", { name: "Approve" }).click();
    await expect(page.locator("#signup-asks")).toBeHidden({ timeout: 15_000 });
    expect(await status(db, r)).toBe("in");
    expect((await db.get(`notifications?entity_id=eq.${kid.id}&type=eq.session_signed_up&select=body`)).length).toBe(1);
  });

  test("on This week's Action Needed too; Decline there asks once more, then tells the parent", async ({ page, request }) => {
    const db = service(request);
    const s = await asking(db);
    const kid = await childOfDana(db, "Weekkid");
    const r = await waiting(db, s, kid);
    await signInAdmin(page);
    const row = page.locator(`#signup-asks [data-signup-request="${r.id}"]`);
    await expect(row).toContainText("signed up for Junior Elite");
    await row.getByRole("button", { name: "Decline" }).dblclick();
    expect(await status(db, r)).toBe("requested");
    await confirmClick(row.getByRole("button", { name: "Really decline?" }));
    await expect(page.locator("#signup-asks")).toBeHidden({ timeout: 15_000 });
    expect(await status(db, r)).toBe("declined");
    expect((await db.get(`notifications?entity_id=eq.${kid.id}&type=eq.signup_declined&select=body`)).map(n => n.body))
      .toEqual(["Weekkid's spot in Junior Elite wasn't approved."]);
  });

  test("a full session asks her first and never stops her", async ({ page, request }) => {
    const db = service(request);
    const s = await asking(db, { capacity: 1 });
    const inKid = await childOfDana(db, "Inkid"), kid = await childOfDana(db, "Overkid");
    await db.insert("junior_session_signups", { session_id: s.id, player_id: inKid.id, account_id: DANA.account,
      status: "in", source: "tara", was_member: true, price_cents: 20000 });
    const r = await waiting(db, s, kid);
    await signInAdmin(page);
    await juniorsTab(page);
    const yes = page.locator(`#js-waiting [data-signup-request="${r.id}"]`).getByRole("button", { name: "Approve" });
    let asked = "";
    page.once("dialog", d => { asked = d.message(); d.dismiss(); });
    await yes.click();
    expect(asked).toBe(`Are you sure you want to approve Overkid ${DANA.last}? This session is full (1/1).`);
    expect(await status(db, r)).toBe("requested");
    page.once("dialog", d => d.accept());
    await yes.click();
    await expect(page.locator("#js-waiting")).toContainText("No sign-ups waiting.", { timeout: 15_000 });
    expect(await status(db, r)).toBe("in");
  });

  test("one the parent took back meanwhile says so and stays canceled", async ({ page, request }) => {
    const db = service(request);
    const s = await asking(db);
    const kid = await childOfDana(db, "Backkid");
    const r = await waiting(db, s, kid);
    await signInAdmin(page);
    await juniorsTab(page);
    const yes = page.locator(`#js-waiting [data-signup-request="${r.id}"]`).getByRole("button", { name: "Approve" });
    await expect(yes).toBeVisible();
    await db.patch(`junior_session_signups?id=eq.${r.id}`, { status: "canceled", canceled_at: new Date().toISOString() });
    await yes.click();
    // Said beside the list she tapped in.
    await expect(page.locator("#js-asks-msg")).toContainText("Someone already handled that one.", { timeout: 15_000 });
    await expect(page.locator("#js-msg")).toBeEmpty();
    expect(await status(db, r)).toBe("canceled");
  });
});

test.describe("Action Needed on This week", () => {
  test("a drop-in request is approved there, and a declined junior fee is resolved there", async ({ page, request }) => {
    const db = service(request);
    const s = await session(db);
    const kid = await childOfDana(db, "Actionkid");
    const ask = await dropin(db, s, kid, addDays(s.first_date, 7));
    const signup = await db.insert("junior_session_signups", { session_id: s.id, player_id: kid.id, account_id: DANA.account,
      status: "in", source: "tara", was_member: true, price_cents: 20000 });
    const fee = await db.insert("payments", { junior_signup_id: signup.id, account_id: DANA.account, kind: "session_fee",
      amount_cents: 20000, status: "failed", failure_code: "insufficient_funds" });
    await signInAdmin(page);

    const asks = page.locator("#dropin-asks");
    const askRow = asks.locator(`[data-dropin-request="${ask.id}"]`);
    await expect(askRow).toContainText("Actionkid");
    await expect(askRow).toContainText("asked to drop in to Red Dot");
    await expect(askRow).toContainText(`Parent: Dana ${DANA.last}`);
    const fees = page.locator("#junior-fees");
    const feeRow = fees.locator(`[data-junior-fee="${fee.id}"]`);
    await expect(feeRow).toContainText(`Actionkid ${DANA.last}'s card was declined`);
    await expect(feeRow).toContainText("Red Dot: Insufficient funds (NSF)");
    await expect(feeRow).toContainText("$200");

    await askRow.getByRole("button", { name: "Approve" }).click();
    await expect(asks).toBeHidden({ timeout: 15_000 });
    expect((await db.get(`junior_dropins?id=eq.${ask.id}&select=status`))[0].status).toBe("approved");

    await feeRow.getByRole("button", { name: "Resolved" }).click();
    await expect(fees).toBeHidden({ timeout: 15_000 });
    expect((await db.get(`payments?id=eq.${fee.id}&select=resolved_at`))[0].resolved_at).toEqual(expect.any(String));
  });

  // Spec 05 and question 194: a walk-in not in the app is "Payment follow-up
  // needed" until Tara links it to the child, which makes it their drop-in.
  test("a walk-in is linked to the child there and becomes their drop-in; another is removed on the second click", async ({ page, request }) => {
    const db = service(request);
    const s = await session(db);
    const kid = await childOfDana(db, "Walkkid");
    const walk = { session_id: s.id, class_date: s.first_date, parent_name: "Pat Parent", parent_phone: "704-555-0199" };
    const w1 = await db.insert("junior_walkins", { ...walk, child_first_name: "Walkkid", child_last_name: DANA.last, note: "Came with a friend" });
    const w2 = await db.insert("junior_walkins", { ...walk, child_first_name: "Wrong", child_last_name: "Entry" });
    await signInAdmin(page);

    const card = page.locator("#junior-walkins");
    await expect(card).toContainText("Walk-ins: payment follow-up needed");
    const row1 = card.locator(`[data-walkin="${w1.id}"]`);
    await expect(row1).toContainText(`Walkkid ${DANA.last} walked in to Red Dot`);
    await expect(row1).toContainText("Parent: Pat Parent 704-555-0199");
    await expect(row1).toContainText("Came with a friend");

    await row1.getByRole("button", { name: "Link to child" }).click();
    await row1.getByLabel("Search children by name").fill("Walkkid");
    await row1.getByRole("button", { name: "Link" , exact: true }).click();
    await expect(card.locator(`[data-walkin="${w1.id}"]`)).toHaveCount(0, { timeout: 15_000 });
    expect((await db.get(`junior_walkins?id=eq.${w1.id}&select=player_id`))[0].player_id).toBe(kid.id);
    const drops = await db.get(`junior_dropins?player_id=eq.${kid.id}&select=status,class_date,price_cents,was_member`);
    expect(drops).toHaveLength(1);
    expect(drops[0]).toEqual(expect.objectContaining({ status: "approved", class_date: s.first_date }));
    expect(drops[0].price_cents).toBe(drops[0].was_member ? 2500 : 3000);

    const row2 = card.locator(`[data-walkin="${w2.id}"]`);
    const remove = row2.getByRole("button", { name: "Remove" });
    await remove.click();
    await expect(row2.getByRole("button", { name: "Really remove?" })).toBeVisible();
    expect((await db.get(`junior_walkins?id=eq.${w2.id}&select=removed_at`))[0].removed_at).toBeNull();
    await confirmClick(row2.getByRole("button", { name: "Really remove?" }));
    await expect(card).toBeHidden({ timeout: 15_000 });
    expect((await db.get(`junior_walkins?id=eq.${w2.id}&select=removed_at`))[0].removed_at).toEqual(expect.any(String));
  });

  test("Open on a junior fee goes to the session on the Juniors tab", async ({ page, request }) => {
    const db = service(request);
    const s = await session(db, { title: "Spec Opened" });
    const kid = await childOfDana(db, "Openkid");
    const signup = await db.insert("junior_session_signups", { session_id: s.id, player_id: kid.id, account_id: DANA.account,
      status: "in", source: "tara", was_member: true, price_cents: 20000 });
    const fee = await db.insert("payments", { junior_signup_id: signup.id, account_id: DANA.account, kind: "session_fee",
      amount_cents: 20000, status: "failed", failure_code: "expired_card" });
    await signInAdmin(page);
    await page.locator(`#junior-fees [data-junior-fee="${fee.id}"]`).getByRole("button", { name: "Open" }).click();
    await expect(page.getByRole("tab", { name: "Juniors" })).toHaveAttribute("aria-selected", "true");
    await expect(page.locator("#js-detail-title")).toHaveText("Spec Opened");
    await expect(page.locator(`#js-detail [data-signup="${signup.id}"]`)).toContainText("Declined: Card expired.");
  });
});
