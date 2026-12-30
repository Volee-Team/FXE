// Forms, lists and print on the web admin (audit 2026-12-23): what a dialog
// refuses before it asks the server, what a list says about who and when, and
// that the page can be used without a mouse.
import { test, expect } from "@playwright/test";
import { fakeServer, open, clinic, player, reg, gate, id, iso, HOUR, DAY } from "./fake-server.mjs";

const ANN = player(1, "Ann", "Able"), KID = player(3, "Kit", "Able", { kind: "junior", age: 9, adult_rating: null, is_member: false });
const NEXT = clinic(50, { name: "Next Clinic" });
const card = (page, c) => page.locator(`#clinic-${c.id}`);
// A New York wall-clock box value for an instant.
const local = (ms) => new Date(ms).toLocaleString("sv-SE", { timeZone: "America/New_York" }).slice(0, 16).replace(" ", "T");

test.describe("the clinic form", () => {
  test("says what is missing in words, and asks the server nothing", async ({ page }) => {
    const server = await fakeServer(page, { tables: { clinics_admin: [NEXT] } });
    await open(page);
    await page.locator("#new-clinic").click();
    const said = page.locator("#edit-msg"), save = page.locator("#edit-save");
    await save.click(); await expect(said).toHaveText("A clinic needs a name.");
    await page.locator("#f-name").fill("Friday");
    await save.click(); await expect(said).toHaveText("Choose a date and time.");
    await page.locator("#f-starts").fill(local(Date.now() + 4 * DAY));
    await page.locator("#f-duration").fill("0");
    await save.click(); await expect(said).toHaveText("Length must be more than 0 minutes.");
    await page.locator("#f-duration").fill("60"); await page.locator("#f-capacity").fill("");
    await save.click(); await expect(said).toHaveText("Max players must be at least 1.");
    expect(server.count("admin_upsert_clinic")).toBe(0);
  });

  test("names the sign-up times this clinic will get, and a new length's price", async ({ page }) => {
    const mine = { ...NEXT, member_opens_at: "2026-12-22T18:30:00.000Z", public_opens_at: "2026-12-23T13:00:00.000Z" };
    await fakeServer(page, { tables: { clinics_admin: [mine] } });
    await open(page);
    await card(page, mine).getByRole("button", { name: "Edit" }).click();
    await expect(page.locator("#edit-opens")).toHaveText("Members open Tue, Dec 22, 1:30 PM. Everyone else opens Wed, Dec 23, 8:00 AM. Prices come from the clinic length.");
    await expect(page.locator("#length-price")).toBeHidden();
    await page.locator("#f-duration").fill("90"); await page.locator("#f-duration").blur();
    await expect(page.locator("#length-price")).toBeVisible();
    await page.locator("#f-audience").selectOption("juniors");
    await expect(page.locator("#edit-opens")).toBeHidden();
  });

  test("a template of the same name is replaced when she says so, or kept beside it", async ({ page }) => {
    const server = await fakeServer(page, { tables: { clinics_admin: [NEXT],
      templates_admin: [{ id: id(80), name: "Friday", audience: "ladies", duration_minutes: 60, internal_capacity: 8, archived_at: null }] },
      rpc: { admin_upsert_clinic: { id: id(81) } } });
    await open(page);
    for (const [answer, sent] of [["accept", id(80)], ["dismiss", undefined]]) {
      page.once("dialog", (d) => d[answer]());
      await page.locator("#new-clinic").click();
      await page.locator("#f-name").fill("friday");
      await page.locator("#f-starts").fill(local(Date.now() + 4 * DAY));
      await page.locator("#f-save-template").check();
      await page.locator("#edit-save").click();
      await expect(page.locator("#edit")).toBeHidden();
      expect(server.last("admin_upsert_template").p_id).toBe(sent);
    }
  });

  test("a save that finishes late leaves the clinic opened after it alone", async ({ page }) => {
    const slow = gate(), other = clinic(52, { name: "Other Clinic" });
    await fakeServer(page, { tables: { clinics_admin: [NEXT, other] }, rpc: { admin_upsert_clinic: async ({ p_id }) => { await slow.opened; return { id: p_id }; } } });
    await open(page);
    await card(page, NEXT).getByRole("button", { name: "Edit" }).click();
    await page.locator("#edit-save").click();
    await page.keyboard.press("Escape");
    await card(page, other).getByRole("button", { name: "Edit" }).click();
    await expect(page.locator("#f-name")).toHaveValue("Other Clinic");
    slow.release();
    await expect(page.locator("#edit-save")).toBeEnabled();
    await expect(page.locator("#edit")).toBeVisible();
  });
});

test("Add player and Invite player say who is a child", async ({ page }) => {
  await fakeServer(page, { tables: { clinics_admin: [NEXT], players: [KID] }, rpc: { search_players: [KID] } });
  await open(page);
  await card(page, NEXT).getByRole("button", { name: "Add player" }).click();
  await page.locator("#w-query").fill("Kit");
  await expect(page.locator("#w-results")).toContainText("Junior, age 9");
  await page.locator("#walkup-cancel").click();
  await card(page, NEXT).getByRole("button", { name: "Invite player" }).click();
  await page.locator("#i-query").fill("Kit");
  await expect(page.locator("#i-results")).toContainText("Junior, age 9");
});

test("Came waits for the start, and a canceled clinic takes nobody", async ({ page }) => {
  const now = clinic(54, { name: "On Now", starts_at: iso(Date.now() - HOUR / 4) }), off = clinic(55, { name: "Off", status: "canceled" });
  await fakeServer(page, { tables: { clinics_admin: [NEXT, now, off], players: [ANN], registrations_admin: [reg(71, NEXT, ANN), reg(72, now, ANN)] } });
  await open(page);
  await expect(card(page, now).getByRole("button", { name: "Came" })).toBeVisible();
  await expect(card(page, NEXT)).toContainText("Ann Able");
  await expect(card(page, NEXT).getByRole("button", { name: "Came" })).toHaveCount(0);
  await page.getByLabel("Show canceled").check();
  await expect(card(page, off)).toBeVisible();
  await expect(card(page, off).getByRole("button", { name: "Add player" })).toHaveCount(0);
});

test("a late request says which day", async ({ page }) => {
  await fakeServer(page, { tables: { clinics_admin: [NEXT], players: [ANN],
    late_requests: [{ id: id(90), clinic_id: NEXT.id, player_id: ANN.id, status: "pending", message: null, created_at: iso(Date.now()) }] } });
  await open(page);
  const day = new Date(NEXT.starts_at).toLocaleDateString("en-US", { timeZone: "America/New_York", month: "short", day: "numeric" });
  await expect(page.locator("#late")).toContainText(`Next Clinic on `);
  await expect(page.locator("#late")).toContainText(day);
});

// Decision 0072: Put them in on a full clinic. The server says full and how
// full; the page asks; only her yes sends the yes.
test("a late request on a full clinic asks first, and Cancel puts nobody in", async ({ page }) => {
  const FULL = Object.assign(new Error("clinic_full"), { hint: "12/12" });
  let requests = [{ id: id(90), clinic_id: NEXT.id, player_id: ANN.id, status: "pending", message: null, created_at: iso(Date.now()) }];
  let answer = ({ p_even_if_full }) => { if (!p_even_if_full) return FULL; requests = []; return { status: "approved" }; };
  const server = await fakeServer(page, { tables: { clinics_admin: [NEXT], players: [ANN], late_requests: () => requests },
    rpc: { resolve_late_request: (args) => answer(args) } });
  const asked = [];
  let yes = false;
  page.on("dialog", (d) => { asked.push(d.message()); return yes ? d.accept() : d.dismiss(); });
  await open(page);
  const put = page.locator("#late").getByRole("button", { name: "Put them in" });
  await put.click();
  await expect.poll(() => asked).toEqual(["Are you sure you want to add Ann Able? Your clinic is full (12/12)."]);
  await expect(put).toBeEnabled();
  expect(server.calls.filter((c) => c.name === "resolve_late_request").map((c) => c.args)).toEqual([{ p_request: id(90), p_approve: true }]);
  await expect(page.locator("#msg")).toBeHidden();

  yes = true;
  await put.click();
  await expect(put).toHaveCount(0);
  expect(server.last("resolve_late_request")).toEqual({ p_request: id(90), p_approve: true, p_even_if_full: true });

  // Any other refusal is said, with no question.
  requests = [{ id: id(91), clinic_id: NEXT.id, player_id: ANN.id, status: "pending", message: null, created_at: iso(Date.now()) }];
  answer = () => new Error("clinic_ended");
  await page.reload();
  await put.click();
  await expect(page.locator("#msg")).toHaveText("That clinic is over.");
  expect(asked).toHaveLength(2);
});

test("the board report's label is its own rate, and the CSV carries the share", async ({ page }) => {
  let rate = 10;
  const total = { period_from: "2026-11-01", period_to: "2026-11-30", member_attendances: 1, member_players: 1, nonmember_attendances: 0,
    nonmember_players: 0, clinics: 1, fees_due_cents: 20000, collected_cents: 10000, board_share_cents: 800, board_share_of_due_cents: 1600 };
  await fakeServer(page, { tables: { clinics_admin: [NEXT] }, rpc: { admin_board_share_percent: () => rate, admin_board_report: [total],
    // A junior session's row carries no single date.
    admin_board_report_clinics: [{ clinic_id: id(60), clinic_name: "Café Session", starts_at: null, member_attendances: 1, nonmember_attendances: 0, fees_due_cents: 20000, collected_cents: 10000 }] } });
  await open(page);
  rate = 8;   // changed in another tab
  await page.getByRole("tab", { name: "Money" }).click();
  await page.locator("#br-run").click();
  await expect(page.locator("#br-report")).toContainText("8% of collected");
  const [download] = await Promise.all([page.waitForEvent("download"), page.locator("#br-csv").click()]);
  const csv = await (await download.createReadStream()).toArray().then(b => Buffer.concat(b).toString("utf8"));
  expect(csv.startsWith("\uFEFF")).toBe(true);
  expect(csv.slice(1).trim().split("\r\n")).toEqual([
    '"Clinic","Date","Members attended","Non-members attended","Fees at clinic prices","Collected by card"',
    '"Café Session","","1","0","200.00","100.00"', '"Total","","1","0","200.00","100.00"',
    '"8% of collected","","","","","8.00"', '"8% of fees","","","","16.00",""']);

  // Print: the report alone; any other tab prints as it is.
  await page.emulateMedia({ media: "print" });
  await expect(page.locator("#br-report table").first()).toBeVisible();
  for (const gone of ["#payouts", "#br-run", "nav.tabs", "#bar"]) await expect(page.locator(gone)).toBeHidden();
  await page.emulateMedia({ media: "screen" });
  await page.getByRole("tab", { name: "This week" }).click();
  await page.emulateMedia({ media: "print" });
  await expect(card(page, NEXT)).toBeVisible();
});

test("a phone with a + goes to the sign-ups CSV without an apostrophe", async ({ page }) => {
  await fakeServer(page, { tables: { clinics_admin: [NEXT] } });
  await open(page);
  // The accounts read, answered for this list only.
  await page.route("**/rest/v1/accounts?select=id%2Cfirst_name*", (route) => route.fulfill({ status: 200, headers: { "access-control-allow-origin": "*" },
    contentType: "application/json", body: JSON.stringify([{ id: id(91), first_name: "Ann", last_name: "Able", email: "ann@fxe.test", phone: "+1 704-555-0101",
      created_at: "2026-12-01T17:00:00Z", role: "member", players: [] }]) }));
  await page.getByRole("tab", { name: "Sign-ups" }).click();
  await expect(page.locator("#su-list")).toContainText("Ann Able");
  const [download] = await Promise.all([page.waitForEvent("download"), page.locator("#su-csv").click()]);
  const csv = await (await download.createReadStream()).toArray().then(b => Buffer.concat(b).toString("utf8"));
  expect(csv.trim().split("\r\n")[1]).toBe('"Ann","Able","","ann@fxe.test","1 704-555-0101","Dec 1, 2026","Non-member",""');
  expect(csv.startsWith("\uFEFF")).toBe(true);
});

test("a refusal far down the page is in sight", async ({ page }) => {
  const many = Array.from({ length: 12 }, (_, n) => clinic(100 + n, { name: `Clinic ${n}` })), last = many.at(-1);
  await fakeServer(page, { tables: { clinics_admin: many, players: [ANN], registrations_admin: [reg(71, last, ANN)] }, rpc: { assign_court: new Error("clinic_locked") } });
  await open(page);
  const court = card(page, last).getByLabel("Court");
  await court.scrollIntoViewIfNeeded();
  await court.selectOption("2");
  await expect(page.locator("#msg")).toHaveText("Something went wrong.");
  await expect(page.locator("#msg")).toBeInViewport();
});

test("the page works without a mouse, and says whose row a button is in", async ({ page }) => {
  await fakeServer(page, { tables: { clinics_admin: [NEXT], players: [ANN], registrations_admin: [reg(71, NEXT, ANN)] } });
  await open(page);
  await expect(page.locator("#msg")).toHaveAttribute("role", "status");
  await expect(card(page, NEXT).locator("[data-remove]")).toHaveAccessibleDescription("Ann Able");
  await expect(card(page, NEXT).getByRole("button", { name: "Edit" })).toHaveAccessibleDescription("Next Clinic");
  for (const dialog of await page.locator("dialog").all()) expect(await dialog.getAttribute("aria-labelledby")).toBeTruthy();
  await page.getByRole("tab", { name: "This week" }).focus();
  await page.keyboard.press("ArrowRight");
  await expect(page.getByRole("tab", { name: "Courts" })).toBeFocused();
  await expect(page.locator("#tab-courts")).toBeVisible();
  await page.keyboard.press("ArrowLeft"); await page.keyboard.press("ArrowLeft");
  await expect(page.locator("#tab-money")).toBeVisible();
});
