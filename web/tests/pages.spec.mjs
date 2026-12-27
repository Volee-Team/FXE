// What every page of the admin site loads, and what a refused sign-in says
// (MVP audit 2026-09-27, items 17 and 15). Reads only; writes nothing.
import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";

const TARA = { email: "tara@fxe.test", password: "password" };

async function signIn(page, who) {
  await page.goto("/index.html");
  await page.getByLabel("Email").fill(who.email);
  await page.getByLabel("Password").fill(who.password);
  await page.getByRole("button", { name: "Sign In" }).click();
}

test.describe("scripts", () => {
  test("the admin site and the reset page run supabase-js from this site, never a CDN", async ({ page, baseURL }) => {
    // Item 17: both pages imported https://esm.sh/@supabase/supabase-js@2,
    // whatever 2.x that CDN served that day, running with Tara's session.
    // Every script a page runs must now come from the site itself.
    const origin = new URL(baseURL).origin;
    const foreign = [], broken = [], vendored = [];
    page.on("request", (r) => {
      if (r.resourceType() === "script" && new URL(r.url()).origin !== origin) foreign.push(r.url());
    });
    page.on("response", (r) => {
      if (new URL(r.url()).pathname === "/vendor/supabase-js.js") vendored.push(r.status());
    });
    page.on("pageerror", (e) => broken.push(e.message));
    // Errors raised by this site's own files. A Google Fonts hiccup logs an
    // error too, located at fonts.googleapis.com, and is not this test's business.
    page.on("console", (m) => {
      const at = m.location().url;
      if (m.type() === "error" && (!at || new URL(at).origin === origin)) broken.push(m.text());
    });

    // The admin site, signed in: supabase-js has to work, not just load.
    await signIn(page, TARA);
    await expect(page.locator("#clinics .card").first()).toBeVisible();
    // The reset page with no link in the URL, the review page, and the court
    // sheet (decision 0027 §3) naming no clinic, signed in as Tara.
    await page.goto("/reset.html");
    await page.waitForLoadState("networkidle");
    await page.goto("/review.html");
    await page.waitForLoadState("networkidle");
    await page.goto("/sheet.html");
    await page.waitForLoadState("networkidle");
    await expect(page.locator("#msg")).toHaveText("Couldn't load this clinic.");

    expect(foreign).toEqual([]);
    expect(broken).toEqual([]);
    expect(vendored.length).toBeGreaterThanOrEqual(1);
    expect(vendored.every(s => s === 200 || s === 304)).toBe(true);
  });
});

test.describe("sign-in", () => {
  // Supabase Auth's refusal as it sends it: HTTP 429, the error-code header,
  // and the 2024-01-01 body shape the local stack returns for every auth
  // error ({"code":"invalid_credentials","message":...} for a wrong password).
  const refuse = (code, message) => (route) => route.fulfill({
    status: 429,
    headers: {
      "content-type": "application/json",
      "access-control-allow-origin": "*",
      "access-control-expose-headers": "X-Total-Count, Link, X-Supabase-Api-Version",
      "x-supabase-api-version": "2024-01-01",
      "x-sb-error-code": code,
    },
    body: JSON.stringify({ code, message }),
  });

  test("a sign-in refused for too many attempts says to wait, in one plain line", async ({ page }) => {
    // Item 15: 30 sign-ins per 5 minutes per IP, and the launch party is one
    // Wi-Fi. The old line was whatever GoTrue said.
    await page.route("**/auth/v1/token?grant_type=password", refuse("over_request_rate_limit", "Request rate limit reached"));
    await signIn(page, TARA);
    await expect(page.locator("#signin-msg")).toHaveText("Too many attempts. Try again in a minute.");
  });

  test("a reset email refused by the hourly email limit does not promise a minute", async ({ page }) => {
    // Email sends are limited per hour, not per minute, so this 429 keeps
    // its own words.
    await page.route("**/auth/v1/recover**", refuse("over_email_send_rate_limit", "email rate limit exceeded"));
    await page.goto("/index.html");
    await page.getByLabel("Email").fill(TARA.email);
    await page.getByRole("button", { name: "Forgot password?" }).click();
    await expect(page.locator("#signin-msg")).toHaveText("email rate limit exceeded");
  });

  test("an email limit whose code cannot be read still keeps its own words", async ({ page }) => {
    // The same 429 without the version header a cross-origin page may not be
    // able to read: supabase-js then has no error code, and only the message
    // tells an hourly send limit from the per-minute one (fix round 2026-09-27).
    await page.route("**/auth/v1/recover**", (route) => route.fulfill({
      status: 429,
      headers: { "content-type": "application/json", "access-control-allow-origin": "*" },
      body: JSON.stringify({ msg: "email rate limit exceeded" }),
    }));
    await page.goto("/index.html");
    await page.getByLabel("Email").fill(TARA.email);
    await page.getByRole("button", { name: "Forgot password?" }).click();
    await expect(page.locator("#signin-msg")).toHaveText("email rate limit exceeded");
  });
});

// The QR code's link (question 75, decision 0024). The code Tara prints says
// /app, and /app forwards to wherever the app installs from. The forwarding is
// tested before the real link exists: a test that waited for it would be
// testing nothing tonight and failing silently at the party.
test.describe("the QR code's link", () => {
  test("/app says the app is not available yet while no install link is set", async ({ page }) => {
    await page.route("**/app/target.js", (route) => route.fulfill({
      contentType: "application/javascript",
      body: 'export const INSTALL_URL = "";',
    }));
    await page.goto("/app/");
    await expect(page.getByRole("heading", { name: "FXE Tennis" })).toBeVisible();
    await expect(page.getByText("Not available yet.")).toBeVisible();
    await expect(page.getByRole("link", { name: "Get the app" })).toBeHidden();
  });

  test("once an install link is set, /app forwards to it", async ({ page }) => {
    await page.route("**/app/target.js", (route) => route.fulfill({
      contentType: "application/javascript",
      body: 'export const INSTALL_URL = "https://install.example/join/ABC123";',
    }));
    await page.route("https://install.example/**", (route) => route.fulfill({ contentType: "text/html", body: "<title>arrived</title>" }));
    await page.goto("/app/");
    await page.waitForURL("https://install.example/join/ABC123");
  });

  test("the committed link is FXE Tennis on the App Store", async ({ page }) => {
    // Apple's lookup for com.fxetennis.app, 2026-11-03: trackId 6814658300.
    await page.route("https://apps.apple.com/**", (route) => route.fulfill({ contentType: "text/html", body: "<title>store</title>" }));
    await page.goto("/app/");
    await page.waitForURL("https://apps.apple.com/app/fxe-tennis/id6814658300");
  });

  test("an Android phone goes to the members' site, not to Apple's store (decision 0043)", async ({ browser, baseURL }) => {
    const context = await browser.newContext({ baseURL,
      userAgent: "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36" });
    const page = await context.newPage();
    const store = [];
    await page.route("https://apps.apple.com/**", (route) => { store.push(route.request().url()); return route.abort(); });
    await page.route("**/functions/v1/app-visit", (route) => route.fulfill({ status: 204 }));
    await page.goto("/app/?via=qr");
    await page.waitForURL("**/play/");
    await expect(page.getByRole("button", { name: "Sign In" })).toBeVisible();
    expect(store).toEqual([]);
    await context.close();
  });

  test("opening /app from the QR code counts one scan, and a plain open counts a link", async ({ page }) => {
    // Kat, 2026-09-29 (decision 0031). The beacon's body is the only thing
    // sent: which way they came, nothing about them.
    const sent = [];
    await page.route("https://apps.apple.com/**", (route) => route.fulfill({ contentType: "text/html", body: "<title>store</title>" }));
    await page.route("**/functions/v1/app-visit", async (route) => {
      sent.push(route.request().postData());
      await route.fulfill({ status: 204 });
    });
    await page.goto("/app/index.html?via=qr");
    await expect.poll(() => sent.length).toBe(1);
    await page.goto("/app/index.html");
    await expect.poll(() => sent.length).toBe(2);
    expect(sent.map(s => JSON.parse(s).via)).toEqual(["qr", "link"]);
    expect(Object.keys(JSON.parse(sent[0]))).toEqual(["via"]);
  });

  test("the QR card shows the code, the link written out, Print and the PNG", async ({ page, request }) => {
    await page.goto("/qr.html");
    await expect(page.getByRole("img", { name: /QR code for fxe-tennis-admin\.vercel\.app\/app/ })).toBeVisible();
    await expect(page.getByText("fxe-tennis-admin.vercel.app/app")).toBeVisible();
    await expect(page.getByRole("button", { name: "Print" })).toBeVisible();
    const png = page.getByRole("link", { name: "Download for email" });
    await expect(png).toHaveAttribute("href", "app-qr.png");
    const res = await request.get("/app-qr.png");
    expect(res.status()).toBe(200);
    expect(res.headers()["content-type"]).toContain("image/png");
  });
});

// The local server sends no headers, so the ones Vercel will send are read
// from web/vercel.json and put on every answer here.
test.describe("the security headers in vercel.json", () => {
  const { headers } = JSON.parse(readFileSync(new URL("../vercel.json", import.meta.url), "utf8"));
  const everywhere = headers.find((h) => h.source === "/(.*)");
  const sent = Object.fromEntries(everywhere.headers.map((h) => [h.key.toLowerCase(), h.value]));
  const asVercel = (page, origin) => page.route(`${origin}/**`, async (route) => {
    const res = await route.fetch();
    await route.fulfill({ response: res, headers: { ...res.headers(), ...sent } });
  });

  test("no other site can show the admin, the members' site or the reset page in a frame", async ({ page, baseURL }) => {
    const origin = new URL(baseURL).origin;
    await asVercel(page, origin);
    await page.route("https://other.example/**", (route) => route.fulfill({ contentType: "text/html",
      body: ["/index.html", "/play/", "/reset.html"].map((p) => `<iframe src="${origin}${p}"></iframe>`).join("") }));
    const refusedFrames = [];
    page.on("console", (m) => { if (/frame-ancestors/.test(m.text())) refusedFrames.push(m.text()); });
    await page.goto("https://other.example/");
    await expect.poll(() => refusedFrames.length).toBe(3);
  });

  test("they stop nothing the pages load, and the QR code still forwards", async ({ page, baseURL }) => {
    const origin = new URL(baseURL).origin, broken = [];
    await asVercel(page, origin);
    page.on("console", (m) => { if (/Content Security Policy|MIME type|nosniff/i.test(m.text())) broken.push(m.text()); });
    // Stripe's script, and the frame its card form draws inside our page.
    await page.route("https://js.stripe.com/**", (route) => route.fulfill(route.request().url().endsWith("/v3/")
      ? { contentType: "application/javascript", body: `window.Stripe = () => {};
          addEventListener("load", () => { const f = document.createElement("iframe"); f.src = "https://js.stripe.com/card"; document.body.append(f); });` }
      : { contentType: "text/html", body: "<p>card form</p>" }));
    await page.goto("/play/");
    await expect(page.getByRole("button", { name: "Sign In" })).toBeVisible();
    await expect(page.frameLocator("iframe").getByText("card form")).toBeVisible();
    for (const p of ["/index.html", "/reset.html", "/privacy.html", "/support.html", "/qr.html"]) await page.goto(p);
    await page.route("https://apps.apple.com/**", (route) => route.fulfill({ contentType: "text/html", body: "<title>store</title>" }));
    await page.goto("/app/");
    await page.waitForURL("https://apps.apple.com/app/fxe-tennis/id6814658300");
    expect(broken).toEqual([]);
  });
});
