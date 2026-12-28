// The web admin, walked the way Tara walks it, against a freshly reset local
// stack. Each test signs in as the seeded admin and leaves the database in a
// state the next test can live with (no test depends on another's writes).
//
// What is NOT here: anything a player sees. The player surface is the iOS
// app, covered by XCUITests. This file is Tara's side only.
import { test, expect } from "@playwright/test";
import { execSync } from "node:child_process";

const TARA = { email: "tara@fxe.test", password: "password" };
const MARIA = { email: "maria@fxe.test", password: "password" };
// The seeded pro (decision 0025): made a pro by admin_set_pro in the seed.
const PRO = { email: "pro@fxe.test", password: "password" };

// "Tue Jan 12, 9:00 AM", as the notices write it (decision 0072).
const inNewYork = (iso) => {
  const f = (o) => new Intl.DateTimeFormat("en-US", { timeZone: "America/New_York", ...o }).format(new Date(iso));
  return `${f({ weekday: "short" })} ${f({ month: "short", day: "numeric" })}, ${f({ hour: "numeric", minute: "2-digit" }).replace(/\s/g, " ")}`;
};

async function signIn(page, who) {
  await page.goto("/index.html");
  await page.getByLabel("Email").fill(who.email);
  await page.getByLabel("Password").fill(who.password);
  await page.getByRole("button", { name: "Sign In" }).click();
}
// A two-click guard's second click (Really cancel?, Really remove?, Really
// refund?, Yes, send) counts only as a click of its own: the page ignores
// one within 600 ms of the arming click, which is what the second half of a
// double-click is (audit C1, 2026-12-21). A person reads the new label before
// confirming; this waits 700 ms, deliberately, for the same reason.
async function confirmClick(locator) {
  await locator.page().waitForTimeout(700);
  await locator.click();
}
// The Players tab once the sign-in list has drawn. The tabs show before
// showApp's own searchPlayers() runs (it waits for loadClinics), so a search
// typed sooner is redrawn by that late list, which closes a note box the test
// has opened (the juniors.spec flake on CI, 2026-12-21, audit D1).
async function playersTab(page) {
  await page.getByRole("tab", { name: "Players" }).click();
  await expect(page.locator("#p-results [data-player-row]").first()).toBeVisible({ timeout: 15_000 });
}

test.describe("sign-in", () => {
  test("Tara lands on this week's clinics", async ({ page }) => {
    await signIn(page, TARA);
    await expect(page.getByRole("tab", { name: "This week" })).toHaveAttribute("aria-selected", "true");
    await expect(page.getByRole("heading", { name: "This week" })).toBeVisible();
    await expect(page.getByRole("button", { name: "New clinic" })).toBeVisible();
  });

  test("a member is told this is not their door", async ({ page }) => {
    // The gate is is_admin() in Postgres; the page only reports what the
    // database said. Maria signs in fine and gets zero admin rows.
    await signIn(page, MARIA);
    await expect(page.getByText("not an administrator")).toBeVisible();
  });
});

// Clinic cards live under #clinics. The Money panel repeats a clinic's name in
// its own card once anyone is in, which made a bare ".card" locator ambiguous
// the moment the walk-up test succeeded (strict mode violation, 2026-09-02).
test.describe("the week", () => {
  test("every seeded clinic shows both prices and a capacity", async ({ page }) => {
    await signIn(page, TARA);
    const cards = page.locator("#clinics .card", { hasText: "member /" });
    await expect(cards.first()).toBeVisible();
    expect(await cards.count()).toBeGreaterThanOrEqual(3);
    await expect(cards.first()).toContainText(/\$\d+ member \/ \$\d+ non-member/);
  });

  test("a walk-up can be put straight into a clinic", async ({ page }) => {
    await signIn(page, TARA);
    const card = page.locator("#clinics .card", { hasText: "Thursday Morning Cardio" });
    await card.getByRole("button", { name: "Add player" }).click();
    const dialog = page.locator("dialog#walkup");
    await dialog.getByLabel("Search by name").fill("Ken");
    await dialog.getByRole("button", { name: "Put in clinic" }).first().click();
    // The page closes the dialog and reloads every clinic from the server
    // before the roster shows the new name; on a CI runner that is slower
    // than the default 5 s expectation.
    await expect(dialog).toBeHidden({ timeout: 15_000 });
    await expect(card).toContainText("Ken Whitfield", { timeout: 15_000 });
    await expect(card).toContainText("You're In!");
  });

  test("courts are assigned from the dropdown and the list sorts by court", async ({ page, request }) => {
    const db = service(request);
    const clinic = await db.insert("clinics", {
      name: "Browser Court Clinic", audience: "coed", category: "Clinic", description: "browser test",
      starts_at: daysAgo(-2), ends_at: daysAgo(-2, 1), member_opens_at: daysAgo(3), public_opens_at: daysAgo(2),
      internal_capacity: 8, status: "published", duration_minutes: 60,
    });
    const put = (player) => db.insert("registrations", { clinic_id: clinic.id, player_id: player, status: "in",
      source: "admin", price_cents_charged: 1800, was_member: true, duration_minutes: 60 });
    try {
      const maria = await put(MARIA_P), ken = await put(KEN_P);
      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Browser Court Clinic" });
      // The dropdown shows the court the moment it is picked; only the row
      // says it was saved.
      const assign = async (reg, value, saved) => {
        await card.locator(`select[data-court="${reg.id}"]`).selectOption(value);
        await expect.poll(async () => (await db.get(`registrations?id=eq.${reg.id}&select=court_number`))[0].court_number,
          { timeout: 15_000 }).toBe(saved);
      };
      const order = () => card.locator("select[data-court]").evaluateAll(els => els.map(el => el.dataset.court));
      await assign(maria, "1", 1);
      await assign(ken, "2", 2);
      await expect.poll(order, { timeout: 15_000 }).toEqual([maria.id, ken.id]);
      await assign(maria, "3", 3);
      await expect.poll(order, { timeout: 15_000 }).toEqual([ken.id, maria.id]);
      // No court reads last.
      await assign(ken, "", null);
      await expect.poll(order, { timeout: 15_000 }).toEqual([maria.id, ken.id]);
    } finally {
      await db.del(`registrations?clinic_id=eq.${clinic.id}`);
      await db.del(`clinics?id=eq.${clinic.id}`);
    }
  });

  // Decision 0013 (Tara, 2026-09-21): "Everyone using the app has to input a
  // credit card." zelle_allowed is false in the seed, so the Paid toggle and
  // the unpaid reminder are not rendered. The code for
  // both stays behind the setting (hard rule 6), and this test is the one to
  // invert if she ever turns Zelle back on.
  test("the Zelle controls are hidden while the card is the only way to pay", async ({ page }) => {
    await signIn(page, TARA);
    const card = page.locator("#clinics .card", { hasText: "Thursday Morning Cardio" });
    await expect(card).toContainText("Ken Whitfield");
    await expect(card.getByRole("button", { name: /Remind unpaid/ })).toHaveCount(0);
    await expect(card.getByRole("button", { name: /^(Paid|Unpaid)$/ })).toHaveCount(0);
    // Tara's Late cancel (20260927100002) is offered only inside the 3-hour
    // cutoff or later; Thursday Morning Cardio is days away.
    await expect(card.getByRole("button", { name: "Late cancel" })).toHaveCount(0);
  });
});

test.describe("the directory", () => {
  test("the directory lists everyone before any typing, ratings with their decimal", async ({ page }) => {
    await signIn(page, TARA);
    await playersTab(page);
    // Rob's seeded rating is 3.0; before 2026-09-28 the laptop wrote "3".
    const rob = page.locator("[data-player-row]", { hasText: "Rob Delgado" });
    await expect(rob).toBeVisible();
    await expect(rob).toContainText("3.0, Non-member");
    await expect(page.locator("[data-player-row]", { hasText: "Maria Alvarez" })).toContainText("3.5, Member");
    // Typing still narrows it.
    await page.getByLabel("Search players by name").fill("Mar");
    await expect(page.locator("[data-player-row]", { hasText: "Rob Delgado" })).toHaveCount(0);
    await expect(page.locator("[data-player-row]", { hasText: "Maria Alvarez" })).toBeVisible();
  });

  test("search finds a player and a note round-trips", async ({ page }) => {
    await signIn(page, TARA);
    await playersTab(page);
    await page.getByLabel("Search players by name").fill("Mar");
    // The whole directory shows first (2026-09-28); wait for the search to
    // narrow it, or the click lands on a row the redraw replaces.
    await expect(page.locator("[data-player-row]", { hasText: "Rob Delgado" })).toHaveCount(0);
    const row = page.locator("[data-player-row]", { hasText: "Maria Alvarez" });
    await expect(row).toBeVisible();
    // Her phone under her name, to call or text (Tara, 2026-11-10).
    await expect(row.locator("[data-phone]")).toHaveText("Phone: 704-555-0101 Text");
    await expect(row.getByRole("link", { name: "704-555-0101" })).toHaveAttribute("href", "tel:7045550101");
    await expect(row.getByRole("link", { name: "Text" })).toHaveAttribute("href", "sms:7045550101");
    await row.getByRole("button", { name: "Note" }).click();
    const box = page.getByLabel("Private note").filter({ visible: true });
    await expect(box).toBeVisible();
    const stamp = `Playwright ${Date.now()}`;
    await box.fill(stamp);
    await page.getByRole("button", { name: "Save note" }).click();
    await expect(page.getByText("Saved.")).toBeVisible();
    // Reload and read it back: the database has it, not the page.
    await page.reload();
    await playersTab(page);
    await page.getByLabel("Search players by name").fill("Mar");
    await expect(page.locator("[data-player-row]", { hasText: "Rob Delgado" })).toHaveCount(0);
    await page.locator("[data-player-row]", { hasText: "Maria Alvarez" }).getByRole("button", { name: "Note" }).click();
    await expect(page.getByLabel("Private note").filter({ visible: true })).toHaveValue(stamp);
    // Saving re-lists the players and closes the box, so the stamp is read on
    // reopen: it exists once a note exists, and it is a date, not a slogan.
    await expect(page.locator("[id^=note-]:not(.hide) [data-noteedited]")).toContainText(/Edited .*\d/);
  });
});

// Decision 0048. Tara, 2026-10-15: "I also want to be able to go directly into
// someone's profile and approve them myself. Their actual rating should stay
// 2.5 ... That approval stays until I remove it." Theo, a man seeded at 3.0,
// so the label is "Men's"; he ends as the seed made him.
test.describe("level approval on the Players tab", () => {
  const THEO_P = "a0000000-0000-0000-0000-000000000008";
  const theo = (page) => page.locator("[data-player-row]", { hasText: "Theo Grant" });
  const findTheo = async (page) => {
    await playersTab(page);
    await page.getByLabel("Search players by name").fill("Theo");
    await expect(page.locator("[data-player-row]", { hasText: "Rob Delgado" })).toHaveCount(0);
    await expect(theo(page)).toBeVisible();
  };

  test("Tara approves a player for a level directly, removes it, and corrects the rating", async ({ page, request }) => {
    const db = service(request);
    try {
      await db.del(`level_approvals?player_id=eq.${THEO_P}`);
      await signIn(page, TARA);
      await findTheo(page);
      await expect(theo(page).getByText(/^Approved to attend/)).toHaveCount(0);
      await theo(page).getByLabel("Approve for").selectOption("3.5");
      await theo(page).getByRole("button", { name: "Approve", exact: true }).click();
      await expect(theo(page).getByText("Approved to attend: Men's 3.5+", { exact: true })).toBeVisible({ timeout: 15_000 });
      // His rating stays what it was (Tara: "Their actual rating should stay").
      await expect(theo(page)).toContainText("3.0, Non-member");
      expect(await db.get(`level_approvals?player_id=eq.${THEO_P}&select=level,status`))
        .toEqual([{ level: 3.5, status: "approved" }]);
      // He is told once (admin_set_level_approval).
      const told = await db.get(`notifications?entity_id=eq.${THEO_P}&type=eq.level_approved&select=id`);
      expect(told.length).toBe(1);

      await theo(page).getByRole("button", { name: "Remove" }).click();
      await expect(theo(page).getByText(/^Approved to attend/)).toHaveCount(0, { timeout: 15_000 });
      expect(await db.get(`level_approvals?player_id=eq.${THEO_P}&select=level`)).toEqual([]);

      // The rating is hers to correct: the dropdown, read back from the server.
      await expect(theo(page).getByLabel("Rating")).toHaveValue("3.0");
      await theo(page).getByLabel("Rating").selectOption("3.5");
      await expect(theo(page)).toContainText("3.5, Non-member", { timeout: 15_000 });
      const [row] = await db.get(`players?id=eq.${THEO_P}&select=adult_rating`);
      expect(row.adult_rating).toBe(3.5);
    } finally {
      await db.del(`level_approvals?player_id=eq.${THEO_P}`);
      await db.del(`notifications?entity_id=eq.${THEO_P}`);
      await db.patch(`players?id=eq.${THEO_P}`, { adult_rating: 3.0 });
    }
  });
});

// Decision 0025. Tara makes an account a pro on the Players tab; a pro gets
// the phone's Today tab and nothing here. Lena, because no other browser test
// touches her; she ends as the member the seed made her, so a second run
// starts where the first did.
test.describe("pros", () => {
  const lenaBox = (page) => page.locator("[data-player-row]", { hasText: "Lena Brooks" })
    .getByRole("checkbox", { name: "Pro" });
  const findLena = async (page) => {
    await playersTab(page);
    await page.getByLabel("Search players by name").fill("Lena");
    await expect(page.locator("[data-player-row]", { hasText: "Lena Brooks" })).toBeVisible();
  };

  test("Tara makes a player a pro and a member again; the box shows what the database holds", async ({ page }) => {
    await signIn(page, TARA);
    await findLena(page);
    await expect(lenaBox(page)).not.toBeChecked();
    await lenaBox(page).click();
    // The list is read again after the change; the box comes back checked.
    await expect(lenaBox(page)).toBeChecked({ timeout: 15_000 });
    // Reload and read it back: the database has it, not the page.
    await page.reload();
    await findLena(page);
    await expect(lenaBox(page)).toBeChecked({ timeout: 15_000 });

    await lenaBox(page).click();
    await expect(lenaBox(page)).not.toBeChecked({ timeout: 15_000 });
    await page.reload();
    await findLena(page);
    await expect(lenaBox(page)).not.toBeChecked({ timeout: 15_000 });
    await expect(page.locator("#players-msg")).not.toContainText(/./);
  });

  test("a pro is told this is not their door", async ({ page }) => {
    // The same gate as a member's: the page asks the database for the role
    // and anything but admin is signed out again.
    // Scoped to the sign-in message: a door that let a pro in would also
    // print "not an administrator" from every admin call that refused them,
    // and an unscoped match would fail on that for the wrong reason.
    await signIn(page, PRO);
    await expect(page.locator("#signin-msg")).toContainText("not an administrator");
    await expect(page.getByRole("tab", { name: "Players" })).toBeHidden();
  });
});

test.describe("templates", () => {
  test("archive removes a template from the picker; restore brings it back", async ({ page }) => {
    await signIn(page, TARA);
    const row = page.locator("[data-template-row]", { hasText: "Coed Cardio" });
    await row.getByRole("button", { name: "Archive" }).click();
    await expect(page.locator("[data-template-row]", { hasText: "Coed Cardio" })).toHaveCount(0);
    await page.getByRole("button", { name: "New clinic" }).click();
    await expect(page.locator("#f-template option", { hasText: "Coed Cardio" })).toHaveCount(0);
    await page.locator("#edit-cancel").click();   // not "Cancel clinic" on the cards

    await page.getByLabel("Show archived").check();
    const archived = page.locator("[data-template-row]", { hasText: "Coed Cardio" });
    await expect(archived).toContainText("archived");
    await archived.getByRole("button", { name: "Restore" }).click();
    await page.getByRole("button", { name: "New clinic" }).click();
    await expect(page.locator("#f-template option", { hasText: "Coed Cardio" })).toHaveCount(1);
  });
});

test.describe("money", () => {
  test("the Money tab shows the four counts and the totals", async ({ page }) => {
    await signIn(page, TARA);
    await page.getByRole("tab", { name: "Money" }).click();
    const money = page.locator("#money");
    await expect(money).toContainText("Members, 60 min");
    await expect(money).toContainText("Non-members, 90 min");
    // The money line is the ledger's since 2026-09-27 (20260927100003), not
    // the Zelle-era Expected / Collected. From the rule: nothing is charged,
    // declined or owed until a clinic has ENDED, and every seeded clinic is
    // in the future, so a booking made earlier in this run (the walk-up puts
    // Ken in Thursday Morning Cardio) must not read as "not charged yet".
    const line = page.locator("#money-line");
    await expect(line).toContainText("Charged $0");
    await expect(line).toContainText("Declined 0");
    await expect(line).toContainText("Not charged yet $0");
    await expect(money).not.toContainText("Expected");
  });

  test("the Money tab lists card payments, and says so when there are none", async ({ page }) => {
    await signIn(page, TARA);
    await page.getByRole("tab", { name: "Money" }).click();
    const ledger = page.locator("#ledger");
    await expect(ledger).toContainText("Card payments");
    // The seed has no payments and payments are switched off, so the honest
    // state is the empty one. Nothing invents a row here.
    await expect(ledger).toContainText("No card payments yet.");
  });
});

test.describe("board report", () => {
  test("the Money tab runs the board report and offers the CSV", async ({ page }) => {
    // Tara, 2026-09-26: a report for the board's 10%. The seed's clinics are
    // all in the coming week and none has ended, so over a range that covers
    // them the honest answer is zero attendances and $0.00: numbers, not
    // blanks. The arithmetic itself is money_reports.sql's job.
    await signIn(page, TARA);
    await page.getByRole("tab", { name: "Money" }).click();
    const board = page.locator("#board");
    await expect(board).toContainText("Board report");
    // The default is last month, New York; it must be a real date range.
    // Scoped and exact: "From" alone also matches "Start from a template",
    // and the message dialog has its own "To".
    const from = board.getByLabel("From", { exact: true });
    const to = board.getByLabel("To", { exact: true });
    await expect(from).toHaveValue(/^\d{4}-\d{2}-01$/);
    await expect(to).toHaveValue(/^\d{4}-\d{2}-\d{2}$/);
    const ymd = (d) => d.toISOString().slice(0, 10);
    const now = Date.now();
    await from.fill(ymd(new Date(now - 7 * 86_400_000)));
    await to.fill(ymd(new Date(now + 21 * 86_400_000)));
    await board.getByRole("button", { name: "Run" }).click();
    const report = page.locator("#br-report");
    await expect(report).toBeVisible();
    await expect(report.locator("tr", { hasText: "Members attended" }).first()).toContainText(/\d+ \(\d+\)/);
    await expect(report.locator("tr", { hasText: "Collected by card" }).first()).toContainText(/\$\d[\d,]*\.\d{2}/);
    await expect(report.locator("tr", { hasText: "10% of fees" })).toContainText(/\$\d[\d,]*\.\d{2}/);
    // The rate is hers (20260929000004): set 8 and the lines say 8%.
    await page.getByLabel("Foxcroft share %").fill("8");
    await page.locator("#br-rate-save").click();
    await expect(report.locator("tr", { hasText: "8% of collected" })).toBeVisible();
    await page.getByLabel("Foxcroft share %").fill("10");
    await page.locator("#br-rate-save").click();
    await expect(report.locator("tr", { hasText: "10% of collected" })).toBeVisible();
    await expect(report.locator("tr.total")).toContainText("Total");
    await expect(board.getByRole("button", { name: "Download CSV" })).toBeVisible();
    await expect(board.getByRole("button", { name: "Print" })).toBeVisible();
    // The CSV is a real download with the name the board will see.
    const [download] = await Promise.all([
      page.waitForEvent("download"),
      board.getByRole("button", { name: "Download CSV" }).click(),
    ]);
    expect(download.suggestedFilename()).toMatch(/^fxe-board-report-\d{4}-\d{2}-\d{2}-to-\d{4}-\d{2}-\d{2}\.csv$/);
  });
});

test.describe("payments switch", () => {
  test("with payments off there is nothing to charge or refund anywhere", async ({ page }) => {
    // Decision 0009: payments_enabled is 'false' until Tara answers. The
    // seed keeps it that way, so the honest page has no Charge or Refund
    // button on any roster row or ledger row.
    await signIn(page, TARA);
    await expect(page.locator("#clinics .card").first()).toBeVisible();
    // A fee button reads "Charge $18". Charge half (rain) (decision 0053) is
    // a price change, not a charge, and is on every card either way.
    await expect(page.getByRole("button", { name: /^Charge \$/ })).toHaveCount(0);
    // Came waits for a clinic's start (faults-forms.spec.mjs), switch or no
    // switch (decision 0012). The seed's Today Drill starts 00:30 New York on
    // the day of the reset with two players in it; Thursday's is to come.
    const came = (name) => page.locator("#clinics .card", { hasText: name }).getByRole("button", { name: "Came" });
    await expect(came("Today Drill")).toHaveCount(2);
    await expect(page.locator("#clinics .card", { hasText: "Thursday Morning Cardio" })).toBeVisible();
    await expect(came("Thursday Morning Cardio")).toHaveCount(0);
    await page.getByRole("tab", { name: "Money" }).click();
    await expect(page.locator("#ledger")).toContainText("Card payments");
    await expect(page.getByRole("button", { name: "Refund" })).toHaveCount(0);
  });
});

test.describe("review links", () => {
  test("Tara makes a review link and gets a URL carrying a long token", async ({ page }) => {
    await signIn(page, TARA);
    // Testing is not a tab (Alex, 2026-09-27): six tabs since Courts
    // (2026-11-16, decision 0058) and Juniors (2026-11-18, decision 0061),
    // and a small link at the foot.
    await expect(page.getByRole("tab")).toHaveText(["This week", "Courts", "Players", "Juniors", "Sign-ups", "Money"]);
    await page.getByRole("button", { name: "Testing" }).click();
    await page.getByLabel("Link label").fill(`Playwright ${Date.now()}`);
    await page.getByRole("button", { name: "Make link" }).click();
    const url = page.locator("#rl-url");
    await expect(url).toContainText("/review.html?t=");
    // The token is the credential (20260921000010): 24 random bytes as
    // URL-safe base64, minted by admin_create_review_link. Asserted from the
    // rule, not the code: at least 24 characters, nothing a URL would mangle.
    const token = (await url.textContent()).split("?t=")[1];
    expect(token.length).toBeGreaterThanOrEqual(24);
    expect(token).toMatch(/^[A-Za-z0-9_-]+$/);
  });

  test("the review page renders every item without a code and says answers stay local", async ({ page }) => {
    // No token: no server round trip, so this runs with no edge runtime
    // (CI serves none). The page builds its items from the JSON block.
    await page.goto("/review.html");
    await expect(page).toHaveTitle("FXE Tennis, Tara's Review");
    await expect(page.locator("#sync")).toContainText("This link has no code");
    // Every item in the page's own data renders. Round four carries only what
    // is new since her last answers (decision 0016), so the number is small
    // and changes each round; the rule is "all of them", not a size.
    const data = JSON.parse(await page.locator("#review-data").textContent());
    const expected = data.sections.reduce((n, s) => n + s.items.length, 0);
    expect(expected).toBeGreaterThan(0);
    const items = page.locator("#panel-words .item");
    await expect(items).toHaveCount(expected);
    await expect(page.locator("#panel-questions textarea")).toHaveCount(data.questions.length);
    await items.first().getByRole("button", { name: "Keep" }).click();
    await expect(page.locator("#progress-words")).toContainText(/^1 of \d+ decided/);
    await expect(page.locator("#summary")).toContainText("keep: ");
  });
});

test.describe("cancel clinic", () => {
  test("takes two clicks and leaves a Canceled chip", async ({ page }) => {
    await signIn(page, TARA);
    const card = page.locator("#clinics .card", { hasText: "Sunday Social" });
    const btn = card.getByRole("button", { name: "Cancel clinic" });
    await btn.click();
    await expect(card.getByRole("button", { name: /Really cancel/ })).toBeVisible();
    // Her own message goes with the notice (Tara, 2026-11-23).
    await card.getByLabel("Message to players (optional)").fill("Courts are wet");
    await confirmClick(card.getByRole("button", { name: /Really cancel/ }));
    // Hidden by default once canceled; the toggle brings it back with its chip.
    await expect(page.getByText(/1 canceled clinic hidden/)).toBeVisible();
    await page.getByLabel("Show canceled").check();
    await expect(page.locator("#clinics .card", { hasText: "Sunday Social" }).getByText("Canceled")).toBeVisible();
    await expect(card.getByRole("button", { name: "Cancel clinic" })).toHaveCount(0);
  });
});

// The reset page with a token-hash link: the shape Tara's "Reset link" makes
// (admin-reset-link, decision 0017) and the reset email will use. The link is
// minted here through GoTrue's admin API, the same call the edge function
// makes, because CI's browser job runs no edge runtime; tests/reset/run.sh
// covers the function itself. Ken, because no other test signs in as him.
test.describe("reset page", () => {
  test("a token-hash link lets the member choose a new password, once", async ({ page, request }) => {
    const env = Object.fromEntries(execSync("supabase status -o env", { cwd: "..", stdio: ["ignore", "pipe", "ignore"] })
      .toString().split("\n").filter(l => l.includes("="))
      .map(l => { const i = l.indexOf("="); return [l.slice(0, i), l.slice(i + 1).replace(/^"|"$/g, "")]; }));
    const admin = { apikey: env.SERVICE_ROLE_KEY, Authorization: `Bearer ${env.SERVICE_ROLE_KEY}` };
    // Ken's password goes back to the seed's whatever happens below, through
    // the admin API (never SQL on auth), so a failure cannot poison later runs.
    const restoreKen = async () => {
      const users = await (await request.get(`${env.API_URL}/auth/v1/admin/users?per_page=50`, { headers: admin })).json();
      const ken = users.users.find(u => u.email === "ken@fxe.test");
      expect((await request.put(`${env.API_URL}/auth/v1/admin/users/${ken.id}`, { headers: admin, data: { password: "password" } })).ok()).toBeTruthy();
    };
    await restoreKen();
    try {
      const gen = await request.post(`${env.API_URL}/auth/v1/admin/generate_link`, { headers: admin, data: { type: "recovery", email: "ken@fxe.test" } });
      expect(gen.ok()).toBeTruthy();
      // The token rides in the fragment, the shape admin-reset-link returns.
      const link = `/reset.html#token_hash=${encodeURIComponent((await gen.json()).hashed_token)}&type=recovery`;

      // Ken is also signed in on his phone: a session the reset must end.
      const phone = await (await request.post(`${env.API_URL}/auth/v1/token?grant_type=password`,
        { headers: { apikey: env.ANON_KEY }, data: { email: "ken@fxe.test", password: "password" } })).json();
      expect(phone.refresh_token).toBeTruthy();

      await page.goto(link);
      await expect(page.locator("#intro")).toHaveText("Pick something you'll remember. At least 8 characters.");
      // The spent token leaves the address bar.
      expect(page.url()).not.toContain("token_hash");
      // Ken's session lives in the page's memory only: nothing a later visitor
      // to this browser, or Tara's own admin tab on the same site, could pick up.
      const stored = await page.evaluate(() => Object.keys(localStorage).filter(k => /auth-token|fxe-reset/.test(k)));
      expect(stored).toEqual([]);
      const pw = `Reset-${Date.now()}`;
      await page.getByLabel("New password").fill(pw);
      await page.getByLabel("Type it again").fill(pw);
      await page.getByRole("button", { name: "Save password" }).click();
      await expect(page.locator("#msg")).toContainText("Saved. You can sign in with it now");

      // Saving signed Ken out everywhere: the phone's session no longer refreshes.
      await expect.poll(async () => (await request.post(`${env.API_URL}/auth/v1/token?grant_type=refresh_token`,
        { headers: { apikey: env.ANON_KEY }, data: { refresh_token: phone.refresh_token } })).status()).not.toBe(200);

      // The new password is the one that works.
      const signin = await request.post(`${env.API_URL}/auth/v1/token?grant_type=password`,
        { headers: { apikey: env.ANON_KEY }, data: { email: "ken@fxe.test", password: pw } });
      expect(signin.status()).toBe(200);

      // The same link a second time is spent. about:blank first: a URL that
      // differs only in its fragment is not a new page load, and a member who
      // taps the link again gets a fresh page.
      await page.goto("about:blank");
      await page.goto(link);
      await expect(page.locator("#intro")).toHaveText("This link has expired or was already used. Go back and request a new one.");
      await expect(page.locator("#f")).toBeHidden();

    } finally {
      await restoreKen();
    }
  });
});

// ---------------------------------------------------------------------------
// MVP fix round (2026-09-27). Each fixture is written through the REST API as
// service_role (never SQL on auth), and removed again in finally, so a failure
// cannot leave rows for the next test or the probe runner's DIRTY check.
function stackEnv() {
  return Object.fromEntries(execSync("supabase status -o env", { cwd: "..", stdio: ["ignore", "pipe", "ignore"] })
    .toString().split("\n").filter(l => l.includes("="))
    .map(l => { const i = l.indexOf("="); return [l.slice(0, i), l.slice(i + 1).replace(/^"|"$/g, "")]; }));
}
function service(request) {
  const env = stackEnv();
  const headers = { apikey: env.SERVICE_ROLE_KEY, Authorization: `Bearer ${env.SERVICE_ROLE_KEY}`,
                    "Content-Type": "application/json", Prefer: "return=representation" };
  const go = async (method, path, body) => {
    const res = await request.fetch(`${env.API_URL}/rest/v1/${path}`, { method, headers, data: body });
    if (!res.ok()) throw new Error(`${method} ${path}: ${res.status()} ${await res.text()}`);
    return res.status() === 204 ? null : res.json();
  };
  return {
    insert: async (table, row) => (await go("POST", table, row))[0],
    patch: (path, body) => go("PATCH", path, body),
    del: (path) => go("DELETE", path),
    get: (path) => go("GET", path),
  };
}
const MARIA_P = "a0000000-0000-0000-0000-000000000001";
const KEN_P = "a0000000-0000-0000-0000-000000000002";
const ROB_P = "a0000000-0000-0000-0000-000000000003";
const DANA_P = "a0000000-0000-0000-0000-000000000004";
const MARIA_ACCT = "22222222-2222-2222-2222-222222222222";
const KEN_ACCT = "33333333-3333-3333-3333-333333333333";
const ROB_ACCT = "44444444-4444-4444-4444-444444444444";
const DANA_ACCT = "66666666-6666-6666-6666-666666666666";
const daysAgo = (d, h = 0) => new Date(Date.now() - d * 86_400_000 + h * 3_600_000).toISOString();
const pastClinic = (name, endedDaysAgo) => ({
  name, audience: "coed", category: "Clinic", description: "browser test",
  starts_at: daysAgo(endedDaysAgo, -1), ends_at: daysAgo(endedDaysAgo),
  member_opens_at: daysAgo(endedDaysAgo + 7), public_opens_at: daysAgo(endedDaysAgo + 6),
  internal_capacity: 8, status: "published", duration_minutes: 60,
});

// Until 2026-09-28 the laptop could not take anyone out of a clinic, and no
// screen anywhere could take someone out of the Player Pool, so Tara's own
// "You've been removed from the Player Pool" (#6, decision 0022) never fired.
test.describe("remove from a clinic", () => {
  test("a Player Pool row comes off in two clicks, stays as canceled, and her #6 is sent", async ({ page, request }) => {
    const db = service(request);
    const TUESDAY = "d0000000-0000-0000-0000-000000000001";
    const reg = await db.insert("registrations", { clinic_id: TUESDAY, player_id: ROB_P, status: "pool", source: "self",
      price_cents_charged: 2300, was_member: false, duration_minutes: 60 });
    try {
      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Tuesday Ladies" });
      const rob = card.locator(".row", { hasText: "Rob Delgado" });
      await expect(rob.getByRole("button", { name: "Move in" })).toBeVisible({ timeout: 15_000 });
      await rob.getByRole("button", { name: "Remove" }).click();
      await confirmClick(rob.getByRole("button", { name: "Really remove?" }));
      await expect(rob.getByRole("button", { name: "Move in" })).toHaveCount(0, { timeout: 15_000 });
      const [row] = await db.get(`registrations?id=eq.${reg.id}&select=status`);
      expect(row.status).toBe("canceled");
      const sent = await db.get(`notifications?entity_id=eq.${reg.id}&select=body`);
      expect(sent.map(n => n.body)).toEqual(
        ["You've been removed from the Waitlist for Tuesday Ladies 3.0+. Hope to see you at another clinic soon!"]);
    } finally {
      await db.del(`notifications?entity_id=eq.${reg.id}`);
      await db.del(`registrations?id=eq.${reg.id}`);
    }
  });
});

// Tara, 2026-10-11: a private note at Register, "Only Tara sees this"
// (decision 0039). She reads it beside the name on her roster. The printed
// court sheet leaves it off until she says otherwise (question 110): paper
// on a bench is not "only Tara".
test.describe("the player's note", () => {
  test("Tara reads a player's note beside the name; the court sheet leaves it off", async ({ page, request }) => {
    const db = service(request);
    const TUESDAY = "d0000000-0000-0000-0000-000000000001";
    const NOTE = "please put me on court with my friend Jane";
    const reg = await db.insert("registrations", { clinic_id: TUESDAY, player_id: ROB_P, status: "in", source: "self",
      price_cents_charged: 2300, was_member: false, duration_minutes: 60, player_note: NOTE });
    try {
      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Tuesday Ladies" });
      const rob = card.locator(".row", { hasText: "Rob Delgado" });
      await expect(rob.locator(`[data-player-note="${reg.id}"]`)).toHaveText(`“${NOTE}”`, { timeout: 15_000 });
      await page.goto(`/sheet.html?clinic=${TUESDAY}`);
      await expect(page.locator("#courts")).toContainText("Rob Delgado", { timeout: 15_000 });
      await expect(page.locator("body")).not.toContainText(NOTE);
    } finally {
      await db.del(`registrations?id=eq.${reg.id}`);
    }
  });
});

// Tara, 2026-10-12 (decision 0040): a late cancel keeps the name on her
// list with a red "Late cancellation" (question 81), and she can waive the
// fee for a real emergency (question 106), with Undo.
test.describe("late cancellation", () => {
  test("the red flag stays on the list; Waive and Undo round-trip through the server", async ({ page, request }) => {
    const db = service(request);
    const TUESDAY = "d0000000-0000-0000-0000-000000000001";
    const reg = await db.insert("registrations", { clinic_id: TUESDAY, player_id: ROB_P, status: "canceled", source: "self",
      price_cents_charged: 2300, was_member: false, duration_minutes: 60, late_cancel: true,
      canceled_at: new Date().toISOString(), cancel_note: "sick kid" });
    try {
      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Tuesday Ladies" });
      const rob = card.locator(".row", { hasText: "Rob Delgado" });
      await expect(rob.locator(`[data-late-flag="${reg.id}"]`)).toHaveText("Late cancellation", { timeout: 15_000 });
      await rob.getByRole("button", { name: "Waive" }).click();
      await expect(rob.locator(`[data-fee-waived="${reg.id}"]`)).toHaveText("Fee waived", { timeout: 15_000 });
      let [row] = await db.get(`registrations?id=eq.${reg.id}&select=fee_waived_at`);
      expect(row.fee_waived_at).not.toBeNull();
      await rob.getByRole("button", { name: "Undo" }).click();
      await expect(rob.getByRole("button", { name: "Waive" })).toBeVisible({ timeout: 15_000 });
      [row] = await db.get(`registrations?id=eq.${reg.id}&select=fee_waived_at`);
      expect(row.fee_waived_at).toBeNull();
      // Still on her list, flagged, the whole time.
      await expect(rob.locator(`[data-late-flag="${reg.id}"]`)).toHaveText("Late cancellation");
    } finally {
      await db.del(`registrations?id=eq.${reg.id}`);
    }
  });
});

test.describe("fix round", () => {
  test("a late request for a clinic off this week's list still names its clinic", async ({ page, request }) => {
    const db = service(request);
    const clinic = await db.insert("clinics", pastClinic("Browser Old Clinic", 10));
    try {
      await db.insert("late_requests", { clinic_id: clinic.id, player_id: MARIA_P, message: "Can I still come?" });
      await signIn(page, TARA);
      const late = page.locator("#late");
      await expect(late).toContainText("asked to join");
      await expect(late).toContainText("Browser Old Clinic");
    } finally {
      await db.del(`late_requests?clinic_id=eq.${clinic.id}`);
      await db.del(`clinics?id=eq.${clinic.id}`);
    }
  });

  test("a refunded charge reads Refunded and offers no second Refund; an unrefunded one keeps its button", async ({ page, request }) => {
    // Found on the first real charge (2026-10-14): Alex charged himself $23
    // and refunded it; the charge kept reading "Paid" with a live Refund
    // button, and the refund line read "Paid" too.
    const db = service(request);
    await db.patch("app_settings?key=eq.payments_enabled", { value: "true" });
    await db.patch("app_settings?key=eq.payments_enabled_at", { value: daysAgo(5) });
    const clinic = await db.insert("clinics", pastClinic("Browser Refund Clinic", 2));
    try {
      const reg = (player) => db.insert("registrations",
        { clinic_id: clinic.id, player_id: player, status: "in", source: "admin", price_cents_charged: 2300, was_member: false, duration_minutes: 60 });
      const dana = await reg(DANA_P), ken = await reg(KEN_P);
      const refunded = await db.insert("payments", { registration_id: dana.id, account_id: DANA_ACCT, kind: "clinic_fee", amount_cents: 2300, status: "succeeded" });
      await db.insert("payments", { registration_id: dana.id, account_id: DANA_ACCT, kind: "refund", amount_cents: 2300, status: "succeeded", refunds_payment_id: refunded.id });
      const kept = await db.insert("payments", { registration_id: ken.id, account_id: KEN_ACCT, kind: "clinic_fee", amount_cents: 2300, status: "succeeded" });

      await signIn(page, TARA);
      await page.getByRole("tab", { name: "Money" }).click();
      const ledger = page.locator("#ledger");
      await expect(ledger).toContainText("Card payments");
      const row = (id) => ledger.locator(".row").filter({ has: page.locator(`[data-refund="${id}"]`) });
      // The unrefunded charge still offers Refund...
      await expect(ledger.locator(`[data-refund="${kept.id}"]`)).toHaveCount(1, { timeout: 15_000 });
      // ...the refunded one does not, and says so.
      await expect(ledger.locator(`[data-refund="${refunded.id}"]`)).toHaveCount(0);
      const danaRows = ledger.locator(".row").filter({ hasText: "Dana" });
      await expect(danaRows).toHaveCount(2);
      await expect(danaRows.filter({ hasText: "Clinic fee" })).toContainText("Refunded");
      await expect(danaRows.filter({ hasText: "Refund" }).filter({ hasText: "−$23" })).toContainText("Refunded");
      await expect(danaRows.filter({ hasText: "Paid" })).toHaveCount(0);
    } finally {
      const regs = await request.fetch(`${stackEnv().API_URL}/rest/v1/registrations?clinic_id=eq.${clinic.id}&select=id`,
        { headers: { apikey: stackEnv().SERVICE_ROLE_KEY, Authorization: `Bearer ${stackEnv().SERVICE_ROLE_KEY}` } }).then(r => r.json());
      if (regs.length) await db.del(`payments?registration_id=in.(${regs.map(r => r.id).join(",")})`);
      await db.del(`registrations?clinic_id=eq.${clinic.id}`);
      await db.del(`clinics?id=eq.${clinic.id}`);
      await db.patch("app_settings?key=eq.payments_enabled", { value: "false" });
      await db.patch("app_settings?key=eq.payments_enabled_at", { value: "" });
    }
  });

  test("a held charge offers Tara the two answers; a deleted account's decline waits on the Money tab", async ({ page, request }) => {
    const db = service(request);
    await db.patch("app_settings?key=eq.payments_enabled_at", { value: daysAgo(5) });
    const clinic = await db.insert("clinics", pastClinic("Browser Held Clinic", 2));
    try {
      const reg = (player, cents) => db.insert("registrations",
        { clinic_id: clinic.id, player_id: player, status: "in", source: "admin", price_cents_charged: cents, was_member: true, duration_minutes: 60 });
      const dana = await reg(DANA_P, 1800), ken = await reg(KEN_P, 1800);
      await db.insert("payments", { registration_id: dana.id, account_id: DANA_ACCT, kind: "clinic_fee", amount_cents: 1800,
        status: "failed", failure_code: "expired_card", failure_reason: "Your card has expired." });
      const held = await db.insert("payments", { registration_id: ken.id, account_id: KEN_ACCT, kind: "clinic_fee", amount_cents: 1800,
        status: "processing", failure_reason: "retry_window_passed" });
      await db.patch(`accounts?id=eq.${DANA_ACCT}`, { deleted_at: new Date().toISOString() });

      await signIn(page, TARA);
      await expect(page.getByRole("heading", { name: "This week" })).toBeVisible();
      // A held charge is in Action Needed however far down the ledger it has
      // slipped (audit 2026-10-12), with the same two answers.
      const heldAction = page.locator(`#money-needs [data-held-action="${held.id}"]`);
      await expect(heldAction).toContainText("Check this charge in Stripe.", { timeout: 15_000 });
      await expect(heldAction.getByRole("button", { name: "Went through" })).toBeVisible();
      // Nobody can fix a deleted account's card: not in Action Needed...
      await expect(page.locator(`#money-needs [data-declined="${dana.id}"]`)).toHaveCount(0);
      // ...but still on the Money tab, under the account's name.
      await page.getByRole("tab", { name: "Money" }).click();
      await expect(page.locator("#money")).toContainText("Dana");
      await expect(page.locator("#money")).toContainText("Card expired");
      // The held charge: the reason in words, the guidance, the two answers.
      const heldRow = page.locator(`#ledger [data-held="${held.id}"]`);
      await expect(heldRow).toContainText("Check this charge in Stripe.");
      await expect(page.locator("#ledger")).toContainText("Too old to retry");
      // Two clicks since 2026-10-04: the first only arms it.
      await heldRow.getByRole("button", { name: "Did not go through" }).click();
      await expect(page.locator(`#ledger [data-held="${held.id}"]`)).toBeVisible();
      await confirmClick(heldRow.getByRole("button", { name: "Really?" }));
      await expect(page.locator(`#ledger [data-held="${held.id}"]`)).toHaveCount(0, { timeout: 15_000 });
      await expect(page.locator("#ledger")).toContainText("Canceled");
    } finally {
      await db.patch(`accounts?id=eq.${DANA_ACCT}`, { deleted_at: null });
      const regs = await request.fetch(`${stackEnv().API_URL}/rest/v1/registrations?clinic_id=eq.${clinic.id}&select=id`,
        { headers: { apikey: stackEnv().SERVICE_ROLE_KEY, Authorization: `Bearer ${stackEnv().SERVICE_ROLE_KEY}` } }).then(r => r.json());
      if (regs.length) await db.del(`payments?registration_id=in.(${regs.map(r => r.id).join(",")})`);
      await db.del(`registrations?clinic_id=eq.${clinic.id}`);
      await db.del(`clinics?id=eq.${clinic.id}`);
      await db.patch("app_settings?key=eq.payments_enabled_at", { value: "" });
    }
  });

  test("two overlapping reloads never leave the older one on screen", async ({ page }) => {
    await signIn(page, TARA);
    const cards = page.locator("#clinics .card", { hasText: "member /" });
    await expect(cards.first()).toBeVisible();
    // The next load's clinic read is held back and answers an empty week; a
    // second load starts meanwhile and reads normally. The empty answer
    // arrives last, and must not be drawn.
    // The second load starts only once the first one's read is caught, so
    // the held read is always the OLDER load's. Started together, the newer
    // load's read could arrive first on a slow runner, be the one held, and
    // the app would rightly draw the newest answer, empty (CI, 2026-10-14).
    let held = false, caught;
    const firstCaught = new Promise(r => { caught = r; });
    await page.route("**/rest/v1/clinics_admin*", async (route) => {
      if (held) return route.continue();
      held = true;
      caught();
      await new Promise(r => setTimeout(r, 2500));
      return route.fulfill({ status: 200, contentType: "application/json", headers: { "content-range": "*/0" }, body: "[]" });
    });
    await page.getByLabel("Show canceled").check();
    await firstCaught;
    await page.getByLabel("Show canceled").uncheck();
    await page.waitForTimeout(4000);
    await expect(cards.first()).toBeVisible();
    await expect(page.locator("#clinics")).not.toContainText("No clinics this week or later.");
  });
});

// ---------------------------------------------------------------------------
// Payouts and disputes (2026-09-28). The browser runs in New York, where a
// bank day sent as midnight UTC would otherwise read as the evening before.
test.describe("payouts and disputes", () => {
  test.use({ timezoneId: "America/New_York" });

  test("the Payouts card says Stripe isn't connected, then shows Stripe's numbers", async ({ page }) => {
    // CI's browser job runs no edge runtime, so stripe-payouts is answered here
    // with the function's own two shapes: 503 stripe_not_configured, which a
    // deploy without STRIPE_SECRET_KEY gives, and its 200 answer.
    // tests/stripe/run.sh drives the real function against stripe-mock.
    let answer = { status: 503, body: { error: "stripe_not_configured" } };
    await page.route("**/functions/v1/stripe-payouts", (route) => route.fulfill({
      status: answer.status, contentType: "application/json", body: JSON.stringify(answer.body) }));
    await signIn(page, TARA);
    await page.getByRole("tab", { name: "Money" }).click();
    const card = page.locator("#payouts");
    await expect(card).toContainText("Payouts");
    await expect(card).toContainText("Stripe isn't connected yet.");
    await expect(card.getByRole("link", { name: "Manage payments in Stripe" })).toHaveAttribute("href", "https://dashboard.stripe.com");

    answer = { status: 200, body: {
      livemode: false,
      available: [{ amount: 12345, currency: "usd" }],
      pending: [{ amount: 4200, currency: "usd" }],
      next_payout: { amount: 4200, currency: "usd", arrival_date: "2026-10-02", status: "in_transit" },
      recent: [{ amount: 4200, currency: "usd", arrival_date: "2026-10-02", status: "in_transit" },
               { amount: 1800, currency: "usd", arrival_date: "2026-09-25", status: "paid" }] } };
    // Opening the tab reads Stripe again.
    await page.getByRole("tab", { name: "This week" }).click();
    await page.getByRole("tab", { name: "Money" }).click();
    await expect(card.locator("#payouts-available")).toHaveText("$123.45");
    await expect(card.locator("#payouts-pending")).toHaveText("$42.00");
    await expect(card.locator("#payouts-next")).toHaveText("$42.00");
    // 2026-10-02 is a Friday: shown as that day, not Thursday evening.
    await expect(card).toContainText("Fri, Oct 2");
    await expect(card.locator("[data-payout]")).toHaveCount(2);
    await expect(card.locator("[data-payout]").first()).toContainText("In transit");
    await expect(card.locator("[data-payout]").nth(1)).toContainText("Fri, Sep 25");
    await expect(card.locator("[data-payout]").nth(1)).toContainText("Paid");
    await expect(card.locator("#payouts-mode")).toHaveText("Test mode");
  });

  test("an open dispute and a declined card are in Action Needed; a lost dispute is on the ledger only", async ({ page, request }) => {
    const db = service(request);
    const errors = [];
    page.on("pageerror", (e) => errors.push(e.message));
    await db.patch("app_settings?key=eq.payments_enabled_at", { value: daysAgo(5) });
    const clinic = await db.insert("clinics", pastClinic("Browser Dispute Clinic", 2));
    try {
      const reg = (player, cents) => db.insert("registrations",
        { clinic_id: clinic.id, player_id: player, status: "in", source: "admin", price_cents_charged: cents, was_member: true, duration_minutes: 60 });
      const maria = await reg(MARIA_P, 1800), ken = await reg(KEN_P, 1800), rob = await reg(ROB_P, 2300);
      const now = new Date().toISOString();
      // As stripe-webhook leaves them: Maria's fee went through and her bank
      // opened a dispute; Rob's went through and his bank won its dispute
      // (the club lost the money); Ken's card was declined.
      const open = await db.insert("payments", { registration_id: maria.id, account_id: MARIA_ACCT, kind: "clinic_fee",
        amount_cents: 1800, status: "succeeded", livemode: true, stripe_payment_intent_id: `pi_browser_${Date.now()}_m`,
        stripe_dispute_id: "dp_browser_open", dispute_status: "needs_response", dispute_reason: "fraudulent",
        dispute_amount_cents: 1800, dispute_withdrawn_cents: 1800, disputed_at: now,
        dispute_due_by: new Date(Date.now() + 6 * 86_400_000).toISOString(), dispute_event_at: now });
      const lost = await db.insert("payments", { registration_id: rob.id, account_id: ROB_ACCT, kind: "clinic_fee",
        amount_cents: 2300, status: "succeeded", livemode: true, stripe_payment_intent_id: `pi_browser_${Date.now()}_r`,
        stripe_dispute_id: "dp_browser_lost", dispute_status: "lost", dispute_reason: "product_not_received",
        dispute_amount_cents: 2300, dispute_withdrawn_cents: 2300, disputed_at: now, dispute_event_at: now });
      await db.insert("payments", { registration_id: ken.id, account_id: KEN_ACCT, kind: "clinic_fee", amount_cents: 1800,
        status: "failed", failure_code: "insufficient_funds", failure_reason: "Your card has insufficient funds." });

      await signIn(page, TARA);
      // The week draws: before 2026-09-28 the decline row below threw
      // "money is not a function" and the clinics never appeared.
      await expect(page.locator("#clinics .card").first()).toBeVisible();
      const row = page.locator(`#money-needs [data-dispute="${open.id}"]`);
      await expect(row).toContainText("Maria Alvarez disputed a charge");
      await expect(row).toContainText("Browser Dispute Clinic");
      await expect(row).toContainText("$18");
      await expect(row).toContainText("respond by");
      await expect(row.getByRole("link", { name: "Manage payments in Stripe" })).toHaveAttribute("href", "https://dashboard.stripe.com");
      await expect(page.locator(`#money-needs [data-dispute="${lost.id}"]`)).toHaveCount(0);
      const declined = page.locator(`#money-needs [data-declined="${ken.id}"]`);
      await expect(declined).toContainText("Ken Whitfield's card was declined");
      await expect(declined).toContainText("$18");

      await page.getByRole("tab", { name: "Money" }).click();
      const ledger = page.locator("#ledger");
      await expect(ledger).toContainText("Dispute lost");
      await expect(ledger).toContainText("Disputed");
      expect(errors).toEqual([]);
    } finally {
      const env = stackEnv();
      const regs = await request.fetch(`${env.API_URL}/rest/v1/registrations?clinic_id=eq.${clinic.id}&select=id`,
        { headers: { apikey: env.SERVICE_ROLE_KEY, Authorization: `Bearer ${env.SERVICE_ROLE_KEY}` } }).then(r => r.json());
      if (regs.length) await db.del(`payments?registration_id=in.(${regs.map(r => r.id).join(",")})`);
      await db.del(`registrations?clinic_id=eq.${clinic.id}`);
      await db.del(`clinics?id=eq.${clinic.id}`);
      await db.patch("app_settings?key=eq.payments_enabled_at", { value: "" });
    }
  });
});

// ---------------------------------------------------------------------------
// Tara, 2026-10-02 (decision 0037): "charge charge charge", one green button
// beside each name, and take someone off so they are never charged. From the
// rule: Maria came and Ken was a no-show, both owe $18; Rob has no card;
// Lena is removed and owes nothing; there is no Charge clinic any more.
test.describe("charging each person", () => {
  test("each name has its own Charge, a removed player has none, and nothing charges the whole clinic", async ({ page, request }) => {
    const db = service(request);
    const LENA_P = "a0000000-0000-0000-0000-000000000007";
    const LENA_ACCT = "88888888-8888-8888-8888-888888888888";
    const carded = [MARIA_ACCT, KEN_ACCT, LENA_ACCT];
    const clinic = await db.insert("clinics", pastClinic("Browser Each Clinic", 1));
    try {
      await db.patch("app_settings?key=eq.payments_enabled", { value: "true" });
      await db.patch("app_settings?key=eq.payments_enabled_at", { value: daysAgo(5) });
      for (const id of carded) {
        await db.patch(`accounts?id=eq.${id}`, { stripe_customer_id: `cus_browser_each_${id.slice(0, 4)}`, card_brand: "visa", card_last4: "4242" });
      }
      const reg = (player, cents, extra = {}) => db.insert("registrations",
        { clinic_id: clinic.id, player_id: player, status: "in", source: "admin", price_cents_charged: cents, was_member: true, duration_minutes: 60, ...extra });
      const maria = await reg(MARIA_P, 1800), ken = await reg(KEN_P, 1800, { no_show: true });
      const rob = await reg(ROB_P, 2300), lena = await reg(LENA_P, 1800);

      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Browser Each Clinic" });
      await expect(card).toBeVisible();
      await expect(card.getByRole("button", { name: "Charge clinic" })).toHaveCount(0);
      const row = (who) => card.locator(".row", { hasText: who });
      await expect(row("Maria Alvarez").getByRole("button", { name: "Charge $18" })).toBeVisible();
      await expect(row("Ken Whitfield").getByRole("button", { name: "Charge $18" })).toBeVisible();
      await expect(row("Rob Delgado")).toContainText("No card");
      await expect(row("Rob Delgado").getByRole("button", { name: /^Charge/ })).toHaveCount(0);
      // Action Needed points at the roster instead of charging everyone.
      const needs = page.locator(`#money-needs [data-uncharged="${clinic.id}"]`);
      await expect(needs.getByRole("button", { name: "Open" })).toBeVisible();

      // Lena was sick: Remove, confirmed, and she owes nothing.
      await row("Lena Brooks").getByRole("button", { name: "Remove" }).click();
      await confirmClick(row("Lena Brooks").getByRole("button", { name: "Really remove?" }));
      await expect(card.locator(".row", { hasText: "Lena Brooks" }).getByRole("button", { name: /^Charge/ })).toHaveCount(0, { timeout: 15_000 });

      // One tap charges Maria and nobody else. Locally Stripe is not set up,
      // so her fee waits as Pending; Ken still has his own button.
      await row("Maria Alvarez").getByRole("button", { name: "Charge $18" }).click();
      await expect(row("Maria Alvarez").getByRole("button", { name: /^Charge/ })).toHaveCount(0, { timeout: 15_000 });
      await expect(row("Ken Whitfield").getByRole("button", { name: "Charge $18" })).toBeVisible();
      const fees = await db.get(`payments?registration_id=in.(${[maria.id, ken.id, rob.id, lena.id].join(",")})&select=registration_id,kind,amount_cents`);
      expect(fees).toEqual([{ registration_id: maria.id, kind: "clinic_fee", amount_cents: 1800 }]);
      const lenaRow = await db.get(`registrations?id=eq.${lena.id}&select=status,late_cancel`);
      expect(lenaRow).toEqual([{ status: "canceled", late_cancel: false }]);
    } finally {
      const env = stackEnv();
      const regs = await request.fetch(`${env.API_URL}/rest/v1/registrations?clinic_id=eq.${clinic.id}&select=id`,
        { headers: { apikey: env.SERVICE_ROLE_KEY, Authorization: `Bearer ${env.SERVICE_ROLE_KEY}` } }).then(r => r.json());
      if (regs.length) await db.del(`payments?registration_id=in.(${regs.map(r => r.id).join(",")})`);
      await db.del(`registrations?clinic_id=eq.${clinic.id}`);
      await db.del(`clinics?id=eq.${clinic.id}`);
      await db.patch(`accounts?id=in.(${carded.join(",")})`, { stripe_customer_id: null, card_brand: null, card_last4: null });
      await db.patch("app_settings?key=eq.payments_enabled_at", { value: "" });
      await db.patch("app_settings?key=eq.payments_enabled", { value: "false" });
    }
  });
});

// ---------------------------------------------------------------------------
// A declined card Tara will not chase (decision 0024, question 83): "Can we
// have a button that says “resolved” and it clears - for me only to see ofc".
// The charge is declined the way stripe-webhook leaves it (claimed, then
// failed with Stripe's code), which also marks Ken's card declined.
test.describe("a declined card", () => {
  test("Resolved clears it from Action Needed; the card list keeps it, and Ken's card stays declined", async ({ page, request }) => {
    const db = service(request);
    const errors = [];
    page.on("pageerror", (e) => errors.push(e.message));
    await db.patch("app_settings?key=eq.payments_enabled_at", { value: daysAgo(5) });
    const clinic = await db.insert("clinics", pastClinic("Browser Declined Clinic", 2));
    try {
      const ken = await db.insert("registrations", { clinic_id: clinic.id, player_id: KEN_P, status: "in", source: "admin",
        price_cents_charged: 1800, was_member: true, duration_minutes: 60 });
      const pay = await db.insert("payments", { registration_id: ken.id, account_id: KEN_ACCT, kind: "clinic_fee",
        amount_cents: 1800, status: "processing" });
      await db.patch(`payments?id=eq.${pay.id}`, { status: "failed", failure_code: "insufficient_funds",
        failure_reason: "Your card has insufficient funds." });

      await signIn(page, TARA);
      const row = page.locator(`#money-needs [data-declined="${ken.id}"]`);
      await expect(row).toContainText("Ken Whitfield's card was declined");
      await expect(row).toContainText("Insufficient funds (NSF)");
      await row.getByRole("button", { name: "Resolved" }).click();
      await expect(page.locator(`#money-needs [data-declined="${ken.id}"]`)).toHaveCount(0, { timeout: 15_000 });

      // Gone after a fresh load too: the database cleared it, not the page.
      await page.reload();
      await expect(page.getByRole("heading", { name: "This week" })).toBeVisible();
      await expect(page.locator("#clinics .card").first()).toBeVisible();
      await expect(page.locator(`#money-needs [data-declined="${ken.id}"]`)).toHaveCount(0);

      // The history keeps the declined charge, marked Resolved.
      await page.getByRole("tab", { name: "Money" }).click();
      const ledger = page.locator("#ledger");
      await expect(ledger).toContainText("Declined: Insufficient funds (NSF)");
      await expect(ledger.locator("[data-resolved]")).toHaveCount(1);

      // Resolved is not a new card: Ken is still refused a spot.
      const [acct] = await db.get(`accounts?id=eq.${KEN_ACCT}&select=card_decline_code`);
      expect(acct.card_decline_code).toBe("insufficient_funds");
      expect(errors).toEqual([]);
    } finally {
      await db.del(`payments?registration_id=in.(${(await db.get(`registrations?clinic_id=eq.${clinic.id}&select=id`)).map(r => r.id).join(",") || "00000000-0000-0000-0000-000000000000"})`);
      await db.del(`registrations?clinic_id=eq.${clinic.id}`);
      await db.del(`clinics?id=eq.${clinic.id}`);
      await db.patch(`accounts?id=eq.${KEN_ACCT}`, { card_declined_at: null, card_decline_code: null });
      await db.patch("app_settings?key=eq.payments_enabled_at", { value: "" });
    }
  });
});

// Tara's "Next update" of 2026-11-06, items 1, 2 and 5 (20261107000002):
// message anyone ("option to message individual"), invite anyone who is not
// on the Waitlist, and her question before she invites into a full clinic.
// Each test makes its own clinic two days out and takes it away again, so the
// seeded rosters and capacities are never touched.
test.describe("Tara's next update (2026-11-06)", () => {
  const GINA_P = "a0000000-0000-0000-0000-000000000009";
  const GINA_ACCT = "abababab-abab-abab-abab-abababababab";
  const futureClinic = (name, capacity) => ({
    name, audience: "coed", category: "Clinic", description: "browser test",
    starts_at: daysAgo(-2), ends_at: daysAgo(-2, 1),
    member_opens_at: daysAgo(3), public_opens_at: daysAgo(2),
    internal_capacity: capacity, status: "published", duration_minutes: 60,
  });
  const put = (db, clinic, player, status) => db.insert("registrations", {
    clinic_id: clinic.id, player_id: player, status, source: "self", price_cents_charged: 1800, was_member: true,
    duration_minutes: 60,
    ...(status === "response_needed" ? { invited_at: new Date().toISOString() } : {}),
    ...(status === "canceled" ? { canceled_at: new Date().toISOString() } : {}),
  });
  // Every row a test made, and every notification about them.
  const cleanup = async (db, clinic) => {
    const regs = await db.get(`registrations?clinic_id=eq.${clinic.id}&select=id`);
    if (regs.length) await db.del(`notifications?entity_id=in.(${regs.map(r => r.id).join(",")})`);
    await db.del(`notifications?entity_id=eq.${clinic.id}`);
    await db.del(`registrations?clinic_id=eq.${clinic.id}`);
    await db.del(`clinics?id=eq.${clinic.id}`);   // its messages go with it
  };

  test("One player on a clinic's Message reaches that player alone and stays on the clinic for them", async ({ page, request }) => {
    const db = service(request);
    const clinic = await db.insert("clinics", futureClinic("Browser One Player Clinic", 8));
    const stamp = `Playwright one player ${Date.now()}`;
    try {
      await put(db, clinic, ROB_P, "response_needed");
      await put(db, clinic, MARIA_P, "pool");
      await put(db, clinic, KEN_P, "in");
      await put(db, clinic, DANA_P, "canceled");
      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Browser One Player Clinic" });
      await expect(card).toContainText("Rob Delgado", { timeout: 15_000 });
      // Dana's canceled row says when (Tara, 2026-11-27).
      await expect(card.locator("[data-canceled-at]")).toContainText(/^Canceled \w{3}, \w{3} \d{1,2}/);
      const dialog = page.locator("dialog#message");
      // Her name on the roster opens Message on her (Tara, 2026-11-23).
      await card.getByRole("button", { name: "Maria Alvarez", exact: true }).click();
      await expect(dialog).toBeVisible();
      await expect(dialog.getByLabel("To", { exact: true })).toHaveValue("player");
      await expect(dialog.getByLabel("Player", { exact: true })).toHaveValue(MARIA_P);
      await dialog.getByRole("button", { name: "Cancel" }).click();
      await card.getByRole("button", { name: "Message", exact: true }).click();
      await expect(dialog).toBeVisible();
      await dialog.getByLabel("To", { exact: true }).selectOption({ label: "One player" });
      // You're In!, then Waitlist, then Response Needed; nobody canceled.
      const pick = dialog.getByLabel("Player", { exact: true });
      await expect(pick.locator("option")).toHaveText(["Choose a player", "Ken Whitfield", "Maria Alvarez", "Rob Delgado"]);
      await pick.selectOption({ label: "Maria Alvarez" });
      await dialog.getByLabel("Message", { exact: true }).fill(stamp);
      await dialog.getByRole("button", { name: "Send" }).click();
      // Nothing goes until she has read it back (Tara, 2026-11-23).
      await expect(dialog.locator("#message-recap")).toContainText(`To Maria Alvarez:\n\n${stamp}`);
      expect(await db.get(`notifications?body=eq.${encodeURIComponent(stamp)}&select=id`)).toEqual([]);
      await confirmClick(dialog.getByRole("button", { name: "Yes, send" }));
      await expect(dialog).toBeHidden({ timeout: 15_000 });

      const enc = encodeURIComponent(stamp);
      expect(await db.get(`notifications?body=eq.${enc}&select=account_id,entity_type,entity_id`))
        .toEqual([{ account_id: MARIA_ACCT, entity_type: "clinic", entity_id: clinic.id }]);
      const [msg] = await db.get(`clinic_messages?body=eq.${enc}&select=id,clinic_id,audience`);
      expect(msg).toMatchObject({ clinic_id: clinic.id, audience: "player" });
      expect(await db.get(`clinic_message_recipients?message_id=eq.${msg.id}&select=player_id`))
        .toEqual([{ player_id: MARIA_P }]);
    } finally {
      await db.del(`notifications?body=eq.${encodeURIComponent(stamp)}`);
      await cleanup(db, clinic);
    }
  });

  test("the Players tab messages a player who is in no clinic", async ({ page, request }) => {
    const db = service(request);
    const stamp = `Playwright Players tab ${Date.now()}`;
    try {
      await signIn(page, TARA);
      await playersTab(page);
      await page.getByLabel("Search players by name").fill("Gina");
      await expect(page.locator("[data-player-row]", { hasText: "Rob Delgado" })).toHaveCount(0);
      const gina = page.locator("[data-player-row]", { hasText: "Gina Moreau" });
      await gina.getByRole("button", { name: "Message Gina" }).click();
      const dialog = page.locator("dialog#messageplayer");
      await expect(dialog).toBeVisible();
      await expect(dialog).toContainText("To Gina Moreau");
      await expect(dialog.getByRole("group", { name: "Saved" })).toBeVisible();
      await dialog.getByLabel("Message", { exact: true }).fill(stamp);
      await dialog.getByRole("button", { name: "Send" }).click();
      await expect(dialog.locator("#messageplayer-recap")).toContainText(`To Gina Moreau:\n\n${stamp}`);
      // Editing takes it back to Send; the second Send shows it again.
      await dialog.getByLabel("Message", { exact: true }).fill(stamp);
      await expect(dialog.getByRole("button", { name: "Yes, send" })).toHaveCount(0);
      await dialog.getByRole("button", { name: "Send" }).click();
      await confirmClick(dialog.getByRole("button", { name: "Yes, send" }));
      await expect(dialog).toBeHidden({ timeout: 15_000 });
      expect(await db.get(`notifications?body=eq.${encodeURIComponent(stamp)}&select=account_id,type,entity_type,entity_id`))
        .toEqual([{ account_id: GINA_ACCT, type: "clinic_message", entity_type: "player", entity_id: GINA_P }]);
      // A notification only: nothing is kept on any clinic.
      expect(await db.get(`clinic_messages?body=eq.${encodeURIComponent(stamp)}&select=id`)).toEqual([]);
    } finally {
      await db.del(`notifications?body=eq.${encodeURIComponent(stamp)}`);
    }
  });

  // John, 2026-11-30: everyone on the app, or members or non-members only.
  // The server's rule is pinned by tests/sql/message_everyone.sql; this is
  // the button, the recap with its number, and the rows a send writes.
  test("Message everyone reads back who and how many, then tells each member once", async ({ page, request }) => {
    const db = service(request);
    const stamp = `Playwright everyone ${Date.now()}`;
    const enc = encodeURIComponent(stamp);
    try {
      await signIn(page, TARA);
      await page.getByRole("tab", { name: "Players" }).click();
      await page.getByRole("button", { name: "Message everyone" }).click();
      const dialog = page.locator("dialog#messageeveryone");
      await expect(dialog).toBeVisible();
      const to = dialog.getByLabel("To", { exact: true });
      await expect(to).toHaveValue("everyone");
      await expect(to.locator("option")).toHaveText(["Everyone", "Members", "Non-members"]);
      await dialog.getByLabel("Message", { exact: true }).fill(stamp);
      await dialog.getByRole("button", { name: "Send" }).click();
      const recap = dialog.locator("#messageeveryone-recap");
      await expect(recap).toContainText(new RegExp(`To everyone \\(\\d+ people\\):\\n\\n${stamp}`));
      // Another choice takes it back to Send, and the recap follows it.
      await to.selectOption({ label: "Members" });
      await expect(dialog.getByRole("button", { name: "Yes, send" })).toHaveCount(0);
      await expect(recap).toBeHidden();
      // A second click the moment the recap opens is not her confirming it.
      await dialog.locator("#messageeveryone-send").evaluate(async (b) => {
        b.click();
        while (b.dataset.recapped !== "1" || b.disabled) await new Promise((r) => setTimeout(r, 5));
        b.click();
      });
      await expect(recap).toContainText(new RegExp(`To members \\(\\d+ people\\):\\n\\n${stamp}`));
      const shown = Number((await recap.textContent()).match(/\((\d+) people\)/)[1]);
      // Nothing goes until she has read it back.
      expect(await db.get(`notifications?body=eq.${enc}&select=id`)).toEqual([]);
      await confirmClick(dialog.getByRole("button", { name: "Yes, send" }));
      await expect(dialog).toBeHidden({ timeout: 15_000 });

      const rows = await db.get(`notifications?body=eq.${enc}&select=account_id,type,entity_type,entity_id`);
      expect(rows.length).toBe(shown);
      expect(new Set(rows.map(r => r.account_id)).size).toBe(shown);
      // Maria, a seeded member, once, naming her own player; Rob, a
      // non-member, and Tara, the sender, not at all.
      expect(rows.filter(r => r.account_id === MARIA_ACCT))
        .toEqual([{ account_id: MARIA_ACCT, type: "clinic_message", entity_type: "player", entity_id: MARIA_P }]);
      expect(rows.filter(r => r.account_id === ROB_ACCT)).toEqual([]);
      expect(rows.filter(r => r.account_id === "11111111-1111-1111-1111-111111111111")).toEqual([]);
      // A notification only: nothing is kept on any clinic.
      expect(await db.get(`clinic_messages?body=eq.${enc}&select=id`)).toEqual([]);
    } finally {
      await db.del(`notifications?body=eq.${enc}`);
    }
  });

  test("Invite player invites someone not on the Waitlist and marks who is already on the clinic", async ({ page, request }) => {
    const db = service(request);
    const clinic = await db.insert("clinics", futureClinic("Browser Invite Clinic", 8));
    try {
      await put(db, clinic, KEN_P, "in");
      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Browser Invite Clinic" });
      await expect(card).toContainText("Ken Whitfield", { timeout: 15_000 });
      await card.getByRole("button", { name: "Invite player" }).click();
      const dialog = page.locator("dialog#inviteany");
      await expect(dialog).toContainText("They get an invitation to accept or decline.");
      // Ken is In already: marked, and nothing to click.
      await dialog.getByLabel("Search by name").fill("Ken");
      const ken = dialog.locator("[data-invite-row]", { hasText: "Ken Whitfield" });
      await expect(ken).toContainText("Already on this clinic");
      await expect(ken.getByRole("button")).toHaveCount(0);
      // Rob is on nothing: invited.
      await dialog.getByLabel("Search by name").fill("Rob");
      await dialog.getByRole("button", { name: "Invite Rob Delgado" }).click();
      await expect(dialog).toBeHidden({ timeout: 15_000 });
      await expect(card.locator(".row", { hasText: "Rob Delgado" }).getByRole("button", { name: "Cancel invite" }))
        .toBeVisible({ timeout: 15_000 });
      const [rob] = await db.get(`registrations?clinic_id=eq.${clinic.id}&player_id=eq.${ROB_P}&select=id,status,source`);
      expect(rob).toMatchObject({ status: "response_needed", source: "invite" });
      expect(await db.get(`notifications?entity_id=eq.${rob.id}&select=account_id,body`))
        .toEqual([{ account_id: ROB_ACCT, body: `A spot opened in Browser Invite Clinic (${inNewYork(clinic.starts_at)}). Accept or decline.` }]);
      // And now he is marked too.
      await card.getByRole("button", { name: "Invite player" }).click();
      await dialog.getByLabel("Search by name").fill("Rob");
      await expect(dialog.locator("[data-invite-row]", { hasText: "Rob Delgado" })).toContainText("Already on this clinic");
    } finally {
      await cleanup(db, clinic);
    }
  });

  test("a late request on a full clinic goes in on her yes (decision 0072)", async ({ page, request }) => {
    const db = service(request);
    const clinic = await db.insert("clinics", futureClinic("Browser Full Late", 1));
    const asked = [];
    let yes = false;
    page.on("dialog", (d) => { asked.push(d.message()); return yes ? d.accept() : d.dismiss(); });
    const statusOf = async () => (await db.get(`late_requests?clinic_id=eq.${clinic.id}&select=status`))[0].status;
    try {
      await put(db, clinic, KEN_P, "in");
      await db.insert("late_requests", { clinic_id: clinic.id, player_id: ROB_P });
      await signIn(page, TARA);
      const row = page.locator("#late .row", { hasText: "Browser Full Late" });
      const button = row.getByRole("button", { name: "Put them in" });
      await button.click();
      await expect.poll(() => asked).toEqual(["Are you sure you want to add Rob Delgado? Your clinic is full (1/1)."]);
      await expect(button).toBeEnabled({ timeout: 15_000 });
      expect(await statusOf()).toBe("pending");
      yes = true;
      await button.click();
      await expect(row).toHaveCount(0, { timeout: 15_000 });
      expect(await statusOf()).toBe("approved");
      expect(await db.get(`registrations?clinic_id=eq.${clinic.id}&player_id=eq.${ROB_P}&select=status`)).toEqual([{ status: "in" }]);
    } finally {
      await db.del(`late_requests?clinic_id=eq.${clinic.id}`);
      await cleanup(db, clinic);
    }
  });

  test("on a full clinic Move in, Invite player and Add player ask first, and Cancel does nothing", async ({ page, request }) => {
    const db = service(request);
    const clinic = await db.insert("clinics", futureClinic("Browser Full Clinic", 1));
    const asked = [];
    try {
      await put(db, clinic, KEN_P, "in");
      const robReg = await put(db, clinic, ROB_P, "pool");
      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Browser Full Clinic" });
      await expect(card).toContainText("1/1", { timeout: 15_000 });
      const answer = (accept) => page.once("dialog", async (d) => {
        asked.push(d.message());
        await (accept ? d.accept() : d.dismiss());
      });
      const statusOf = async (player) =>
        (await db.get(`registrations?clinic_id=eq.${clinic.id}&player_id=eq.${player}&status=neq.canceled&select=status`))
          .map(r => r.status);

      // The Waitlist's Move in (two days out, so it puts them straight in).
      const rob = card.locator(".row", { hasText: "Rob Delgado" });
      answer(false);
      await rob.getByRole("button", { name: "Move in" }).click();
      await expect.poll(() => asked.length).toBe(1);
      expect(asked[0]).toBe("Are you sure you want to move Rob Delgado in? Your clinic is full (1/1).");
      await page.waitForTimeout(500);
      expect(await statusOf(ROB_P)).toEqual(["pool"]);
      expect(await db.get(`notifications?entity_id=eq.${robReg.id}&select=id`)).toEqual([]);
      await expect(rob.getByRole("button", { name: "Move in" })).toBeEnabled();

      // Invite player.
      await card.getByRole("button", { name: "Invite player" }).click();
      const invite = page.locator("dialog#inviteany");
      await invite.getByLabel("Search by name").fill("Dana");
      answer(false);
      await invite.getByRole("button", { name: "Invite Dana Okonkwo" }).click();
      await expect.poll(() => asked.length).toBe(2);
      expect(asked[1]).toBe("Are you sure you want to invite Dana Okonkwo? Your clinic is full (1/1).");
      await page.waitForTimeout(500);
      expect(await statusOf(DANA_P)).toEqual([]);
      await expect(invite).toBeVisible();
      // Yes this time: she is invited all the same (capacity never blocks her).
      answer(true);
      await invite.getByRole("button", { name: "Invite Dana Okonkwo" }).click();
      await expect(invite).toBeHidden({ timeout: 15_000 });
      expect(asked[2]).toBe("Are you sure you want to invite Dana Okonkwo? Your clinic is full (1/1).");
      expect(await statusOf(DANA_P)).toEqual(["response_needed"]);

      // Add player, which puts them straight in.
      await card.getByRole("button", { name: "Add player" }).click();
      const walkup = page.locator("dialog#walkup");
      await walkup.getByLabel("Search by name").fill("Maria");
      answer(false);
      await walkup.getByRole("button", { name: "Put in clinic" }).first().click();
      await expect.poll(() => asked.length).toBe(4);
      expect(asked[3]).toBe("Are you sure you want to add Maria Alvarez? Your clinic is full (1/1).");
      await page.waitForTimeout(500);
      expect(await statusOf(MARIA_P)).toEqual([]);
      await walkup.getByRole("button", { name: "Close" }).click();

      // Move in, Yes: Rob goes in past the capacity.
      answer(true);
      await rob.getByRole("button", { name: "Move in" }).click();
      await expect(card).toContainText("2/1", { timeout: 15_000 });
      expect(asked[4]).toBe("Are you sure you want to move Rob Delgado in? Your clinic is full (1/1).");
      expect(await statusOf(ROB_P)).toEqual(["in"]);
    } finally {
      await cleanup(db, clinic);
    }
  });
});

// Tara's guests (20261107000003). Her words, 2026-11-07: "If somebody isn't
// in the app, I just want the capability of inputting their name first and
// last. And then I would just take care of the payment". A name on one
// clinic, not a player: it takes a spot, gets a court, is on the court sheet,
// and is removed (removed_at), never deleted.
test.describe("guests", () => {
  const guestClinic = (name, capacity) => ({
    name, audience: "coed", category: "Clinic", description: "browser test",
    starts_at: daysAgo(-2), ends_at: daysAgo(-2, 1),
    member_opens_at: daysAgo(3), public_opens_at: daysAgo(2),
    internal_capacity: capacity, status: "published", duration_minutes: 60,
  });
  const inReg = (db, clinic, player) => db.insert("registrations", { clinic_id: clinic.id, player_id: player, status: "in",
    source: "admin", price_cents_charged: 1800, was_member: true, duration_minutes: 60 });
  const cleanup = async (db, clinic) => {
    const regs = await db.get(`registrations?clinic_id=eq.${clinic.id}&select=id`);
    if (regs.length) await db.del(`notifications?entity_id=in.(${regs.map(r => r.id).join(",")})`);
    await db.del(`clinic_guests?clinic_id=eq.${clinic.id}`);
    await db.del(`registrations?clinic_id=eq.${clinic.id}`);
    await db.del(`clinics?id=eq.${clinic.id}`);
  };

  test("a guest takes a spot, gets a court, is on the court sheet, and is removed but kept", async ({ page, request }) => {
    const db = service(request);
    const clinic = await db.insert("clinics", guestClinic("Browser Guest Clinic", 8));
    try {
      await inReg(db, clinic, KEN_P);
      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Browser Guest Clinic" });
      await expect(card.locator(`[data-taken="${clinic.id}"]`)).toHaveText("1/8", { timeout: 15_000 });

      await card.getByRole("button", { name: "Add guest" }).click();
      const dialog = page.locator("dialog#guest");
      await expect(dialog).toContainText("For someone who isn't in the app. They get no messages and the app never charges them.");
      await dialog.getByLabel("First name").fill("Pat");
      await dialog.getByLabel("Last name").fill("Visitor");
      await dialog.getByRole("button", { name: "Add", exact: true }).click();
      await expect(dialog).toBeHidden({ timeout: 15_000 });

      // In You're In!, after the players, with the tag, and in the count.
      const guest = card.locator("[data-guest-row]", { hasText: "Pat Visitor" });
      await expect(guest).toBeVisible({ timeout: 15_000 });
      await expect(guest.locator(".chip.guest")).toHaveText("Guest");
      await expect(card.locator(`[data-taken="${clinic.id}"]`)).toHaveText("2/8");
      // A court and Remove, and nothing that messages or charges.
      await expect(guest.getByRole("button")).toHaveText(["Remove"]);
      const [row] = await db.get(`clinic_guests?clinic_id=eq.${clinic.id}&select=id,first_name,last_name,court_number,removed_at`);
      expect(row).toMatchObject({ first_name: "Pat", last_name: "Visitor", court_number: null, removed_at: null });

      // The same name twice on one clinic is refused (guest_already_added).
      await card.getByRole("button", { name: "Add guest" }).click();
      await dialog.getByLabel("First name").fill("pat");
      await dialog.getByLabel("Last name").fill("visitor");
      await dialog.getByRole("button", { name: "Add", exact: true }).click();
      await expect(dialog.locator("#guest-msg")).toHaveText("pat visitor is already on this clinic.", { timeout: 15_000 });
      await dialog.getByRole("button", { name: "Cancel" }).click();
      expect(await db.get(`clinic_guests?clinic_id=eq.${clinic.id}&select=id`)).toHaveLength(1);

      await guest.getByLabel("Court").selectOption("3");
      await expect(card.locator("[data-guest-row]", { hasText: "Pat Visitor" }).getByLabel("Court")).toHaveValue("3", { timeout: 15_000 });
      // The select shows 3 the moment it is picked; the save lands after it, so wait for it.
      await expect.poll(async () => (await db.get(`clinic_guests?id=eq.${row.id}&select=court_number`))[0].court_number,
        { timeout: 15_000 }).toBe(3);

      // The court sheet: by court, marked as a guest; Ken has no court yet.
      await page.goto(`/sheet.html?clinic=${clinic.id}`);
      const groups = page.locator("[data-court-group]");
      await expect(groups.locator("h2")).toHaveText(["Court 3", "No court yet"], { timeout: 15_000 });
      await expect(groups.nth(0).locator(".player")).toHaveText(["Pat Visitor (guest)"]);
      await expect(groups.nth(1).locator(".player")).toHaveText(["Ken Whitfield"]);

      // Remove takes two clicks; the row stays, with removed_at.
      await page.goto("/index.html");
      const again = page.locator("#clinics .card", { hasText: "Browser Guest Clinic" });
      const g2 = again.locator("[data-guest-row]", { hasText: "Pat Visitor" });
      await g2.getByRole("button", { name: "Remove" }).click();
      await confirmClick(g2.getByRole("button", { name: "Really remove?" }));
      await expect(again.locator("[data-guest-row]")).toHaveCount(0, { timeout: 15_000 });
      await expect(again.locator(`[data-taken="${clinic.id}"]`)).toHaveText("1/8");
      const [kept] = await db.get(`clinic_guests?id=eq.${row.id}&select=removed_at`);
      expect(kept.removed_at).not.toBeNull();
    } finally {
      await cleanup(db, clinic);
    }
  });

  test("a 1-spot clinic with one guest is full: Add player and Add guest ask first, and Cancel does nothing", async ({ page, request }) => {
    const db = service(request);
    const clinic = await db.insert("clinics", guestClinic("Browser Guest Full Clinic", 1));
    const asked = [];
    try {
      await db.insert("clinic_guests", { clinic_id: clinic.id, first_name: "Pat", last_name: "Visitor" });
      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Browser Guest Full Clinic" });
      await expect(card.locator(`[data-taken="${clinic.id}"]`)).toHaveText("1/1", { timeout: 15_000 });
      const dismiss = () => page.once("dialog", async (d) => { asked.push(d.message()); await d.dismiss(); });

      await card.getByRole("button", { name: "Add player" }).click();
      const walkup = page.locator("dialog#walkup");
      await walkup.getByLabel("Search by name").fill("Ken");
      dismiss();
      await walkup.getByRole("button", { name: "Put in clinic" }).first().click();
      await expect.poll(() => asked.length).toBe(1);
      expect(asked[0]).toBe("Are you sure you want to add Ken Whitfield? Your clinic is full (1/1).");
      await page.waitForTimeout(500);
      expect(await db.get(`registrations?clinic_id=eq.${clinic.id}&select=id`)).toEqual([]);
      await walkup.getByRole("button", { name: "Close" }).click();

      await card.getByRole("button", { name: "Add guest" }).click();
      const dialog = page.locator("dialog#guest");
      await dialog.getByLabel("First name").fill("Sam");
      await dialog.getByLabel("Last name").fill("Other");
      dismiss();
      await dialog.getByRole("button", { name: "Add", exact: true }).click();
      await expect.poll(() => asked.length).toBe(2);
      expect(asked[1]).toBe("Are you sure you want to add Sam Other? Your clinic is full (1/1).");
      await page.waitForTimeout(500);
      await expect(dialog).toBeVisible();
      expect(await db.get(`clinic_guests?clinic_id=eq.${clinic.id}&select=first_name`)).toEqual([{ first_name: "Pat" }]);
    } finally {
      await cleanup(db, clinic);
    }
  });
});

// Decision 0053. Tara, 2026-11-07: "I would just be able to manually change
// the clinic rate ... even though I hardly will ever do that unless it rains"
// and "if I could have the option to charge half, then that means everybody
// would be charged half if it were to rain". Both reprice every registration
// on the clinic that is not Paid and holds no charge.
test.describe("clinic price and rain", () => {
  const rainClinic = (name) => ({
    name, audience: "coed", category: "Clinic", description: "browser test",
    starts_at: daysAgo(-2), ends_at: daysAgo(-2, 1),
    member_opens_at: daysAgo(3), public_opens_at: daysAgo(2),
    internal_capacity: 8, status: "published", duration_minutes: 60,
  });
  const inReg = (db, clinic, player, member, cents, extra = {}) => db.insert("registrations", { clinic_id: clinic.id,
    player_id: player, status: "in", source: "admin", price_cents_charged: cents, was_member: member, duration_minutes: 60, ...extra });

  test("Change price and Charge half reprice everyone not yet paid, and the card says so", async ({ page, request }) => {
    const db = service(request);
    const clinic = await db.insert("clinics", rainClinic("Browser Rain Clinic"));
    const asked = [];
    try {
      const maria = await inReg(db, clinic, MARIA_P, true, 1800);
      const rob = await inReg(db, clinic, ROB_P, false, 2300);
      const ken = await inReg(db, clinic, KEN_P, true, 1800, { paid: true });   // Paid: never repriced
      const dana = await inReg(db, clinic, DANA_P, true, 1800);                  // a no-show, below
      const who = { [maria.id]: "maria", [rob.id]: "rob", [ken.id]: "ken", [dana.id]: "dana" };
      const cents = async () => Object.fromEntries((await db.get(
        `registrations?id=in.(${Object.keys(who).join(",")})&select=id,price_cents_charged`))
        .map(r => [who[r.id], r.price_cents_charged]));
      const answer = (accept) => page.once("dialog", async (d) => { asked.push(d.message()); await (accept ? d.accept() : d.dismiss()); });

      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Browser Rain Clinic" });
      const line = card.locator(`[data-price-line="${clinic.id}"]`);
      await expect(line).toHaveText("$18 member / $23 non-member", { timeout: 15_000 });

      // Change price: prefilled in dollars; nothing above $0 is refused here.
      await card.getByRole("button", { name: "Change price" }).click();
      const dialog = page.locator("dialog#price");
      await expect(dialog).toContainText("Everyone not yet charged pays the new price.");
      await expect(dialog.getByLabel("Member price", { exact: true })).toHaveValue("18");
      await expect(dialog.getByLabel("Non-member price")).toHaveValue("23");
      await dialog.getByLabel("Member price", { exact: true }).fill("0");
      await dialog.getByRole("button", { name: "Save" }).click();
      await expect(dialog).toContainText("Enter a price above $0.");
      await dialog.getByLabel("Member price", { exact: true }).fill("20");
      await dialog.getByLabel("Non-member price").fill("25.00");
      await dialog.getByRole("button", { name: "Save" }).click();
      await expect(dialog).toBeHidden({ timeout: 15_000 });
      await expect(page.locator("#msg")).toHaveText("Saved.");
      await expect(line).toHaveText("$20 member / $25 non-member");
      expect(await cents()).toEqual({ maria: 2000, rob: 2500, ken: 1800, dana: 2000 });

      // Dana didn't come. Half is for those who came: a no-show pays in full.
      await db.patch(`registrations?id=eq.${dana.id}`, { no_show: true });

      // Charge half, asked first.
      answer(true);
      await card.getByRole("button", { name: "Charge half (rain)" }).click();
      await expect(card.locator(`[data-rain-chip="${clinic.id}"]`)).toHaveText("Rain: half price", { timeout: 15_000 });
      expect(asked[0]).toBe("Charge everyone who came half for Browser Rain Clinic? No-shows and late cancels still pay in full.");
      await expect(line).toHaveText("$10 member / $12.50 non-member (half, rain)");
      expect(await cents()).toEqual({ maria: 1000, rob: 1250, ken: 1800, dana: 2000 });

      // The length cannot change while it is half (rain_half_on).
      await card.getByRole("button", { name: "Edit" }).click();
      const edit = page.locator("dialog#edit");
      await expect(edit.getByLabel("Length (minutes)")).toHaveValue("60");
      await edit.getByLabel("Length (minutes)").fill("90");
      await edit.getByRole("button", { name: "Save" }).click();
      await expect(edit.locator("#edit-msg")).toHaveText("Turn off Charge half (rain) before changing the length.", { timeout: 15_000 });
      await edit.getByRole("button", { name: "Cancel" }).click();
      expect((await db.get(`clinics?id=eq.${clinic.id}&select=duration_minutes`))[0].duration_minutes).toBe(60);

      // Back to full price: Cancel leaves it half...
      answer(false);
      await card.getByRole("button", { name: "Back to full price" }).click();
      await expect.poll(() => asked.length).toBe(2);
      expect(asked[1]).toBe("Charge the full price again for Browser Rain Clinic?");
      await page.waitForTimeout(500);
      expect((await db.get(`clinics?id=eq.${clinic.id}&select=rain_half`))[0].rain_half).toBe(true);
      expect(await cents()).toEqual({ maria: 1000, rob: 1250, ken: 1800, dana: 2000 });
      // ...and Yes puts the full price back.
      answer(true);
      await card.getByRole("button", { name: "Back to full price" }).click();
      await expect(card.locator(`[data-rain-chip="${clinic.id}"]`)).toHaveCount(0, { timeout: 15_000 });
      await expect(line).toHaveText("$20 member / $25 non-member");
      await expect(card.getByRole("button", { name: "Charge half (rain)" })).toBeVisible();
      expect(await cents()).toEqual({ maria: 2000, rob: 2500, ken: 1800, dana: 2000 });
    } finally {
      await db.del(`registrations?clinic_id=eq.${clinic.id}`);
      await db.del(`clinics?id=eq.${clinic.id}`);
    }
  });

  test("a rained-out clinic's Charge button asks for half", async ({ page, request }) => {
    const db = service(request);
    const clinic = await db.insert("clinics", pastClinic("Browser Rain Ended Clinic", 1));
    try {
      await db.patch("app_settings?key=eq.payments_enabled", { value: "true" });
      await db.patch("app_settings?key=eq.payments_enabled_at", { value: daysAgo(5) });
      await db.patch(`accounts?id=eq.${MARIA_ACCT}`, { stripe_customer_id: "cus_browser_rain", card_brand: "visa", card_last4: "4242" });
      await inReg(db, clinic, MARIA_P, true, 1800);
      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Browser Rain Ended Clinic" });
      const maria = card.locator(".row", { hasText: "Maria Alvarez" });
      await expect(maria.getByRole("button", { name: "Charge $18" })).toBeVisible({ timeout: 15_000 });
      page.once("dialog", (d) => d.accept());
      await card.getByRole("button", { name: "Charge half (rain)" }).click();
      await expect(maria.getByRole("button", { name: "Charge $9" })).toBeVisible({ timeout: 15_000 });
    } finally {
      const regs = await db.get(`registrations?clinic_id=eq.${clinic.id}&select=id`);
      if (regs.length) await db.del(`payments?registration_id=in.(${regs.map(r => r.id).join(",")})`);
      await db.del(`registrations?clinic_id=eq.${clinic.id}`);
      await db.del(`clinics?id=eq.${clinic.id}`);
      await db.patch(`accounts?id=eq.${MARIA_ACCT}`, { stripe_customer_id: null, card_brand: null, card_last4: null });
      await db.patch("app_settings?key=eq.payments_enabled_at", { value: "" });
      await db.patch("app_settings?key=eq.payments_enabled", { value: "false" });
    }
  });
});

// Sign-ups (Tara, 2026-11-08): everyone who has an account, newest first,
// read only. Staff are left off; a search narrows the list and the CSV.
test.describe("sign-ups", () => {
  test("Tara sees every account with its contact details, searches it, and downloads it", async ({ page }) => {
    await signIn(page, TARA);
    await page.getByRole("tab", { name: "Sign-ups" }).click();
    await expect(page.getByRole("heading", { name: "Sign-ups" })).toBeVisible();
    const maria = page.locator("[data-signup]", { hasText: "Maria Alvarez" });
    await expect(maria).toContainText("maria@fxe.test");
    await expect(maria).toContainText("704-555-0101");
    await expect(page.locator("#su-count")).toContainText(/\d+ accounts, \d+ players, \d+ new in the last 7 days/);
    // Her own account is staff, not a sign-up.
    await expect(page.locator("[data-signup]", { hasText: "tara@fxe.test" })).toHaveCount(0);
    // The pro is a sign-up, marked as a pro.
    await expect(page.locator("[data-signup]", { hasText: "pro@fxe.test" })).toContainText("Pro");
    const all = await page.locator("[data-signup]").count();
    expect(all).toBeGreaterThanOrEqual(9);

    await page.getByLabel("Search sign-ups").fill("0103");
    await expect(page.locator("[data-signup]")).toHaveCount(1);
    await expect(page.locator("[data-signup]")).toContainText("Rob Delgado");

    const [download] = await Promise.all([
      page.waitForEvent("download"),
      page.getByRole("button", { name: "Download CSV" }).click(),
    ]);
    const csv = await (await download.createReadStream()).toArray().then(b => Buffer.concat(b).toString("utf8"));
    const lines = csv.trim().split("\r\n");
    expect(lines[0]).toBe('"First name","Last name","Players","Email","Phone","Signed up","Member","Waiver"');
    expect(lines).toHaveLength(2);
    expect(lines[1]).toContain('"rob@fxe.test"');

    await page.getByLabel("Search sign-ups").fill("");
    await expect(page.locator("[data-signup]")).toHaveCount(all);
  });
});

// Tara, 2026-11-08: "Would be nice to have 'completed' next to clinics that
// have been completed". A clinic that ended a minute ago says so; one still
// ahead does not.
test.describe("completed clinics", () => {
  test("a clinic that has ended says Completed and an upcoming one does not", async ({ page, request }) => {
    const db = service(request);
    const minutesAgo = (m) => new Date(Date.now() - m * 60_000).toISOString();
    const clinic = await db.insert("clinics", { ...pastClinic("Browser Completed Clinic", 1),
      starts_at: minutesAgo(61), ends_at: minutesAgo(1) });
    try {
      await signIn(page, TARA);
      // Earlier today, or yesterday after midnight: behind Show earlier.
      await page.getByLabel("Show earlier").check();
      const card = page.locator(`#clinic-${clinic.id}`);
      await expect(card.locator(`[data-completed="${clinic.id}"]`)).toHaveText("Completed");
      const ahead = page.locator("#clinics .card", { hasText: "Thursday Morning Cardio" });
      await expect(ahead).toBeVisible();
      await expect(ahead.locator("[data-completed]")).toHaveCount(0);
    } finally {
      await db.del(`clinics?id=eq.${clinic.id}`);
    }
  });
});

// Decision 0054, Tara's updated list (2026-11-09). Item 10: "I would type
// amount: for example 1.5 hour clinic is $28 for non. If we get 45 mins I
// would charge $14". Item 8: "a place in every 105 on the app for me to make
// 2-3 rounds of 105", "pick from roster". Players never see rounds.
test.describe("one player's price and the 105 rounds", () => {
  const clinicRow = (name, category) => ({
    name, audience: "coed", category, description: "browser test",
    starts_at: daysAgo(-2), ends_at: daysAgo(-2, 1),
    member_opens_at: daysAgo(3), public_opens_at: daysAgo(2),
    internal_capacity: 8, status: "published", duration_minutes: 60,
    member_price_cents: 1800, nonmember_price_cents: 2800,
  });
  const inReg = (db, clinic, player, member, cents) => db.insert("registrations", { clinic_id: clinic.id,
    player_id: player, status: "in", source: "admin", price_cents_charged: cents, was_member: member, duration_minutes: 60 });
  const cleanup = async (db, clinic) => {
    const regs = await db.get(`registrations?clinic_id=eq.${clinic.id}&select=id`);
    if (regs.length) await db.del(`notifications?entity_id=in.(${regs.map(r => r.id).join(",")})`);
    await db.del(`clinic_round_spots?clinic_id=eq.${clinic.id}`);
    await db.del(`clinic_guests?clinic_id=eq.${clinic.id}`);
    await db.del(`registrations?clinic_id=eq.${clinic.id}`);
    await db.del(`clinics?id=eq.${clinic.id}`);
  };

  test("Set price: one person pays her amount, kept through a clinic price change, and put back", async ({ page, request }) => {
    const db = service(request);
    const clinic = await db.insert("clinics", clinicRow("Browser One Price Clinic", "Clinic"));
    try {
      const rob = await inReg(db, clinic, ROB_P, false, 2800);
      const maria = await inReg(db, clinic, MARIA_P, true, 1800);
      const cents = async (id) => (await db.get(`registrations?id=eq.${id}&select=price_cents_charged,price_set_by_admin`))[0];

      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Browser One Price Clinic" });
      const robRow = card.locator(".row", { hasText: "Rob Delgado" });
      await robRow.getByRole("button", { name: "Set price" }).click({ timeout: 15_000 });
      const dialog = page.locator("dialog#regprice");
      await expect(dialog.locator("#rp-title")).toHaveText("Price for Rob Delgado");
      await expect(page.locator("#regprice-reset")).toBeHidden();
      await dialog.getByLabel("Amount").fill("0");
      await dialog.getByRole("button", { name: "Save" }).click();
      await expect(dialog).toContainText("Enter a price above $0.");
      await dialog.getByLabel("Amount").fill("14");
      await dialog.getByRole("button", { name: "Save" }).click();
      await expect(dialog).toBeHidden({ timeout: 15_000 });
      await expect(card.locator(`[data-price-set="${rob.id}"]`)).toHaveText("Price set: $14", { timeout: 15_000 });
      expect(await cents(rob.id)).toEqual({ price_cents_charged: 1400, price_set_by_admin: true });

      // A new clinic rate moves Maria, not Rob.
      await card.getByRole("button", { name: "Change price" }).click();
      const price = page.locator("dialog#price");
      await price.getByLabel("Member price", { exact: true }).fill("20");
      await price.getByLabel("Non-member price").fill("30");
      await price.getByRole("button", { name: "Save" }).click();
      await expect(price).toBeHidden({ timeout: 15_000 });
      await expect.poll(async () => (await cents(maria.id)).price_cents_charged).toBe(2000);
      expect((await cents(rob.id)).price_cents_charged).toBe(1400);

      // Put back: the clinic's non-member price now.
      await card.locator(".row", { hasText: "Rob Delgado" }).getByRole("button", { name: "Set price" }).click();
      await expect(dialog.getByLabel("Amount")).toHaveValue("14");
      await page.locator("#regprice-reset").click();
      await expect(dialog).toBeHidden({ timeout: 15_000 });
      await expect(card.locator(`[data-price-set="${rob.id}"]`)).toHaveCount(0, { timeout: 15_000 });
      expect(await cents(rob.id)).toEqual({ price_cents_charged: 3000, price_set_by_admin: false });
    } finally {
      await cleanup(db, clinic);
    }
  });

  test("Rounds: only on a 105, picked from You're In! and guests, one place per round", async ({ page, request }) => {
    const db = service(request);
    const c105 = await db.insert("clinics", clinicRow("Browser Coed 105", "105"));
    const plain = await db.insert("clinics", clinicRow("Browser Plain Clinic", "Clinic"));
    try {
      const ken = await inReg(db, c105, KEN_P, true, 1800);
      const maria = await inReg(db, c105, MARIA_P, true, 1800);
      const guest = await db.insert("clinic_guests", { clinic_id: c105.id, first_name: "Pat", last_name: "Visitor" });

      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Browser Coed 105" });
      await expect(card.getByRole("button", { name: "Rounds" })).toBeVisible({ timeout: 15_000 });
      await expect(page.locator("#clinics .card", { hasText: "Browser Plain Clinic" }).getByRole("button", { name: "Rounds" })).toHaveCount(0);

      await card.getByRole("button", { name: "Rounds" }).click();
      const dialog = page.locator("dialog#rounds");
      await expect(dialog.locator("#rd-title")).toHaveText("Rounds: Browser Coed 105");
      const spot = (court, side, n) => dialog.getByLabel(`Court ${court}, side ${side}, spot ${n}`);
      await spot(1, 1, 1).selectOption({ label: "Ken Whitfield" });
      await spot(1, 2, 1).selectOption({ label: "Pat Visitor (guest)" });
      // Picked again on court 2: moved there, not doubled.
      await spot(2, 1, 1).selectOption({ label: "Ken Whitfield" });
      await expect(spot(1, 1, 1)).toHaveValue("");
      await spot(1, 1, 2).selectOption({ label: "Maria Alvarez" });
      await dialog.getByRole("button", { name: "Save" }).click();
      await expect(dialog).toBeHidden({ timeout: 15_000 });

      const rows = await db.get(`clinic_round_spots?clinic_id=eq.${c105.id}&select=round_number,court_number,side,slot,registration_id,guest_id&order=court_number,side,slot`);
      expect(rows).toEqual([
        { round_number: 1, court_number: 1, side: 1, slot: 2, registration_id: maria.id, guest_id: null },
        { round_number: 1, court_number: 1, side: 2, slot: 1, registration_id: null, guest_id: guest.id },
        { round_number: 1, court_number: 2, side: 1, slot: 1, registration_id: ken.id, guest_id: null },
      ]);

      // Opened again: what she saved, and Maria, who has since left, named.
      await db.patch(`registrations?id=eq.${maria.id}`, { status: "canceled", canceled_at: new Date().toISOString() });
      await page.reload();
      await card.getByRole("button", { name: "Rounds" }).click({ timeout: 15_000 });
      await expect(spot(2, 1, 1)).toHaveValue(ken.id);
      await expect(spot(1, 1, 2)).toHaveValue("");
      await expect(dialog).toContainText("Maria Alvarez left the clinic.");
    } finally {
      await cleanup(db, c105);
      await cleanup(db, plain);
    }
  });
});

// Decision 0062. Tara, 2026-11-23: "private events/clinics and allow me to
// privately invite people to that clinic for payment". The switch on the
// card, the chip beside the name, and what a member who is not on it sees
// (the database decides that; tests/sql/private_clinics.sql pins the rest).
test.describe("private clinics", () => {
  test("the Private switch hides the clinic from members not on it, and the card says so", async ({ page, request }) => {
    const db = service(request);
    const env = stackEnv();
    const clinic = await db.insert("clinics", {
      name: "Browser Private Event", audience: "coed", category: "Clinic", description: "browser test",
      starts_at: daysAgo(-2), ends_at: daysAgo(-2, 1),
      member_opens_at: daysAgo(3), public_opens_at: daysAgo(2),
      internal_capacity: 8, status: "published", duration_minutes: 60,
    });
    // What Ken, a member who is not on it, is listed.
    const ken = await (await request.post(`${env.API_URL}/auth/v1/token?grant_type=password`,
      { headers: { apikey: env.ANON_KEY }, data: { email: "ken@fxe.test", password: "password" } })).json();
    const kenSees = async () => (await (await request.get(`${env.API_URL}/rest/v1/clinics_public?id=eq.${clinic.id}&select=id`,
      { headers: { apikey: env.ANON_KEY, Authorization: `Bearer ${ken.access_token}` } })).json()).length;
    try {
      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Browser Private Event" });
      const chip = card.locator(`[data-private-chip="${clinic.id}"]`);
      const box = card.getByLabel("Private: only people you invite or add see it");
      await expect(box).not.toBeChecked({ timeout: 15_000 });
      await expect(chip).toHaveCount(0);
      expect(await kenSees()).toBe(1);

      await box.check();
      await expect(chip).toHaveText("Private", { timeout: 15_000 });
      await expect(box).toBeChecked();
      expect((await db.get(`clinics?id=eq.${clinic.id}&select=is_private`))[0].is_private).toBe(true);
      expect(await kenSees()).toBe(0);
      // Switching tells nobody.
      expect(await db.get(`notifications?entity_id=eq.${clinic.id}&select=id`)).toEqual([]);

      // Still there after a reload: the page reads it from the server.
      await page.reload();
      await expect(chip).toHaveText("Private", { timeout: 15_000 });

      await box.uncheck();
      await expect(chip).toHaveCount(0, { timeout: 15_000 });
      expect((await db.get(`clinics?id=eq.${clinic.id}&select=is_private`))[0].is_private).toBe(false);
      expect(await kenSees()).toBe(1);
    } finally {
      await db.del(`clinics?id=eq.${clinic.id}`);
    }
  });
});

// Launch checklist J8 (decision 0063 §5): Tara posts an Elite day from the
// New clinic form. Audience Juniors asks for the program; without one nothing
// is saved; with one the clinic is a juniors clinic tied to it and its card
// names the program.
test.describe("Elite days", () => {
  test("Juniors asks for a program, and the saved clinic is tied to it", async ({ page, request }) => {
    const db = service(request);
    const name = `Browser Elite Day ${Date.now()}`;
    const day = new Intl.DateTimeFormat("en-CA", { timeZone: "America/New_York" })
      .format(new Date(Date.now() + 9 * 86_400_000));
    const elite = (await db.get(`junior_programs?name=eq.Elite&select=id`))[0].id;
    try {
      await signIn(page, TARA);
      await page.getByRole("button", { name: "New clinic" }).click();
      await expect(page.locator("#program-row")).toBeHidden();
      await page.locator("#f-name").fill(name);
      await page.locator("#f-audience").selectOption("juniors");
      await expect(page.locator("#f-program")).toBeVisible();
      await expect(page.locator("#save-template-row")).toBeHidden();
      await page.locator("#f-starts").fill(`${day}T16:00`);
      await page.locator("#f-duration").fill("90");
      await page.locator("#f-capacity").fill("12");

      await page.locator("#edit-save").click();
      await expect(page.locator("#edit-msg")).toHaveText("Choose a program.");
      expect(await db.get(`clinics?name=eq.${encodeURIComponent(name)}&select=id`)).toEqual([]);

      await page.locator("#f-program").selectOption({ label: "Elite" });
      await page.locator("#edit-save").click();
      await expect(page.locator("dialog#edit")).toBeHidden({ timeout: 15_000 });
      const [row] = await db.get(`clinics?name=eq.${encodeURIComponent(name)}&select=id,audience,junior_program_id,internal_capacity`);
      expect(row.audience).toBe("juniors");
      expect(row.junior_program_id).toBe(elite);
      expect(row.internal_capacity).toBe(12);
      await expect(page.locator(`[data-program-chip="${row.id}"]`)).toHaveText("Elite", { timeout: 15_000 });

      // Editing keeps the program chosen; switching to Coed unties it.
      await page.locator(`[data-edit="${row.id}"]`).click();
      await expect(page.locator("#f-program")).toHaveValue(elite);
      await page.locator("#f-audience").selectOption("coed");
      await page.locator("#edit-save").click();
      await expect(page.locator("dialog#edit")).toBeHidden({ timeout: 15_000 });
      const [after] = await db.get(`clinics?id=eq.${row.id}&select=audience,junior_program_id`);
      expect(after).toEqual({ audience: "coed", junior_program_id: null });
      await expect(page.locator(`[data-program-chip="${row.id}"]`)).toHaveCount(0, { timeout: 15_000 });
    } finally {
      await db.del(`clinics?name=eq.${encodeURIComponent(name)}`);
    }
  });

  // John, 2026-12-10: a New Elite day button on the Juniors tab, the same
  // form with Juniors and Elite already chosen.
  test("New Elite day on the Juniors tab opens the form with Juniors and Elite chosen, and saves an Elite day", async ({ page, request }) => {
    const db = service(request);
    const name = `Browser Elite Button ${Date.now()}`;
    const day = new Intl.DateTimeFormat("en-CA", { timeZone: "America/New_York" })
      .format(new Date(Date.now() + 9 * 86_400_000));
    const elite = (await db.get(`junior_programs?name=eq.Elite&select=id`))[0].id;
    try {
      await signIn(page, TARA);
      await page.getByRole("tab", { name: "Juniors" }).click();
      await page.getByRole("button", { name: "New Elite day" }).click();
      await expect(page.locator("#edit-title")).toHaveText("New Elite day");
      await expect(page.locator("#f-audience")).toHaveValue("juniors");
      await expect(page.locator("#f-program")).toHaveValue(elite);
      await page.locator("#f-name").fill(name);
      await page.locator("#f-starts").fill(`${day}T16:00`);
      await page.locator("#edit-save").click();
      await expect(page.locator("dialog#edit")).toBeHidden({ timeout: 15_000 });
      const [row] = await db.get(`clinics?name=eq.${encodeURIComponent(name)}&select=audience,junior_program_id`);
      expect(row).toEqual({ audience: "juniors", junior_program_id: elite });
      // New clinic on This week is still a plain new clinic.
      await page.getByRole("tab", { name: "This week" }).click();
      await page.getByRole("button", { name: "New clinic" }).click();
      await expect(page.locator("#edit-title")).toHaveText("New clinic");
      await expect(page.locator("#f-program")).toHaveValue("");
    } finally {
      await db.del(`clinics?name=eq.${encodeURIComponent(name)}`);
    }
  });
});

// Audit C1, 2026-12-21: every "click twice" guard on this page fired on a
// double-click, because a double-click is two clicks about 100 ms apart and
// the second found the button already armed. Cancel clinic tells every
// player; Refund sends money back through Stripe. The rule: the confirming
// click counts only as a click of its own (not event.detail > 1, and not
// within 600 ms of the arming click). Each test double-clicks, reads the
// network and the database for "nothing happened", then confirms with a
// separate click, which must still work.
test.describe("a double-click only arms a two-click button", () => {
  const soonClinic = (name) => ({
    name, audience: "coed", category: "Clinic", description: "browser test",
    starts_at: daysAgo(-2), ends_at: daysAgo(-2, 1),
    member_opens_at: daysAgo(3), public_opens_at: daysAgo(2),
    internal_capacity: 8, status: "published", duration_minutes: 60,
  });
  const putIn = (db, clinic, player, status = "in") => db.insert("registrations", {
    clinic_id: clinic.id, player_id: player, status, source: "self", price_cents_charged: 1800, was_member: true,
    duration_minutes: 60 });
  // Calls the page makes to one RPC, counted from the network: a write that
  // a slow runner has not landed yet still shows up here.
  const rpcCalls = (page, fn) => {
    const seen = { n: 0 };
    page.on("request", (r) => { if (r.url().includes(`/rest/v1/rpc/${fn}`)) seen.n++; });
    return seen;
  };
  const cleanup = async (db, clinic) => {
    const regs = await db.get(`registrations?clinic_id=eq.${clinic.id}&select=id`);
    if (regs.length) {
      const ids = regs.map(r => r.id).join(",");
      await db.del(`notifications?entity_id=in.(${ids})`);
      await db.del(`payments?registration_id=in.(${ids})`);
    }
    await db.del(`notifications?entity_id=eq.${clinic.id}`);
    await db.del(`registrations?clinic_id=eq.${clinic.id}`);
    await db.del(`clinics?id=eq.${clinic.id}`);   // its messages go with it
  };

  test("Cancel clinic", async ({ page, request }) => {
    const db = service(request);
    const clinic = await db.insert("clinics", soonClinic("Browser Double Cancel Clinic"));
    try {
      await putIn(db, clinic, KEN_P);
      const calls = rpcCalls(page, "cancel_clinic");
      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Browser Double Cancel Clinic" });
      await card.getByRole("button", { name: "Cancel clinic" }).dblclick();
      await expect(card.getByRole("button", { name: /Really cancel/ })).toBeVisible();
      // Deliberate: past the 600 ms in which a stray second click is ignored,
      // so the database below has had time to show a cancel if one was sent.
      await page.waitForTimeout(700);
      expect(calls.n).toBe(0);
      expect((await db.get(`clinics?id=eq.${clinic.id}&select=status`))[0].status).toBe("published");
      await card.getByRole("button", { name: /Really cancel/ }).click();
      await expect.poll(async () => (await db.get(`clinics?id=eq.${clinic.id}&select=status`))[0].status,
        { timeout: 15_000 }).toBe("canceled");
      expect(calls.n).toBe(1);
    } finally {
      await cleanup(db, clinic);
    }
  });

  test("Remove", async ({ page, request }) => {
    const db = service(request);
    const clinic = await db.insert("clinics", soonClinic("Browser Double Remove Clinic"));
    try {
      const reg = await putIn(db, clinic, ROB_P, "pool");
      const calls = rpcCalls(page, "cancel_registration");
      await signIn(page, TARA);
      const rob = page.locator("#clinics .card", { hasText: "Browser Double Remove Clinic" }).locator(".row", { hasText: "Rob Delgado" });
      await rob.getByRole("button", { name: "Remove" }).dblclick();
      await expect(rob.getByRole("button", { name: "Really remove?" })).toBeVisible();
      await page.waitForTimeout(700);   // deliberate, as in Cancel clinic
      expect(calls.n).toBe(0);
      expect((await db.get(`registrations?id=eq.${reg.id}&select=status`))[0].status).toBe("pool");
      await rob.getByRole("button", { name: "Really remove?" }).click();
      await expect.poll(async () => (await db.get(`registrations?id=eq.${reg.id}&select=status`))[0].status,
        { timeout: 15_000 }).toBe("canceled");
    } finally {
      await cleanup(db, clinic);
    }
  });

  test("the clinic Message's Send recap", async ({ page, request }) => {
    const db = service(request);
    const clinic = await db.insert("clinics", soonClinic("Browser Double Message Clinic"));
    const stamp = `Playwright double send ${Date.now()}`;
    try {
      await putIn(db, clinic, KEN_P);
      const calls = rpcCalls(page, "send_clinic_message");
      await signIn(page, TARA);
      const card = page.locator("#clinics .card", { hasText: "Browser Double Message Clinic" });
      await expect(card).toContainText("Ken Whitfield", { timeout: 15_000 });
      await card.getByRole("button", { name: "Message", exact: true }).click();
      const dialog = page.locator("dialog#message");
      await expect(dialog).toBeVisible();
      await dialog.getByLabel("Message", { exact: true }).fill(stamp);
      // Two clicks on the button itself, not dblclick(): the recap opens above
      // Send and moves it, so a mouse's second click lands beside the button and
      // this test passed on the unguarded page (CI, 2026-12-21).
      await dialog.locator("#message-send").evaluate((b) => { b.click(); b.click(); });
      await expect(dialog.locator("#message-recap")).toContainText(stamp);
      await expect(dialog.getByRole("button", { name: "Yes, send" })).toBeVisible();
      await page.waitForTimeout(700);   // deliberate, as in Cancel clinic
      expect(calls.n).toBe(0);
      expect(await db.get(`clinic_messages?clinic_id=eq.${clinic.id}&select=id`)).toEqual([]);
      await dialog.getByRole("button", { name: "Yes, send" }).click();
      await expect(dialog).toBeHidden({ timeout: 15_000 });
      expect(await db.get(`clinic_messages?clinic_id=eq.${clinic.id}&select=body`)).toEqual([{ body: stamp }]);
    } finally {
      await cleanup(db, clinic);
    }
  });

  // Refund needs payments on and a paid charge on the ledger, as the
  // "refunded charge" test above sets up. CI runs no edge runtime, and a
  // local one could reach Stripe, so stripe-charge is answered here: the
  // refund row is queued, and Stripe "cannot be reached".
  const refundable = async (db, page, name) => {
    await db.patch("app_settings?key=eq.payments_enabled", { value: "true" });
    await db.patch("app_settings?key=eq.payments_enabled_at", { value: daysAgo(5) });
    const clinic = await db.insert("clinics", pastClinic(name, 2));
    const reg = await putIn(db, clinic, KEN_P);
    const paid = await db.insert("payments", { registration_id: reg.id, account_id: KEN_ACCT, kind: "clinic_fee", amount_cents: 1800, status: "succeeded" });
    await page.route("**/functions/v1/stripe-charge", (route) => route.fulfill({
      status: 500, contentType: "application/json", body: "{}" }));
    return { clinic, paid };
  };
  const paymentsOff = async (db) => {
    await db.patch("app_settings?key=eq.payments_enabled", { value: "false" });
    await db.patch("app_settings?key=eq.payments_enabled_at", { value: "" });
  };

  test("Refund", async ({ page, request }) => {
    const db = service(request);
    const { clinic, paid } = await refundable(db, page, "Browser Double Refund Clinic");
    try {
      const calls = rpcCalls(page, "admin_refund_payment");
      await signIn(page, TARA);
      await page.getByRole("tab", { name: "Money" }).click();
      const refund = page.locator(`#ledger [data-refund="${paid.id}"]`);
      await expect(refund).toHaveText("Refund", { timeout: 15_000 });
      await refund.dblclick();
      await expect(refund).toHaveText("Really refund?");
      await page.waitForTimeout(700);   // deliberate, as in Cancel clinic
      expect(calls.n).toBe(0);
      expect(await db.get(`payments?refunds_payment_id=eq.${paid.id}&select=id`)).toEqual([]);
      await refund.click();
      await expect.poll(async () => (await db.get(`payments?refunds_payment_id=eq.${paid.id}&select=kind`)).length,
        { timeout: 15_000 }).toBe(1);
      expect(calls.n).toBe(1);
    } finally {
      await cleanup(db, clinic);
      await paymentsOff(db);
    }
  });

  // Audit C5, 2026-12-21: a refund queued while Stripe cannot be reached left
  // the Money tab unreloaded, still showing Paid with a live Refund button.
  // Charge already reloads whatever happened and then says the problem.
  test("a refund Stripe cannot be reached for still reloads the ledger, then says so", async ({ page, request }) => {
    const db = service(request);
    const { clinic, paid } = await refundable(db, page, "Browser Unreached Refund Clinic");
    try {
      await signIn(page, TARA);
      await page.getByRole("tab", { name: "Money" }).click();
      const refund = page.locator(`#ledger [data-refund="${paid.id}"]`);
      await expect(refund).toHaveText("Refund", { timeout: 15_000 });
      await refund.click();
      await confirmClick(page.locator(`#ledger [data-refund="${paid.id}"]`, { hasText: "Really refund?" }));
      await expect.poll(async () => (await db.get(`payments?refunds_payment_id=eq.${paid.id}&select=status`)).map(r => r.status),
        { timeout: 15_000 }).toEqual(["pending"]);
      // The refund is under way, so the charge offers no second Refund...
      await expect(page.locator(`#ledger [data-refund="${paid.id}"]`)).toHaveCount(0, { timeout: 15_000 });
      // ...and the reason is said after the reload, not wiped by it.
      await expect(page.locator("#msg")).toHaveText("Couldn't reach Stripe. Try again.");
    } finally {
      await cleanup(db, clinic);
      await paymentsOff(db);
    }
  });
});
