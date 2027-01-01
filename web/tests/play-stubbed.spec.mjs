// The members' site and the reset page with every server answer written here,
// for what a seeded stack cannot give on demand: no signal, a refused card, a
// clock about to cross the cutoff, a bank's check that fails. No database.
import { readFileSync } from "node:fs";
import { test, expect } from "@playwright/test";
import AxeBuilder from "@axe-core/playwright";

const API = "http://localhost:54321";
const USER = { id: "99999999-9999-9999-9999-999999999999", aud: "authenticated", role: "authenticated", email: "stub@fxe.test" };
const ME = "aaaaaaaa-0000-0000-0000-000000000001", KID = "aaaaaaaa-0000-0000-0000-000000000002";
const CLINIC = "cccccccc-0000-0000-0000-000000000001", REG = "dddddddd-0000-0000-0000-000000000001";
const H = 3600_000;
const at = (ms) => new Date(Date.now() + ms).toISOString();
const NO_SIGNAL = "Couldn't reach the server. Check your connection.";
const CORS = { "access-control-allow-origin": "*", "access-control-allow-headers": "*", "access-control-allow-methods": "*",
               "access-control-expose-headers": "*", "x-supabase-api-version": "2024-01-01" };
// A refusal as PostgREST sends one.
const refused = (message, hint = null) => ({ status: 400, body: { code: "P0001", message, hint, details: null } });

const account = (over = {}) => ({ id: USER.id, role: "player", first_name: "Stub", last_name: "Member", email: USER.email,
  phone: "704-555-0100", card_brand: "visa", card_last4: "4242", card_added_at: "2026-01-01T00:00:00Z", card_declined_at: null, ...over });
const player = (over = {}) => ({ id: ME, account_id: USER.id, kind: "adult", first_name: "Stub", last_name: "Member",
  is_member: true, gender: "female", adult_rating: 3, level_note: null, ...over });
const clinic = (over = {}) => ({ id: CLINIC, name: "Stub Clinic", audience: "coed", status: "published", description: null,
  starts_at: at(48 * H), ends_at: at(49 * H), member_opens_at: at(-48 * H), public_opens_at: at(-24 * H), closes_at: at(45 * H),
  member_price_cents: 1800, nonmember_price_cents: 2200, duration_minutes: 60, min_rating: null, ...over });
const kid = { id: KID, first_name: "Quinn", last_name: "Member", date_of_birth: "2016-05-01", age: 10, waiver_status: "signed" };
const eliteDay = (over = {}) => ({ clinic_id: CLINIC, name: "Elite Day", program_id: "p1", program_name: "Junior Elite", description: null,
  starts_at: at(48 * H), ends_at: at(49 * H), duration_minutes: 60, clinic_status: "published", price_cents: 4000, opens_at: at(-48 * H),
  closes_at: at(45 * H), needs_approval: false, approval_status: null, registration_id: REG, registration_status: "in", ...over });

// One answer per path ("rpc/x", a table's name, "auth/user"): rows, or
// { status, body }, or a photo's { bytes }, or "offline", or a function giving one of those.
async function serve(page, answers = {}) {
  const all = {
    "auth/user": () => ({ status: 200, body: USER }), "auth/logout": { status: 204 },
    accounts: [account()], players: [player()], notifications: [], clinics_public: [clinic()], my_registrations: [],
    my_clinic_messages: [], level_approvals: [], my_past_clinics: [],
    app_settings: [{ key: "payments_enabled", value: "true" }, { key: "card_required", value: "true" }],
    "rpc/my_waiver_accepted": { status: 200, body: true }, "rpc/my_card_consent": { status: 200, body: true },
    "rpc/cancel_cutoff_hours": { status: 200, body: 3 }, "rpc/my_children": [], "rpc/my_junior_bookings": [],
    "rpc/junior_clinics_for_child": [], "rpc/junior_sessions_for_child": [], "rpc/junior_programs_for_child": [],
    "rpc/my_program_approvals": [], "rpc/tara_text_phone": { status: 200, body: null },
    "fn/stripe-setup-intent": { status: 200, body: { publishableKey: "pk_stub", setupIntentClientSecret: "seti_stub" } },
    ...answers,
  };
  const calls = [];
  // Nothing leaves this machine: Stripe is a stand-in, everything else is refused.
  await page.route((u) => u.hostname !== "localhost", (r) => r.request().url().startsWith("https://js.stripe.com/")
    ? r.fulfill({ contentType: "application/javascript", body: `window.Stripe = () => ({
        elements: () => ({ create: () => ({ mount: (s) => { document.querySelector(s).innerHTML = '<input aria-label="Card number">'; } }) }),
        confirmSetup: async () => ({}) });` })
    : r.abort());
  await page.route(`${API}/**`, async (route) => {
    const req = route.request(), url = new URL(req.url());
    if (req.method() === "OPTIONS") return route.fulfill({ status: 204, headers: CORS });
    const path = url.pathname.replace("/rest/v1/", "").replace("/auth/v1/", "auth/").replace("/functions/v1/", "fn/").replace("/storage/v1/object/", "photo/");
    const call = { path, method: req.method(), query: url.search, body: req.postDataJSON?.() ?? null, auth: req.headers().authorization };
    calls.push(call);
    let a = all[path];
    if (typeof a === "function") a = await a(call);
    if (a === "offline") return route.abort();
    if (a === undefined) return route.fulfill({ status: 404, headers: CORS, json: { message: `no answer for ${path}` } });
    const { status = 200, body = null, headers = {} } = Array.isArray(a) ? { body: a } : a;
    const one = Array.isArray(body) && (req.headers().accept || "").includes("pgrst.object");
    if (status === 204) return route.fulfill({ status, headers: CORS });
    if (a.bytes) return route.fulfill({ status, headers: { ...CORS, "cache-control": "max-age=3600" }, contentType: "image/jpeg", body: a.bytes });
    return route.fulfill({ status, headers: { ...CORS, ...headers }, json: one ? body[0] ?? null : body });
  });
  return { calls, all, sent: (path) => calls.filter((c) => c.path === path) };
}
async function signedIn(page) {
  await page.addInitScript((user) => {
    const enc = (o) => btoa(JSON.stringify(o)).replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");
    const exp = Math.floor(Date.now() / 1000) + 86_400;
    if (!sessionStorage.stubbed) localStorage.setItem("fxe-play-auth", JSON.stringify({ access_token: `${enc({ alg: "HS256", typ: "JWT" })}.${enc({ sub: user.id, exp })}.c2ln`,
      refresh_token: "stub", token_type: "bearer", expires_in: 86_400, expires_at: exp, user }));
    sessionStorage.stubbed = "1";
  }, USER);
}
const comeBack = async (page) => {
  await page.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
  await page.waitForTimeout(400);
};

test.describe("coming back to the tab keeps what was half done", () => {
  test("the sign-up profile form stays, with what was typed, and no address leads out of it", async ({ page }) => {
    await serve(page, { accounts: [], players: [] });
    await signedIn(page);
    await page.goto("/play/");
    await page.getByLabel("First Name").fill("Nora");
    await comeBack(page);
    await expect(page.getByLabel("First Name")).toHaveValue("Nora");
    await page.evaluate(() => { location.hash = "#/clinics"; });
    await page.waitForTimeout(400);
    await expect(page.getByLabel("First Name")).toHaveValue("Nora");
  });

  test("a page that could not load stays on Try again", async ({ page }) => {
    await serve(page, { accounts: "offline" });
    await signedIn(page);
    await page.goto("/play/");
    await expect(page.getByRole("button", { name: "Try again" })).toBeVisible({ timeout: 20_000 });
    await comeBack(page);
    await expect(page.getByRole("button", { name: "Try again" })).toBeVisible();
  });

  test("the card form opened from Register stays", async ({ page }) => {
    await serve(page, { "rpc/register_for_clinic": refused("card_required"), accounts: [account({ card_last4: null, card_added_at: null })] });
    await signedIn(page);
    await page.goto(`/play/#/clinic/${CLINIC}`);
    await page.getByRole("button", { name: "Register" }).click();
    await page.getByRole("button", { name: "Add a card" }).click();
    await page.getByLabel("Card number").fill("4242");
    await comeBack(page);
    await expect(page.locator("#bar-title")).toHaveText("Add a card");
    await expect(page.getByLabel("Card number")).toHaveValue("4242");
  });

  test("Edit details, the child form and a clinic note stay", async ({ page }) => {
    await serve(page);
    await signedIn(page);
    await page.goto("/play/#/edit");
    await page.locator("#e-note").fill("Back from an injury");
    await comeBack(page);
    await expect(page.locator("#e-note")).toHaveValue("Back from an injury");
    await page.goto("/play/#/child/new");
    await page.getByLabel("First Name").fill("Quinn");
    await comeBack(page);
    await expect(page.getByLabel("First Name")).toHaveValue("Quinn");
    await page.goto(`/play/#/clinic/${CLINIC}`);
    await page.locator("#note").fill("With my friend");
    await comeBack(page);
    await expect(page.locator("#note")).toHaveValue("With my friend");
  });

  test("the late-cancel box stays open, and a page nobody touched still refreshes", async ({ page }) => {
    const s = await serve(page, { clinics_public: [clinic({ starts_at: at(2 * H), ends_at: at(3 * H) })],
      my_registrations: [{ id: REG, clinic_id: CLINIC, status: "in", player_note: null }] });
    await signedIn(page);
    await page.goto(`/play/#/clinic/${CLINIC}`);
    await expect(page.getByRole("button", { name: "Cancel Registration" })).toBeVisible();
    const before = s.sent("clinics_public").length;
    await comeBack(page);
    expect(s.sent("clinics_public").length).toBe(before + 1);
    await page.getByRole("button", { name: "Cancel Registration" }).click();
    await expect(page.locator("#lc-note")).toBeVisible();
    await comeBack(page);
    await expect(page.locator("#lc-note")).toBeVisible();
  });
});

test.describe("no answer is not signed out", () => {
  test("no signal offers Try again, and then she is still signed in", async ({ page }) => {
    const s = await serve(page, { "auth/user": "offline" });
    await signedIn(page);
    await page.goto("/play/");
    await expect(page.locator("#view .error")).toHaveText(NO_SIGNAL);
    await expect(page.getByRole("button", { name: "Sign In" })).toHaveCount(0);
    s.all["auth/user"] = { status: 200, body: USER };
    await page.getByRole("button", { name: "Try again" }).click();
    await expect(page.locator("h2.display")).toContainText(", Stub!");
  });

  test("a session the server ended gets the sign-in screen", async ({ page }) => {
    await serve(page, { "auth/user": { status: 403, body: { code: "session_not_found", message: "Session from session_id claim in JWT does not exist" } } });
    await signedIn(page);
    await page.goto("/play/");
    await expect(page.getByRole("button", { name: "Sign In" })).toBeVisible();
  });
});

test.describe("an error keeps what was typed", () => {
  test("on the profile form", async ({ page }) => {
    await serve(page, { accounts: [], players: [], "rpc/create_my_account": "offline" });
    await signedIn(page);
    await page.goto("/play/");
    await page.getByLabel("First Name").fill("Nora");
    await page.getByLabel("Last Name").fill("New");
    await page.getByLabel("Phone").fill("704-555-0111");
    await page.getByRole("button", { name: "No", exact: true }).click();
    await page.getByRole("button", { name: "Female", exact: true }).click();
    await page.getByRole("button", { name: "USTA 3.0" }).click();
    await page.getByRole("button", { name: "Continue" }).click();
    await expect(page.locator("#cp-error")).toHaveText(NO_SIGNAL);
    await expect(page.getByLabel("First Name")).toHaveValue("Nora");
    await expect(page.getByRole("button", { name: "USTA 3.0" })).toHaveAttribute("aria-pressed", "true");
    await expect(page.getByRole("button", { name: "Continue" })).toBeEnabled();
  });

  test("on Edit details", async ({ page }) => {
    await serve(page);
    await signedIn(page);
    await page.goto("/play/#/edit");
    await page.locator("#e-note").fill("Back from an injury");
    await page.getByLabel("Last Name").fill("");
    await page.getByRole("button", { name: "Save" }).click();
    await expect(page.getByText("Add your first and last name.")).toBeVisible();
    await expect(page.locator("#e-note")).toHaveValue("Back from an injury");
  });

  test("on the waiver", async ({ page }) => {
    await serve(page, { "rpc/my_waiver_accepted": { status: 200, body: false }, "rpc/accept_waiver": refused("legal_name_required"),
      "rpc/current_waiver": [{ version: "v1", title: "Waiver", organizer: "FXE", body: "Some words." }] });
    await signedIn(page);
    await page.goto("/play/");
    await page.getByRole("checkbox").check();
    await page.getByLabel("Full legal name").fill("Stub Member");
    await page.getByRole("button", { name: "Agree and sign" }).click();
    await expect(page.locator("#w-error")).toHaveText("Type your first and last name.");
    await expect(page.getByLabel("Full legal name")).toHaveValue("Stub Member");
    await expect(page.getByRole("checkbox")).toBeChecked();
  });
});

test.describe("the card step", () => {
  test("Change card says Saved only once the new card is there", async ({ page }) => {
    let reads = 0, added = false;
    const s = await serve(page, { accounts: () => {
      if (!added) return [account()];
      return [++reads < 2 ? account() : account({ card_last4: "1881", card_added_at: "2026-02-02T00:00:00Z" })];
    } });
    await signedIn(page);
    await page.goto("/play/#/profile");
    await page.getByRole("button", { name: "Change card" }).click();
    await page.getByLabel("Card number").fill("1881");
    added = true;
    await page.getByRole("button", { name: "Save" }).click();
    await expect(page.locator("#c-note")).toHaveText("Saved.", { timeout: 10_000 });
    await expect(page.locator("#card-area")).toContainText("•••• 1881");
    expect(s.sent("accounts").length).toBeGreaterThan(0);
  });

  test("a bank check that failed does not say Saved", async ({ page }) => {
    await serve(page);
    await signedIn(page);
    await page.goto("/play/?setup_intent=seti_stub&redirect_status=failed#/card-saved");
    await expect(page.locator("#c-note")).toHaveText("That didn't work.");
    expect(page.url()).not.toContain("setup_intent");
    await page.waitForTimeout(2500);
    await expect(page.locator("#c-note")).toHaveText("That didn't work.");
  });

  test("a bank check that passed still says Saved", async ({ page }) => {
    await serve(page);
    await signedIn(page);
    await page.goto("/play/?setup_intent=seti_stub&redirect_status=succeeded#/card-saved");
    await expect(page.locator("#c-note")).toHaveText("Saved.", { timeout: 10_000 });
  });

  for (const [word, line] of [["card_required", "Add a card on your Profile to register."], ["card_declined", "Declined: Card expired"]]) {
    test(`a late request refused for ${word} opens the card step`, async ({ page }) => {
      await serve(page, { clinics_public: [clinic({ starts_at: at(2 * H), ends_at: at(3 * H), closes_at: at(-1 * H) })],
        "rpc/request_late_spot": refused(word, "expired_card") });
      await signedIn(page);
      await page.goto(`/play/#/clinic/${CLINIC}`);
      await page.getByRole("button", { name: "Message Tara" }).click();
      await expect(page.locator("#bar-title")).toHaveText("Add a card");
      await expect(page.locator(".notice")).toHaveText(line);
      await page.getByRole("link", { name: "Close" }).click();
      await expect(page.getByRole("button", { name: "Message Tara" })).toBeVisible();
    });
  }
});

test("a child's cancel that crosses the cutoff while the question is open asks about the fee", async ({ page }) => {
  const s = await serve(page, { "rpc/my_children": [kid], "rpc/cancel_registration": { status: 200, body: null },
    "rpc/junior_clinics_for_child": [eliteDay({ starts_at: at(3 * H + 60_000), ends_at: at(4 * H) })] });
  await signedIn(page);
  await page.goto(`/play/#/child/${KID}`);
  await page.getByRole("button", { name: "Cancel Registration" }).click();
  await expect(page.locator("#confirm-title")).toHaveText("Cancel Registration");
  await page.clock.setFixedTime(new Date(Date.now() + 120_000));
  await page.locator("#confirm-yes").click();
  await expect(page.locator("#confirm-title")).toHaveText("This cancellation is within 3 hours of clinic and the full clinic fee will apply.");
  expect(s.sent("rpc/cancel_registration")).toEqual([]);
  await page.locator("#confirm-yes").click();
  await expect.poll(() => s.sent("rpc/cancel_registration").length).toBe(1);
});

// Decision 0071: a session that opens week by week sends only the open dates.
test("a session with no open drop-in dates still shows, and a date closed meanwhile says so", async ({ page }) => {
  const S1 = "55555555-5555-4555-8555-555555555551";
  // Class days four and eleven days out, on New York's calendar.
  const day = (n) => new Intl.DateTimeFormat("en-CA", { timeZone: "America/New_York" }).format(new Date(Date.now() + n * 24 * H));
  let open = [];
  await signedIn(page);
  const s = await serve(page, { "rpc/my_children": [kid],
    "rpc/junior_sessions_for_child": () => [{ session_id: S1, program_id: "p1", program_name: "Elite", title: "", weekday: 1,
      first_date: day(4), last_date: day(11), start_time: "16:00:00", end_time: "17:00:00", class_dates: open, days_off: [],
      price_cents: 30000, dropin_price_cents: 4000, signup_open: true, signup_opens_at: at(-48 * H), needs_approval: true,
      approval_status: "approved", my_signup_id: null, my_signup_status: null }],
    "rpc/junior_request_dropins": () => { open = []; return { status: 400, body: { code: "P0001", message: "dropin_not_open_yet" } }; } });
  await page.goto(`/play/#/child/${KID}`);
  const card = page.locator(`[data-session="${S1}"]`);
  await expect(card).toContainText("Elite");
  await expect(card.getByRole("button", { name: "Register for Session" })).toBeEnabled();
  await expect(card.locator("[data-dropins]")).toHaveCount(0);

  open = [day(4)];
  await page.reload();
  await expect(card.locator("[data-dropin-date]")).toHaveCount(1);
  // Registering comes first: the days wait behind Request Drop-In, and
  // pressing it puts the keyboard on the first day.
  await expect(card.locator("[data-dropin-date]")).toBeHidden();
  await expect(card.getByRole("button", { name: "Request Drop-In" })).toHaveCount(1);
  await card.getByRole("button", { name: "Request Drop-In" }).click();
  await expect(card.locator("[data-dropin-date]")).toBeFocused();
  await expect(card.getByRole("button", { name: "Request Drop-In" })).toHaveCount(1);
  await card.locator("[data-dropin-date]").click();
  await card.locator("[data-request-dropins]").click();
  await expect(card.locator(".notice")).toHaveText("That just changed. Here's the latest.");
  await expect(card.locator("[data-dropins]")).toHaveCount(0);
  expect(s.sent("rpc/junior_request_dropins")[0].body).toEqual({ p_session: S1, p_child: KID, p_dates: [day(4)] });
});

// Tara, 2026-12-28: "Parents that play and have kids under their home screen,
// I'd like them to see a list of what their kids are doing".
test("Home lists the children's sessions and drop-ins still to come, and without them is as before", async ({ page }) => {
  const day = (n) => new Intl.DateTimeFormat("en-CA", { timeZone: "America/New_York" }).format(new Date(Date.now() + n * 24 * H));
  const b = (first, over) => ({ kind: "session", id: `5555555${over.n}-5555-4555-8555-555555555551`, child_id: KID, child_first_name: first,
    session_id: "55555555-5555-4555-8555-555555555551", program_name: "Red Dot", title: "", weekday: 1, class_date: null,
    start_time: "16:00:00", end_time: "17:00:00", status: "in", price_cents: 4000, paid: false, cant_attend: null,
    first_date: day(-30), last_date: day(30), ...over });
  let books = [b("Ana", { n: 1 }), b("Ended", { n: 2, last_date: day(-2) }), b("Camp", { n: 3, first_date: day(3), last_date: day(3) }),
    b("Dee", { n: 4, kind: "dropin", class_date: day(4), status: "approved" }), b("Gone", { n: 5, kind: "dropin", class_date: day(-1), status: "approved" }),
    b("Wait", { n: 6, status: "requested" })];
  await signedIn(page);
  await serve(page, { "rpc/my_children": [kid], "rpc/my_junior_bookings": () => books });
  await page.goto("/play/#/");
  const rows = page.locator("[data-booking-session], [data-booking-dropin]");
  await expect(page.getByText("My Children", { exact: true })).toBeVisible();
  await expect(rows.locator(".emph")).toHaveText(["Ana, Red Dot", "Camp, Red Dot", "Dee, Red Dot", "Wait, Red Dot"]);
  await expect(rows.nth(0)).toContainText("Mondays at 4:00 PM");
  await expect(rows.nth(1)).not.toContainText("Mondays");
  await expect(rows.nth(3)).toContainText("Tara will confirm your spot in the clinic momentarily.");
  await expect(rows.nth(0)).toHaveAttribute("href", `#/child/${KID}`);

  // No children, or the list could not be read: the page as it was.
  for (const none of [() => [], () => ({ status: 500, body: { message: "down" } })]) {
    books = none();
    await page.reload();
    await expect(page.getByText("Open for Registration", { exact: true })).toBeVisible();
    await expect(page.getByText("My Children", { exact: true })).toHaveCount(0);
  }
});

// Decision 0072, Tara's sentence: before a week's drop-ins open, and only then.
const OPENS = "Drop-ins open Thursday at 8 AM for members and Friday at noon for everyone else.";
test("before a week's drop-ins open the card says when they do", async ({ page }) => {
  const S1 = "55555555-5555-4555-8555-555555555551";
  const day = (n) => new Intl.DateTimeFormat("en-CA", { timeZone: "America/New_York" }).format(new Date(Date.now() + n * 24 * H));
  let over = { class_dates: [], dropins_open_later: true }, booked = [];
  await signedIn(page);
  await serve(page, { "rpc/my_children": [kid], "rpc/my_junior_bookings": () => booked,
    "rpc/junior_sessions_for_child": () => [{ session_id: S1, program_id: "p1", program_name: "Elite", title: "", weekday: 1,
      first_date: day(4), last_date: day(11), start_time: "16:00:00", end_time: "17:00:00", days_off: [],
      price_cents: 30000, dropin_price_cents: 4000, signup_open: true, signup_opens_at: at(-48 * H), needs_approval: true,
      approval_status: "approved", my_signup_id: null, my_signup_status: null, ...over }] });
  await page.goto(`/play/#/child/${KID}`);
  const box = page.locator(`[data-session="${S1}"] [data-dropins]`);
  // The sentence alone: nothing to pick, so nothing about space or confirming.
  await expect(box).toHaveText(OPENS);

  // A date asked for before stays listed under it.
  booked = [{ kind: "dropin", id: REG, child_id: KID, child_first_name: "Quinn", session_id: S1, program_name: "Elite", title: "", weekday: 1,
    class_date: day(4), start_time: "16:00:00", end_time: "17:00:00", status: "approved", price_cents: 4000, paid: false, cant_attend: null }];
  await page.reload();
  await expect(box.locator("[data-dropin-row]")).toHaveCount(1);
  await expect(box.locator("[data-dropins-later]")).toHaveText(OPENS);

  // A date opened: it is offered, and the sentence is gone.
  booked = [];
  over = { class_dates: [day(4)], dropins_open_later: false };
  await page.reload();
  await expect(box.locator("[data-dropin-date]")).toHaveCount(1);
  await expect(page.getByText(OPENS)).toHaveCount(0);

  // Signed up for the session: it is not about them.
  over = { class_dates: [day(4)], dropins_open_later: false, my_signup_id: REG, my_signup_status: "in" };
  await page.reload();
  await expect(page.locator(`[data-session="${S1}"]`)).toContainText("You're In!");
  await expect(page.getByText(OPENS)).toHaveCount(0);
});

test.describe("a notification about a child opens the child's page", () => {
  const note = (over) => ({ id: "n1", type: "x", body: "About Quinn", created_at: at(-H), read_at: null, ...over });
  for (const [what, row] of [["naming the child", { entity_type: "player", entity_id: KID }],
                             ["naming the child's registration", { entity_type: "registration", entity_id: REG }],
                             ["naming the child's clinic", { entity_type: "clinic", entity_id: CLINIC }]]) {
    test(what, async ({ page }) => {
      await serve(page, { notifications: [note(row)], "rpc/my_children": [kid], "rpc/junior_clinics_for_child": [eliteDay()] });
      await signedIn(page);
      await page.goto("/play/#/notifications");
      await page.locator("[data-n]").click();
      await expect(page.locator("h2.display")).toHaveText("Quinn Member");
    });
  }

  test("one about the parent's own registration still opens the clinic", async ({ page }) => {
    await serve(page, { notifications: [note({ entity_type: "registration", entity_id: REG })], "rpc/my_children": [kid],
      my_registrations: [{ id: REG, clinic_id: CLINIC, status: "in", player_note: null }] });
    await signedIn(page);
    await page.goto("/play/#/notifications");
    await page.locator("[data-n]").click();
    await expect(page.locator("h2.display")).toHaveText("Stub Clinic");
  });
});

test("signing out ends this browser's session only", async ({ page }) => {
  const s = await serve(page);
  await signedIn(page);
  await page.goto("/play/#/profile");
  await page.getByRole("button", { name: "Sign Out" }).click();
  await page.locator("#confirm-yes").click();
  await expect(page.getByRole("button", { name: "Sign In" })).toBeVisible();
  expect(s.sent("auth/logout").map((c) => c.query)).toEqual(["?scope=local"]);
});

test("a new password needs 8 characters; an old shorter one still signs in", async ({ page }) => {
  const s = await serve(page, { "auth/signup": { status: 500, body: {} }, "auth/token": { status: 400, body: { code: "invalid_credentials", message: "Invalid login credentials" } } });
  await page.goto("/play/");
  await page.getByRole("button", { name: "Create an account" }).click();
  await expect(page.getByText("At least 8 characters.")).toBeVisible();
  await page.getByLabel("Email").fill("new@fxe.test");
  await page.getByLabel("Password").fill("seven77");
  await page.getByRole("button", { name: "Create Account" }).click();
  await expect(page.locator("#auth-msg")).toHaveText("Password should be at least 8 characters.");
  expect(s.sent("auth/signup")).toEqual([]);
  await page.getByRole("button", { name: "Sign in", exact: true }).click();
  await page.getByLabel("Email").fill("old@fxe.test");
  await page.getByLabel("Password").fill("sixsix");
  await page.getByRole("button", { name: "Sign In", exact: true }).click();
  await expect.poll(() => s.sent("auth/token").length).toBe(1);
});

test("half past midnight in New York is morning", async ({ page }) => {
  await page.clock.setFixedTime(new Date("2026-12-23T05:30:00Z"));
  // Phones whose browser reads hour12: false as 24 o'clock at midnight; the
  // Chromium these tests run already says 0.
  await page.addInitScript(() => {
    const Real = Intl.DateTimeFormat;
    Intl.DateTimeFormat = function (locale, { hour12, ...o } = {}) { return new Real(locale, hour12 === false ? { ...o, hourCycle: "h24" } : { ...o, ...(hour12 === undefined ? {} : { hour12 }) }); };
  });
  await serve(page);
  await signedIn(page);
  await page.goto("/play/");
  await expect(page.locator("h2.display")).toHaveText("Good Morning, Stub!");
});

test.describe("the reset page", () => {
  const LINK = "/reset.html#token_hash=stub&type=recovery";
  const SESSION = { access_token: "a.b.c", refresh_token: "r", token_type: "bearer", expires_in: 3600, user: USER };

  test("no signal keeps the link good: Try again finishes it", async ({ page }) => {
    const s = await serve(page, { "auth/verify": "offline" });
    await page.goto(LINK);
    await expect(page.locator("#intro")).toHaveText(NO_SIGNAL);
    expect(page.url()).toContain("token_hash");
    s.all["auth/verify"] = { status: 200, body: SESSION };
    await page.getByRole("button", { name: "Try again" }).click();
    await expect(page.locator("#f")).toBeVisible();
    await expect(page.getByRole("button", { name: "Try again" })).toBeHidden();
    expect(page.url()).not.toContain("token_hash");
  });

  test("a spent link says so and leaves the address", async ({ page }) => {
    await serve(page, { "auth/verify": { status: 403, body: { code: "otp_expired", message: "Email link is invalid or has expired" } } });
    await page.goto(LINK);
    await expect(page.locator("#intro")).toContainText("This link has expired or was already used.");
    await expect(page.getByRole("button", { name: "Try again" })).toBeHidden();
    expect(page.url()).not.toContain("token_hash");
  });

  test("the same password again gets the server's reason, no signal gets its own line", async ({ page }) => {
    const SAME = "New password should be different from the old password.";
    const s = await serve(page, { "auth/verify": { status: 200, body: SESSION }, "auth/user": { status: 422, body: { code: "same_password", message: SAME } } });
    await page.goto(LINK);
    await page.getByLabel("New password").fill("password1");
    await page.getByLabel("Type it again").fill("password1");
    await page.getByRole("button", { name: "Save password" }).click();
    await expect(page.locator("#msg")).toHaveText(SAME);
    s.all["auth/user"] = "offline";
    await page.getByRole("button", { name: "Save password" }).click();
    await expect(page.locator("#msg")).toHaveText(NO_SIGNAL);
    await expect(page.locator("#f")).toBeVisible();
  });
});

// It stopped at 40 when a player already had 52 (2026-12-26).
test("Past lists every clinic played, not the newest 40", async ({ page }) => {
  const rows = Array.from({ length: 52 }, (_, n) => ({ registration_id: `r${n}`, clinic_id: `c${n}`, name: `Played ${n}.`, starts_at: at(-(n + 1) * 24 * H),
    ends_at: at(-(n + 1) * 24 * H + H), status: "in", clinic_canceled: false, no_show: false, late_cancel: false, price_cents_charged: 1800, paid: true }));
  await serve(page, { my_past_clinics: ({ query }) => rows.slice(0, Number(new URLSearchParams(query).get("limit") || 1000)) });
  await signedIn(page);
  await page.goto("/play/#/my-clinics");
  await expect(page.getByText(/^Played \d+\.$/)).toHaveCount(52);
});

test.describe("a failed read decides nothing (2026-12-28)", () => {
  const below = { players: [player({ adult_rating: 2.5 })], clinics_public: [clinic({ min_rating: 3 })] };

  test("approvals that cannot be read never ask an approved member to ask again", async ({ page }) => {
    const s = await serve(page, { ...below, level_approvals: refused("connection reset") });
    await signedIn(page);
    await page.goto(`/play/#/clinic/${CLINIC}`);
    await expect(page.getByRole("button", { name: "Register" })).toBeVisible();
    await expect(page.locator("#a-level")).toHaveCount(0);
    // Read and empty, she does have to ask.
    s.all.level_approvals = [];
    await page.reload();
    await expect(page.locator("#a-level")).toBeVisible();
  });

  test("payment switches that cannot be read offer Try again", async ({ page }) => {
    const s = await serve(page, { app_settings: refused("connection reset") });
    await signedIn(page);
    await page.goto("/play/");
    await expect(page.getByRole("button", { name: "Try again" })).toBeVisible({ timeout: 20_000 });
    s.all.app_settings = [{ key: "payments_enabled", value: "true" }, { key: "card_required", value: "true" }];
    await page.getByRole("button", { name: "Try again" }).click();
    await expect(page.locator("h2.display")).toContainText(", Stub!");
  });

  test("messages that cannot be read are never drawn as none", async ({ page }) => {
    await serve(page, { my_clinic_messages: refused("connection reset") });
    await signedIn(page);
    await page.goto(`/play/#/clinic/${CLINIC}`);
    await expect(page.locator("p.error")).toBeVisible();
    await expect(page.getByRole("button", { name: "Register" })).toHaveCount(0);
  });

  test("a cancel whose cutoff cannot be read stops, since a late one is charged", async ({ page }) => {
    const s = await serve(page, { my_registrations: [{ id: REG, clinic_id: CLINIC, status: "in", player_note: null }],
      clinics_public: [clinic({ starts_at: at(4 * H), ends_at: at(5 * H) })], "rpc/cancel_cutoff_hours": "offline" });
    await signedIn(page);
    await page.goto(`/play/#/clinic/${CLINIC}`);
    await page.locator("#a-cancel").click();
    await expect(page.locator(".notice")).toHaveText(NO_SIGNAL);
    await expect(page.getByRole("button", { name: "Yes, cancel my spot" })).toHaveCount(0);
    // Her setting is 5 hours: four hours out is late, and the words say five.
    s.all["rpc/cancel_cutoff_hours"] = { status: 200, body: 5 };
    await page.locator("#a-cancel").click();
    await expect(page.locator("#late-cancel")).toContainText("within 5 hours of clinic and the full clinic fee will apply");
    expect(s.calls.filter((c) => c.path === "rpc/cancel_registration")).toEqual([]);
  });

  test("a child's cancel whose cutoff cannot be read stops too", async ({ page }) => {
    const s = await serve(page, { "rpc/my_children": [kid], "rpc/cancel_cutoff_hours": "offline",
      "rpc/junior_clinics_for_child": [eliteDay({ starts_at: at(2 * H), ends_at: at(3 * H) })] });
    await signedIn(page);
    await page.goto(`/play/#/child/${KID}`);
    await page.getByRole("button", { name: "Cancel Registration" }).click();
    await expect(page.locator("#view").getByText(NO_SIGNAL)).toBeVisible();
    await expect(page.locator("#confirm-title")).toBeHidden();
    expect(s.sent("rpc/cancel_registration")).toEqual([]);
  });

  test("the bell's dot stays when the count cannot be read", async ({ page }) => {
    let answer = { status: 206, body: [], headers: { "content-range": "*/2" } };
    await serve(page, { notifications: () => answer });
    await signedIn(page);
    await page.goto("/play/");
    await expect(page.locator("#bell-dot")).toBeVisible();
    answer = refused("connection reset");
    const asked = page.waitForResponse((r) => r.url().includes("/notifications") && r.status() === 400);
    await page.goto(`/play/#/clinic/${CLINIC}`);
    await asked;
    await expect(page.locator("#bell-dot")).toBeVisible();
  });
});

test.describe("a refusal says its own words", () => {
  test("a double tap on Register, or on a child's Save, is sent once", async ({ page }) => {
    const slow = (body) => async () => { await new Promise((r) => setTimeout(r, 900)); return { status: 200, body }; };
    const { sent } = await serve(page, { "rpc/register_for_clinic": slow({ id: REG, status: "in" }), "rpc/add_my_child": slow([{ id: KID }]) });
    await signedIn(page);
    await page.goto(`/play/#/clinic/${CLINIC}`);
    await page.getByRole("button", { name: "Register" }).dblclick();
    await page.waitForTimeout(1200);
    expect(sent("rpc/register_for_clinic")).toHaveLength(1);
    await page.goto("/play/#/child/new");
    await page.getByLabel("First Name").fill("Quinn");
    await page.getByLabel("Last Name").fill("Member");
    await page.getByLabel("Birthday").fill("2016-05-01");
    await page.getByRole("button", { name: "Save" }).dblclick();
    await page.waitForTimeout(1200);
    expect(sent("rpc/add_my_child")).toHaveLength(1);
  });

  test("leaving the Waitlist twice is not a race for a seat", async ({ page }) => {
    await serve(page, { my_registrations: [{ id: REG, clinic_id: CLINIC, status: "pool", player_note: null, waitlist_position: 1 }], "rpc/leave_pool": refused("not_in_pool") });
    await signedIn(page);
    await page.goto(`/play/#/clinic/${CLINIC}`);
    await page.locator("#a-leave").click();
    await page.getByRole("button", { name: "Yes, leave the waitlist" }).click();
    await expect(page.locator("#view .notice")).toHaveText("That just changed. Here's the latest.");
    await expect(page.getByText("beat you to the punch")).toHaveCount(0);
  });

  test("a parent's signature refused is about the parent's name, not the child's", async ({ page }) => {
    await serve(page, { "rpc/my_children": [{ ...kid, waiver_status: "missing" }], "rpc/current_junior_waiver": [{ version: "1", title: "Waiver", organizer: "FXE", body: "Words." }],
      "rpc/accept_child_waiver": refused("legal_name_required") });
    await signedIn(page);
    await page.goto(`/play/#/child-waiver/${KID}`);
    await page.locator("#cw-agree").check();
    await page.locator("#cw-name").fill("Stub Member");
    await page.getByRole("button", { name: "Sign agreement" }).click();
    await expect(page.locator("#cw-error")).toHaveText("Type your first and last name.");
  });
});

test.describe("a keyboard and a screen reader (WCAG 2.2 AA)", () => {
  const focused = (page) => page.evaluate(() => document.activeElement === document.body ? "BODY" : document.activeElement.id || document.activeElement.textContent.trim());
  const inPool = [{ id: REG, clinic_id: CLINIC, status: "pool", player_note: null, waitlist_position: 1 }];

  for (const [name, hash] of [["Home", "home"], ["Clinics", "clinics"], ["a clinic", `clinic/${CLINIC}`], ["Profile", "profile"], ["Edit details", "edit"],
    ["My Clinics", "my-clinics"], ["notifications", "notifications"], ["My Children", "children"], ["a child", `child/${KID}`], ["a new child", "child/new"]]) {
    test(`${name} has no accessibility fault a machine can find`, async ({ page }) => {
      await serve(page, { my_registrations: inPool, "rpc/my_children": [kid], "rpc/junior_clinics_for_child": [eliteDay()],
        notifications: [{ id: "n1", body: "You're in!", created_at: at(-H), read_at: null, entity_type: "clinic", entity_id: CLINIC }] });
      await signedIn(page);
      await page.goto(`/play/#/${hash}`);
      await expect(page.locator("#view .placeholder, #view .spinner")).toHaveCount(0);
      await expect(page.locator("#view")).not.toBeEmpty();
      const { violations } = await new AxeBuilder({ page }).analyze();
      expect(violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.html.slice(0, 120)).join(" | ")}`)).toEqual([]);
    });
  }

  test("sign-in has none either", async ({ page }) => {
    await page.goto("/play/");
    await expect(page.getByRole("button", { name: "Sign In" })).toBeVisible();
    const { violations } = await new AxeBuilder({ page }).analyze();
    expect(violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.html.slice(0, 120)).join(" | ")}`)).toEqual([]);
  });

  test("a new page starts at its title", async ({ page }) => {
    await serve(page);
    await signedIn(page);
    await page.goto("/play/#/home");
    await expect(page.locator("a.card")).toBeVisible();
    await page.locator("#tabs [data-tab=clinics]").press("Enter");
    await expect(page.locator("#bar-title")).toHaveText("Clinics");
    await expect(page.locator("a.card")).toBeVisible();
    await expect.poll(() => focused(page)).toBe("bar-title");
  });

  test("after Register the focus is on that clinic, not at the top of the page", async ({ page }) => {
    let regs = [];
    await serve(page, { my_registrations: () => regs, "rpc/register_for_clinic": () => { regs = [{ ...inPool[0], status: "in" }]; return { status: 200, body: REG }; } });
    await signedIn(page);
    await page.goto(`/play/#/clinic/${CLINIC}`);
    await page.getByRole("button", { name: "Register" }).press("Enter");
    await expect(page.locator(".chip.in")).toBeVisible();
    await expect.poll(() => focused(page)).toBe("Stub Clinic");   // Register is gone
  });

  // Every line the page has said, in order.
  const listen = (page) => page.evaluate(() => { window.heard = [];
    new MutationObserver(() => { const t = document.getElementById("said").textContent; if (t) window.heard.push(t); })
      .observe(document.getElementById("said"), { childList: true, characterData: true, subtree: true }); });
  const heard = (page) => page.evaluate(() => window.heard);

  test("no signal: the line is said at every try, and the focus stays on the button", async ({ page }) => {
    await serve(page, { "rpc/register_for_clinic": "offline" });
    await signedIn(page);
    await page.goto(`/play/#/clinic/${CLINIC}`);
    const register = page.getByRole("button", { name: "Register" });
    await register.press("Enter");
    await expect(page.locator(".notice")).toHaveText(NO_SIGNAL);
    await expect(register).toBeFocused();
    await expect(page.locator("#said")).toHaveText(NO_SIGNAL);
    await listen(page);   // only what the second try says
    await register.press("Enter");
    await expect.poll(() => heard(page)).toContain(NO_SIGNAL);
    await expect(register).toBeFocused();
  });

  test("a child not saved is said, and nothing twice", async ({ page }) => {
    await serve(page, { "rpc/my_children": [kid] });
    await signedIn(page);
    await page.goto("/play/#/child/new");
    await expect(page.getByRole("button", { name: "Save" })).toBeVisible();
    await listen(page);
    await page.getByRole("button", { name: "Save" }).click();
    await expect(page.locator("#view #c-error")).not.toBeEmpty();
    const line = await page.locator("#view #c-error").textContent();
    await expect.poll(() => heard(page)).toEqual([line]);
  });

  test("a tap elsewhere does not bring the note's keyboard back", async ({ page }) => {
    await serve(page, { "rpc/register_for_clinic": refused("clinic_full") });
    await signedIn(page);
    await page.goto(`/play/#/clinic/${CLINIC}`);
    await page.locator("#note").focus();
    // As Safari on an iPhone taps: a click, and the focus left where it was.
    await page.getByRole("button", { name: "Register" }).evaluate((b) => b.click());
    await expect(page.locator("#view .notice")).toHaveText("That clinic is full now.");
    await expect.poll(() => focused(page)).not.toBe("BODY");
    expect(await focused(page)).not.toBe("note");
  });

  test("leaving the Waitlist from the note does not bring its keyboard back", async ({ page }) => {
    let regs = inPool;
    await serve(page, { my_registrations: () => regs, "rpc/leave_pool": () => { regs = []; return { status: 200, body: null }; } });
    await signedIn(page);
    await page.goto(`/play/#/clinic/${CLINIC}`);
    await page.locator("#note").focus();
    await page.locator("#a-leave").evaluate((b) => b.click());
    await page.getByRole("button", { name: "Yes, leave the waitlist" }).evaluate((b) => b.click());
    await expect(page.getByRole("button", { name: "Register" })).toBeVisible();
    await expect.poll(() => focused(page)).toBe("Stub Clinic");
  });

  test("after a note is saved the focus stays on the clinic", async ({ page }) => {
    let note = null;
    await serve(page, { my_registrations: () => [{ ...inPool[0], player_note: note }],
      "rpc/set_my_registration_note": () => { note = "Back at 9."; return { status: 200, body: null }; } });
    await signedIn(page);
    await page.goto(`/play/#/clinic/${CLINIC}`);
    await page.locator("#note").fill("Back at 9.");
    await page.locator("#note-save").press("Enter");
    await expect(page.locator("#note-save")).toBeHidden();
    await expect.poll(() => focused(page)).toBe("Stub Clinic");
  });

  test("a card that could not be added is said", async ({ page }) => {
    await serve(page, { "fn/stripe-setup-intent": "offline" });
    await signedIn(page);
    await page.goto("/play/#/profile");
    await expect(page.locator("#c-add")).toBeVisible();
    await page.locator("#c-perm").check();
    await listen(page);
    await page.locator("#c-add").press("Enter");
    await expect(page.locator("#c-note")).toHaveText("That didn't work. Check your connection and try again.");
    await expect.poll(() => heard(page)).toEqual(["That didn't work. Check your connection and try again."]);
  });

  test("a refusal is said, once, and only the refusal", async ({ page }) => {
    await serve(page, { "rpc/register_for_clinic": refused("clinic_full") });
    await signedIn(page);
    await page.goto(`/play/#/clinic/${CLINIC}`);
    await page.getByRole("button", { name: "Register" }).press("Enter");
    await expect(page.getByRole("status")).toHaveText("That clinic is full now.");
    await expect(page.locator("main[aria-live]")).toHaveCount(0);
  });

  test("a field she left does not take the focus back", async ({ page }) => {
    await serve(page);
    await signedIn(page);
    await page.goto(`/play/#/clinic/${CLINIC}`);
    await page.locator("#note").focus();
    await page.evaluate(() => document.activeElement.blur());
    await comeBack(page);
    await expect.poll(() => focused(page)).toBe("BODY");
  });

  test("text grows with the size chosen in the browser", async ({ page }) => {
    await page.goto("/play/");
    await page.addStyleTag({ content: "html { font-size: 24px; }" });
    expect(await page.evaluate(() => getComputedStyle(document.body).fontSize)).toBe("24px");
    expect(await page.locator("#email").evaluate((e) => getComputedStyle(e).fontSize)).toBe("24px");
  });
});

test.describe("a club without kids' programs (clubs/<club>/club.json)", () => {
  for (const on of [true, false]) test(`My Children is ${on ? "there with them" : "gone without them, and its address opens Profile"}`, async ({ page }) => {
    const club = readFileSync(new URL("../club.js", import.meta.url), "utf8").replace(/juniors: \w+/, `juniors: ${on}`);
    await page.route("**/club.js", (r) => r.fulfill({ contentType: "text/javascript", body: club }));
    await serve(page);
    await signedIn(page);
    await page.goto("/play/#/profile");
    await expect(page.locator("#p-signout")).toBeVisible();
    await expect(page.locator("#p-children")).toHaveCount(on ? 1 : 0);
    await page.evaluate(() => { location.hash = "#/children"; });
    if (on) await expect(page.locator("#c-add")).toBeVisible();
    else await expect.poll(() => page.evaluate(() => location.hash)).toBe("#/profile");
  });
});

test.describe("photos under a clinic's messages", () => {
  const P = (n) => `${CLINIC}/${n}.jpg`, at1 = (n) => `photo/clinic-photos/${P(n)}`;
  const message = (over = {}) => ({ id: `m${Math.random()}`, clinic_id: CLINIC, body: "Look at these", audience: "everyone", sent_at: at(-H), photo_paths: [P(1)], ...over });
  const IN = { my_registrations: [{ id: REG, clinic_id: CLINIC, status: "in", player_note: null }] };
  // As the Storage API answers for an object that is not there.
  const GONE = { status: 400, body: { statusCode: "404", error: "not_found", message: "Object not found" } };
  const picture = async (page, w = 800, h = 600) => ({ bytes: Buffer.from(await page.evaluate(([w, h]) => {
    const c = Object.assign(document.createElement("canvas"), { width: w, height: h }), x = c.getContext("2d");
    x.fillStyle = "#2C5A3E"; x.fillRect(0, 0, w, h); x.fillStyle = "#F5C542"; x.beginPath(); x.arc(w / 2, h / 2, h / 4, 0, 7); x.fill();
    return c.toDataURL("image/jpeg").split(",")[1];
  }, [w, h]), "base64") });
  // Every blob URL made and let go, so a test can ask what is still held.
  const held = (page) => page.evaluate(() => window.__held.size);
  async function clinicPage(page, answers) {
    await page.addInitScript(() => {
      window.__held = new Set(); window.__photoCaches = [];
      const ask = window.fetch;
      window.fetch = (url, how) => { if (String(url).includes("/storage/")) window.__photoCaches.push(how?.cache); return ask(url, how); };
      const make = URL.createObjectURL, drop = URL.revokeObjectURL;
      URL.createObjectURL = (b) => { const u = make.call(URL, b); window.__held.add(u); return u; };
      URL.revokeObjectURL = (u) => { window.__held.delete(u); drop.call(URL, u); };
    });
    const pic = await picture(page);
    const s = await serve(page, { ...IN, ...(typeof answers === "function" ? answers(pic) : answers) });
    await signedIn(page);
    await page.goto(`/play/#/clinic/${CLINIC}`);
    await expect(page.getByRole("button", { name: "Cancel Registration" })).toBeVisible();
    return { ...s, pic, photos: page.locator("#view .photo") };
  }
  const shown = (page) => page.locator("#view").getByRole("button", { name: "Photo from Tara" });

  test("are downloaded as the member, never by a signed address, and let go when the page is left", async ({ page }) => {
    const s = await clinicPage(page, (pic) => ({ my_clinic_messages: [message({ photo_paths: [P(1), P(2)] }), message({ body: "One more", photo_paths: [P(3)] })],
      [at1(1)]: pic, [at1(2)]: pic, [at1(3)]: pic }));
    await expect(shown(page)).toHaveCount(3);
    const asked = s.calls.filter((c) => c.path.startsWith("photo/") || c.path.includes("storage"));
    expect(asked.map((c) => [c.method, c.path, c.query]).sort()).toEqual([1, 2, 3].map((n) => ["GET", at1(n), ""]));
    for (const c of asked) expect(c.auth).toMatch(/^Bearer ey/);
    expect(await page.evaluate(() => window.__photoCaches)).toEqual(["no-store", "no-store", "no-store"]);
    expect(await held(page)).toBe(3);
    for (const src of await page.locator(".photo img").evaluateAll((l) => l.map((i) => i.src))) expect(src).toMatch(/^blob:/);
    await page.evaluate(() => { location.hash = "#/home"; });
    await expect(page.locator("h2.display")).toContainText(", Stub!");
    expect(await held(page)).toBe(0);
    // Back again: asked of the server again, never a copy this browser kept
    // (the next member to sign in here may not be allowed it).
    await page.goBack();
    await expect(shown(page)).toHaveCount(3);
    expect(s.sent(at1(1))).toHaveLength(2);
    await page.evaluate(() => window.__fxe.sb.auth.signOut({ scope: "local" }));
    await page.evaluate(() => { location.hash = "#/profile"; });
    await expect(page.locator(".photo")).toHaveCount(0);
    expect(await held(page)).toBe(0);
  });

  test("one that arrives after the page is left is dropped", async ({ page }) => {
    let answer; const wait = new Promise((r) => { answer = r; });
    const s = await clinicPage(page, (pic) => ({ my_clinic_messages: [message()], [at1(1)]: async () => { await wait; return pic; } }));
    await expect.poll(() => s.sent(at1(1)).length).toBe(1);
    await page.evaluate(() => { location.hash = "#/home"; });
    await expect(page.locator("h2.display")).toContainText(", Stub!");
    answer();
    await page.waitForTimeout(500);
    expect(await held(page)).toBe(0);
  });

  test("a tap shows it large; Close, Escape and a tap outside put it away, and the keyboard is back on it", async ({ page }) => {
    await clinicPage(page, (pic) => ({ my_clinic_messages: [message({ photo_paths: [P(1), P(2)] })], [at1(1)]: pic, [at1(2)]: pic }));
    const dialog = page.locator("dialog#photo"), second = shown(page).nth(1);
    for (const away of [
      () => dialog.getByRole("button", { name: "Close" }).click(),
      () => page.keyboard.press("Escape"),
      () => page.mouse.click(5, 5),
    ]) {
      await second.click();
      await expect(dialog).toBeVisible();
      await expect(dialog.getByRole("img", { name: "Photo from Tara" })).toBeVisible();
      await dialog.locator("img").click();   // on the photo itself: it stays
      await expect(dialog).toBeVisible();
      await away();
      await expect(dialog).toBeHidden();
      await expect(second).toBeFocused();
    }
    // An iPhone does not focus a tapped button, as a click from code does not.
    await page.evaluate(() => document.activeElement.blur());
    await second.evaluate((b) => b.click());
    await dialog.getByRole("button", { name: "Close" }).click();
    await expect(second).toBeFocused();
    await second.click();
    await comeBack(page);                    // another tab and back: still open
    await expect(dialog).toBeVisible();
    await page.evaluate(() => { location.hash = "#/home"; });
    await expect(dialog).toBeHidden();       // the phone's Back
  });

  test("one taken down says Photo removed; any other failure offers Try again, and the page works meanwhile", async ({ page }) => {
    const s = await clinicPage(page, (pic) => ({ my_clinic_messages: [message({ photo_paths: [P(1), P(2), P(3), P(4)] })],
      [at1(1)]: GONE, [at1(2)]: "offline", [at1(3)]: { status: 500, body: { message: "boom" } }, [at1(4)]: { bytes: Buffer.from("not a picture") },
      "rpc/set_my_registration_note": { status: 200, body: null } }));
    const CANT = "Couldn't load this photo.";
    await expect(s.photos.nth(0)).toHaveText("Photo removed");
    for (const n of [1, 2, 3]) await expect(s.photos.nth(n)).toHaveText(`${CANT}Try again`);
    await expect(s.photos.nth(0).getByRole("button")).toHaveCount(0);
    // Fails again: said, and the keyboard stays on Try again.
    await s.photos.nth(1).getByRole("button", { name: "Try again" }).click();
    await expect(page.locator("#said")).toHaveText(CANT);
    await expect(s.photos.nth(1).getByRole("button", { name: "Try again" })).toBeFocused();
    s.all[at1(2)] = s.pic;
    await s.photos.nth(1).getByRole("button", { name: "Try again" }).click();
    await expect(s.photos.nth(1).getByRole("button", { name: "Photo from Tara" })).toBeFocused();
    await expect(s.photos.nth(2)).toHaveText(`${CANT}Try again`);
    // The buttons under them.
    await page.locator("#note").fill("With my friend");
    await page.getByRole("button", { name: "Save", exact: true }).click();
    await expect.poll(() => s.sent("rpc/set_my_registration_note").length).toBe(1);
  });

  test("keep their place while they load: nothing under them moves, and nothing waits for them", async ({ page }) => {
    let answer; const wait = new Promise((r) => { answer = r; });
    await clinicPage(page, (pic) => ({ my_clinic_messages: [message({ photo_paths: [P(1)] }), message({ photo_paths: [P(2), P(3), P(4)] })],
      [at1(1)]: async () => { await wait; return pic; }, [at1(2)]: async () => { await wait; return pic; },
      [at1(3)]: async () => { await wait; return GONE; }, [at1(4)]: async () => { await wait; return "offline"; } }));
    const button = page.getByRole("button", { name: "Cancel Registration" });
    for (const width of [320, 375, 1100]) {
      await page.setViewportSize({ width, height: 800 });
      expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(width);
    }
    await page.setViewportSize({ width: 375, height: 800 });
    const before = await button.evaluate((b) => b.getBoundingClientRect().top + scrollY);
    answer();
    await expect(shown(page)).toHaveCount(2);
    await expect(page.getByText("Photo removed")).toBeVisible();
    await expect(page.getByRole("button", { name: "Try again" })).toBeVisible();
    expect(await button.evaluate((b) => b.getBoundingClientRect().top + scrollY)).toBe(before);
    // Each message in its box has room for what it says.
    for (const box of await page.locator(".photo").all()) expect(await box.evaluate((b) => b.scrollHeight <= b.clientHeight)).toBe(true);
    const axe = await new AxeBuilder({ page }).include(".photos").analyze();
    expect(axe.violations.map((v) => v.id)).toEqual([]);
  });

  test("a message with none, or from before there were any, is as it was", async ({ page }) => {
    const { photo_paths, ...old } = message({ body: "Old words" });
    await clinicPage(page, { my_clinic_messages: [old, message({ body: "No photo", photo_paths: [] }), message({ body: "Null", photo_paths: null })] });
    for (const words of ["Old words", "No photo", "Null"]) await expect(page.getByText(words)).toBeVisible();
    await expect(page.locator(".photos")).toHaveCount(0);
  });
});
