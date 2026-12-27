// functions.test.ts: stripe-charge and stripe-webhook, the real index.ts
// files, over fake-backend.ts (and one check of review-submit). Here are the cases run.sh cannot make happen:
// stripe-mock never takes a charge, never loses a webhook and answers at once.
//
//   deno test --allow-env --allow-read tests/stripe/functions.test.ts
//
// Whatever is lost, late or repeated, one row is one charge: `taken` counts
// what Stripe really took.

import Stripe from "npm:stripe@17.5.0";
import { type Backend, eq, reply, serve } from "./fake-backend.ts";

// deno-lint-ignore no-explicit-any
type Any = any;
const WHSEC = "whsec_unit";
Deno.env.set("STRIPE_SECRET_KEY", "sk_test_unit");
Deno.env.set("STRIPE_WEBHOOK_SECRET", WHSEC);
Deno.env.set("STRIPE_API_HOST", "stripe.fake");

const b: Backend = { db: {}, writes: [], calls: [], outside: () => reply({}), isAdmin: true };
const charge = await serve(b, "../../supabase/functions/stripe-charge/index.ts");
const webhook = await serve(b, "../../supabase/functions/stripe-webhook/index.ts");
const quiet = { sanitizeOps: false, sanitizeResources: false };

const ago = (minutes: number) => new Date(Date.now() - minutes * 60_000).toISOString();
const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
function fee(n: number, more: Any = {}) {
  return { id: uuid(n), kind: "clinic_fee", amount_cents: 1800, currency: "usd", account_id: "maria",
    registration_id: `reg${n}`, status: "pending", created_at: ago(1000 - n), updated_at: ago(1), ...more };
}
function reset(payments: Any[], account: Any = {}, tara: Any = {}) {
  b.db = { payments, accounts: [{ id: "maria", stripe_customer_id: "cus_maria", ...account }, { id: "tara", role: "admin", ...tara }] };
  b.writes = []; b.calls = []; b.isAdmin = true;
}
// Stripe with a memory: the same idempotency key is answered with the first
// PaymentIntent, as Stripe does, so `taken` counts real charges.
let taken = new Map<string, Any>();
function stripe(status: string, after: (pi: Any) => Response | null = () => null) {
  taken = new Map();
  b.outside = async (req, url) => {
    if (url.pathname.startsWith("/v1/customers/")) return reply({ id: "cus_maria", invoice_settings: { default_payment_method: "pm_1" } });
    if (req.method === "POST" && url.pathname === "/v1/payment_intents") {
      const key = req.headers.get("idempotency-key")!;
      const row = new URLSearchParams(await req.text()).get("metadata[fxe_payment_id]");
      if (!taken.has(key)) taken.set(key, { id: `pi_${taken.size + 1}`, object: "payment_intent", status, livemode: true, metadata: { fxe_payment_id: row } });
      return after(taken.get(key)) ?? reply(taken.get(key));
    }
    const id = /^\/v1\/payment_intents\/(\w+)$/.exec(url.pathname)?.[1];
    const pi = [...taken.values()].find((p) => p.id === id);
    return pi ? reply(pi) : reply({ error: { type: "invalid_request_error", code: "resource_missing", message: "No such payment_intent" } }, 404);
  };
}
const tap = async () => {
  const r = await charge(new Request("http://fn/", { method: "POST", headers: { authorization: "Bearer t" }, body: "{}" }));
  return { status: r.status, body: await r.json() };
};
async function deliver(type: string, object: Any, created = Math.floor(Date.now() / 1000)): Promise<number> {
  const payload = JSON.stringify({ id: "evt", object: "event", type, created, livemode: true, data: { object } });
  const header = await new Stripe("sk_test_unit").webhooks.generateTestHeaderStringAsync({ payload, secret: WHSEC });
  return (await webhook(new Request("http://fn/", { method: "POST", headers: { "stripe-signature": header }, body: payload }))).status;
}
const row = (n: number) => b.db.payments.find((p) => p.id === uuid(n)) as Any;
const statuses = (id: unknown) => b.writes.filter((w) => w.id === id && w.patch.status).map((w) => w.patch.status);

// ------------------------------------------------------------ stripe-charge

Deno.test({ name: "a charge Stripe takes on the spot is recorded without a webhook", ...quiet, fn: async () => {
  reset([fee(1)]); stripe("succeeded");
  eq((await tap()).body, { processed: { [uuid(1)]: "succeeded" } });
  eq([row(1).status, row(1).stripe_payment_intent_id, row(1).livemode], ["succeeded", "pi_1", true]);
  // Its webhook, late, and then again: the same answer, no second change.
  eq(await deliver("payment_intent.succeeded", taken.get(`fxe-pay-${uuid(1)}`)), 200);
  eq(await deliver("payment_intent.succeeded", taken.get(`fxe-pay-${uuid(1)}`)), 200);
  eq([row(1).status, taken.size], ["succeeded", 1]);
} });

Deno.test({ name: "a charge Stripe has not decided stays processing", ...quiet, fn: async () => {
  reset([fee(1)]); stripe("processing");
  await tap();
  eq([row(1).status, row(1).stripe_payment_intent_id], ["processing", "pi_1"]);
} });

Deno.test({ name: "the webhook's outcome, recorded first, stands", ...quiet, fn: async () => {
  reset([fee(1)]);
  // The decline lands while stripe-charge is still waiting for its reply.
  stripe("succeeded", (pi) => { Object.assign(row(1), { status: "failed", stripe_payment_intent_id: pi.id }); return null; });
  await tap();
  eq(row(1).status, "failed");
} });

Deno.test({ name: "a fee whose webhook never came is asked about, once it is ten minutes old", ...quiet, fn: async () => {
  const waiting = (n: number, pi: string, minutes: number, more: Any = {}) =>
    fee(n, { status: "processing", stripe_payment_intent_id: pi, updated_at: ago(minutes), ...more });
  reset([waiting(1, "pi_paid", 20), waiting(2, "pi_no", 20), waiting(3, "pi_moving", 20), waiting(4, "pi_new", 2),
    waiting(5, "pi_held", 20, { failure_reason: "idempotency_error" }), waiting(6, "pi_gone", 30)]);
  stripe("succeeded");
  taken.set("a", { id: "pi_paid", status: "succeeded", livemode: true });
  taken.set("b", { id: "pi_no", status: "requires_payment_method", livemode: true,
    last_payment_error: { type: "card_error", code: "card_declined", decline_code: "expired_card", message: "Your card has expired." } });
  taken.set("c", { id: "pi_moving", status: "processing", livemode: true });
  taken.set("d", { id: "pi_new", status: "succeeded", livemode: true });
  taken.set("e", { id: "pi_held", status: "succeeded", livemode: true });
  await tap();
  eq([1, 2, 3, 4, 5, 6].map((n) => row(n).status), ["succeeded", "failed", "processing", "processing", "processing", "processing"]);
  eq([row(2).failure_code, row(2).failure_reason], ["expired_card", "Your card has expired."]);
  // It reads and never charges.
  eq(b.calls.filter((c) => c.startsWith("POST")), []);
} });

const unheard = (n: number, minutes: number) => fee(n, { status: "processing", stripe_payment_intent_id: `pi_${n}`, updated_at: ago(minutes) });
Deno.test({ name: "a canceled PaymentIntent took nothing: its fee fails, and is not a declined card", ...quiet, fn: async () => {
  reset([unheard(1, 20)]);
  b.outside = () => reply({ id: "pi_1", status: "canceled", livemode: true });
  await tap();
  eq([row(1).status, row(1).failure_reason, row(1).failure_code], ["failed", "canceled", null]);
} });

Deno.test({ name: "one odd answer skips that fee; three, or no connection, end the asking", ...quiet, fn: async () => {
  const asked = () => new Set(b.calls.filter((c) => c.startsWith("GET /v1/payment_intents/"))).size;
  const odd = () => reply({ error: { type: "invalid_request_error", message: "odd" } }, 400);
  const five = () => reset([1, 2, 3, 4, 5].map((n) => unheard(n, 60 - n)));
  five();
  b.outside = (_req, url) => url.pathname.endsWith("pi_1") ? odd() : reply({ id: url.pathname.split("/").pop(), status: "succeeded", livemode: true });
  await tap();
  eq([1, 2, 3, 4, 5].map((n) => row(n).status), ["processing", "succeeded", "succeeded", "succeeded", "succeeded"]);
  five(); b.outside = odd;
  await tap();
  eq(asked(), 3, "odd answers");
  five(); b.outside = () => { throw new TypeError("no connection"); };
  await tap();
  eq(asked(), 1, "no connection");
} });

Deno.test({ name: "more than 25 pending rows are all sent in one call, each once", ...quiet, fn: async () => {
  reset(Array.from({ length: 60 }, (_, i) => fee(i + 1))); stripe("succeeded");
  const out = await tap();
  eq([Object.keys(out.body.processed).length, taken.size], [60, 60]);
  eq(b.calls.filter((c) => c === "POST /v1/payment_intents").length, 60);
  eq(b.db.payments.every((p) => p.status === "succeeded"), true);
} });

Deno.test({ name: "a reply that is lost: no second batch, nothing failed, and the next call does not charge again", ...quiet, fn: async () => {
  reset(Array.from({ length: 30 }, (_, i) => fee(i + 1)));
  // Row 1 is charged and Stripe's answer never arrives.
  const lost = (pi: Any) => pi.metadata.fxe_payment_id === uuid(1) ? reply({ error: { type: "api_error", message: "down" } }, 500) : null;
  stripe("succeeded", lost);
  eq((await tap()).body.processed[uuid(1)], "pending");
  eq([row(1).status, row(25).status, row(26).status, taken.size], ["pending", "succeeded", "pending", 25]);
  const first = taken;
  stripe("succeeded"); taken = first;
  await tap();
  eq([taken.size, b.db.payments.every((p) => p.status === "succeeded")], [30, true]);
} });

Deno.test({ name: "a reply that is lost after the webhook landed leaves the fee paid", ...quiet, fn: async () => {
  reset([fee(1)]);
  stripe("succeeded", (pi) => {
    Object.assign(row(1), { status: "succeeded", stripe_payment_intent_id: pi.id });
    return reply({ error: { type: "api_error", message: "down" } }, 500);
  });
  await tap(); await tap();
  eq([row(1).status, taken.size], ["succeeded", 1]);
} });

// ------------------------------------------------------------- junior fees

const junior = (n: number, more: Any = {}) => fee(n, { kind: "session_fee", registration_id: null, junior_signup_id: `sign${n}`, ...more });
const dropin = (n: number, more: Any = {}) => fee(n, { kind: "dropin_fee", registration_id: null, junior_dropin_id: `drop${n}`, ...more });
const bookings = (signups: Any = {}, dropins: Any = {}) => {
  const rows = (o: Any) => Object.entries(o).map(([id, status]) => ({ id, status }));
  b.db.junior_session_signups = rows(signups); b.db.junior_dropins = rows(dropins);
};

Deno.test({ name: "a junior fee is charged like any other, and names no registration", ...quiet, fn: async () => {
  reset([junior(1, { amount_cents: 18000 }), dropin(2, { amount_cents: 2500 }), fee(3)]); bookings({ sign1: "in" }, { drop2: "approved" });
  stripe("succeeded");
  const answer = b.outside, sent: Any[] = [];
  b.outside = async (req, url) => {
    if (req.method === "POST") sent.push(Object.fromEntries(new URLSearchParams(await req.clone().text())));
    return await answer(req, url);
  };
  await tap(); await tap();
  eq([1, 2, 3].map((n) => row(n).status), ["succeeded", "succeeded", "succeeded"]);
  eq(sent.map((s) => [s.amount, s["metadata[kind]"], s["metadata[fxe_payment_id]"], s["metadata[fxe_registration_id]"] ?? "none"]), [
    ["18000", "session_fee", uuid(1), "none"], ["2500", "dropin_fee", uuid(2), "none"], ["1800", "clinic_fee", uuid(3), "reg3"]]);
} });

Deno.test({ name: "a junior fee whose booking was canceled is never sent; one tried before is held for Tara", ...quiet, fn: async () => {
  const tried = { first_attempted_at: ago(10) };
  reset([junior(1), junior(2, tried), dropin(3), dropin(4, tried), junior(5, tried), dropin(6)]);
  bookings({ sign1: "canceled", sign2: "canceled", sign5: "in" }, { drop3: "canceled", drop4: "canceled", drop6: "approved" });
  stripe("succeeded");
  const out = await tap();
  eq([1, 2, 3, 4, 5, 6].map((n) => out.body.processed[uuid(n)]), ["canceled", "held", "canceled", "held", "succeeded", "succeeded"]);
  eq([1, 2, 3, 4].map((n) => [row(n).status, row(n).failure_reason]), [["canceled", "signup_canceled"],
    ["processing", "retry_window_passed"], ["canceled", "dropin_canceled"], ["processing", "retry_window_passed"]]);
  await tap();
  eq(taken.size, 2, "only the two still owed");
} });

Deno.test({ name: "a booking that cannot be read: the junior fee waits, unsent", ...quiet, fn: async () => {
  reset([junior(1)]); bookings({ sign1: "in" }); stripe("succeeded"); b.broken = "junior_session_signups";
  await tap(); b.broken = undefined;
  eq([row(1).status, taken.size], ["pending", 0]);
  await tap();
  eq([row(1).status, taken.size], ["succeeded", 1]);
} });

const clinic = (status: string) => { b.db.registrations = [{ id: "reg1", clinic_id: "c1", clinics: { status } }]; };

Deno.test({ name: "a clinic canceled since: its fee is never sent", ...quiet, fn: async () => {
  reset([fee(1)]); clinic("canceled"); stripe("succeeded");
  await tap();
  eq([row(1).status, row(1).failure_reason, taken.size], ["canceled", "clinic_canceled", 0]);
  // One tried before may have been taken: held for Tara, never written off.
  reset([fee(1, { first_attempted_at: ago(60) })]); clinic("canceled"); stripe("succeeded");
  await tap();
  eq([row(1).status, row(1).failure_reason, taken.size], ["processing", "retry_window_passed", 0]);
} });

Deno.test({ name: "a clinic that cannot be read: its fee waits, unsent", ...quiet, fn: async () => {
  reset([fee(1)]); clinic("published"); stripe("succeeded"); b.broken = "registrations";
  await tap(); b.broken = undefined;
  eq([row(1).status, taken.size], ["pending", 0]);
  await tap();
  eq([row(1).status, taken.size], ["succeeded", 1]);
} });

Deno.test({ name: "only an admin, as the database sees it", ...quiet, fn: async () => {
  reset([fee(1)], {}, { deleted_at: ago(5) }); stripe("succeeded"); b.isAdmin = false;
  const out = await tap();
  eq([out.status, out.body, taken.size, row(1).status], [403, { error: "not_authorized" }, 0, "pending"]);
} });

// ----------------------------------------------------------- stripe-webhook

const T = Math.floor(Date.now() / 1000) - 3600;
const at = (s: number) => new Date(s * 1000).toISOString();
const setup = (pm: string) => ({ id: "seti", object: "setup_intent", customer: "cus_maria", payment_method: pm, metadata: { fxe_account_id: "maria" } });
function cards() {
  b.outside = (_req, url) => reply(url.pathname.startsWith("/v1/payment_methods/")
    ? { id: url.pathname.split("/").pop(), type: "card", card: { brand: "visa", last4: url.pathname.slice(-4) } } : { id: "cus_maria" });
}
const card = () => { const a = b.db.accounts[0]; return [a.card_payment_method_id, a.card_last4, a.card_added_at]; };

Deno.test({ name: "a card save is recorded at Stripe's time for it", ...quiet, fn: async () => {
  reset([]); cards();
  eq(await deliver("setup_intent.succeeded", setup("pm_1111"), T), 200);
  eq(card(), ["pm_1111", "1111", at(T)]);
  eq(await deliver("setup_intent.succeeded", setup("pm_2222"), T + 60), 200);
  eq(card(), ["pm_2222", "2222", at(T + 60)]);
} });

Deno.test({ name: "an older card save arriving late, or the same one twice, touches neither the row nor Stripe", ...quiet, fn: async () => {
  reset([], { card_payment_method_id: "pm_2222", card_last4: "2222", card_added_at: at(T + 60) }); cards();
  eq(await deliver("setup_intent.succeeded", setup("pm_1111"), T), 200);
  eq(await deliver("setup_intent.succeeded", setup("pm_2222"), T + 60), 200);
  eq([card(), b.writes.length, b.calls], [["pm_2222", "2222", at(T + 60)], 0, []]);
} });

const intent = (more: Any = {}) => ({ id: "pi_9", object: "payment_intent", status: "succeeded", metadata: { fxe_payment_id: uuid(9) }, ...more });
const declined = intent({ status: "requires_payment_method", last_payment_error: { type: "card_error", code: "card_declined", message: "Your card was declined." } });

// What Stripe says pi_9 is when it is asked.
const stripeSays = (status: string) => { b.outside = () => reply({ ...declined, status }); };

Deno.test({ name: "a late failed never overwrites money Stripe took, and is answered 200", ...quiet, fn: async () => {
  // With its id stored, and marked by hand with none: Stripe took both.
  for (const pi of ["pi_9", null]) {
    reset([fee(9, { status: "succeeded", stripe_payment_intent_id: pi })]); stripeSays("succeeded");
    eq(await deliver("payment_intent.payment_failed", declined), 200);
    eq([row(9).status, row(9).failure_code ?? null, b.writes.length], ["succeeded", null, 0]);
    eq(b.calls, ["GET /v1/payment_intents/pi_9"]);
  }
} });

// A held fee Tara marked "Went through": succeeded, and no PaymentIntent id.
const wentThrough = (more: Any = {}) => {
  reset([fee(9, { status: "succeeded", stripe_payment_intent_id: null, livemode: null, failure_reason: "retry_window_passed", ...more })]);
  b.db.registrations = [{ id: "reg9", paid: true }, { id: "reg8", paid: true }];
  b.db.junior_session_signups = [{ id: "sign9", paid_at: at(T) }];
  b.db.junior_dropins = [{ id: "drop9", paid_at: at(T) }];
};
const marks = () => [b.db.registrations[0].paid, b.db.registrations[1].paid, b.db.junior_session_signups[0].paid_at, b.db.junior_dropins[0].paid_at];

Deno.test({ name: "a fee marked Went through that Stripe never took is failed, and its Paid mark comes off", ...quiet, fn: async () => {
  for (const status of ["requires_payment_method", "canceled"]) {
    wentThrough(); stripeSays(status);
    eq(await deliver("payment_intent.payment_failed", declined), 200);
    eq([row(9).status, row(9).failure_code, row(9).stripe_payment_intent_id], ["failed", "card_declined", "pi_9"]);
    eq(marks(), [false, true, at(T), at(T)]);
    // The mark first: cut off in between, the event comes again and finds the row.
    eq(b.writes.map((w) => w.table), ["registrations", "payments"]);
    // Again: the same row, still one.
    eq(await deliver("payment_intent.payment_failed", declined), 200);
    eq([row(9).status, b.db.payments.length], ["failed", 1]);
  }
  for (const [more, want] of [
    [{ kind: "session_fee", registration_id: null, junior_signup_id: "sign9" }, [true, true, null, at(T)]],
    [{ kind: "dropin_fee", registration_id: null, junior_dropin_id: "drop9" }, [true, true, at(T), null]],
    [{ kind: "late_cancel" }, [true, true, at(T), at(T)]],
    [{ livemode: false }, [true, true, at(T), at(T)]],
  ] as [Any, Any][]) {
    wentThrough(more); stripeSays("requires_payment_method");
    await deliver("payment_intent.payment_failed", declined);
    eq([row(9).status, marks()], ["failed", want]);
  }
} });

Deno.test({ name: "no clear answer from Stripe: 500, and a fee that reads paid is left alone", ...quiet, fn: async () => {
  wentThrough(); b.outside = () => reply({ error: { type: "api_error", message: "down" } }, 500);
  eq(await deliver("payment_intent.payment_failed", declined), 500);
  stripeSays("processing");
  eq(await deliver("payment_intent.payment_failed", declined), 500);
  eq([row(9).status, b.writes.length], ["succeeded", 0]);
} });

Deno.test({ name: "failed still lands on a fee in flight, and a success after it still wins", ...quiet, fn: async () => {
  reset([fee(9, { status: "processing" })]);
  eq(await deliver("payment_intent.payment_failed", declined), 200);
  eq([row(9).status, row(9).failure_code, row(9).stripe_payment_intent_id], ["failed", "card_declined", "pi_9"]);
  eq(await deliver("payment_intent.succeeded", intent()), 200);
  eq([row(9).status, row(9).failure_code], ["succeeded", null]);
  // A failed event for a row that holds another PaymentIntent is still an error.
  eq(await deliver("payment_intent.payment_failed", { ...declined, id: "pi_other" }), 500);
} });

const refund = (id: string, amount: number) => ({ id, object: "refund", status: "succeeded", amount, payment_intent: "pi_9", metadata: {} });
const refundRow = (id: string) => b.db.payments.find((p) => p.stripe_refund_id === id) as Any;
const refundIsNow = (status: string) => { b.outside = (_req, url) => reply({ id: url.pathname.split("/").pop(), object: "refund", status }); };

Deno.test({ name: "a refund that failed stays failed when its old success is delivered again", ...quiet, fn: async () => {
  const good = { ...refund("re_9", 1800), metadata: { fxe_payment_id: uuid(8) } };
  const bad = { ...good, status: "failed", failure_reason: "expired_or_canceled_card" };
  reset([fee(9, { status: "succeeded", stripe_payment_intent_id: "pi_9" }), fee(8, { kind: "refund", status: "processing", refunds_payment_id: uuid(9) })]);
  refundIsNow("failed");
  eq(await deliver("refund.updated", good), 200);
  eq(row(8).status, "succeeded");
  eq(await deliver("refund.failed", bad), 200);
  eq([row(8).status, row(8).failure_reason], ["failed", "expired_or_canceled_card"]);
  eq(await deliver("refund.updated", good), 200);
  eq(await deliver("refund.updated", { ...good, metadata: {} }), 200);
  eq([row(8).status, statuses(uuid(8)), b.db.payments.length], ["failed", ["succeeded", "failed"], 2]);
} });

Deno.test({ name: "a refund row our side gave up on still takes Stripe's success", ...quiet, fn: async () => {
  reset([fee(8, { kind: "refund", status: "failed", stripe_refund_id: null })]);
  eq(await deliver("refund.updated", { ...refund("re_9", 1800), metadata: { fxe_payment_id: uuid(8) } }), 200);
  eq([row(8).status, row(8).stripe_refund_id], ["succeeded", "re_9"]);
} });

Deno.test({ name: "a dashboard refund whose failure came first is never recorded as money sent back", ...quiet, fn: async () => {
  reset([fee(9, { status: "succeeded", stripe_payment_intent_id: "pi_9" })]); refundIsNow("failed");
  eq(await deliver("refund.failed", { ...refund("re_9", 1800), status: "failed" }), 200);
  eq(await deliver("refund.updated", refund("re_9", 1800)), 200);
  eq(b.db.payments.length, 1);
} });

Deno.test({ name: "the partial refund that finishes the fee goes through processing, so Paid is cleared", ...quiet, fn: async () => {
  reset([fee(9, { status: "succeeded", stripe_payment_intent_id: "pi_9" })]); refundIsNow("succeeded");
  await deliver("refund.updated", refund("re_1", 1000));
  eq(statuses(refundRow("re_1").id), ["succeeded"], "a part leaves Paid alone");
  await deliver("refund.updated", refund("re_2", 800));
  eq(statuses(refundRow("re_2").id), ["processing", "succeeded"], "the rest clears it");
  await deliver("refund.updated", refund("re_1", 1000)); await deliver("refund.updated", refund("re_2", 800));
  eq(b.db.payments.length, 3, "delivered twice, recorded once");
  // Recording a refund never asks Stripe for one.
  eq(b.calls.filter((c) => c.startsWith("POST")), []);
} });

Deno.test({ name: "two parts that leave something of the fee clear nothing", ...quiet, fn: async () => {
  reset([fee(9, { status: "succeeded", stripe_payment_intent_id: "pi_9" })]); refundIsNow("succeeded");
  await deliver("refund.updated", refund("re_1", 1000));
  await deliver("refund.updated", refund("re_2", 799));
  eq(statuses(refundRow("re_2").id), ["succeeded"]);
} });

// ------------------------------------------------------------ review-submit

Deno.test({ name: "review-submit keeps the database's own words to itself", ...quiet, fn: async () => {
  const review = await serve(b, "../../supabase/functions/review-submit/index.ts");
  const token = "a".repeat(32);
  reset([]); b.db.review_links = [{ token, revoked_at: null }]; b.broken = "review_responses";
  const post = new Request("http://fn/", { method: "POST", body: JSON.stringify({ token, page_version: "1", answers: {} }) });
  for (const req of [new Request(`http://fn/?token=${token}&page_version=1`), post]) {
    const r = await review(req);
    eq([r.status, await r.json()], [500, { error: "internal_error" }]);
  }
  b.broken = undefined;
} });
