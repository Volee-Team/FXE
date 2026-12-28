// Junior fees with the database change of 2026-12-23: a paid fee on a canceled
// session, a refunded fee priced again, a drop-in taken back. Ships with it.
import { readdirSync, readFileSync } from "node:fs";
import { test, expect } from "@playwright/test";
import { fakeServer, open, confirmClick, id, iso, DAY } from "./fake-server.mjs";

const PROGRAM = { id: id(1), name: "Red Dot", description: "", age_guidance: "Ages 3-6", needs_approval: false, sort_order: 1, active: true };
const date = (ms) => iso(ms).slice(0, 10);
const TEN = { id: id(10), program_id: PROGRAM.id, program_name: PROGRAM.name, title: "Session 10", status: "published", weekday: 1,
  start_time: "16:00:00", end_time: "17:00:00", first_date: date(Date.now() - 7 * DAY), last_date: date(Date.now() + 21 * DAY), capacity: 10,
  member_price_cents: 20000, nonmember_price_cents: 24000, dropin_member_price_cents: 2500, dropin_nonmember_price_cents: 3000,
  member_opens_at: iso(Date.now() - 9 * DAY), public_opens_at: iso(Date.now() - 8 * DAY), signup_open: true, signed_up: 1, dropins_requested: 0, days_off: [] };
const DRAFT = { ...TEN, id: id(11), title: "Session 11", status: "draft" };
const child = (first) => ({ child_first_name: first, child_last_name: "Able", age: 5, parent_first_name: "Dana", parent_last_name: "Able", parent_phone: "704-555-0101" });
const signup = (n, first, over) => ({ signup_id: id(n), child_id: id(n + 500), ...child(first), status: "in", source: "parent", was_member: true, price_cents: 20000,
  price_set_by_admin: false, fee_state: "not_charged", payment_id: null, failure_code: null, cant_attend: [], no_shows: [], ...over });
const dropin = (n, first, over) => ({ dropin_id: id(n), session_id: TEN.id, program_name: PROGRAM.name, class_date: date(Date.now() - 7 * DAY),
  starts_at: iso(Date.now() - 7 * DAY), ...child(first), status: "approved", price_cents: 2500, price_set_by_admin: false, no_show: false,
  fee_state: "not_charged", payment_id: null, failure_code: null, ...over });
const listed = (page, s) => page.locator(`[data-session-row="${s.id}"]`);

async function juniors(page, rpc = {}) {
  const server = await fakeServer(page, { rpc: { admin_junior_sessions: [TEN, DRAFT], admin_junior_programs: [PROGRAM], ...rpc } });
  await open(page);
  await page.getByRole("tab", { name: "Juniors" }).click();
  await listed(page, TEN).getByRole("button", { name: "Open" }).click();
  await expect(page.locator("#js-detail-title")).toHaveText(TEN.title);
  return server;
}

// Every state the newest admin_junior_fees_to_follow_up can return, read from
// its own CASE, so a state added there with no row here goes red.
const HEAD = "function public.admin_junior_fees_to_follow_up()\nreturns";
function feeStates() {
  const dir = new URL("../../supabase/migrations/", import.meta.url);
  const sql = readdirSync(dir).filter(f => f.endsWith(".sql")).sort().map(f => readFileSync(new URL(f, dir), "utf8")).filter(t => t.includes(HEAD)).at(-1);
  const body = sql.slice(sql.lastIndexOf(HEAD));
  const cases = body.slice(body.indexOf("select x.id,"), body.indexOf("x.kind, x.amount_cents"));
  return [...cases.matchAll(/\b(?:then|else) '(\w+)'/g)].map(m => m[1]);
}
const fee = (n, state) => ({ payment_id: id(n), state, kind: "session_fee", amount_cents: 20000, session_id: TEN.id, program_name: "Red Dot",
  class_date: null, ...child("Kit"), failure_code: null });

test("every junior fee to follow up has a row in words, and an unknown state still has its amount", async ({ page }) => {
  const WORDS = { failed: "Kit Able's card was declined", held: "Check this charge in Stripe.", refund_held: "Check this refund in Stripe.",
    refund_failed: "Kit Able's refund didn't go through", disputed: "Kit Able disputed a charge", paid_canceled: "Paid, session canceled" };
  const fromSql = feeStates();
  expect(fromSql.length).toBeGreaterThanOrEqual(5);
  expect(fromSql.filter(s => !WORDS[s])).toEqual([]);
  const states = [...Object.keys(WORDS), "something_new"];
  const server = await fakeServer(page, { rpc: { admin_junior_sessions: [TEN], admin_junior_programs: [PROGRAM],
    admin_junior_fees_to_follow_up: states.map((s, n) => fee(70 + n, s)) } });
  await open(page);
  for (const [n, s] of states.entries()) {
    const row = page.locator(`[data-junior-fee="${id(70 + n)}"]`);
    await expect(row).toContainText(WORDS[s] || "Red Dot");
    await expect(row).toContainText("$200");
    await expect(row).not.toContainText("undefined");
    await expect(row.getByRole("button", { name: "Open" })).toBeVisible();
  }
  const paidId = id(70 + states.indexOf("paid_canceled"));
  const refund = page.locator(`[data-junior-fee="${paidId}"] [data-jsrefund]`);
  await refund.click();
  await expect(refund).toHaveText("Really refund?");
  await confirmClick(refund);
  await expect.poll(() => server.last("admin_refund_payment")).toEqual({ p_payment: paidId });
});

test("a class that is over with fees not charged is in Action Needed until they are", async ({ page }) => {
  let owed = [{ session_id: TEN.id, name: "Red Dot Camp", class_date: "2026-12-28", children: 1, amount_cents: 7500 }];
  await fakeServer(page, { rpc: { admin_junior_sessions: [TEN], admin_junior_programs: [PROGRAM], admin_junior_fees_not_charged: () => owed,
    admin_junior_session_roster: () => [signup(20, "Kit", { price_cents: 7500, fee_state: owed.length ? "not_charged" : "paid" })],
    admin_charge_junior_signup: () => { owed = []; return {}; } } });
  await open(page);
  const row = page.locator(`[data-junior-uncharged="${TEN.id}"]`);
  await expect(row).toContainText("Red Dot Camp on Mon, Dec 28");
  await expect(row).toContainText("Not charged yet: 1");
  await expect(row).toContainText("$75");
  await row.getByRole("button", { name: "Open" }).click();
  await page.locator("[data-jscharge]").click();
  await expect(page.locator("[data-jscharge]")).toHaveCount(0);
  await page.getByRole("tab", { name: "This week" }).click();
  await expect(row).toHaveCount(0);
  await expect(page.locator("#junior-fees")).toBeHidden();
});

test("a refunded fee takes a new price, and Charge waits for the price to change", async ({ page }) => {
  // The server's rule (20261223000001): the same price leaves it Refunded.
  let kit = { price_cents: 20000, fee_state: "refunded", payment_id: id(30) }, dee = { price_cents: 2500, fee_state: "refunded", payment_id: id(31) };
  const priced = (r, cents) => ({ ...r, price_cents: cents, fee_state: cents === r.price_cents ? "refunded" : "not_charged" });
  await juniors(page, { admin_junior_session_roster: () => [signup(20, "Kit", kit)], admin_junior_dropins: () => [dropin(21, "Dee", dee)],
    admin_set_signup_price: ({ p_price_cents }) => { kit = priced(kit, p_price_cents); return []; },
    admin_set_dropin_price: ({ p_price_cents }) => { dee = priced(dee, p_price_cents); return []; } });
  for (const [at, same, next] of [[`[data-signup="${id(20)}"]`, "200", "150"], [`[data-dropin="${id(21)}"]`, "25", "18"]]) {
    const row = page.locator(at), charge = row.getByRole("button", { name: /^Charge/ });
    for (const [price, shown] of [[same, 0], [next, 1]]) {
      await expect(row).toContainText("Refunded.");
      await expect(charge).toHaveCount(0);
      await row.getByRole("button", { name: "Set price" }).click();
      await page.locator("#jp-amount").fill(price);
      await page.locator("#jp-save").click();
      await expect(page.locator("#jp-save")).toBeEnabled();   // saved, and read again
      await expect(page.locator("#jrprice")).toBeHidden();
      await expect(charge).toHaveCount(shown);
    }
    await expect(charge).toHaveText(`Charge $${next}`);
  }
});

test("a drop-in on the wrong child is taken back on the second click, never while paid", async ({ page }) => {
  let status = "approved";
  const server = await juniors(page, { admin_junior_dropins: () => [dropin(21, "Dee", { status }), dropin(22, "Kit", { fee_state: "paid", payment_id: id(31) })],
    admin_cancel_dropin: () => { status = "canceled"; return []; } });
  const row = page.locator(`[data-dropin="${id(21)}"]`);
  await expect(page.locator(`[data-dropin="${id(22)}"]`).getByRole("button", { name: "Remove" })).toHaveCount(0);
  await row.getByRole("button", { name: "Remove" }).dblclick();
  expect(server.count("admin_cancel_dropin")).toBe(0);
  await confirmClick(row.getByRole("button", { name: "Really remove?" }));
  await expect(row).toContainText("Canceled.");
  expect(server.last("admin_cancel_dropin")).toEqual({ p_dropin: id(21) });
});

test("the pro's walk-in note is read as words, on the request and on the session", async ({ page }) => {
  await juniors(page, { admin_junior_dropins: [dropin(21, "Dee", { status: "requested", walkin_note: "<b>Allergic</b> to nuts" })] });
  await expect(page.locator(`[data-dropin="${id(21)}"]`)).toContainText("<b>Allergic</b> to nuts");
  await page.keyboard.press("Escape");
  await page.getByRole("tab", { name: "This week" }).click();
  await expect(page.locator(`[data-dropin-request="${id(21)}"]`)).toContainText("<b>Allergic</b> to nuts");
});

test("a walk-in being linked is not closed by coming back to the page", async ({ page }) => {
  const walkin = { walkin_id: id(40), child_first_name: "Wes", child_last_name: "Walk", program_name: PROGRAM.name, starts_at: iso(Date.now() - DAY),
    parent_name: "Pat Walk", parent_phone: "704-555-0102", added_by_name: null, note: null };
  await page.clock.install();
  const server = await juniors(page, { admin_junior_walkins: [walkin] });
  await page.getByRole("tab", { name: "This week" }).click();
  const row = page.locator(`[data-walkin="${id(40)}"]`);
  await row.getByRole("button", { name: "Link to child" }).click();
  await row.getByLabel("Search children by name").fill("Wes");
  await page.locator("h2").first().click();
  const before = server.count("admin_junior_walkins");
  await page.clock.setSystemTime(Date.now() + 10 * 60_000);
  await page.evaluate(() => window.dispatchEvent(new Event("focus")));
  await page.waitForTimeout(300);
  await expect(row.getByLabel("Search children by name")).toHaveValue("Wes");
  expect(server.count("admin_junior_walkins")).toBe(before);
});

test("Cancel session says families are told, unless it was never published", async ({ page }) => {
  await juniors(page);
  for (const [s, words] of [[TEN, "Really cancel? Everyone is told."], [DRAFT, "Really cancel?"]]) {
    await listed(page, s).getByRole("button", { name: "Cancel session" }).click();
    await expect(listed(page, s).locator("[data-jscancel]")).toHaveText(words);
  }
});

test("a fee queued but not sent goes out when the session is opened, once", async ({ page }) => {
  // The first answer still says Processing: opening must not ask forever.
  const server = await juniors(page, { admin_junior_session_roster: () => [signup(20, "Kit", { fee_state: "processing", payment_id: id(30) })] });
  await expect(page.locator(`[data-signup="${id(20)}"]`)).toContainText("Processing");
  await expect.poll(() => server.count("stripe-charge")).toBe(1);
  // Reading the session again does not send it again; opening it again does.
  await page.locator("#js-detail").getByRole("button", { name: "Close" }).click();
  expect(server.count("stripe-charge")).toBe(1);
  await listed(page, TEN).getByRole("button", { name: "Open" }).click();
  await expect.poll(() => server.count("stripe-charge")).toBe(2);
});

test("a session with nothing queued sends nothing to Stripe when opened", async ({ page }) => {
  const server = await juniors(page, { admin_junior_session_roster: () => [signup(20, "Kit"), signup(21, "Dee", { fee_state: "paid", payment_id: id(31) })] });
  await expect(page.locator(`[data-signup="${id(21)}"]`)).toContainText("Paid");
  expect(server.count("stripe-charge")).toBe(0);
});

test("a slow Stripe leaves no old Charge button, and one tap is one send", async ({ page }) => {
  // CI has no edge functions, so each send took seconds to fail: the tap sent
  // twice before the page was drawn again, with Charge $200 still on it.
  let fee = { fee_state: "not_charged" }, sends = 0, answer;
  await juniors(page, { admin_junior_session_roster: () => [signup(20, "Kit", fee)],
    admin_charge_junior_signup: () => { fee = { fee_state: "processing", payment_id: id(30) }; return id(30); } });
  const slow = new Promise((done) => { answer = done; });
  await page.route("**/functions/v1/stripe-charge", async (route) => {
    if (++sends > 1) await slow;
    await route.fulfill({ status: 503, json: { error: "stripe_unreachable" } });
  });
  const row = page.locator(`[data-signup="${id(20)}"]`), charge = row.getByRole("button", { name: /^Charge/ });
  await charge.click();
  await expect(charge).toHaveCount(0);
  await expect(row).toContainText("Processing");
  await expect(page.locator("#js-msg")).toContainText("Couldn't reach Stripe. Try again.");
  expect(sends).toBe(1);
  // Opened again it sends again, and the session shows without waiting for it.
  await page.locator("#js-detail").getByRole("button", { name: "Close" }).click();
  await listed(page, TEN).getByRole("button", { name: "Open" }).click();
  await expect.poll(() => sends).toBe(2);
  await expect(row).toContainText("Processing");
  answer();
});
