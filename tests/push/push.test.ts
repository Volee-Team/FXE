// push.test.ts: the real push/index.ts over tests/stripe/fake-backend.ts, for
// the retry and the claim. run.sh proves the same against the real database;
// this also counts every request per phone, and needs no Docker.
//
//   deno test --allow-env --allow-read tests/push/push.test.ts

import { type Backend, eq, reply, serve } from "../stripe/fake-backend.ts";

const key = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
const pem = btoa(String.fromCharCode(...new Uint8Array(await crypto.subtle.exportKey("pkcs8", key.privateKey))));
for (const [k, v] of Object.entries({ PUSH_WEBHOOK_SECRET: "s", APNS_KEY_ID: "K", APNS_TEAM_ID: "T", APNS_TOPIC: "app", APNS_PRIVATE_KEY: pem, APNS_HOST: "http://apple.fake" })) {
  Deno.env.set(k, v);
}

const b: Backend = { db: {}, writes: [], calls: [], outside: () => reply({}), isAdmin: false };
const push = await serve(b, "../../supabase/functions/push/index.ts");
const quiet = { sanitizeOps: false, sanitizeResources: false };
const ID = "00000000-0000-4000-8000-000000000001";

// Each phone's answers in order; the last one repeats. 0 is a dropped connection.
function reset(phones: Record<string, [number, string?][]>, row: Record<string, unknown> = {}) {
  b.db = {
    notifications: [{ id: ID, account_id: "ken", type: "push_test", entity_type: null, entity_id: null, body: "hi", ...row }],
    devices: Object.keys(phones).map((apns_token) => ({ account_id: "ken", apns_token })),
  };
  b.writes = []; b.calls = [];
  const seen: Record<string, number> = {};
  b.outside = (_req, url) => {
    const phone = url.pathname.split("/").pop()!, answers = phones[phone];
    const [status, reason] = answers[Math.min(seen[phone] ??= 0, answers.length - 1)];
    seen[phone]++;
    if (status === 0) throw new TypeError("connection reset");
    return reply(reason ? { reason } : {}, status);
  };
}
const call = async () => (await push(new Request("http://fn/", { method: "POST", headers: { "x-push-secret": "s" }, body: JSON.stringify({ notification_id: ID }) }))).json();
const tries = (phone: string) => b.calls.filter((c) => c.endsWith("/" + phone)).length;
const row = () => b.db.notifications[0];

Deno.test({ name: "a phone Apple was too busy for is tried again; the one that got it is not", ...quiet, fn: async () => {
  reset({ ok: [[200]], busy: [[503, "ServiceUnavailable"], [200]] });
  eq(await call(), { sent: 2, failed: 0, errors: [] });
  eq([tries("ok"), tries("busy")], [1, 2]);
  eq([!!row().delivered_at, row().delivery_error], [true, null]);
} });

Deno.test({ name: "a dropped connection is tried three times, then the reason is kept", ...quiet, fn: async () => {
  reset({ dead: [[0]] });
  eq((await call()).sent, 0);
  eq([tries("dead"), row().delivery_error, row().delivered_at ?? null], [3, "request_failed: connection reset", null]);
} });

Deno.test({ name: "a push that arrived is written down even when the database stumbles, so nobody sends it again", ...quiet, fn: async () => {
  reset({ ok: [[200]] });
  const apple = b.outside;
  let refuse = 0;
  Object.defineProperty(b, "broken", { configurable: true, get: () => refuse-- > 0 ? "notifications" : undefined });
  b.outside = (req, url) => { refuse = 2; return apple(req, url); };
  try { eq((await call()).sent, 1); } finally { Object.defineProperty(b, "broken", { value: undefined, writable: true, configurable: true }); }
  eq([!!row().delivered_at, row().delivery_error], [true, null]);
  eq([await call(), tries("ok")], [{ skipped: "already_delivered" }, 1]);
} });

Deno.test({ name: "a refusal is final: one try, and a gone token is removed", ...quiet, fn: async () => {
  reset({ gone: [[410, "Unregistered"]], wrong: [[400, "BadTopic"]] });
  eq(await call(), { sent: 0, failed: 2, errors: ["Unregistered", "BadTopic"] });
  eq([tries("gone"), tries("wrong"), b.db.devices.map((d) => d.apns_token)], [1, 1, ["wrong"]]);
} });

Deno.test({ name: "an expired provider token is signed again and retried", ...quiet, fn: async () => {
  reset({ ok: [[403, "ExpiredProviderToken"], [200]] });
  eq([(await call()).sent, tries("ok")], [1, 2]);
} });

Deno.test({ name: "two calls at once send once", ...quiet, fn: async () => {
  reset({ ok: [[200]] });
  const out = await Promise.all([call(), call()]);
  eq(tries("ok"), 1);
  eq(out.filter((o) => o.skipped === "in_progress").length, 1);
} });

Deno.test({ name: "a call that died holds the row for five minutes, not forever; a failed one does not hold it", ...quiet, fn: async () => {
  const mark = (minutes: number) => ({ delivery_error: "sending-" + new Date(Date.now() - minutes * 60_000).toISOString() });
  reset({ ok: [[200]] }, mark(1)); eq(await call(), { skipped: "in_progress" });
  reset({ ok: [[200]] }, mark(6)); eq((await call()).sent, 1);
  reset({ ok: [[200]] }, { delivery_error: "ServiceUnavailable" }); eq((await call()).sent, 1);
  eq(await call(), { skipped: "already_delivered" });
} });
