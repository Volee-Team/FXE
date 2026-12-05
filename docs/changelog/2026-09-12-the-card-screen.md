# 2026-09-12

**2026-09-12** — **The card screen.** "Payment method" on Profile: the summary the webhook recorded ("Visa ···4242") or Add a card, which asks `stripe-setup-intent` for a SetupIntent and opens Stripe's PaymentSheet; the app never sees a number. Verified on the simulator up to the missing key: the tap reaches the function and comes back "Cards aren't set up yet." The consent sentence at card entry is Tara's (Q37) and does not exist until she writes it; only chrome shows. Stripe iOS SDK added (PaymentSheet product only).
