// "Sign-up closes" in the clinic form (John, 2026-12-31: Tara gets to set it).
// Until then any save that sent a start time put the close back to 3 hours
// before it. Needs no database.
import { test, expect } from "@playwright/test";
import { fakeServer, open, signIn, clinic, id, iso, HOUR, DAY } from "./fake-server.mjs";

const AT = Math.floor(Date.now() / HOUR) * HOUR + 3 * DAY;
// New York's clock, the way a datetime-local field writes it, and that reading
// moved by hours. Worked out here, not with the page's own helpers.
const ny = (ms) => new Intl.DateTimeFormat("sv-SE", { timeZone: "America/New_York", dateStyle: "short", timeStyle: "short" })
  .format(new Date(ms)).replace(" ", "T");
const moved = (value, hours) => new Date(Date.parse(value + "Z") + hours * HOUR).toISOString().slice(0, 16);
const saved = (server) => server.last("admin_upsert_clinic");
const field = (page) => page.locator("#f-closes");

async function form(page, over, rpc = {}) {
  const c = over && clinic(50, { name: "Tuesday Clinic", starts_at: iso(AT), ...over });
  const server = await fakeServer(page, { tables: { clinics_admin: c ? [c] : [] }, rpc: { admin_upsert_clinic: { id: id(50) }, ...rpc } });
  if (c) await open(page);
  else await signIn(page);
  await page.locator(c ? `#clinic-${c.id} [data-edit]` : "#new-clinic").click();
  await expect(page.locator("dialog#edit")).toBeVisible();
  return { server, c, save: () => page.locator("#edit-save").click() };
}

test("a new clinic's close follows its start, 3 hours before, until she types her own", async ({ page }) => {
  const { server, save } = await form(page, null);
  await expect(page.getByLabel("Sign-up closes")).toHaveValue("");
  await page.locator("#f-name").fill("New One");
  await page.locator("#f-starts").fill("2027-05-04T10:00");
  await expect(field(page)).toHaveValue("2027-05-04T07:00");
  await page.locator("#f-starts").fill("2027-05-05T01:30");
  await expect(field(page)).toHaveValue("2027-05-04T22:30");
  await field(page).fill("2027-05-04T12:00");
  await page.locator("#f-starts").fill("2027-05-06T10:00");
  await expect(field(page)).toHaveValue("2027-05-04T12:00");
  await save();
  await expect(page.locator("dialog#edit")).toBeHidden();
  expect(saved(server).p_closes_at).toBe("2027-05-04T16:00:00.000Z");   // noon in Charlotte, EDT
  // The next new clinic starts over.
  await page.locator("#new-clinic").click();
  await expect(field(page)).toHaveValue("");
  await page.locator("#f-starts").fill("2027-05-04T10:00");
  await expect(field(page)).toHaveValue("2027-05-04T07:00");
});

test("Edit shows the clinic's own close, and a save that is not about it sends it back exactly", async ({ page }) => {
  const own = iso(AT - 27 * HOUR + 42_000);   // with seconds, which the field does not show
  const { server, save } = await form(page, { closes_at: own });
  await expect(field(page)).toHaveValue(ny(AT - 27 * HOUR));
  await page.locator("#f-name").fill("Renamed");
  await save();
  await expect(page.locator("dialog#edit")).toBeHidden();
  expect(saved(server)).toMatchObject({ p_name: "Renamed", p_closes_at: own, p_starts_at: iso(AT) });
});

test("moving the start keeps the distance it had; a close she typed stands; emptied, it follows again", async ({ page }) => {
  const { server, save } = await form(page, { closes_at: iso(AT - 27 * HOUR) });
  const start = await page.locator("#f-starts").inputValue(), was = await field(page).inputValue();
  expect(was).toBe(ny(AT - 27 * HOUR));
  await page.locator("#f-starts").fill(moved(start, 7 * 24 + 2));
  await expect(field(page)).toHaveValue(moved(was, 7 * 24 + 2));
  await field(page).fill(moved(start, 24));
  await page.locator("#f-starts").fill(moved(start, 8 * 24));
  await expect(field(page)).toHaveValue(moved(start, 24));
  await field(page).fill("");
  await field(page).blur();
  await expect(field(page)).toHaveValue(moved(was, 8 * 24));
  await field(page).fill(moved(start, 7 * 24));
  await save();
  await expect(page.locator("dialog#edit")).toBeHidden();
  expect(ny(Date.parse(saved(server).p_closes_at))).toBe(moved(start, 7 * 24));
});

test("a clinic with no close recorded is treated as 3 hours before", async ({ page }) => {
  const { server, save } = await form(page, { closes_at: null });
  await expect(field(page)).toHaveValue(ny(AT - 3 * HOUR));
  await save();
  await expect(page.locator("dialog#edit")).toBeHidden();
  expect(saved(server).p_closes_at).toBe(iso(AT - 3 * HOUR));
});

test("a close after the start is refused, and nothing is sent", async ({ page }) => {
  const { server, save } = await form(page, {});
  const start = await page.locator("#f-starts").inputValue();
  await field(page).fill(moved(start, 0.5));
  await save();
  await expect(page.locator("#edit-msg")).toHaveText("Sign-up can't close after the clinic starts.");
  expect(server.count("admin_upsert_clinic")).toBe(0);
  await field(page).fill("12027-05-04T10:00");   // one digit too many in the year
  await save();
  await expect(page.locator("#edit-msg")).toHaveText("Sign-up can't close after the clinic starts.");
  expect(server.count("admin_upsert_clinic")).toBe(0);
  await field(page).fill(start);   // as it starts is fine
  await save();
  await expect(page.locator("dialog#edit")).toBeHidden();
  expect(saved(server).p_closes_at).toBe(iso(AT));
});

test("a half-typed close is asked for, never swapped for the old one", async ({ page }) => {
  const { server, save } = await form(page, {});
  await field(page).fill("");
  await field(page).pressSequentially("0503");   // the year left out
  await save();
  await expect(page.locator("#edit-msg")).toHaveText("Choose a date and time.");
  expect(server.count("admin_upsert_clinic")).toBe(0);
  await field(page).fill(ny(AT - 5 * HOUR));
  await save();
  await expect(page.locator("dialog#edit")).toBeHidden();
  expect(saved(server).p_closes_at).toBe(iso(AT - 5 * HOUR));
});

test("a close half typed and canceled does not follow her to the next clinic", async ({ page }) => {
  const { server, save } = await form(page, {});
  const other = clinic(51, { name: "Other", starts_at: iso(AT), closes_at: iso(AT - 5 * HOUR) });
  server.tables.clinics_admin.push(other);
  await page.reload();
  await page.locator(`#clinic-${id(50)} [data-edit]`).click();
  await field(page).fill("");
  await field(page).pressSequentially("0503");
  await page.locator("dialog#edit").getByRole("button", { name: "Cancel" }).click();
  await page.locator(`#clinic-${other.id} [data-edit]`).click();
  await expect(field(page)).toHaveValue(ny(AT - 5 * HOUR));
  await save();
  await expect(page.locator("dialog#edit")).toBeHidden();
  expect(saved(server).p_closes_at).toBe(other.closes_at);
});

for (const height of [720, 1000]) test(`one press of Save is enough after a new length or start, ${height} px tall`, async ({ page }) => {
  await page.setViewportSize({ width: 1280, height });
  const { server, save } = await form(page, {});
  await page.locator("#f-duration").fill("90");
  await save();
  await expect(page.locator("dialog#edit")).toBeHidden();
  expect(saved(server).p_duration_minutes).toBe(90);
  await page.locator(`#clinic-${id(50)} [data-edit]`).click();
  await page.locator("#f-starts").fill(ny(AT + 14 * DAY));
  await save();
  await expect(page.locator("dialog#edit")).toBeHidden();
  expect(saved(server).p_starts_at).toBe(iso(AT + 14 * DAY));
});

test.describe("a close before members can sign up is refused", () => {
  const REFUSED = "Sign-up can't close before it opens.";
  test("by the clinic's own opening", async ({ page }) => {
    const { server, save } = await form(page, { member_opens_at: iso(AT - 20 * HOUR), public_opens_at: iso(AT - 10 * HOUR) });
    const start = await page.locator("#f-starts").inputValue();
    await field(page).fill(moved(start, -21));
    await save();
    await expect(page.locator("#edit-msg")).toHaveText(REFUSED);
    expect(server.count("admin_upsert_clinic")).toBe(0);
    await field(page).fill(moved(start, -19));   // after members, before everyone else: hers to choose
    await save();
    await expect(page.locator("dialog#edit")).toBeHidden();
  });

  test("by the times Tara set for the week it joins, and by the usual ones", async ({ page }) => {
    const { server, save } = await form(page, null);
    await page.locator("#f-name").fill("New One");
    await page.locator("#f-starts").fill("2027-05-04T10:00");
    await field(page).fill("2027-04-29T09:00");   // usual opening in this stand-in: 5 days before the start
    await save();
    await expect(page.locator("#edit-msg")).toHaveText(REFUSED);
    // That week was opened early, on April 20.
    server.tables.clinics_admin = [clinic(60, { starts_at: "2027-05-05T14:00:00.000Z",
      member_opens_at: "2027-04-20T12:00:00.000Z", public_opens_at: "2027-04-21T12:00:00.000Z" })];
    await save();
    await expect(page.locator("dialog#edit")).toBeHidden();
    expect(saved(server)).toMatchObject({ p_closes_at: "2027-04-29T13:00:00.000Z", p_member_opens_at: "2027-04-20T12:00:00.000Z" });
  });

  test("unless that lookup fails: her save goes through", async ({ page }) => {
    const { server, save } = await form(page, null);
    await page.locator("#f-name").fill("New One");
    await page.locator("#f-starts").fill("2027-05-04T10:00");
    await field(page).fill("2027-04-29T09:00");
    await expect(page.locator("#edit-opens")).toContainText("Members open");
    // The save's own read of the week's times works; the next one does not.
    const real = server.rpc.member_opens_at; let n = 0;
    server.rpc.member_opens_at = (a) => n++ ? new Error("nope") : real(a);
    await save();
    await expect(page.locator("dialog#edit")).toBeHidden();
    expect(n).toBe(2);
    expect(saved(server).p_closes_at).toBe("2027-04-29T13:00:00.000Z");
  });

  test("but never for a close that only follows the start she moved", async ({ page }) => {
    const { server, save } = await form(page, { member_opens_at: iso(AT - 2 * HOUR), public_opens_at: iso(AT - 1 * HOUR) });
    await page.locator("#f-starts").fill(ny(AT - HOUR));
    await save();
    await expect(page.locator("dialog#edit")).toBeHidden();
    expect(saved(server).p_closes_at).toBe(iso(AT - 4 * HOUR));
  });

  test("but never for a clinic whose times she did not touch", async ({ page }) => {
    const { server, save } = await form(page, { member_opens_at: iso(AT - 1 * HOUR), public_opens_at: iso(AT - 1 * HOUR) });
    await page.locator("#f-name").fill("Renamed");
    await save();
    await expect(page.locator("dialog#edit")).toBeHidden();
    expect(saved(server).p_closes_at).toBe(iso(AT - 3 * HOUR));
  });
});
