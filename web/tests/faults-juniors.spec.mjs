// The Juniors tab when the money, the session or the program changed under
// Tara (audit 2026-12-23): refunds, charges, and dialogs answered late.
import { test, expect } from "@playwright/test";
import { fakeServer, open, gate, confirmClick, id, iso, DAY } from "./fake-server.mjs";

const PROGRAM = { id: id(1), name: "Red Dot", description: "", age_guidance: "Ages 3-6", needs_approval: false, sort_order: 1, active: true };
const date = (ms) => iso(ms).slice(0, 10);
const session = (n, over = {}) => ({ id: id(n), program_id: PROGRAM.id, program_name: PROGRAM.name, title: `Session ${n}`, status: "published",
  weekday: 1, start_time: "16:00:00", end_time: "17:00:00", first_date: date(Date.now() - 7 * DAY), last_date: date(Date.now() + 21 * DAY), capacity: 10,
  member_price_cents: 20000, nonmember_price_cents: 24000, dropin_member_price_cents: 2500, dropin_nonmember_price_cents: 3000,
  member_opens_at: iso(Date.now() - 9 * DAY), public_opens_at: iso(Date.now() - 8 * DAY), signup_open: true, signed_up: 1, dropins_requested: 0, days_off: [], ...over });
const parent = { parent_first_name: "Dana", parent_last_name: "Able", parent_phone: "704-555-0101" };
const signup = (n, first, over = {}) => ({ signup_id: id(n), child_id: id(n + 500), child_first_name: first, child_last_name: "Able", age: 5, ...parent,
  status: "in", source: "parent", was_member: true, price_cents: 20000, price_set_by_admin: false, fee_state: "not_charged", payment_id: null,
  failure_code: null, cant_attend: [], no_shows: [], ...over });
const dropin = (n, first, over = {}) => ({ dropin_id: id(n), session_id: id(10), program_name: PROGRAM.name, class_date: date(Date.now() - 7 * DAY),
  starts_at: iso(Date.now() - 7 * DAY), child_first_name: first, child_last_name: "Able", age: 5, ...parent, status: "approved", price_cents: 2500,
  price_set_by_admin: false, no_show: false, fee_state: "not_charged", payment_id: null, failure_code: null, ...over });
const paid = (n) => ({ fee_state: "paid", payment_id: id(n) });
const TEN = session(10), ELEVEN = session(11);

async function juniors(page, rpc = {}) {
  const server = await fakeServer(page, { rpc: { admin_junior_sessions: [TEN, ELEVEN], admin_junior_programs: [PROGRAM], ...rpc } });
  await open(page);
  await page.getByRole("tab", { name: "Juniors" }).click();
  await expect(page.locator(`[data-session-row="${TEN.id}"]`)).toBeVisible();
  return server;
}
const listed = (page, s) => page.locator(`[data-session-row="${s.id}"]`);
const openIt = async (page, s) => { await listed(page, s).getByRole("button", { name: "Open" }).click(); await expect(page.locator("#js-detail-title")).toHaveText(s.title); };

test("a paid child is refunded from the row, once, and is not removed while paid", async ({ page }) => {
  let state = paid(30);
  const server = await juniors(page, { admin_junior_session_roster: () => [signup(20, "Kit", state)], admin_junior_dropins: [dropin(21, "Dee", paid(31))],
    admin_refund_payment: () => { state = { fee_state: "refund_pending", payment_id: id(30) }; return { id: id(40) }; } });
  await openIt(page, TEN);
  const row = page.locator(`[data-signup="${id(20)}"]`);
  await expect(row.getByRole("button", { name: "Remove" })).toHaveCount(0);
  await expect(page.locator(`[data-dropin="${id(21)}"]`).getByRole("button", { name: "Refund" })).toBeVisible();
  await row.getByRole("button", { name: "Refund" }).dblclick();
  expect(server.count("admin_refund_payment")).toBe(0);
  await confirmClick(row.getByRole("button", { name: "Really refund?" }));
  await expect(row).toContainText("Refund pending.");
  expect(server.last("admin_refund_payment")).toEqual({ p_payment: id(30) });
  expect(server.count("admin_refund_payment")).toBe(1);
  expect(server.count("stripe-charge")).toBeGreaterThan(0);
});

test("canceling a session counts who has paid first, then opens it so they can be refunded", async ({ page }) => {
  let off = false;
  const server = await juniors(page, { admin_junior_sessions: () => [{ ...TEN, status: off ? "canceled" : "published" }, ELEVEN],
    admin_cancel_junior_session: () => { off = true; return TEN; },
    admin_junior_session_roster: ({ p_session }) => p_session === TEN.id ? [signup(20, "Kit", { ...paid(30), status: off ? "canceled" : "in" }), signup(22, "Lee")] : [],
    // Played already: it stays paid.
    admin_junior_dropins: ({ p_session }) => p_session === TEN.id ? [dropin(21, "Dee", paid(31))] : [] });
  await listed(page, TEN).getByRole("button", { name: "Cancel session" }).click();
  await expect(page.locator("#js-msg")).toHaveText("1 child has paid. Refund each one after you cancel.");
  await confirmClick(listed(page, TEN).locator("[data-jscancel]"));
  await expect(page.locator("#js-detail-title")).toHaveText(TEN.title);
  await expect(page.locator(`[data-signup="${id(20)}"]`).getByRole("button", { name: "Refund" })).toBeVisible();
  expect(server.count("admin_cancel_junior_session")).toBe(1);
});

test("Charge takes the price on the button, or nothing", async ({ page }) => {
  let cents = 20000;
  const server = await juniors(page, { admin_junior_session_roster: () => [signup(20, "Kit", { price_cents: cents })],
    admin_junior_dropins: () => [dropin(21, "Dee", { price_cents: cents / 8 })] });
  for (const [row, was, now, fn] of [[`[data-signup="${id(20)}"]`, "$200", "$150", "admin_charge_junior_signup"], [`[data-dropin="${id(21)}"]`, "$25", "$18.75", "admin_charge_junior_dropin"]]) {
    cents = 20000;
    await openIt(page, TEN);
    await expect(page.locator(row).getByRole("button", { name: `Charge ${was}` })).toBeVisible();
    cents = 15000;   // changed on her phone
    await page.locator(row).getByRole("button", { name: `Charge ${was}` }).click();
    await expect(page.locator("#js-msg")).toHaveText("That just changed. Here's the latest.");
    expect(server.count(fn)).toBe(0);
    await page.locator(row).getByRole("button", { name: `Charge ${now}` }).click();
    await expect.poll(() => server.count(fn)).toBe(1);
    await expect(page.locator("#js-msg")).toHaveText("");
    await page.locator("[data-jsclose]").click();
    await expect(page.locator("#js-detail")).toBeHidden();
  }
});

test("a child goes into the session she was added to, and Add anyway needs its own click", async ({ page }) => {
  const slow = gate();
  const kid = { id: id(60), first_name: "Olderkid", last_name: "Able", kind: "junior", age: 9 };
  let fits = false;
  const server = await juniors(page, { search_players: [kid],
    admin_junior_age_check: async () => { if (fits) await slow.opened; return [{ fits, age: 9, program_name: "Red Dot", age_guidance: "Ages 3-6" }]; } });
  await openIt(page, TEN);
  const add = page.locator(`[data-add-child="${kid.id}"]`).getByRole("button");
  await page.getByLabel("Search children to add").fill("Olderkid");
  await add.click();
  await expect(add).toHaveText("Add anyway");
  await add.click();
  await page.waitForTimeout(200);
  expect(server.count("admin_add_to_session")).toBe(0);

  fits = true;
  await openIt(page, ELEVEN); await openIt(page, TEN);
  await page.getByLabel("Search children to add").fill("Olderkid");
  await add.click();
  await openIt(page, ELEVEN);
  slow.release();
  await expect.poll(() => server.last("admin_add_to_session")).toEqual({ p_session: TEN.id, p_child: kid.id });
});

test("Edit opens on the session and the program as they are now", async ({ page }) => {
  let cap = 10, ages = "Ages 3-6";
  const server = await juniors(page, { admin_junior_sessions: () => [{ ...TEN, capacity: cap }, ELEVEN], admin_junior_programs: () => [{ ...PROGRAM, age_guidance: ages }] });
  cap = 14; ages = "Ages 4-7";   // changed in another tab
  await listed(page, TEN).getByRole("button", { name: "Edit" }).click();
  await expect(page.locator("#se-cap")).toHaveValue("14");
  await page.locator("#se-cancel").click();
  await page.locator(`[data-progedit="${PROGRAM.id}"]`).click();
  await expect(page.locator("#pg-ages")).toHaveValue("Ages 4-7");
  await page.locator("#pg-cancel").click();
  ages = "Ages 5-8";
  await page.locator(`[data-progarchive="${PROGRAM.id}"]`).click();
  await expect.poll(() => server.last("admin_save_junior_program")?.p_age_guidance).toBe("Ages 5-8");
});

test("the ages that decide and the ages parents see are two boxes, and only a change to the second is sent", async ({ page }) => {
  let shown = "", refuse = false;
  const server = await juniors(page, { admin_junior_programs: () => [{ ...PROGRAM, age_guidance: "Ages 10+", shown_ages: shown }],
    admin_save_junior_program: () => PROGRAM,
    admin_set_program_shown_ages: (b) => { if (refuse) return { __status: 500, message: "down" }; shown = b.p_shown_ages; return PROGRAM; } });
  const edit = page.locator(`[data-progedit="${PROGRAM.id}"]`);
  await edit.click();
  await expect(page.getByLabel("Ages parents see (empty: the same)")).toHaveValue("");
  await page.locator("#pg-save").click();
  await expect(page.locator("#program")).toBeHidden();
  expect(server.count("admin_set_program_shown_ages")).toBe(0);

  await edit.click();
  await page.getByLabel("Ages", { exact: true }).fill("Ages 8+");
  await page.getByLabel("Ages parents see (empty: the same)").fill(" Ages 10+ ");
  await page.locator("#pg-save").click();
  await expect(page.locator("#program")).toBeHidden();
  expect(server.last("admin_save_junior_program").p_age_guidance).toBe("Ages 8+");
  expect(server.last("admin_set_program_shown_ages")).toEqual({ p_id: PROGRAM.id, p_shown_ages: "Ages 10+" });
  await expect(page.locator("#tab-juniors, #juniors").first()).toContainText("parents see “Ages 10+”");
});

test("a save that finishes late leaves the dialog opened after it alone", async ({ page }) => {
  const slow = { session: gate(), price: gate(), program: gate() };
  const TWO = { ...PROGRAM, id: id(2), name: "Orange Ball", sort_order: 2 };
  await juniors(page, { admin_junior_programs: [PROGRAM, TWO], admin_junior_session_roster: [signup(20, "Kit"), signup(22, "Lee")],
    admin_save_junior_session: async () => { await slow.session.opened; return TEN; },
    admin_set_signup_price: async () => { await slow.price.opened; return []; },
    admin_save_junior_program: async () => { await slow.program.opened; return PROGRAM; } });
  await openIt(page, TEN);
  const late = async (first, second, dialog, save, held, field, value) => {
    await first.click(); await expect(page.locator(dialog)).toBeVisible();
    await page.locator(save).click();
    await page.keyboard.press("Escape");
    await second.click(); await expect(page.locator(field)).toHaveText(value);
    held.release();
    await expect(page.locator(save)).toBeEnabled();
    await expect(page.locator(dialog)).toBeVisible();
    await page.keyboard.press("Escape");
  };
  const price = (n) => page.locator(`[data-jsprice="${id(n)}"]`);
  await late(price(20), price(22), "#jrprice", "#jp-save", slow.price, "#jp-title", "Set price for Lee Able");
  await late(listed(page, TEN).getByRole("button", { name: "Edit" }), listed(page, ELEVEN).getByRole("button", { name: "Edit" }),
    "#session", "#se-save", slow.session, "#se-title-h", "Edit session");
  await late(page.locator(`[data-progedit="${PROGRAM.id}"]`), page.locator("#jr-new"), "#program", "#pg-save", slow.program, "#pg-title", "New program");
});

test("a reload that failed after a tap is said, not wiped", async ({ page }) => {
  let broken = false;
  await juniors(page, { admin_junior_sessions: () => broken ? new Error("connection reset by the test") : [TEN, ELEVEN],
    admin_junior_dropins: [dropin(21, "Dee")], admin_set_dropin_no_show: () => { broken = true; return null; } });
  await openIt(page, TEN);
  await page.locator(`[data-dropin="${id(21)}"]`).getByRole("button", { name: "Came" }).click();
  // Once everything has been read again, not for the moment before it is.
  await page.waitForTimeout(1000);
  expect(await page.locator("#js-msg").textContent()).toBe("connection reset by the test");
});

// Decision 0071 (Tara, 2026-12-26): Elite drop-ins open with their week.
test("drop-ins week by week: off on a new session, shown on the row and in Edit, saved either way", async ({ page }) => {
  let on = false;
  const server = await juniors(page, { admin_junior_sessions: () => [{ ...TEN, dropins_by_week: on }, ELEVEN],
    admin_save_junior_session: ({ p_dropins_by_week }) => { on = p_dropins_by_week ?? on; return TEN; } });
  const box = page.getByLabel("Drop-ins open week by week (members Thursday 8 AM, everyone else Friday noon)", { exact: true });
  const edit = async () => { await listed(page, TEN).getByRole("button", { name: "Edit" }).click(); await expect(page.locator("#session")).toBeVisible(); };
  await expect(listed(page, TEN)).toContainText("Sign-up open. 1 signed up");

  await edit();
  await expect(box).not.toBeChecked();
  await box.check();
  await page.locator("#se-save").click();
  await expect(listed(page, TEN)).toContainText("Sign-up open. Drop-ins open week by week. 1 signed up");
  await expect(listed(page, ELEVEN)).not.toContainText("week by week");
  expect(server.last("admin_save_junior_session")).toMatchObject({ p_id: TEN.id, p_signup_open: true, p_dropins_by_week: true });

  // Left alone, it is not sent: the server keeps it.
  await edit();
  await expect(box).toBeChecked();
  await page.locator("#se-save").click();
  await expect.poll(() => server.count("admin_save_junior_session")).toBe(2);
  expect(server.last("admin_save_junior_session")).not.toHaveProperty("p_dropins_by_week");
  await expect(page.locator("#session")).toBeHidden();
  await expect(listed(page, TEN)).toContainText("Drop-ins open week by week.");

  // A new session starts with it off, whatever was open before.
  await page.locator("#js-new").click();
  await expect(box).not.toBeChecked();
  await page.locator("#se-cancel").click();

  await edit();
  await box.uncheck();
  await page.locator("#se-save").click();
  await expect(listed(page, TEN)).toContainText("Sign-up open. 1 signed up");
  expect(server.last("admin_save_junior_session").p_dropins_by_week).toBe(false);
});

// The save went through and its answer was lost: a second save must say what the box says now.
test("drop-ins week by week: unticked again after a lost answer, the next save turns it off", async ({ page }) => {
  let on = false, lost = true;
  const server = await juniors(page, { admin_junior_sessions: () => [{ ...TEN, dropins_by_week: on }, ELEVEN],
    admin_save_junior_session: ({ p_dropins_by_week }) => { on = p_dropins_by_week ?? on; if (lost) { lost = false; throw new Error("lost"); } return TEN; } });
  await listed(page, TEN).getByRole("button", { name: "Edit" }).click();
  await page.locator("#se-byweek").check();
  await page.locator("#se-save").click();
  await expect(page.locator("#session-msg")).not.toBeEmpty();
  await page.locator("#se-byweek").uncheck();
  await page.locator("#se-save").click();
  await expect(page.locator("#session")).toBeHidden();
  expect(server.last("admin_save_junior_session").p_dropins_by_week).toBe(false);
  await expect(listed(page, TEN)).not.toContainText("week by week");
});

// Sign-ups waiting for her (decision 0073).
const ask = (n, over = {}) => ({ signup_id: id(n), session_id: TEN.id, program_name: "Junior Elite", title: TEN.title, weekday: 1, start_time: "16:00:00",
  first_date: TEN.first_date, last_date: TEN.last_date, child_id: id(n + 5000), child_first_name: `Ask${n}`, child_last_name: "Able", age: 9,
  parent_account_id: id(9), ...parent, status: "requested", requested_at: iso(Date.now() - DAY), decided_at: null, signed_up: 1, capacity: 10, ...over });

// A renamed or missing function is a failure like any other. For the minutes
// before 20261226000002 was live it read as an empty list; now that would hide
// every child waiting for her.
test("a missing sign-up function is a failure, and never reads as nobody waiting", async ({ page }) => {
  const missing = Object.assign(new Error("Could not find the function public.admin_junior_signup_requests"), { code: "PGRST202", status: 404 });
  await juniors(page, { admin_junior_signup_requests: () => missing, admin_junior_session_roster: [signup(20, "Kit")] });
  await expect(page.locator("#js-waiting .err")).toBeVisible();
  await expect(page.locator("#js-waiting")).not.toContainText("No sign-ups waiting.");
});

test("a failed read of the sign-ups says so, and never that none are waiting", async ({ page }) => {
  await juniors(page, { admin_junior_signup_requests: () => new Error("connection reset by the test"),
    admin_junior_session_roster: [signup(20, "Kit")] });
  await expect(page.locator("#js-waiting .err")).toBeVisible();
  await expect(page.locator("#js-waiting")).not.toContainText("No sign-ups waiting.");
  await listed(page, TEN).getByRole("button", { name: "Open" }).click();
  await expect(page.locator("#js-detail .err")).toBeVisible();
  await page.getByRole("tab", { name: "This week" }).click();
  await expect(page.locator("#action-msg")).toHaveText("Couldn't load everything.");
});

test("620 sign-ups: every one on Juniors, five and Show more in Action Needed", async ({ page }) => {
  await juniors(page, { admin_junior_signup_requests: Array.from({ length: 620 }, (_, i) => ask(1000 + i)) });
  await expect(page.locator("#tab-juniors h2").first()).toHaveText("Sign-ups to approve (620)");
  await expect(page.locator("#js-waiting [data-signup-request]")).toHaveCount(620);
  await expect(listed(page, TEN).locator("[data-to-approve]")).toHaveText("620 to approve");
  await page.getByRole("tab", { name: "This week" }).click();
  const card = page.locator("#signup-asks");
  await expect(card).toContainText("Sign-ups to approve (620)");
  await expect(card.locator("[data-signup-request]")).toHaveCount(5);
  await card.getByRole("button", { name: "Show more" }).click();
  await expect(card.locator("[data-signup-request]")).toHaveCount(620);
  await expect(card.getByRole("button", { name: "Show more" })).toHaveCount(0);
});

test("a yes after the last class is refused in words", async ({ page }) => {
  await juniors(page, { admin_junior_signup_requests: [ask(1000)], admin_decide_signup: () => new Error("session_over") });
  await page.locator("#js-waiting").getByRole("button", { name: "Approve" }).click();
  await expect(page.locator("#js-asks-msg")).toHaveText("That session is over.");
});

test("in Action Needed a refusal is said there, or on the week's line once nothing is left there", async ({ page }) => {
  let left = [ask(1000), ask(1001)];
  await fakeServer(page, { rpc: { admin_junior_signup_requests: () => left, admin_decide_signup: ({ p_signup }) => {
    left = left.filter(r => r.signup_id !== p_signup); return new Error("signup_not_open"); } } });
  await open(page);
  for (const [n, line, empty] of [[1000, "#action-msg", "#msg"], [1001, "#msg", "#action-msg"]]) {
    await page.locator(`#signup-asks [data-signup-request="${id(n)}"]`).getByRole("button", { name: "Approve" }).click();
    await expect(page.locator(line)).toHaveText("Someone already handled that one.");
    await expect(page.locator(empty)).toBeEmpty();
  }
  await expect(page.locator("#action")).toBeHidden();
});
