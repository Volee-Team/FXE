// stripe-webhook: Stripe tells us what happened; we record it. This is the
// only writer of a card summary and of a ledger outcome (succeeded, or a
// failure Stripe reports later), apart from admin RPCs that create pending
// rows, stripe-charge (processing, what Stripe answers on the spot or when
// asked, back to pending for a retry), a card summary cleared once its
// customer is gone (stripe-charge, stripe-setup-intent, delete-account), and
// the one-off live cutover.
// Signature verified with STRIPE_WEBHOOK_SECRET; an unsigned request changes
// nothing.
//
// Events handled:
//   setup_intent.succeeded          -> accounts.card_brand / card_last4 / card_added_at
//   payment_intent.succeeded        -> payments.status = succeeded
//   payment_intent.payment_failed   -> payments.status = failed, failure_reason, and
//                                      failure_code for a card_error only (20260928700001)
//   charge.refunded / refund.updated -> refund row succeeded (when it clears)
//   refund.failed -> refund row failed: the money came back to the club
//   charge.dispute.created / .updated / .closed
//                                   -> the dispute columns on the disputed fee
//                                      (stripe_record_dispute, 20260928200001)
//   payment_method.detached         -> clears the card summary when the removed
//                                      PaymentMethod is the one on file
//                                      (card_payment_method_id, 2026-10-13)
// Every ledger write also records the event's livemode (20260927200001): the
// signed event is Stripe's word on which mode the money moved in, and test
// mode is never counted as money.
//
// A payment event can arrive before stripe-charge has stored the
// PaymentIntent's id, because Stripe may call back before paymentIntents.create
// returns. Matching by id alone then found no row and answered 200, so Stripe
// never retried and the row sat in processing forever: never paid, never
// retryable, missing from the board report (MVP audit 2026-09-27, item 4). A
// PaymentIntent this app made carries metadata.fxe_payment_id, so an event
// that matches no id is attached to that row and the id is stored, the same
// fallback recordRefund has used since 2026-09-26.
//
// verify_jwt is off for this function (config.toml): Stripe has no Supabase
// JWT. The signature check is the auth.

import Stripe from "npm:stripe@17.5.0";
import { getStripe, admin, json } from "../_shared/stripe.ts";
import { failureColumns, isMissingCustomer } from "../_shared/stripe-errors.ts";

Deno.serve(async (req) => { try { return await handle(req); } catch (e) { const m = String((e as Error).message ?? e); return json({ error: m }, m === "stripe_not_configured" ? 503 : 500); } });

// A database write that failed must not be answered 200: Stripe would never
// send the event again, and the row would sit at Processing with nothing to
// move it (audit 2026-10-12). Throwing reaches Deno.serve's catch, which
// answers 500, and Stripe retries the event for up to three days; every
// write here is safe to repeat.
function ok<T extends { error: unknown }>(r: T): T {
  if (r.error) throw new Error("db_write_failed: " + JSON.stringify(r.error));
  return r;
}

async function handle(req: Request): Promise<Response> {
  const sig = req.headers.get("stripe-signature");
  const secret = Deno.env.get("STRIPE_WEBHOOK_SECRET");
  if (!sig || !secret) return json({ error: "no_signature" }, 400);

  let event: Stripe.Event;
  try {
    event = await getStripe().webhooks.constructEventAsync(await req.text(), sig, secret);
  } catch (e) {
    return json({ error: "bad_signature", detail: String(e) }, 400);
  }

  switch (event.type) {
    case "setup_intent.succeeded": {
      const si = event.data.object as Stripe.SetupIntent;
      // Only a card setup this app started (stripe-setup-intent stamps
      // fxe_account_id). A bank account added in the Stripe dashboard, or a
      // dashboard test event with made-up ids, must not touch a member's
      // card: either could have wiped it and put them back on the card step
      // (review, 2026-10-04).
      if (!si.metadata?.fxe_account_id) break;
      const pmId = typeof si.payment_method === "string" ? si.payment_method : si.payment_method?.id;
      const customerId = typeof si.customer === "string" ? si.customer : si.customer?.id;
      if (!pmId || !customerId) break;
      // card_added_at is Stripe's time for the save, not ours for hearing of
      // it, and only a newer save is recorded. Stripe resends for days: an old
      // event must not put back a card the member has replaced, or clear a
      // decline that came after it. Asked before the default is set, and again
      // by the write itself.
      const savedAt = new Date(event.created * 1000).toISOString();
      const newer = `card_added_at.is.null,card_added_at.lt."${savedAt}"`;
      const { data: due } = ok(await admin.from("accounts").select("id")
        .eq("stripe_customer_id", customerId).is("deleted_at", null).or(newer));
      if (!due?.length) break;
      let pm: Stripe.PaymentMethod;
      try {
        pm = await getStripe().paymentMethods.retrieve(pmId);
      } catch (e) {
        // Gone already: nothing to record, and a 500 would make Stripe retry
        // the event for three days.
        if (isMissingCustomer(e)) break;
        throw e;
      }
      if (pm.type !== "card") break;
      // Make it the default so off-session charges need no payment_method.
      try {
        await getStripe().customers.update(customerId, { invoice_settings: { default_payment_method: pmId } });
      } catch (e) {
        if (isMissingCustomer(e)) break;
        throw e;
      }
      // The PaymentMethod id says exactly which card the summary describes,
      // so removing an older copy of the same card cannot clear it
      // (20261014000003). Never onto a deleted account: delete_my_account
      // scrubs the summary before delete-account forgets the customer, and a
      // setup landing in between would write the card back (review,
      // 2026-10-13).
      ok(await admin.from("accounts").update({
        card_brand: pm.card?.brand ?? null,
        card_last4: pm.card?.last4 ?? null,
        card_payment_method_id: pmId,
        card_added_at: savedAt,
      }).eq("stripe_customer_id", customerId).is("deleted_at", null).or(newer));
      break;
    }
    case "payment_intent.succeeded": {
      const pi = event.data.object as Stripe.PaymentIntent;
      // A PaymentIntent that failed and later went through (the cardholder
      // approved it, or fixed the card) must not keep reading "Declined".
      await recordPaymentOutcome(pi, { status: "succeeded", failure_code: null, failure_reason: null, ...mode(event) });
      break;
    }
    case "payment_intent.payment_failed": {
      const pi = event.data.object as Stripe.PaymentIntent;
      // failure_code (20260926000010) is Stripe's machine code: decline_code
      // when the bank gave one (insufficient_funds, expired_card, ...), else
      // the error code (card_declined, incorrect_cvc, ...). The web admin turns
      // it into words; failure_reason keeps Stripe's own sentence.
      // Only for a card_error (20260928700001): a code means Stripe said no to
      // the CARD, and the database then blocks the player's next registration
      // (decision 0026). A request Stripe refused (invalid_request_error: our
      // parameters, nothing reached the bank) keeps only its sentence, as
      // stripe-charge's _shared/stripe-errors.ts does for the same error.
      await recordPaymentOutcome(pi, { status: "failed", ...failureColumns(pi.last_payment_error), ...mode(event) });
      break;
    }
    case "refund.updated":
    case "refund.failed":   // Stripe names this one for a failure, not refund.updated
    case "charge.refunded": {
      const obj = event.data.object as Stripe.Refund | Stripe.Charge;
      // Since API 2022-11-15 a Charge does not carry its refunds unless
      // expanded, so ask Stripe for them rather than mistaking the charge for
      // a refund (the old code did exactly that when `refunds` was absent).
      let refunds: Stripe.Refund[];
      if (obj.object === "refund") refunds = [obj as Stripe.Refund];
      else {
        const ch = obj as Stripe.Charge;
        refunds = ch.refunds?.data ?? (await getStripe().refunds.list({ charge: ch.id, limit: 100 })).data;
      }
      for (const r of refunds) await recordRefund(r, mode(event));
      break;
    }
    case "charge.dispute.created":
    case "charge.dispute.updated":
    case "charge.dispute.closed": {
      await recordDispute(event.data.object as Stripe.Dispute, event);
      break;
    }
    case "payment_method.detached": {
      // A card removed in the Stripe dashboard (or by Stripe) left the app's
      // summary saying "•••• 4242", so Tara would tap Charge on a card that
      // no longer exists, and the player was never asked for a new one
      // (backlog, 2026-10-04). After a detach the object's customer is null;
      // Stripe puts the old one in previous_attributes. The summary is cleared
      // only when the removed PaymentMethod is the one it describes
      // (card_payment_method_id, 20261014000003): PaymentSheet makes a new
      // PaymentMethod each time a card is saved, so a re-saved card and its
      // older copy share brand and last four, and matching on those cleared
      // the card still on file (review, 2026-10-13). A summary saved before
      // the id existed falls back to brand and last four. Rejected: asking
      // Stripe for the customer's remaining cards; stripe-mock always answers
      // with one card, so the "none left" path could never be shown red.
      const pm = event.data.object as Stripe.PaymentMethod;
      const prev = (event.data as { previous_attributes?: { customer?: string | null } }).previous_attributes;
      const customerId = prev?.customer ?? null;
      if (pm.type !== "card" || !customerId) break;
      const cleared = { card_brand: null, card_last4: null, card_added_at: null };
      ok(await admin.from("accounts").update(cleared)
        .eq("stripe_customer_id", customerId)
        .eq("card_payment_method_id", pm.id));
      if (pm.card?.last4) {
        ok(await admin.from("accounts").update(cleared)
          .eq("stripe_customer_id", customerId)
          .is("card_payment_method_id", null)
          .eq("card_last4", pm.card.last4)
          .eq("card_brand", pm.card.brand ?? ""));
      }
      break;
    }
    default:
      break;
  }
  return json({ received: true });
}

// A chargeback onto the fee it disputes (20260928200001). Matched by the
// PaymentIntent the ledger stores: the dispute's own payment_intent, else its
// charge's (asked of Stripe). The rule is in SQL (stripe_record_dispute): an
// event older than the one recorded changes nothing, a decided dispute is
// never reopened, a replay writes the same values, and a lost dispute is
// never replaced by a second one. When no row has the PaymentIntent, the
// PaymentIntent's own metadata names the row it was made for (a held charge
// Tara marked "Went through" never learned its id), the fallback
// recordPaymentOutcome uses. A dispute on anything this app did not charge
// matches no row and changes nothing. A database error is thrown, so the
// webhook answers 500 and Stripe delivers the event again later: a dispute
// must not be lost to a moment's outage, or to this function reaching hosted
// before its migration.
async function recordDispute(d: Stripe.Dispute, event: Stripe.Event) {
  let pi = typeof d.payment_intent === "string" ? d.payment_intent : d.payment_intent?.id ?? null;
  if (!pi) {
    const chargeId = typeof d.charge === "string" ? d.charge : d.charge?.id;
    if (chargeId) {
      const ch = await getStripe().charges.retrieve(chargeId);
      pi = typeof ch.payment_intent === "string" ? ch.payment_intent : ch.payment_intent?.id ?? null;
    }
  }
  if (!pi) return;   // not a PaymentIntent charge: never one this app made
  const at = (s: number | null | undefined) => (typeof s === "number" && s > 0 ? new Date(s * 1000).toISOString() : null);
  // What Stripe has actually taken from the balance for this dispute: its
  // balance transactions are the withdrawal and any reinstatement, amounts
  // without Stripe's fee (negative when money left). Nothing for an inquiry,
  // nothing net for a won dispute, nothing for a charge already refunded.
  const moved = (d.balance_transactions ?? [])
    .reduce((n, bt) => n + (typeof bt === "object" && bt && typeof bt.amount === "number" ? bt.amount : 0), 0);
  const record = async (paymentId: string | null) => {
    const { data, error } = await admin.rpc("stripe_record_dispute", {
      p_payment_intent: pi,
      p_dispute_id: d.id,
      p_status: d.status,
      p_reason: d.reason ?? null,
      p_amount_cents: d.amount,
      p_withdrawn_cents: Math.max(0, -moved),
      p_disputed_at: at(d.created),
      // Stripe sends 0 when the bank allows no response: no respond-by date.
      p_due_by: at(d.evidence_details?.due_by),
      // Every real event carries created; the fallback only keeps a malformed
      // one from being dropped.
      p_event_at: at(event.created) ?? new Date().toISOString(),
      p_payment_id: paymentId,
    });
    if (error) throw new Error(`dispute_not_recorded: ${error.message}`);
    return data as string;
  };
  let outcome = await record(null);
  if (outcome === "no_payment") {
    const intent = await getStripe().paymentIntents.retrieve(pi);
    const mine = intent.metadata?.fxe_payment_id;
    if (mine) outcome = await record(mine);
  }
  if (outcome === "second_dispute") {
    // One dispute per payment in the ledger, and a lost one is kept (its
    // money stays out of the numbers). Stripe's own dispute email still goes
    // to the account; this line is the trace in the function's logs.
    console.warn("stripe-webhook: second dispute on a payment whose dispute was lost", d.id);
  }
}

// The event's livemode, as a column value. Stripe sends it on every event; an
// event without it (none should exist) leaves the row's value alone.
function mode(event: Stripe.Event): { livemode?: boolean } {
  return typeof event.livemode === "boolean" ? { livemode: event.livemode } : {};
}

// One PaymentIntent outcome into the ledger: by the id stripe-charge stored,
// else (the event beat stripe-charge to it) by the row named in the
// PaymentIntent's metadata, storing the id on the way. Never a refund row, and
// never a row that already carries a different PaymentIntent.
//
// ONE statement, never two (hosted, 2026-11-13). This used to be "update by id;
// if nothing, update by metadata where the id is still empty". stripe-charge
// stores the id the moment Stripe answers, which is also the moment Stripe
// sends this event, and a store that committed between the two statements made
// both match nothing: the event was answered 200 and a $23 charge Stripe had
// taken sat at Processing (1 of 221). A single UPDATE reads the row once; if
// stripe-charge's store is in flight, Postgres waits for it and re-checks the
// whole condition against the stored row, which then matches the first half.
// And an event that names our row but records nothing is answered 500, so
// Stripe sends it again instead of the outcome being lost.
// tests/stripe/run.sh section 8b holds the store open while the event lands.
//
// A "failed" for a row that reads succeeded is one of two things: an older try,
// or a held charge Tara marked "Went through" that never did. Only Stripe
// knows which, so it is asked, and money it took is never turned into failed.
// No answer is a 500: the event comes again.
async function recordPaymentOutcome(pi: Stripe.PaymentIntent, outcome: Record<string, unknown>) {
  if (!STRIPE_ID.test(pi.id)) return;
  const mine = ourRow(pi.metadata);
  const match = `stripe_payment_intent_id.eq.${pi.id}` +
    (mine ? `,and(id.eq.${mine},kind.neq.refund,stripe_payment_intent_id.is.null)` : "");
  const failed = outcome.status === "failed";
  const q = admin.from("payments").update({ stripe_payment_intent_id: pi.id, ...outcome }).or(match);
  const { data } = ok(await (failed ? q.neq("status", "succeeded") : q).select("id"));
  if (data && data.length) return;
  if (failed) {
    const { data: rows } = ok(await admin.from("payments")
      .select("id, kind, livemode, registration_id, junior_signup_id, junior_dropin_id").or(match).eq("status", "succeeded"));
    const paid = rows?.[0];
    if (paid) {
      const now = (await getStripe().paymentIntents.retrieve(pi.id)).status;
      if (now === "succeeded") return;
      if (now !== "requires_payment_method" && now !== "canceled") throw new Error(`payment_undecided: ${pi.id} is ${now}`);
      await unmarkPaid(paid);
      const { data: fixed } = ok(await admin.from("payments").update({ stripe_payment_intent_id: pi.id, ...outcome })
        .eq("id", paid.id).eq("status", "succeeded").or(match).select("id"));
      if (fixed && fixed.length) return;
    }
  }
  if (mine) throw new Error(`payment_not_recorded: ${pi.id} names ${mine}`);
  // No metadata and no row: not a PaymentIntent this app made.
}

// The Paid mark a success put on, taken off again: the ledger's triggers do
// that for a refund only, and a row that reads Paid is never charged again.
// Called before the row is failed, so an event cut off in between finds the
// row still succeeded and does both again. Test money never marked anyone.
async function unmarkPaid(p: { kind: string; livemode: boolean | null; registration_id: string | null; junior_signup_id: string | null; junior_dropin_id: string | null }) {
  if (p.livemode === false) return;
  if (p.kind === "clinic_fee") ok(await admin.from("registrations").update({ paid: false }).eq("id", p.registration_id));
  if (p.kind === "session_fee") ok(await admin.from("junior_session_signups").update({ paid_at: null }).eq("id", p.junior_signup_id));
  if (p.kind === "dropin_fee") ok(await admin.from("junior_dropins").update({ paid_at: null }).eq("id", p.junior_dropin_id));
}

// The values interpolated into a PostgREST or() filter are checked first, so
// a comma or parenthesis can never change the filter. Stripe ids are letters,
// digits and underscores; the row id is ours, a uuid.
const STRIPE_ID = /^[A-Za-z0-9_]+$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function ourRow(meta: Stripe.Metadata | null | undefined): string | null {
  const v = meta?.fxe_payment_id;
  return typeof v === "string" && UUID.test(v) ? v : null;
}

// One Stripe refund into the ledger. Three cases, in this order:
//  1. A row already carries this refund's id (made by stripe-charge, or
//     recorded by an earlier delivery of this event): record the outcome.
//  2. The refund is ours (stripe-charge puts fxe_payment_id in its metadata)
//     but stripe-charge has not stored the id yet, because Stripe can call
//     back before refunds.create returns. Attach it to that row. Without this
//     case the race would fall through to 3 and be counted twice.
//  3. Nobody here asked for it: a refund made in Stripe's dashboard, which is
//     where refunds are made in v1 (Kat, 2026-09-22). Record it once it has
//     succeeded, linked to the charge it refunds, so the board report
//     (20260926000010) nets it out. Idempotent: stripe_refund_id is unique,
//     so a redelivered event inserts nothing. The refund that leaves nothing
//     of the fee (one for the whole amount, or the last of several parts) goes
//     processing -> succeeded, the same path as an in-app refund, so the
//     trigger clears the Paid flag; a partial one is recorded as succeeded
//     directly and leaves Paid alone.
//
// Order does not matter. A refund Stripe has failed or canceled stays so, and
// the money is sent back only by a new refund, so an old "succeeded" that
// arrives after the failure changes nothing: it would free the fee's slot for
// a second charge while the first one's money was kept.
async function recordRefund(r: Stripe.Refund, live: { livemode?: boolean }) {
  const outcome = r.status === "succeeded" ? { status: "succeeded", ...live }
    : (r.status === "failed" || r.status === "canceled") ? { status: "failed", failure_reason: r.failure_reason ?? r.status, ...live }
    : null;

  // Cases 1 and 2 in one statement, for the same race as recordPaymentOutcome:
  // stripe-charge stores stripe_refund_id after refunds.create returns, and a
  // store landing between a lookup and a guarded update matched neither.
  if (!STRIPE_ID.test(r.id)) return;
  const mine = ourRow(r.metadata);
  const known = r.status === "succeeded" ? `and(stripe_refund_id.eq.${r.id},status.neq.failed)` : `stripe_refund_id.eq.${r.id}`;
  const { data: hit } = ok(await admin.from("payments").update({ stripe_refund_id: r.id, ...(outcome ?? live) })
    .or(known + (mine ? `,and(id.eq.${mine},kind.eq.refund,stripe_refund_id.is.null)` : "")).select("id"));
  if (hit && hit.length) return;
  const { data: over } = ok(await admin.from("payments").select("id").eq("stripe_refund_id", r.id).eq("status", "failed"));
  if (over && over.length) return;
  if (mine) throw new Error(`refund_not_recorded: ${r.id} names ${mine}`);

  if (r.status !== "succeeded") return;   // recorded when it clears
  const piId = typeof r.payment_intent === "string" ? r.payment_intent : r.payment_intent?.id;
  if (!piId) return;
  const { data: orig } = ok(await admin.from("payments")
    .select("id, registration_id, account_id, amount_cents, currency")
    .eq("stripe_payment_intent_id", piId).neq("kind", "refund").maybeSingle());
  if (!orig) return;   // not a charge this app made
  // A failure that came first found no row to mark, so ask before making one.
  if ((await getStripe().refunds.retrieve(r.id)).status !== "succeeded") return;
  const { data: earlier } = ok(await admin.from("payments").select("amount_cents")
    .eq("refunds_payment_id", orig.id).eq("kind", "refund").eq("status", "succeeded"));
  const back = (earlier ?? []).reduce((n, x) => n + x.amount_cents, r.amount);
  const whole = back >= orig.amount_cents;
  const { data: ins } = ok(await admin.from("payments").upsert({
    registration_id: orig.registration_id,
    account_id: orig.account_id,
    kind: "refund",
    amount_cents: r.amount,
    currency: orig.currency,
    refunds_payment_id: orig.id,
    stripe_refund_id: r.id,
    status: whole ? "processing" : "succeeded",   // never 'pending': stripe-charge would refund it again
    ...live,
  }, { onConflict: "stripe_refund_id", ignoreDuplicates: true }).select("id"));
  if (whole && ins && ins.length) {
    ok(await admin.from("payments").update({ status: "succeeded" }).eq("id", ins[0].id));
  }
}
