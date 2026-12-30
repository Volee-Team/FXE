// A page left open notices that a newer version of the site is live and
// reloads itself, and never throws away something half done (web/fresh.js).
// 2026-12-27: Tara could not see a waiting sign-up on a page from before a
// deploy. The live version is played by an answer to version.js.
import { test, expect } from "@playwright/test";
import { fakeServer, gate, signIn } from "./fake-server.mjs";

const MIN = 60_000;
// live: what the site serves. stale: what a page load gets instead, when a
// cache on the way has not caught up.
async function site(page) {
  const s = { live: "one", stale: null, loads: 0, asked: 0 };
  await page.route("**/version.js", (r) => {
    const load = r.request().resourceType() === "script";
    if (load) s.loads++; else s.asked++;
    if (!load && s.live === "offline") return r.abort();
    return r.fulfill({ contentType: "text/javascript", body: `export const VERSION = "${load && s.stale || s.live}";` });
  });
  await page.clock.install();
  return s;
}
const bar = (page) => page.locator("#new-version");
async function comeBack(page) {
  await page.clock.fastForward(MIN);
  await page.evaluate(() => window.dispatchEvent(new Event("focus")));
}
async function asked(s, n) { await expect.poll(() => s.asked).toBeGreaterThanOrEqual(n); }

test.describe("Tara's page", () => {
  // Her texting number is saved, as hers is: a box the page fills by itself.
  let server;
  test.beforeEach(async ({ page }) => { server = await fakeServer(page, { rpc: { tara_text_phone: "704-555-0100" } }); });
  async function ready(page) {
    const s = await site(page);
    await signIn(page);
    await page.getByRole("tab", { name: "Juniors" }).click();
    await expect(page.locator("#tab-juniors")).toBeVisible();
    await expect(page.locator("#tara-phone")).toHaveValue("704-555-0100");
    await page.evaluate(() => document.activeElement?.blur());
    await asked(s, 1);
    return s;
  }

  test("coming back after an update loads the new version, on the same tab", async ({ page }) => {
    const s = await ready(page);
    s.live = "two";
    await comeBack(page);
    await expect.poll(() => s.loads).toBe(2);
    await expect(page.locator("#tab-juniors")).toBeVisible();
    await expect(bar(page)).toHaveCount(0);
  });

  for (const [tab, box] of [["Courts", "#ct-day"], ["Money", "#br-from"]])
    test(`a box the page fills itself never keeps it old: ${tab}`, async ({ page }) => {
      const s = await ready(page);
      await page.getByRole("tab", { name: tab }).click();
      await expect(page.locator(box)).not.toHaveValue("");
      await page.evaluate(() => document.activeElement?.blur());
      s.live = "two";
      await comeBack(page);
      await expect.poll(() => s.loads).toBe(2);
    });

  test("a save on its way finishes before the page reloads", async ({ page }) => {
    const s = await ready(page);
    const held = gate();
    server.rpc.admin_junior_programs = async () => { await held.opened; return []; };
    await page.clock.fastForward(MIN);
    await page.getByRole("tab", { name: "Juniors" }).click();   // reads, and waits
    await page.evaluate(() => document.activeElement?.blur());
    await page.clock.fastForward(3000);                        // the tap is long over
    s.live = "two";
    await page.evaluate(() => window.dispatchEvent(new Event("focus")));
    await page.waitForTimeout(1200);
    expect(s.loads).toBe(1);
    held.release();
    await expect.poll(() => s.loads).toBe(2);
  });

  test("nothing happens while the version is the same, or with no connection", async ({ page }) => {
    const s = await ready(page);
    await comeBack(page);
    await asked(s, 2);
    s.live = "offline";
    await comeBack(page);
    await asked(s, 3);
    await page.waitForTimeout(300);
    expect(s.loads).toBe(1);
    await expect(bar(page)).toHaveCount(0);
  });

  test("typed words stay: a bar offers Refresh instead", async ({ page }) => {
    const s = await ready(page);
    await page.getByRole("tab", { name: "Players" }).click();
    const box = page.locator("#tab-players input:visible").first();
    await box.fill("half typed");
    await box.blur();
    s.live = "two";
    await comeBack(page);
    await expect(bar(page)).toContainText("A new version is available.");
    await expect(box).toHaveValue("half typed");
    expect(s.loads).toBe(1);
    await bar(page).getByRole("button", { name: "Refresh" }).click();
    await expect.poll(() => s.loads).toBe(2);
    await expect(bar(page)).toHaveCount(0);
  });

  test("a tap already on its way is never cut off", async ({ page }) => {
    const s = await ready(page);
    s.live = "two";
    await page.clock.fastForward(MIN);
    await page.evaluate(() => {
      window.dispatchEvent(new Event("focus"));
      document.body.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
    });
    await expect(bar(page)).toBeVisible();
    expect(s.loads).toBe(1);
  });

  test("in front of someone reading it only offers, and the next tab loads it", async ({ page }) => {
    const s = await ready(page);
    s.live = "two";
    await page.clock.fastForward(5 * MIN + 1000);
    await expect(bar(page)).toBeVisible();
    expect(s.loads).toBe(1);
    await page.getByRole("tab", { name: "Players" }).click();
    await expect.poll(() => s.loads).toBe(2);
    await expect(page.locator("#tab-players")).toBeVisible();
  });

  test("an update taken back takes the offer with it", async ({ page }) => {
    const s = await ready(page);
    s.live = "two";
    await page.clock.fastForward(5 * MIN + 1000);
    await expect(bar(page)).toBeVisible();
    s.live = "one";
    await page.clock.fastForward(5 * MIN + 1000);
    await expect(bar(page)).toHaveCount(0);
    await page.getByRole("tab", { name: "Players" }).click();
    await expect(page.locator("#tab-players")).toBeVisible();
    expect(s.loads).toBe(1);
  });

  test("a cache that has not caught up never makes it reload in a loop", async ({ page }) => {
    const s = await ready(page);
    s.stale = "one";
    s.live = "two";
    await comeBack(page);
    await expect.poll(() => s.loads).toBe(2);
    await expect(bar(page)).toBeVisible();
    await comeBack(page);
    await page.waitForTimeout(300);
    expect(s.loads).toBe(2);
  });
});

test.describe("the members' page", () => {
  const USER = "11111111-1111-1111-1111-111111111111";
  async function ready(page, hash, tables = {}) {
    await fakeServer(page, {
      tables: {
        accounts: [{ id: USER, role: "player", first_name: "Stub", last_name: "Member", email: "tara@fxe.test", phone: "704-555-0100",
          card_brand: "visa", card_last4: "4242", card_added_at: "2026-01-01T00:00:00Z", card_declined_at: null }],
        players: [{ id: "aaaaaaaa-0000-0000-0000-000000000001", account_id: USER, kind: "adult", first_name: "Stub", last_name: "Member",
          is_member: true, gender: "female", adult_rating: 3, level_note: null }],
        ...tables,
      },
      rpc: { my_waiver_accepted: true, my_card_consent: true, cancel_cutoff_hours: 3 },
    });
    const s = await site(page);
    await page.goto("/play/");
    await page.getByLabel("Email").fill("tara@fxe.test");
    await page.getByLabel("Password").fill("password");
    await page.getByRole("button", { name: "Sign In" }).click();
    if (!hash) return s;
    await expect(page.locator("#tabs")).toBeVisible();
    await page.evaluate((h) => { location.hash = h; document.activeElement?.blur(); }, hash);
    await page.waitForTimeout(300);
    return s;
  }

  test("coming back after an update loads the new version, on the same screen", async ({ page }) => {
    const s = await ready(page, "#/clinics");
    s.live = "two";
    await comeBack(page);
    await expect.poll(() => s.loads).toBe(2);
    await expect(page.locator("#tabs [data-tab=clinics]")).toHaveAttribute("aria-current", "page");
    await expect(bar(page)).toHaveCount(0);
  });

  test("a new member's taps on Almost there! are never lost", async ({ page }) => {
    const s = await ready(page, null, { players: [] });
    await expect(page.getByText("Almost there!")).toBeVisible();
    await page.getByRole("button", { name: "Yes", exact: true }).first().click();
    await page.evaluate(() => document.activeElement?.blur());
    s.live = "two";
    await comeBack(page);
    await expect(bar(page)).toBeVisible();
    expect(s.loads).toBe(1);
  });

  test("a form that is open stays open", async ({ page }) => {
    const s = await ready(page, "#/edit");
    s.live = "two";
    await comeBack(page);
    await expect(bar(page)).toBeVisible();
    expect(s.loads).toBe(1);
    await expect(page.locator("#view input").first()).toBeVisible();
  });

  test("the bar sits above the tabs, and the next tab loads the new version", async ({ page }) => {
    await page.setViewportSize({ width: 375, height: 667 });
    const s = await ready(page, "#/home");
    s.live = "two";
    await page.clock.fastForward(5 * MIN + 1000);
    await expect(bar(page)).toBeVisible();
    const [b, t] = [await bar(page).boundingBox(), await page.locator("#tabs").boundingBox()];
    expect(b.y + b.height).toBeLessThanOrEqual(t.y);
    expect(b.height).toBeLessThan(70);   // one line on a phone
    expect(b.x).toBeGreaterThanOrEqual(0);
    expect(b.x + b.width).toBeLessThanOrEqual(375);
    await page.screenshot({ path: process.env.SHOT || "test-results/bar.png" });
    await page.locator("#tabs [data-tab=clinics]").click();
    await expect.poll(() => s.loads).toBe(2);
    await expect(page.locator("#tabs [data-tab=clinics]")).toHaveAttribute("aria-current", "page");
  });
});
