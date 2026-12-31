// What a club switches off in its folder (clubs/<club>/club.json) is gone from
// the admin page. The members' site half is in play-stubbed.spec.mjs.
import { readFileSync } from "node:fs";
import { test, expect } from "@playwright/test";
import { fakeServer, signIn } from "./fake-server.mjs";

const club = readFileSync(new URL("../club.js", import.meta.url), "utf8");
const tabs = (page) => page.locator(".tabs [role=tab]");
async function open(page, features) {
  const body = club.replace(/features: \{.*\}/, `features: ${JSON.stringify(features)}`);
  await page.route("**/club.js", (r) => r.fulfill({ contentType: "text/javascript", body }));
  await fakeServer(page);
  await signIn(page);
}

test("with both on, every tab is there", async ({ page }) => {
  await open(page, { juniors: true, courts: true });
  await expect(tabs(page)).toHaveText(["This week", "Courts", "Players", "Juniors", "Sign-ups", "Money"]);
  await expect(page.locator("#f-audience option")).toHaveText(["Ladies", "Men", "Coed", "Juniors"]);
});

test("with both off, no tab, key or saved page leads there", async ({ page }) => {
  await page.addInitScript(() => localStorage.setItem("fxe.tab", "juniors"));
  await open(page, { juniors: false, courts: false });
  await expect(tabs(page)).toHaveText(["This week", "Players", "Sign-ups", "Money"]);
  await expect(page.locator("#tab-week")).toBeVisible();
  await expect(page.locator("#tab-juniors")).toBeHidden();
  await expect(page.locator("#f-audience option")).toHaveText(["Ladies", "Men", "Coed"]);
  await tabs(page).first().focus();
  await page.keyboard.press("ArrowRight");
  await expect(page.locator("#tab-players")).toBeVisible();
});

test("a leftover Juniors button on Action Needed does not leave a blank page", async ({ page }) => {
  await open(page, { juniors: false, courts: true });
  await page.evaluate(() => {
    const b = Object.assign(document.createElement("button"), { id: "leftover" });
    b.dataset.jsopen = "1";
    document.querySelector("#action").append(b);
    b.click();
  });
  await expect(page.locator("#tab-week")).toBeVisible();
  await expect(page.getByRole("tab", { name: "This week" })).toHaveAttribute("aria-selected", "true");
});

test("one off leaves the other", async ({ page }) => {
  await open(page, { juniors: true, courts: false });
  await expect(tabs(page)).toHaveText(["This week", "Players", "Juniors", "Sign-ups", "Money"]);
});
