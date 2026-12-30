// This week, Players and Money when something goes wrong (audit 2026-12-23):
// a read that fails must not look like nothing to do, a tap the page is too
// old for must not go through, and a refusal brings the latest with it.
import { test, expect } from "@playwright/test";
import { fakeServer, open, signIn, confirmClick, clinic, player, reg, gate, id, iso, HOUR, DAY } from "./fake-server.mjs";

const ANN = player(1, "Ann", "Able"), BEA = player(2, "Bea", "Baker");
const NEXT = clinic(50, { name: "Next Clinic" });
// Ended an hour ago, and still on This week whatever day this runs: owed.
const ended = () => clinic(51, { name: "Ended Clinic", starts_at: iso(Date.now() - 2 * HOUR) });
const owes = (c, n = 1) => [{ clinic_id: c.id, clinic_name: c.name, starts_at: c.starts_at, canceled: false, charged_cents: 0,
  declined_count: 0, not_charged_count: n, not_charged_cents: 1800, chargeable_count: n }];
const due = (r, cents = 1800, state = "not_charged") => [{ registration_id: r.id, kind: "clinic_fee", amount_cents: cents, state, has_card: true }];
const down = () => new Error("connection reset by the test");
const refusal = (code) => new Error(code);
const card = (page, c) => page.locator(`#clinic-${c.id}`);

test.describe("money", () => {
  test("a decline marked Resolved can still be charged, when nobody else owes", async ({ page }) => {
    const c = ended(), r = reg(71, c, ANN, "in", { charge_status: "failed" });
    const server = await fakeServer(page, { tables: { clinics_admin: [c], players: [ANN], registrations_admin: [r] },
      rpc: { admin_fees_due: due(r, 1800, "resolved") } });
    await open(page);
    // The clinic is off this week's list once the day is over: Show earlier.
    if (!await card(page, c).count()) await page.getByLabel("Show earlier").check();
    await card(page, c).getByRole("button", { name: "Charge $18" }).click();
    await expect.poll(() => server.count("stripe-charge")).toBe(1);
    expect(server.last("admin_charge_player")).toEqual({ p_registration: r.id });
  });

  test("Charge charges what the button says, or nothing", async ({ page }) => {
    const c = ended(), r = reg(71, c, ANN);
    let cents = 1800;
    const server = await fakeServer(page, { tables: { clinics_admin: [c], players: [ANN], registrations_admin: [r] },
      rpc: { admin_money_clinics: owes(c), admin_fees_due: () => due(r, cents) } });
    await open(page);
    const charge = card(page, c).locator(".charge");
    await expect(charge).toHaveText("Charge $18");
    cents = 2800;   // she changed the price on the phone
    await charge.click();
    await expect(page.locator("#msg")).toHaveText("That just changed. Here's the latest.");
    await expect(charge).toHaveText("Charge $28");
    expect(server.count("admin_charge_player")).toBe(0);
    await charge.click();
    await expect.poll(() => server.count("admin_charge_player")).toBe(1);
  });

  test("a player whose status this page does not know is still on the clinic", async ({ page }) => {
    await fakeServer(page, { tables: { clinics_admin: [NEXT], players: [ANN, BEA], registrations_admin: [reg(71, NEXT, ANN), reg(72, NEXT, BEA, "held")] } });
    await open(page);
    await expect(card(page, NEXT)).toContainText("Bea Baker");
    await expect(card(page, NEXT).locator(".chip", { hasText: "held" })).toBeVisible();
  });

  test("a failed read of the payment switches keeps Charge on the page, and says so", async ({ page }) => {
    const c = ended(), r = reg(71, c, ANN);
    const server = await fakeServer(page, { tables: { clinics_admin: [c], players: [ANN], registrations_admin: [r] },
      rpc: { admin_money_clinics: owes(c), admin_fees_due: due(r) } });
    await open(page);
    await expect(card(page, c).locator(".charge")).toBeVisible();
    server.tables.app_settings = down();
    await card(page, c).getByRole("button", { name: "Came" }).click();
    await expect(page.locator("#action-msg")).toHaveText("Couldn't load everything.");
    await expect(card(page, c).locator(".charge")).toBeVisible();
  });

  test("Show more reaches a charge past the newest 50", async ({ page }) => {
    const rows = Array.from({ length: 60 }, (_, n) => ({ id: id(500 + n), kind: "clinic_fee", status: "succeeded", amount_cents: 1800,
      first_name: "Payer", last_name: `Number${n}`, clinic_name: "Old Clinic", clinic_starts_at: iso(Date.now() - n * DAY), created_at: iso(Date.now() - n * DAY) }));
    await fakeServer(page, { tables: { payments_ledger: rows, clinics_admin: [NEXT] } });
    await open(page);
    await page.getByRole("tab", { name: "Money" }).click();
    const refunds = page.locator("#ledger [data-refund]");
    await expect(refunds).toHaveCount(50);
    await page.getByRole("button", { name: "Show more" }).click();
    await expect(refunds).toHaveCount(60);
    await expect(page.locator("#ledger")).toContainText("Payer Number59");
    await expect(page.getByRole("button", { name: "Show more" })).toHaveCount(0);
  });

  // 14 upcoming clinics filled the 12 lines, and nothing said there were more
  // (2026-12-26, found beside the same mistake on Tara's phone).
  test("a clinic still owing past the first 12 is reached, not dropped", async ({ page }) => {
    const rows = Array.from({ length: 70 }, (_, n) => ({ clinic_id: id(700 + n), clinic_name: `Owing ${n}.`, starts_at: iso(Date.now() + (14 - n) * DAY),
      canceled: false, charged_cents: 0, declined_count: 0, not_charged_count: 1, not_charged_cents: 1800, chargeable_count: 1 }));
    await fakeServer(page, { tables: { clinics_admin: [NEXT] }, rpc: { admin_money_clinics: rows } });
    await open(page);
    await page.getByRole("tab", { name: "Money" }).click();
    const lines = page.locator("#money .name", { hasText: /^Owing/ }), more = page.getByRole("button", { name: "Show more" });
    await expect(lines).toHaveCount(12);
    await more.click();
    await expect(lines).toHaveCount(62);
    await more.click();
    await expect(lines).toHaveCount(70);
    await expect(more).toHaveCount(0);
  });

  test("the numbers say when part of them did not load", async ({ page }) => {
    // The week reads the declined list first, then the Money tab does.
    let reads = 0;
    await fakeServer(page, { tables: { clinics_admin: [NEXT] }, rpc: { admin_money_declined: () => ++reads > 1 ? down() : [] } });
    await open(page);
    await page.getByRole("tab", { name: "Money" }).click();
    await expect(page.locator("#money")).toContainText("Couldn't load everything.");
  });
});

for (const [what, over] of [
  ["late requests", { tables: { late_requests: down() } }],
  ["notices", { tables: { notifications: down() } }],
  ["held charges", { tables: { payments_ledger: down() } }],
  ["level requests", { rpc: { admin_level_approvals: down() } }],
  ["program requests", { rpc: { admin_program_approvals: down() } }],
  ["drop-in requests", { rpc: { admin_junior_dropins: down() } }],
  ["disputes", { rpc: { admin_money_disputes: down() } }],
  ["juniors programs", { rpc: { admin_junior_clinic_programs: down() } }],
]) test(`Action Needed says so when ${what} did not load`, async ({ page }) => {
  await fakeServer(page, { ...over, tables: { clinics_admin: [NEXT], ...over.tables } });
  await open(page);
  await expect(page.locator("#action-msg")).toHaveText("Couldn't load everything.");
});

test("templates that did not load are not No templates yet", async ({ page }) => {
  await fakeServer(page, { tables: { clinics_admin: [NEXT], templates_admin: down() } });
  await open(page);
  await expect(page.locator("#tpl-list")).toHaveText("Couldn't load templates.");
  await expect(page.locator("#action")).toBeHidden();
});

test("a refusal because someone got there first brings the latest, in words", async ({ page }) => {
  const r = reg(71, NEXT, ANN, "response_needed");
  const server = await fakeServer(page, { tables: { clinics_admin: [NEXT], players: [ANN], registrations_admin: [r] },
    rpc: { cancel_invitation: () => { r.status = "in"; return refusal("invitation_already_answered"); } } });
  await open(page);
  // It tells the player, so two clicks.
  await card(page, NEXT).getByRole("button", { name: "Cancel invite" }).click();
  expect(server.count("cancel_invitation")).toBe(0);
  await confirmClick(card(page, NEXT).getByRole("button", { name: "Really cancel?" }));
  await expect(page.locator("#msg")).toHaveText("That just changed. Here's the latest.");
  await expect(card(page, NEXT)).toContainText("You're In!");
  await expect(card(page, NEXT)).not.toContainText("Response Needed");
});

test("a code with no words yet never reaches her", async ({ page }) => {
  const r = reg(71, NEXT, ANN);
  await fakeServer(page, { tables: { clinics_admin: [NEXT], players: [ANN], registrations_admin: [r] }, rpc: { assign_court: refusal("some_new_code") } });
  await open(page);
  await card(page, NEXT).getByLabel("Court").selectOption("2");
  await expect(page.locator("#msg")).toHaveText("Something went wrong.");
});

test("a Move in from before clinic day does not invite on clinic day", async ({ page }) => {
  const r = reg(71, NEXT, ANN, "pool");
  const server = await fakeServer(page, { tables: { clinics_admin: [NEXT], players: [ANN], registrations_admin: [r] } });
  await page.clock.install();
  await open(page);
  await expect(card(page, NEXT).getByRole("button", { name: "Move in" })).toBeVisible();
  await page.clock.setSystemTime(Date.parse(NEXT.starts_at) - 1 * HOUR);
  await card(page, NEXT).getByRole("button", { name: "Move in" }).click();
  await expect(page.locator("#msg")).toHaveText("That just changed. Here's the latest.");
  expect(server.count("invite_from_pool")).toBe(0);
  await expect(card(page, NEXT).getByRole("button", { name: "Invite", exact: true })).toBeVisible();
});

// invite_from_pool confirms at once until her cutoff setting before a clinic
// tomorrow, and invites inside it. The page had 3 hours written in.
for (const [setting, words] of [["3", "Move in"], ["5", "Invite"]]) test(`with a ${setting}-hour cutoff, 4 hours before a clinic after midnight says ${words}`, async ({ page }) => {
  const hourNY = (ms) => Number(new Date(ms).toLocaleString("en-US", { timeZone: "America/New_York", hour: "numeric", hourCycle: "h23" }));
  let night = Math.ceil(Date.now() / HOUR) * HOUR;
  while (hourNY(night) !== 22) night += HOUR;
  const soon = clinic(52, { name: "After Midnight", starts_at: iso(night + 4 * HOUR), ends_at: iso(night + 5 * HOUR) });
  await fakeServer(page, { tables: { clinics_admin: [soon], players: [ANN], registrations_admin: [reg(72, soon, ANN, "pool")],
    app_settings: [{ key: "payments_enabled", value: "true" }, { key: "cancel_cutoff_hours", value: setting }, { key: "zelle_allowed", value: "false" }] } });
  await page.clock.install({ time: night });
  await open(page);
  await expect(card(page, soon).getByRole("button", { name: words, exact: true })).toBeVisible();
});

test("Copy to next week never copies a week that is not on screen", async ({ page }) => {
  const server = await fakeServer(page, { tables: { clinics_admin: [NEXT] }, rpc: { admin_copy_week: [{ created: 1 }] } });
  await page.clock.install();
  await open(page);
  await page.clock.setSystemTime(Date.now() + 7 * DAY);
  await page.getByRole("button", { name: "Copy to next week" }).click();
  await expect(page.locator("#msg")).toHaveText("That just changed. Here's the latest.");
  expect(server.count("admin_copy_week")).toBe(0);
});

test("a page left open reads again when she comes back, but not while she is in a dialog", async ({ page }) => {
  const server = await fakeServer(page, { tables: { clinics_admin: [NEXT] } });
  await page.clock.install();
  await open(page);
  const before = server.count("admin_money_clinics");
  const back = () => page.evaluate(() => window.dispatchEvent(new Event("focus")));
  await back();
  expect(server.count("admin_money_clinics")).toBe(before);
  await page.getByRole("button", { name: "New clinic" }).click();
  await expect(page.locator("#edit")).toBeVisible();
  await page.clock.setSystemTime(Date.now() + 10 * 60_000);
  await back();
  await page.locator("#edit-cancel").click();
  expect(server.count("admin_money_clinics")).toBe(before);
  await page.locator("h2", { hasText: "Templates" }).click();
  await back();
  await expect.poll(() => server.count("admin_money_clinics")).toBeGreaterThan(before);
});

test("Change price opens on the price as it is now", async ({ page }) => {
  const server = await fakeServer(page, { tables: { clinics_admin: [NEXT] } });
  await open(page);
  server.tables.clinics_admin = [{ ...NEXT, member_price_cents: 2000 }];   // on the phone, meanwhile
  await card(page, NEXT).getByRole("button", { name: "Change price" }).click();
  await expect(page.locator("#pr-member")).toHaveValue("20");
  await page.locator("#pr-nonmember").fill("25");
  await page.locator("#price-save").click();
  await expect(page.locator("#msg")).toHaveText("Saved.");
  expect(server.last("admin_set_clinic_prices")).toEqual({ p_clinic: NEXT.id, p_member_cents: 2000, p_nonmember_cents: 2500 });
});

test("a price save that finishes late leaves the dialog opened after it alone", async ({ page }) => {
  const slow = gate(), other = clinic(52, { name: "Other Clinic" });
  await fakeServer(page, { tables: { clinics_admin: [NEXT, other] }, rpc: { admin_set_clinic_prices: async () => { await slow.opened; return null; } } });
  await open(page);
  await card(page, NEXT).getByRole("button", { name: "Change price" }).click();
  await page.locator("#price-save").click();
  await page.keyboard.press("Escape");
  await card(page, other).getByRole("button", { name: "Change price" }).click();
  await page.locator("#pr-member").fill("33");
  slow.release();
  await expect(page.locator("#price-save")).toBeEnabled();
  await expect(page.locator("#price")).toBeVisible();
  await expect(page.locator("#pr-member")).toHaveValue("33");
});

test("Add player's refusal is said in its own dialog", async ({ page }) => {
  await fakeServer(page, { tables: { clinics_admin: [NEXT], players: [ANN] }, rpc: { search_players: [ANN], place_player: refusal("registration_closed") } });
  await open(page);
  await card(page, NEXT).getByRole("button", { name: "Add player" }).click();
  await page.locator("#w-query").fill("Ann");
  await page.getByRole("button", { name: "Put in clinic" }).click();
  await expect(page.locator("#walkup-msg")).toHaveText("Something went wrong.");
  await expect(page.locator("#walkup")).toBeVisible();
});

test("a child on an adults' clinic, and a request for a clinic that is over, are refused in words", async ({ page }) => {
  const server = await fakeServer(page, { tables: { clinics_admin: [NEXT], players: [ANN], registrations_admin: [reg(71, NEXT, BEA)] },
    rpc: { search_players: [ANN], place_player: refusal("wrong_player_kind"), assign_court: refusal("clinic_ended") } });
  await open(page);
  await card(page, NEXT).getByRole("button", { name: "Add player" }).click();
  await page.locator("#w-query").fill("Ann");
  await page.getByRole("button", { name: "Put in clinic" }).click();
  await expect(page.locator("#walkup-msg")).toHaveText("That player can't go in this clinic.");
  await page.keyboard.press("Escape");
  await card(page, NEXT).getByLabel("Court").selectOption("2");
  await expect(page.locator("#msg")).toHaveText("That clinic is over.");
  expect(server.count("place_player")).toBe(1);
});

test("Edit says Here's the latest only with the latest behind it", async ({ page }) => {
  const server = await fakeServer(page, { tables: { clinics_admin: [NEXT] }, rpc: { admin_upsert_clinic: refusal("clinic_not_found") } });
  await open(page);
  await card(page, NEXT).getByRole("button", { name: "Edit" }).click();
  const before = server.count("admin_money_clinics");
  await page.locator("#edit-save").click();
  await expect(page.locator("#edit-msg")).toHaveText("That just changed. Here's the latest.");
  expect(server.count("admin_money_clinics")).toBeGreaterThan(before);
});

test("a clinic joining a week takes the sign-up times Tara set for it", async ({ page }) => {
  // The week starts Sunday; Wednesday noon and Thursday noon of the week after next.
  const sunday = await (async () => { await page.goto("/index.html"); return page.evaluate(async () =>
    (await import("/week.js")).serviceWeekStart(new Date(Date.now() + 14 * 86_400_000)).getTime()); })();
  const times = { member_opens_at: iso(sunday - 6 * DAY), public_opens_at: iso(sunday - 5 * DAY) };
  const set = clinic(60, { name: "Set Clinic", starts_at: iso(sunday + 3.5 * DAY), ...times });
  const server = await fakeServer(page, { tables: { clinics_admin: [set] }, rpc: { admin_upsert_clinic: { id: id(61) } } });
  await open(page);
  const save = async (ms) => {
    await page.locator("#f-starts").fill(new Date(ms).toLocaleString("sv-SE", { timeZone: "America/New_York" }).slice(0, 16).replace(" ", "T"));
    await page.locator("#edit-save").click();
    await expect(page.locator("#edit")).toBeHidden();
    const a = server.last("admin_upsert_clinic");
    return [a.p_member_opens_at, a.p_public_opens_at];
  };
  await page.locator("#new-clinic").click();
  await page.locator("#f-name").fill("New Clinic");
  expect(await save(sunday + 4.5 * DAY)).toEqual([times.member_opens_at, times.public_opens_at]);
  // Edited inside its week it keeps them; moved to a week with none it sends none.
  await card(page, set).getByRole("button", { name: "Edit" }).click();
  expect(await save(sunday + 2.5 * DAY)).toEqual([times.member_opens_at, times.public_opens_at]);
  await card(page, set).getByRole("button", { name: "Edit" }).click();
  expect(await save(sunday + 9.5 * DAY)).toEqual([undefined, undefined]);
});

test("Rounds drops someone who left, so the next Save works", async ({ page }) => {
  const c = clinic(53, { name: "Friday 105" }), a = reg(71, c, ANN), b = reg(72, c, BEA);
  const server = await fakeServer(page, { tables: { clinics_admin: [c], players: [ANN, BEA], registrations_admin: [a, b] },
    rpc: { clinic_rounds: [], admin_set_round_court: ({ p_people }) => {
      if (!p_people.includes(b.id)) return null;
      b.status = "canceled"; return refusal("not_in_clinic"); } } });
  await open(page);
  await card(page, c).getByRole("button", { name: "Rounds" }).click();
  await page.locator('[data-rslot="1-0"]').selectOption(a.id);
  await page.locator('[data-rslot="1-1"]').selectOption(b.id);
  await page.locator("#rounds-save").click();
  await expect(page.locator("#rounds-msg")).toHaveText("That just changed. Here's the latest.");
  await expect(page.locator('[data-rslot="1-0"]')).toHaveValue(a.id);
  await expect(page.locator('[data-rslot="1-1"] option', { hasText: "Bea" })).toHaveCount(0);
  await page.locator("#rounds-save").click();
  await expect(page.locator("#rounds")).toBeHidden();
  expect(server.last("admin_set_round_court").p_people).toEqual([a.id, null, null, null, null, null]);
});

test("a cancel message half typed, and the keyboard's place, survive a redraw", async ({ page }) => {
  const r = reg(71, NEXT, ANN);
  await fakeServer(page, { tables: { clinics_admin: [NEXT], players: [ANN], registrations_admin: [r] } });
  await open(page);
  await card(page, NEXT).getByRole("button", { name: "Cancel clinic" }).click();
  const box = page.getByLabel("Message to players (optional)");
  await box.fill("Rain all day");
  const court = card(page, NEXT).getByLabel("Court");
  const drawn = await card(page, NEXT).elementHandle();
  await court.focus();
  await court.selectOption("3");
  await expect.poll(() => drawn.evaluate(el => el.isConnected)).toBe(false);
  await expect(box).toHaveValue("Rain all day");
  await expect(card(page, NEXT).getByRole("button", { name: "Really cancel? Everyone is told." })).toBeVisible();
  await expect(court).toBeFocused();
});

test("a note half typed survives another change on the Players tab", async ({ page }) => {
  const server = await fakeServer(page, { tables: { clinics_admin: [NEXT], players: [ANN, BEA] }, rpc: { search_players: [ANN, BEA], admin_player_note: "old" } });
  await open(page);
  await page.getByRole("tab", { name: "Players" }).click();
  await page.locator(`[data-notes="${ANN.id}"]`).click();
  const note = page.locator(`[data-notebody="${ANN.id}"]`);
  await expect(note).toHaveValue("old");
  await note.fill("Prefers the ad side");
  const before = server.count("search_players");
  await page.locator(`[data-rating="${BEA.id}"]`).selectOption("4.0");
  await expect.poll(() => server.count("search_players")).toBeGreaterThan(before);
  await expect(page.locator(`[data-rating="${BEA.id}"]`)).toBeEnabled();
  await expect(note).toHaveValue("Prefers the ad side");
  await expect(note).toBeVisible();
});

test("children's waivers that did not load are said, never shown as nothing to say", async ({ page }) => {
  const kid = player(9, "Cam", "Able", { kind: "junior", age: 9 });
  const server = await fakeServer(page, { tables: { clinics_admin: [NEXT], players: [ANN, kid] },
    rpc: { search_players: [ANN, kid], admin_child_waivers: down() } });
  await open(page);
  await page.getByRole("tab", { name: "Players" }).click();
  await expect(page.locator("#p-results")).toContainText("Cam");
  await expect(page.locator("#players-msg")).toHaveText("Couldn't load everything.");
  server.rpc.admin_child_waivers = [{ player_id: kid.id, status: "needed" }];
  await page.getByLabel("Search players by name").fill("Able");
  await expect(page.locator("#p-results")).toContainText("Waiver not signed");
  await expect(page.locator("#players-msg")).toHaveText("");
});

test("Tara corrects a child's birthday, and what she typed survives a refusal and another change", async ({ page }) => {
  const kid = { ...player(9, "Cam", "Able", { kind: "junior", age: 0 }), date_of_birth: "2026-10-23" };
  const server = await fakeServer(page, { tables: { clinics_admin: [NEXT], players: [ANN, BEA, kid] },
    rpc: { search_players: [ANN, BEA, kid], admin_child_waivers: [{ player_id: kid.id, status: "signed" }],
      admin_update_child: refusal("invalid_birthday") } });
  await open(page);
  await page.getByRole("tab", { name: "Players" }).click();
  // An adult has no Edit.
  await expect(page.locator(`[data-editkid="${ANN.id}"]`)).toHaveCount(0);
  await page.locator(`[data-editkid="${kid.id}"]`).click();
  const born = page.locator(`[data-kidborn="${kid.id}"]`);
  await expect(born).toHaveValue("2026-10-23");
  await born.fill("0018-10-23");
  await page.locator(`[data-savekid="${kid.id}"]`).click();
  await expect(page.locator("#players-msg")).toHaveText("Check the year of the birthday.");
  await expect(born).toHaveValue("0018-10-23");
  // Someone else's row changes under her: her typing stays.
  await born.fill("2018-10-23");
  const before = server.count("search_players");
  await page.locator(`[data-rating="${BEA.id}"]`).selectOption("4.0");
  await expect.poll(() => server.count("search_players")).toBeGreaterThan(before);
  await expect(page.locator(`[data-rating="${BEA.id}"]`)).toBeEnabled();
  await expect(born).toHaveValue("2018-10-23");
  await expect(born).toBeVisible();
  server.rpc.admin_update_child = [{ id: kid.id }];
  await page.locator(`[data-savekid="${kid.id}"]`).click();
  await expect(page.locator("#players-msg")).toHaveText("Saved.");
  await expect(born).toBeHidden();
  expect(server.last("admin_update_child")).toEqual({ p_child: kid.id, p_first_name: "Cam", p_last_name: "Able", p_date_of_birth: "2018-10-23" });
});

test.describe("signing in", () => {
  test("a failed account read never signs her out", async ({ page }) => {
    const server = await fakeServer(page, { tables: { clinics_admin: [NEXT], accounts: down() } });
    await signIn(page);
    await expect(page.locator("#signin-msg")).toHaveText("Couldn't load your account. Try again.");
    expect(server.count("logout")).toBe(0);
    server.tables.accounts = [{ id: "11111111-1111-1111-1111-111111111111", first_name: "Tara", last_name: "Coach", role: "admin" }];
    await page.reload();
    await expect(page.locator("#app")).toBeVisible();
  });
  test("a server that is down is not a sign-in that ended", async ({ page }) => {
    await fakeServer(page, { tables: { clinics_admin: [NEXT] } });
    await page.route("**/auth/v1/user", (route) => route.fulfill({ status: 503, headers: { "access-control-allow-origin": "*" }, contentType: "application/json", body: '{"message":"down"}' }));
    await signIn(page);
    await expect(page.locator("#signin-msg")).toHaveText("Couldn't load your account. Try again.");
  });

  test("Sign out ends this laptop's session only", async ({ page }) => {
    const server = await fakeServer(page, { tables: { clinics_admin: [NEXT] } });
    await open(page);
    await page.locator("#signout").click();
    await expect(page.getByLabel("Email")).toBeVisible();
    expect(server.last("logout")).toEqual({ scope: "local" });
  });
});
