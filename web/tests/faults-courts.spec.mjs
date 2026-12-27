// The Courts tab when a read failed, a box is blank or a booking changed under
// Tara (audit 2026-12-23).
import { test, expect } from "@playwright/test";
import { fakeServer, open, gate, clinic, id } from "./fake-server.mjs";

const NEXT = clinic(50, { name: "Next Clinic" });
const down = () => new Error("connection reset by the test");

test.describe("courts", () => {
  const day = (p_day) => ({ day: p_day, live: false, opens_at: `${p_day}T12:00:00Z`, closes_at: `${p_day}T22:00:00Z`, courts: [{ number: 1, name: "Court 1", is_active: true, taken: [] }] });
  const settings = [{ key: "courts_live", value: "false" }, { key: "court_lengths", value: "60,90" }, { key: "court_start_step", value: "30" }];
  async function courtsTab(page, over = {}) {
    const server = await fakeServer(page, { tables: { clinics_admin: [NEXT], app_settings: settings },
      rpc: { admin_court_day: ({ p_day }) => day(p_day), admin_court_testers: [], ...over } });
    await open(page);
    await page.getByRole("tab", { name: "Courts" }).click();
    await expect(page.locator("#ct-list")).toContainText("Nothing on the courts this day.");
    return server;
  }
  test("a block with a blank time is asked about, not read as midnight", async ({ page }) => {
    const server = await courtsTab(page);
    await page.locator("#ct-block").click();
    await page.locator("#bk-from").fill("");
    await page.locator("#bk-save").click();
    await expect(page.locator("#bk-msg")).toHaveText("Pick both times.");
    await page.locator("#bk-from").fill("09:00"); await page.locator("#bk-day").fill("");
    await page.locator("#bk-save").click();
    await expect(page.locator("#bk-msg")).toHaveText("Pick a day.");
    expect(server.count("admin_block_courts")).toBe(0);
  });
  test("Court rules does not open on hours that did not load", async ({ page }) => {
    let broken = false, reads = 0;
    const server = await courtsTab(page, { admin_court_day: ({ p_day }) => broken && ++reads === 3 ? down() : day(p_day) });
    broken = true;
    await page.locator("#ct-settings").click();
    await expect(page.locator("#ct-msg")).not.toHaveText("");
    await expect(page.locator("#court-rules")).toBeHidden();
    expect(server.count("admin_set_court_hours")).toBe(0);
  });
  test("a booking canceled meanwhile brings the day as it is now", async ({ page }) => {
    let taken = [{ kind: "booking", id: id(95), label: "Ann Able", name: "Ann Able", starts_at: null, ends_at: null }];
    await fakeServer(page, { tables: { clinics_admin: [NEXT], app_settings: settings }, rpc: {
      admin_court_day: ({ p_day }) => { const d = day(p_day); d.courts[0].taken = taken.map(t => ({ ...t, starts_at: `${p_day}T14:00:00Z`, ends_at: `${p_day}T15:00:00Z` })); return d; },
      admin_cancel_court_booking: () => { taken = []; return new Error("not_cancelable"); } } });
    page.on("dialog", (d) => d.accept());
    await open(page);
    await page.getByRole("tab", { name: "Courts" }).click();
    await page.locator("#ct-list [data-ct-cancel]").click();
    await expect(page.locator("#ct-msg")).toHaveText("That booking is already canceled.");
    await expect(page.locator("#ct-list")).toContainText("Nothing on the courts this day.");
  });
  test("another day's times are offered only once its own hours are in", async ({ page }) => {
    let broken = false;
    await courtsTab(page, { admin_court_day: ({ p_day }) => broken ? down() : day(p_day) });
    await page.locator("#ct-book").click();
    await expect(page.locator("#cb-start option").first()).toBeAttached();
    broken = true;
    await page.locator("#cb-day").fill("2027-02-02"); await page.locator("#cb-day").blur();
    await expect(page.locator("#cb-msg")).toHaveText("connection reset by the test");
    await expect(page.locator("#cb-start option")).toHaveCount(0);
  });
  test("a block that finishes late leaves the dialog opened after it alone", async ({ page }) => {
    const slow = gate();
    await courtsTab(page, { admin_block_courts: async () => { await slow.opened;
      return { conflicts: [{ booking_id: id(95), name: "Ann Able", court: 1, starts_at: "2027-02-02T14:00:00Z", ends_at: "2027-02-02T15:00:00Z" }] }; } });
    await page.locator("#ct-block").click();
    await page.locator("#bk-save").click();
    await page.keyboard.press("Escape");
    await page.locator("#ct-block").click();
    slow.release();
    await expect(page.locator("#bk-save")).toBeEnabled();
    await expect(page.locator("#bk-form")).toBeVisible();
    await expect(page.locator("#bk-after")).toBeHidden();
  });
});
