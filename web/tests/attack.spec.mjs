// Trying to take the page over. Anything a member types (a name, a phone, a
// note) is drawn on Tara's laptop, where she is signed in as the admin: a
// name that ran as code there could do whatever she can. So every word the
// server sends here comes back with code stuck to it, on every page and in
// every box that opens, and none of it may run or become part of the page.
//
// Against the local stack, freshly reset. The words are changed on their way
// to the page, so nothing hostile is ever saved. Each walk also counts how
// often the code was seen as plain text: a walk that met none proves nothing.
import { test, expect } from "@playwright/test";
import { execSync } from "node:child_process";

const CODE = `<img class=pwn src=x onerror="window.pwned=1">"'\`<b class=pwn>`;
const DANA = "66666666-6666-6666-6666-666666666666";
const WORDS = /name|note|description|body|title|reason|text|message|phone|email|label|address|detail|brand|instructions|category|parent|organizer/i;
const PLAIN = /^(\d[\d\-:.TZ+ ]*|[0-9a-f]{8}-[0-9a-f-]{27}|true|false)$/i;
const spoil = (v, key = "") => Array.isArray(v) ? v.map(x => spoil(x, key))
  : v && typeof v === "object" ? Object.fromEntries(Object.entries(v).map(([k, x]) => [k, spoil(x, k)]))
  : typeof v === "string" && WORDS.test(key) && (/phone/i.test(key) || !PLAIN.test(v)) ? v + CODE : v;

async function hostile(page) {
  await page.route("**/rest/v1/**", async (route) => {
    const res = await route.fetch();
    let body; try { body = await res.json(); } catch { return route.fulfill({ response: res }); }
    return route.fulfill({ response: res, json: spoil(body) });
  });
}
let seen;
async function safe(page, where) {
  await page.waitForTimeout(250);
  const r = await page.evaluate(() => ({ ran: window.pwned, inside: document.querySelectorAll(".pwn").length,
    asText: (document.body.innerText.match(/class=pwn src=x/g) || []).length
      + [...document.querySelectorAll("input,textarea")].filter(i => i.value.includes("class=pwn")).length }));
  expect({ where, ran: r.ran, inside: r.inside }).toEqual({ where, ran: undefined, inside: 0 });
  seen += r.asText;
}

function service(request) {
  const env = Object.fromEntries(execSync("supabase status -o env", { cwd: "..", stdio: ["ignore", "pipe", "ignore"] })
    .toString().split("\n").filter(l => l.includes("="))
    .map(l => { const i = l.indexOf("="); return [l.slice(0, i), l.slice(i + 1).replace(/^"|"$/g, "")]; }));
  const headers = { apikey: env.SERVICE_ROLE_KEY, Authorization: `Bearer ${env.SERVICE_ROLE_KEY}`, Prefer: "return=representation" };
  return async (method, path, data) => {
    const res = await request.fetch(`${env.API_URL}/rest/v1/${path}`, { method, headers, data });
    if (!res.ok()) throw new Error(`${method} ${path}: ${res.status()} ${await res.text()}`);
    return res.status() === 204 ? null : res.json();
  };
}
const day = (n) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);
async function family(db) {
  await db("PATCH", `accounts?id=eq.${DANA}`, { account_type: "both" });
  const [kid] = await db("POST", "players", { account_id: DANA, kind: "junior", first_name: "Attack", last_name: "Okonkwo", date_of_birth: `${new Date().getUTCFullYear() - 5}-03-03` });
  const [red] = await db("GET", "junior_programs?name=eq.Red Dot&select=id");
  const [s] = await db("POST", "junior_sessions", { program_id: red.id, title: "Attack Session", first_date: day(3), last_date: day(24),
    start_time: "16:00", end_time: "17:00", capacity: 20, member_price_cents: 20000, nonmember_price_cents: 24000,
    dropin_member_price_cents: 2500, dropin_nonmember_price_cents: 3000, member_opens_at: `${day(-3)}T12:00Z`, public_opens_at: `${day(-2)}T12:00Z`,
    status: "published", published_at: new Date().toISOString() });
  await db("POST", "junior_dropins", { session_id: s.id, player_id: kid.id, account_id: DANA, class_date: day(3), status: "requested", was_member: true, price_cents: 2500 });
  return kid;
}
async function gone(db) {
  const ids = (await db("GET", "junior_sessions?title=eq.Attack Session&select=id")).map(s => s.id).join(",");
  if (ids) { await db("DELETE", `junior_dropins?session_id=in.(${ids})`); await db("DELETE", `junior_sessions?id=in.(${ids})`); }
  for (const k of await db("GET", `players?account_id=eq.${DANA}&kind=eq.junior&select=id`)) {
    await db("DELETE", `notifications?entity_id=eq.${k.id}`); await db("DELETE", `players?id=eq.${k.id}`); }
  await db("PATCH", `accounts?id=eq.${DANA}`, { account_type: "adult" });
}
test.beforeEach(() => { seen = 0; });
test.afterEach(async ({ request }) => { await gone(service(request)); });

test("no word a member can type runs on Tara's laptop, on any tab or in any box", async ({ page, request }) => {
  test.setTimeout(120_000);
  await family(service(request));
  await hostile(page);
  await page.goto("/index.html");
  await page.getByLabel("Email").fill("tara@fxe.test");
  await page.getByLabel("Password").fill("password");
  await page.getByRole("button", { name: "Sign In" }).click();
  await expect(page.locator("#clinics > *").first()).toBeVisible({ timeout: 30_000 });
  // Buttons that only open something. Never one that saves, sends or charges.
  const OPENS = /^(Edit|Note|Message( .*)?|Message everyone|Message the group|Add player|Invite player|Open|Rounds|New clinic|New session|New program|Change price|Set price|Sign-up times|History|Show|Show more|Prices|Day off|Add child|Request)$/;
  let boxes = 0;
  for (const tab of ["This week", "Courts", "Players", "Juniors", "Sign-ups", "Money"]) {
    await page.getByRole("tab", { name: tab, exact: true }).click();
    await page.waitForTimeout(700);
    await safe(page, tab);
    for (const d of await page.locator("details:not([open]) > summary:visible").all()) await d.click().catch(() => {});
    await safe(page, `${tab}, unfolded`);
    const names = [...new Set((await page.locator("button:visible").allInnerTexts()).map(t => t.trim()))].filter(t => OPENS.test(t.split("<")[0].trim()));
    for (const name of names) {
      const b = page.locator("button:visible").filter({ hasText: name }).first();
      if (!await b.count() || !await b.isEnabled()) continue;
      await b.click({ timeout: 2000 }).catch(() => {});
      boxes++;
      await safe(page, `${tab}, ${name}`);
      await page.keyboard.press("Escape");
      await page.evaluate(() => document.querySelectorAll("dialog[open]").forEach(d => d.close()));
    }
  }
  expect(boxes).toBeGreaterThan(12);
  expect(seen).toBeGreaterThan(100);
});

test("no word Tara or a parent can type runs on the members' site", async ({ page, request }) => {
  test.setTimeout(90_000);
  const kid = await family(service(request));
  await hostile(page);
  await page.goto("/play/");
  await page.getByLabel("Email").fill("dana@fxe.test");
  await page.getByLabel("Password").fill("password");
  await page.getByRole("button", { name: "Sign In" }).click();
  await expect(page.locator("#view")).toContainText("class=pwn", { timeout: 15_000 });
  await safe(page, "home");
  const clinics = async () => page.locator('a[href^="#/clinic/"]').evaluateAll(as => as.map(a => a.getAttribute("href")));
  await page.evaluate(() => { location.hash = "#/clinics"; });
  await page.waitForTimeout(700);
  const some = (await clinics()).slice(0, 3);
  for (const hash of ["#/clinics", ...some, "#/my-clinics", "#/notifications", "#/profile", "#/edit", "#/children", `#/child/${kid.id}`, `#/child-edit/${kid.id}`, `#/child-waiver/${kid.id}`]) {
    await page.evaluate((h) => { location.hash = h; }, hash);
    await page.waitForTimeout(600);
    await safe(page, hash);
  }
  expect(some.length).toBeGreaterThan(0);
  expect(seen).toBeGreaterThan(20);
});

test("an address made of code, or of nothing, is only ever a page that says so", async ({ page }) => {
  await page.goto("/play/");
  await page.getByLabel("Email").fill("dana@fxe.test");
  await page.getByLabel("Password").fill("password");
  await page.getByRole("button", { name: "Sign In" }).click();
  await expect(page.locator("#view h1, #view .card").first()).toBeVisible({ timeout: 15_000 });
  for (const hash of [`#/clinic/${CODE}`, `#/child/${CODE}`, "#/clinic/", "#/clinic/../../accounts", "#/child/00000000-0000-0000-0000-000000000000",
    `#/${CODE}`, "#/clinic/%E0%A4%A", "#/__proto__", "#/clinic/' or 1=1--"]) {
    await page.evaluate((h) => { location.hash = h; }, hash);
    await page.waitForTimeout(500);
    await safe(page, hash);
    // Never a blank page.
    expect((await page.locator("#view").innerText()).trim().length, hash).toBeGreaterThan(5);
  }
});
