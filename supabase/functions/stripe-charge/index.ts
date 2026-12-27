// stripe-charge: executes what Tara asked for. The 'pending' rows, 25 at a
// time, each become one Stripe call: a PaymentIntent (off-session, on the
// customer's default card) for a fee, or a Refund for a refund row. We move
// pending → processing, store the Stripe id and Stripe's livemode flag, record
// a fee Stripe took on the spot, and handle a call that threw (below). The
// webhook records every other outcome, and repeats that one. A crash between
// the claim and the store never double-charges: see the sweep.
//
// Invoked by the admin surfaces right after admin_charge_registration /
// admin_refund_payment returns, and safe to invoke again at any time (it
// only ever looks at pending rows, plus the stuck ones the sweep returns to
// pending). Requires an admin JWT.
//
// WHEN A CALL THROWS (MVP audit 2026-09-27, item 4; the rule is in
// _shared/stripe-errors.ts): a decline, a request Stripe refused, or our own
// refusal marks the row failed. Anything that may have reached Stripe (a
// dropped connection, a timeout, a 5xx) puts it back to pending, so the next
// call repeats it under the same idempotency key and Stripe answers with the
// first attempt's result. Before, every error was "failed", and Tara's
// second tap made a new row, a new key, and could charge a member twice.
//
// A customer Stripe does not have (deleted, or made with the sandbox key
// before the switch to live) is treated as no customer: the account's stale
// customer id and card summary are cleared, so the app asks for a card again,
// and the row fails as no_card_on_file. A deleted account is never charged.

import Stripe from "npm:stripe@17.5.0";
import { getStripe, admin, callerId, json, safeError } from "../_shared/stripe.ts";
import { withCors } from "../_shared/cors.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

import { classifyChargeError, isMissingCustomer, RETRY_WINDOW_HOURS, settledOutcome } from "../_shared/stripe-errors.ts";

// withCors: the web admin calls this from the browser (_shared/cors.ts).
Deno.serve(withCors(async (req) => { try { return await handle(req); } catch (e) { const m = safeError(e, "stripe-charge"); return json({ error: m }, m === "stripe_not_configured" ? 503 : 500); } }));

// Longer than any call runs: a row processing this long with no Stripe id
// belongs to a call that died between the claim and storing the id.
const STUCK_AFTER_MS = 5 * 60_000;
// Longer than a webhook takes: a fee still processing this long after its
// PaymentIntent was stored is asked about instead of waited for.
const UNHEARD_AFTER_MS = 10 * 60_000;
const BATCH = 25;
// No new batch is started after this, so a call stays well inside
// STUCK_AFTER_MS and the next one's sweep cannot take its rows.
const LAST_BATCH_BY_MS = 60_000;

async function handle(req: Request): Promise<Response> {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const uid = await callerId(req);
  if (!uid) return json({ error: "not_authenticated" }, 401);
  // The database decides who is an admin. Asked as the caller.
  const asUser = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: req.headers.get("Authorization")! } },
    auth: { persistSession: false },
  });
  const { data: isAdmin, error: adminErr } = await asUser.rpc("is_admin");
  if (adminErr) return json({ error: "admin_check_failed" }, 500);
  if (isAdmin !== true) return json({ error: "not_authorized" }, 403);

  await sweepStuck();
  await sweepUnheard();

  const results: Record<string, string> = {};
  const lastBatchBy = Date.now() + LAST_BATCH_BY_MS;
  let more = true;
  while (more && Date.now() < lastBatchBy) more = await sendBatch(results);
  return json({ processed: results });
}

// The oldest pending rows, up to BATCH. True when there may be more to send:
// the batch was full, and every row in it is done with. A row back at pending
// means Stripe is not answering, and one with no result belongs to another
// call: either way, stop rather than meet the same row again.
async function sendBatch(results: Record<string, string>): Promise<boolean> {
  const { data: rows, error } = await admin
    .from("payments")
    .select("id, kind, amount_cents, currency, account_id, registration_id, junior_signup_id, junior_dropin_id, refunds_payment_id, created_at, first_attempted_at")
    .eq("status", "pending")
    .order("created_at")
    .limit(BATCH);
  if (error) throw new Error(error.message);

  for (const row of rows) {
    // A row that went back to pending after an attempt (a dropped connection)
    // is only safe to repeat while Stripe still remembers its idempotency
    // key. Past the window, before any Stripe call, it is held for a person
    // (20260927300003, S1). A row never attempted has no key yet and stays
    // sendable however old it is.
    const firstAttempt = row.first_attempted_at ? Date.parse(row.first_attempted_at) : null;
    if (firstAttempt !== null && (Date.now() - firstAttempt) / 3_600_000 >= RETRY_WINDOW_HOURS) {
      const { data: held } = await admin.from("payments")
        .update({ status: "processing", failure_reason: "retry_window_passed" })
        .eq("id", row.id).eq("status", "pending").select("id");
      if (held && held.length > 0) results[row.id] = "held";
      continue;
    }
    // Claim it first. If another invocation claimed it, skip. The first
    // claim stamps first_attempted_at; a later claim keeps the first stamp.
    const attemptedAt = row.first_attempted_at ?? new Date().toISOString();
    const { data: claimed } = await admin.from("payments")
      .update({ status: "processing", first_attempted_at: attemptedAt })
      .eq("id", row.id).eq("status", "pending").select("id");
    if (!claimed || claimed.length === 0) continue;

    try {
      // A fee whose clinic, or whose child's sign-up or drop-in, was canceled
      // after it was queued is never sent. cancel_clinic cancels the pending
      // rows itself (20261013000001); this covers a row claimed in the instant
      // between. One tried before may have been taken, so it is not sent again
      // either: Tara looks it up and says whether it went through.
      const gone = row.kind === "refund" ? null : await clinicCanceled(row) ?? await juniorBookingCanceled(row);
      if (gone) {
        await admin.from("payments").update(row.first_attempted_at
          ? { failure_reason: "retry_window_passed" }
          : { status: "canceled", failure_reason: gone }).eq("id", row.id).eq("status", "processing");
        results[row.id] = row.first_attempted_at ? "held" : "canceled";
        continue;
      }
      if (row.kind === "refund") {
        const { data: orig } = await admin.from("payments")
          .select("stripe_payment_intent_id, livemode").eq("id", row.refunds_payment_id).single();
        if (!orig?.stripe_payment_intent_id) throw new Error("original_has_no_payment_intent");
        const refund = await getStripe().refunds.create({
          payment_intent: orig.stripe_payment_intent_id,
          amount: row.amount_cents,
          metadata: { fxe_payment_id: row.id },
        }, { idempotencyKey: `fxe-refund-${row.id}` });
        // A Stripe Refund carries no livemode; it is always in the mode of
        // the charge it refunds, so it takes that row's flag.
        await admin.from("payments").update({ stripe_refund_id: refund.id, livemode: orig.livemode ?? null }).eq("id", row.id);
        results[row.id] = refund.status ?? "processing";
      } else {
        const { data: acct } = await admin.from("accounts")
          .select("stripe_customer_id, deleted_at").eq("id", row.account_id).single();
        // Nothing is charged on the way out (item 11): once an account is
        // deleted, a fee still queued for it fails instead.
        if (acct?.deleted_at) throw new Error("account_deleted");
        if (!acct?.stripe_customer_id) throw new Error("no_card_on_file");
        const customerId = acct.stripe_customer_id as string;
        // Name the card. A PaymentIntent does NOT fall back to the customer's
        // invoice_settings.default_payment_method (that setting is for
        // invoices); without payment_method, confirm uses only a legacy
        // default_source, which a PaymentSheet card never is. The webhook sets
        // the default when the card is saved; read it back here, else the
        // customer's first card. Found 2026-09-26 by reading, not by the mock:
        // stripe-mock accepts a PaymentIntent with no payment method.
        let customer: { deleted?: boolean; invoice_settings?: { default_payment_method?: string | { id: string } | null } };
        try {
          customer = await getStripe().customers.retrieve(customerId) as typeof customer;
        } catch (e) {
          if (!isMissingCustomer(e)) throw e;
          customer = { deleted: true };
        }
        if (customer.deleted) {
          await forgetCustomer(row.account_id, customerId);
          throw new Error("no_card_on_file");
        }
        const d = customer.invoice_settings?.default_payment_method;
        let paymentMethod: string | null = typeof d === "string" ? d : d?.id ?? null;
        if (!paymentMethod) {
          const list = await getStripe().paymentMethods.list({ customer: customerId, type: "card", limit: 1 });
          paymentMethod = list.data[0]?.id ?? null;
        }
        if (!paymentMethod) throw new Error("no_card_on_file");
        const intent = await getStripe().paymentIntents.create({
          amount: row.amount_cents,
          currency: row.currency,
          customer: customerId,
          payment_method: paymentMethod,
          // Card only. Without it, API versions since 2023-08-16 turn on
          // automatic payment methods with redirects, and a server-side
          // confirm with no return_url is refused (invalid_request_error) on
          // live accounts: every charge Tara tapped would have failed. The
          // SetupIntent is card-only too. stripe-mock accepts either, so this
          // was found by review (2026-10-04), not by the harness.
          payment_method_types: ["card"],
          off_session: true,
          confirm: true,
          description: `FXE Tennis ${row.kind.replace("_", " ")}`,
          // A junior fee has no registration, and null would be sent as "".
          metadata: { fxe_payment_id: row.id, ...(row.registration_id && { fxe_registration_id: row.registration_id }), kind: row.kind },
        }, { idempotencyKey: `fxe-pay-${row.id}` });
        // Stripe's own flag (20260927200001): test-mode money never counts.
        // If the webhook got here first it has already stored the same id.
        await admin.from("payments").update({ stripe_payment_intent_id: intent.id, livemode: intent.livemode })
          .eq("id", row.id);
        // Taken on the spot, which is how nearly every charge ends. Waiting for
        // the webhook alone left the fee at Processing for good if it was lost.
        if (intent.status === "succeeded") await recordSettled(row.id, intent);
        results[row.id] = intent.status;
      }
    } catch (e) {
      // Measured from the first attempt, when the key was first sent.
      const ageHours = (Date.now() - Date.parse(attemptedAt)) / 3_600_000;
      const outcome = classifyChargeError(e, ageHours);
      // Every write below is conditional on 'processing': if the webhook
      // recorded an outcome meanwhile, that outcome stands (hard rule 3).
      if (outcome.kind === "failed") {
        await admin.from("payments").update({
          status: "failed",
          failure_reason: outcome.reason,
          failure_code: outcome.code,
        }).eq("id", row.id).eq("status", "processing");
        results[row.id] = "failed";
      } else if (outcome.kind === "retry") {
        console.error("stripe-charge: will retry", row.id, String((e as Error)?.message ?? e));
        await admin.from("payments").update({ status: "pending" }).eq("id", row.id).eq("status", "processing");
        results[row.id] = "pending";
      } else {
        await admin.from("payments").update({ failure_reason: outcome.reason })
          .eq("id", row.id).eq("status", "processing");
        results[row.id] = "held";
      }
    }
  }
  return rows.length === BATCH && rows.every((r) => results[r.id] && results[r.id] !== "pending");
}

// "clinic_canceled" when that is so, else null. A read that fails throws, so
// the fee waits: until 2026-12-27 the error was ignored and the card charged.
async function clinicCanceled(row: { registration_id: string | null }): Promise<string | null> {
  if (!row.registration_id) return null;
  const { data, error } = await admin.from("registrations")
    .select("clinic_id, clinics(status)").eq("id", row.registration_id).maybeSingle();
  if (error) throw new Error(`clinic_not_read: ${error.message}`);
  return (data as { clinics?: { status?: string } } | null)?.clinics?.status === "canceled" ? "clinic_canceled" : null;
}

// Why a junior fee is no longer owed, in the ledger's words, or null while it
// is. The booking's own status, not the session's: canceling a session leaves
// an approved drop-in already played approved, and it still owes. A read that
// fails throws, so the fee waits instead of being sent unchecked.
async function juniorBookingCanceled(row: { junior_signup_id: string | null; junior_dropin_id: string | null }): Promise<string | null> {
  const id = row.junior_signup_id ?? row.junior_dropin_id;
  if (!id) return null;
  const { data, error } = await admin.from(row.junior_signup_id ? "junior_session_signups" : "junior_dropins")
    .select("status").eq("id", id).single();
  if (error) throw new Error(`booking_not_read: ${error.message}`);
  if (data.status !== "canceled") return null;
  return row.junior_signup_id ? "signup_canceled" : "dropin_canceled";
}

// Stripe's answer onto a fee that is still waiting for one. Only from
// 'processing', and only on the row holding this PaymentIntent: an outcome the
// webhook recorded first stands, and the webhook coming later writes the same.
async function recordSettled(rowId: string, intent: Stripe.PaymentIntent) {
  const outcome = settledOutcome(intent);
  if (!outcome) return;
  const { error } = await admin.from("payments").update({ ...outcome, livemode: intent.livemode })
    .eq("id", rowId).eq("stripe_payment_intent_id", intent.id).eq("status", "processing");
  if (error) console.error("stripe-charge: outcome not recorded", rowId, error.message);
}

// A fee whose webhook never came: the PaymentIntent is stored and nothing has
// been heard. Ask Stripe what became of it. This only reads from Stripe, so it
// can charge nobody. A refund's webhook is not covered, and a held row is left
// to Tara.
async function sweepUnheard() {
  const { data: rows, error } = await admin.from("payments").select("id, stripe_payment_intent_id")
    .eq("status", "processing").neq("kind", "refund").is("failure_reason", null)
    .not("stripe_payment_intent_id", "is", null)
    .lt("updated_at", new Date(Date.now() - UNHEARD_AFTER_MS).toISOString())
    .order("updated_at").limit(BATCH);
  if (error) console.error("stripe-charge: unheard sweep", error.message);
  let odd = 0;
  for (const row of rows ?? []) {
    try {
      await recordSettled(row.id, await getStripe().paymentIntents.retrieve(row.stripe_payment_intent_id));
    } catch (e) {
      // Not in this Stripe mode: the next one may be.
      if (isMissingCustomer(e)) continue;
      // One odd answer costs its own row only. No connection, or a third odd
      // answer, is Stripe not answering: Tara's own charge must not wait on this.
      console.error("stripe-charge: unheard sweep", row.id, String((e as Error)?.message ?? e));
      if (e instanceof Stripe.errors.StripeConnectionError || ++odd >= 3) return;
    }
  }
}

// A call that died between the claim and storing Stripe's id leaves its row
// in processing with no id: no webhook can find it by id, and the unique
// index keeps Tara from charging again. Inside the retry window such a row
// goes back to pending and is retried under the same idempotency key (Stripe
// answers a repeat with the first result). Past it, it is held for a person
// with retry_window_passed, because a retry could then charge twice. A row
// already held (failure_reason set) is left alone.
// The window runs from first_attempted_at (20260927300003); a row claimed
// before that column existed has none, and falls back to created_at.
async function sweepStuck() {
  const stuckBefore = new Date(Date.now() - STUCK_AFTER_MS).toISOString();
  const windowStart = new Date(Date.now() - RETRY_WINDOW_HOURS * 3_600_000).toISOString();
  // A fee's Stripe id is its PaymentIntent; a refund's is its Refund.
  for (const [idColumn, kindOp] of [["stripe_payment_intent_id", "neq"], ["stripe_refund_id", "eq"]] as const) {
    await admin.from("payments").update({ status: "pending" })
      .eq("status", "processing").is(idColumn, null).is("failure_reason", null)
      .filter("kind", kindOp, "refund")
      .lt("updated_at", stuckBefore)
      .or(`first_attempted_at.gt."${windowStart}",and(first_attempted_at.is.null,created_at.gt."${windowStart}")`);
    await admin.from("payments").update({ failure_reason: "retry_window_passed" })
      .eq("status", "processing").is(idColumn, null).is("failure_reason", null)
      .filter("kind", kindOp, "refund")
      .lt("updated_at", stuckBefore)
      .or(`first_attempted_at.lte."${windowStart}",and(first_attempted_at.is.null,created_at.lte."${windowStart}")`);
  }
}

// The customer is gone at Stripe, so the card summary describes a card that
// no longer exists. Clear both, only if they still name that customer.
async function forgetCustomer(accountId: string, customerId: string) {
  await admin.from("accounts")
    .update({ stripe_customer_id: null, card_brand: null, card_last4: null, card_added_at: null })
    .eq("id", accountId).eq("stripe_customer_id", customerId);
}
