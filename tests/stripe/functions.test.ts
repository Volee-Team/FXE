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

Deno.test({ name: "a late failed never overwrites a succeeded, and is answered 200", ...quiet, fn: async () => {
  reset([fee(9, { status: "succeeded", stripe_payment_intent_id: "pi_9" })]);
  eq(await deliver("payment_intent.payment_failed", declined), 200);
  eq([row(9).status, row(9).failure_code ?? null, b.writes.length], ["succeeded", null, 0]);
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

Deno.test({ name: "the partial refund that finishes the fee goes through processing, so Paid is cleared", ...quiet, fn: async () => {
  reset([fee(9, { status: "succeeded", stripe_payment_intent_id: "pi_9" })]);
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
  reset([fee(9, { status: "succeeded", stripe_payment_intent_id: "pi_9" })]);
  await deliver("refund.updated", refund("re_1", 1000));
  await deliver("refund.updated", refund("re_2", 799));
  eq(statuses(refundRow("re_2").id), ["succeeded"]);
} });
