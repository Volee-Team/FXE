// A stand-in for the server, for the web admin's faults: a read that fails, an
// answer that comes late, a row that changed meanwhile. The local stack cannot
// be told to do those on cue. It proves what the page does with an answer,
// never what Postgres would answer: that is the other specs' and the probes'
// job. Needs no database.
import { expect } from "@playwright/test";

export const TARA_ID = "11111111-1111-1111-1111-111111111111";
export const id = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
export const HOUR = 3600_000, DAY = 24 * HOUR;
export const iso = (ms) => new Date(ms).toISOString();

const b64 = (o) => Buffer.from(JSON.stringify(o)).toString("base64url");
const user = { id: TARA_ID, email: "tara@fxe.test", aud: "authenticated", role: "authenticated" };
const session = () => {
  const exp = Math.floor(Date.now() / 1000) + 3600;
  return { access_token: `${b64({ alg: "HS256", typ: "JWT" })}.${b64({ sub: TARA_ID, role: "authenticated", exp })}.c2ln`,
    token_type: "bearer", expires_in: 3600, expires_at: exp, refresh_token: "fake", user };
};

export const clinic = (n, over = {}) => {
  const starts = over.starts_at ? Date.parse(over.starts_at) : Date.now() + 3 * DAY;
  return { id: id(n), name: `Clinic ${n}`, audience: "ladies", category: null, description: null,
    starts_at: iso(starts), ends_at: iso(starts + HOUR), duration_minutes: 60, internal_capacity: 8,
    member_opens_at: iso(starts - 5 * DAY), public_opens_at: iso(starts - 4 * DAY), closes_at: iso(starts - 3 * HOUR),
    member_price_cents: 1800, nonmember_price_cents: 2300, status: "published", canceled_at: null,
    rain_half: false, is_private: false, ...over };
};
export const player = (n, first, last, over = {}) => ({ id: id(n), first_name: first, last_name: last, kind: "adult",
  age: null, adult_rating: 3, is_member: true, is_active: true, has_notes: false, level_note: null,
  waiver_accepted: true, gender: "female", ...over });
export const reg = (n, c, p, status = "in", over = {}) => ({ id: id(n), clinic_id: c.id, player_id: p.id, status, paid: false,
  court_number: null, registered_at: iso(Date.now() - DAY), canceled_at: null, late_cancel: false, cancel_note: null,
  has_card: true, charge_status: null, courtesy_used: false, no_show: false, player_note: null, fee_waived_at: null,
  price_cents_charged: 1800, price_set_by_admin: false, ...over });

// PostgREST's filters, as far as this page uses them.
const FILTER = {
  eq: (v, x) => String(v) === x, neq: (v, x) => String(v) !== x, is: (v, x) => String(v ?? null) === x,
  gt: (v, x) => v > x, gte: (v, x) => v >= x, lt: (v, x) => v < x, lte: (v, x) => v <= x,
  in: (v, x) => x.slice(1, -1).split(",").map(s => s.replace(/^"|"$/g, "")).includes(String(v)),
};
const at = (v) => /^\d{4}-\d\d-\d\dT/.test(v) ? new Date(v).toISOString() : v;
function select(rows, url) {
  let out = rows;
  for (const [k, f] of url.searchParams) {
    if (["select", "order", "limit", "offset"].includes(k)) continue;
    const dot = f.indexOf("."), op = FILTER[f.slice(0, dot)], x = at(f.slice(dot + 1));
    if (op) out = out.filter(r => op(r[k], x));
  }
  const from = Number(url.searchParams.get("offset") || 0), n = Number(url.searchParams.get("limit") || 1000);
  return out.slice(from, from + Math.min(n, 1000));   // the real cap
}

// server.tables[name]: rows, or (url) => rows. server.rpc[name]: an answer, or
// (args) => an answer. An Error is a refusal carrying that code; a function
// may be async, to answer late. server.calls is every rpc and function made.
export async function fakeServer(page, over = {}) {
  const server = {
    calls: [],
    count: (name) => server.calls.filter(c => c.name === name).length,
    last: (name) => server.calls.filter(c => c.name === name).at(-1)?.args,
    tables: {
      accounts: [{ id: TARA_ID, first_name: "Tara", last_name: "Coach", role: "admin", deleted_at: null }],
      app_settings: [{ key: "payments_enabled", value: "true" }, { key: "cancel_cutoff_hours", value: "3" },
        { key: "zelle_allowed", value: "false" }],
      ...over.tables,
    },
    rpc: {
      revenue_summary: [{ member_60_players: 0, member_90_players: 0, nonmember_60_players: 0, nonmember_90_players: 0 }],
      admin_money_summary: [{ charged_cents: 0, declined_count: 0, not_charged_cents: 0 }],
      admin_board_share_percent: 10,
      member_opens_at: ({ p_starts_at }) => iso(Date.parse(p_starts_at) - 5 * DAY),
      public_opens_at: ({ p_starts_at }) => iso(Date.parse(p_starts_at) - 4 * DAY),
      ...over.rpc,
    },
    fn: { "stripe-charge": { ok: true }, "stripe-payouts": { livemode: true, available: [], pending: [], recent: [] }, ...over.fn },
  };
  const headers = { "access-control-allow-origin": "*", "access-control-allow-headers": "*",
    "access-control-allow-methods": "*", "access-control-expose-headers": "*" };
  const send = (route, status, body) => route.fulfill({ status, headers, contentType: "application/json", body: JSON.stringify(body ?? null) });
  const refusal = (e) => ({ message: e.message, code: e.code || "P0001", details: null, hint: e.hint || null });
  page.on("pageerror", (e) => console.log("page error:", e.message));
  await page.route(/^https:\/\/fonts\./, (route) => route.abort());
  await page.route("http://localhost:54321/**", async (route) => {
    const req = route.request(), url = new URL(req.url());
    if (req.method() === "OPTIONS") return send(route, 200, null);
    if (url.pathname === "/auth/v1/token") return send(route, 200, session());
    if (url.pathname === "/auth/v1/user") return send(route, 200, user);
    if (url.pathname === "/auth/v1/logout") { server.calls.push({ name: "logout", args: Object.fromEntries(url.searchParams) }); return route.fulfill({ status: 204, headers }); }
    const name = url.pathname.split("/").pop();
    const args = req.method() === "GET" ? Object.fromEntries(url.searchParams) : req.postDataJSON() || {};
    try {
      if (url.pathname.startsWith("/functions/")) {
        server.calls.push({ name, args });
        const f = server.fn[name], a = typeof f === "function" ? await f(args) : f;
        if (a instanceof Error) return send(route, 503, { error: a.message });
        return send(route, 200, a);
      }
      const isRpc = url.pathname.includes("/rpc/");
      if (isRpc) server.calls.push({ name, args });
      const src = isRpc ? server.rpc[name] : server.tables[name];
      let a = typeof src === "function" ? await src(isRpc ? args : url) : src;
      if (a instanceof Error) return send(route, a.status || 400, refusal(a));
      if (a === undefined) a = isRpc && !/^admin_(set|save|cancel|message|charge|refund|upsert)/.test(name) ? [] : isRpc ? null : [];
      if (Array.isArray(a)) a = select(a, isRpc ? new URL(url.origin + "/x?" + ["limit", "offset"].filter(k => url.searchParams.has(k)).map(k => `${k}=${url.searchParams.get(k)}`).join("&")) : url);
      if ((req.headers().accept || "").includes("vnd.pgrst.object")) a = Array.isArray(a) ? a[0] : a;
      return send(route, 200, a);
    } catch (e) { return send(route, 500, refusal(e)); }
  });
  return server;
}

export async function signIn(page) {
  await page.goto("/index.html");
  await page.getByLabel("Email").fill("tara@fxe.test");
  await page.getByLabel("Password").fill("password");
  await page.getByRole("button", { name: "Sign In" }).click();
}
// Signed in, and the first load has drawn the week.
export async function open(page) {
  await signIn(page);
  await expect(page.locator("#clinics > *").first()).toBeVisible({ timeout: 30_000 });
}
// A two-click button's second click counts 600 ms after the first.
export async function confirmClick(locator) {
  await locator.page().waitForTimeout(700);
  await locator.click();
}
// An answer held back until release() is called.
export function gate() {
  let release;
  const opened = new Promise(r => { release = r; });
  return { opened, release };
}
