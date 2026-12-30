// Every page at the size of the real club and a year more. Run by
// scripts/size-check.sh, which fills the local database first; skipped in
// every other run. It says what each page costs, and fails on what a small
// seed can never show:
//   the same read many times over (one per child, one per clinic)
//   a list read in one go that came back with exactly 1000 rows: cut, silently
//   an error, or a page wider than the screen
import { test, expect } from "@playwright/test";

const ON = !!process.env.FXE_SIZE, OUT = process.env.FXE_SIZE_OUT;
const SAME_READ = 12;   // today's most is 11, `players` by id a hundred at a time
test.skip(!ON, "needs scripts/size-check.sh");
test.setTimeout(90_000);

function watch(page) {
  const w = { errors: [], reads: [], waiting: [], open: 0, last: Date.now() };
  const api = (r) => r.url().includes("/rest/v1/") && r.method() !== "OPTIONS";
  page.on("request", (r) => { if (api(r)) { w.open++; w.last = Date.now(); } });
  for (const e of ["requestfinished", "requestfailed"]) page.on(e, (r) => { if (api(r)) { w.open--; w.last = Date.now(); } });
  // A refused read is counted below by its status. What is left here is the bank
  // payout box, whose function has no Stripe key on a Mac.
  page.on("console", (m) => m.type() === "error" && !m.text().startsWith("Failed to load resource") && w.errors.push(m.text().slice(0, 200)));
  page.on("pageerror", (e) => w.errors.push("page: " + e.message));
  page.on("response", (res) => {
    const url = res.url();
    if (!url.includes("/rest/v1/") || res.request().method() === "OPTIONS") return;
    w.waiting.push((async () => {
      const body = await res.text().catch(() => "");
      let rows = 0; try { const j = JSON.parse(body); rows = Array.isArray(j) ? j.length : 1; } catch {}
      w.reads.push({ name: url.split("/rest/v1/")[1].split("?")[0], rows, kb: body.length / 1024, status: res.status() });
    })());
  });
  return w;
}

// Nothing asked and nothing answered for half a second ("networkidle" fires
// once per page load, and these pages never load twice).
async function still(page, w) {
  const from = Date.now();
  while (w.open > 0 || Date.now() - Math.max(w.last, from) < 500) await page.waitForTimeout(50);
  await Promise.all(w.waiting);
}

async function visit(page, w, name, go) {
  await still(page, w);
  w.reads.length = w.errors.length = w.waiting.length = 0;
  const t = Date.now();
  await go(); await still(page, w);
  const ms = Math.max(0, w.last - t);   // to the last answer
  const { nodes, wide } = await page.evaluate(() => ({ nodes: document.querySelectorAll("*").length, wide: document.documentElement.scrollWidth - innerWidth }));
  if (OUT) await page.screenshot({ path: `${OUT}/${name.replace(/\W+/g, "-")}.png` });
  console.log(`${name}: ${ms} ms, ${w.reads.length} reads, ${Math.round(w.reads.reduce((a, r) => a + r.kb, 0))} KB, ${nodes} elements`);
  const times = {}; for (const r of w.reads) times[r.name] = (times[r.name] || 0) + 1;
  const wrong = [
    ...Object.entries(times).filter(([, n]) => n > SAME_READ).map(([k, n]) => `${k} read ${n} times`),
    ...w.reads.filter((r) => r.rows === 1000).map((r) => `${r.name} stopped at 1000 rows`),
    ...w.reads.filter((r) => r.status >= 400).map((r) => `${r.name} answered ${r.status}`),
    ...w.errors, ...(wide > 0 ? [`${wide}px wider than the screen`] : [])];
  expect.soft(wrong, name).toEqual([]);
}

async function signIn(page, path, email) {
  await page.goto(path);
  await page.getByLabel("Email").fill(email);
  await page.getByLabel("Password").fill("password");
  await page.getByRole("button", { name: "Sign In" }).click();
  await expect(page.getByLabel("Password")).toBeHidden({ timeout: 15_000 });
}

test("Tara's laptop", async ({ page }) => {
  const w = watch(page);
  await visit(page, w, "laptop, signing in", async () => {
    await signIn(page, "/index.html", "tara@fxe.test");
    await expect(page.locator("#p-results [data-player-row]").first()).toBeAttached({ timeout: 20_000 });
  });
  for (const t of ["Courts", "Players", "Juniors", "Sign-ups", "Money", "This week"])
    await visit(page, w, "laptop, " + t, () => page.getByRole("tab", { name: t }).click());
  await visit(page, w, "laptop, Show earlier", () => page.locator("#show-earlier").check());
  await page.getByRole("tab", { name: "Players" }).click();
  await visit(page, w, "laptop, a search", async () => {
    await page.locator("#p-query").fill("Size12");
    // Asked inside the page: Playwright reading 900 rows itself takes seconds.
    await page.waitForFunction(() => document.querySelectorAll("#p-results [data-player-row]").length < 60);
  });
});

for (const [who, email] of [["the busiest member", "size1@fxe.test"], ["a parent", "size4@fxe.test"]])
  test(who, async ({ page }) => {
    await page.setViewportSize({ width: 390, height: 844 });
    const w = watch(page);
    await visit(page, w, `${who}, signing in`, async () => {
      await signIn(page, "/play/", email);
      await expect(page.locator("a.card").first()).toBeVisible({ timeout: 15_000 });
    });
    for (const h of ["clinics", "profile", "my-clinics", "notifications", "children"])
      await visit(page, w, `${who}, ${h}`, () => page.goto(`/play/#/${h}`));
  });
