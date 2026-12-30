#!/bin/bash
# extract-copy-selftest.sh: scripts/extract-copy.py on made-up Swift and web
# files. Each "in" line is a shape of user-visible sentence the copy gate
# must see; each "out" line is a string that is not copy and must stay out of
# docs/copy-approved.txt (2026-12-21, structure review finding P11).
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/FXETennis/Views" "$T/FXETennis/Models" "$T/web" "$T/clubs/fxe"
cp "$REPO/clubs/fxe/club.json" "$T/clubs/fxe/"

cat > "$T/FXETennis/Views/Fixture.swift" <<'SWIFT'
struct Fixture {
    func a() -> String { return "Couldn't load guests." }
    func b() { guestsLine = "Keep the message under 500 characters." }
    func c() { authError = failure.line ?? "Your profile didn't save." }
    func d() -> String { ok ? "Charged 1 card." : "Charged \(paid) cards." }
    func e() { section("Today", today, empty: "No clinics today.") }
    func f() { note = "Reminder sent to \(model.count(of: x))." }
    func g() { if text.contains("name_too_long") { return "That name is too long." } }
    func h() { try await supabase.rpc("admin_send_message") }
    func i() { Image(systemName: "checkmark.circle") }
    func j() { x.accessibilityIdentifier("clinic.primaryAction") }
    func k() { NSLog("APNs registration failed: %@", error) }
    func l() { let zone = "America/New_York"; let fmt = "EEEE, MMM d" }
    func m() -> String { return "Waitlist" }
    func n() { x.confirmationDialog("Remove \(child.firstName) from your account?", isPresented: $p) {} }
    func o() {
        let confirm = title == "Cancel Registration"
            ? "Yes, cancel my spot" : "Yes, leave the pool"
    }
    func p() { Text(busy ? "Moving \(entry.name) in" : "Move In") }
    var r: some View { Toggle("Show canceled", isOn: $shown) }
    func q() { Image(systemName: open ? "chevron.up" : "chevron.down") }
    static func registerQuestion(_ child: String) -> String { "Register \(child) for this class?" }
    func s() { Text("Ask \(Club.coach) about the courts.") }
    func t() { Text("FROM \(Club.coach.uppercased())") }
    // return "Commented out."
}
SWIFT

cat > "$T/FXETennis/Models/NotificationCopy.swift" <<'SWIFT'
enum FXENotification {
    var trigger: String {
        switch self {
        case .a: return "Tara invites a player (invite_from_pool)."
        }
    }
    var body: String {
        switch self {
        case .a: return "Awesome! Your spot is confirmed."
        }
    }
    static func catalogueSamples() -> [FXENotification] {
        [.clinicMessage(body: "Courts are wet. We start late.")]
    }
}
SWIFT

cat > "$T/web/fixture.js" <<'JS'
function a(ok, n) {
  note.textContent = ok ? "Copied." : "Couldn't copy.";
  if (!confirm('Refund?')) return;
  toast(`Reminder sent to ${n}.`);
  if (msg.includes('name_too_long')) return 'That note is too long.';
  return `<p>Only ${CLUB.coach} reads this page.</p>`;
  if (n) return `Message ${CLUB.coach} for a private lesson`;
  console.log('loaded');
  fetch('/rest/v1/clinics');
}
JS

OUT="$T/out.txt"
( cd "$T" && python3 "$REPO/scripts/extract-copy.py" ) > "$OUT" || { echo "MISS  extractor crashed"; exit 1; }

FAIL=0
expect_in()  { if grep -qxF -- "$2" "$OUT"; then echo "ok    $1"; else echo "MISS  $1: not captured: $2"; FAIL=1; fi; }
expect_out() { if grep -qF -- "$2" "$OUT"; then echo "MISS  $1: captured but is not copy: $2"; FAIL=1; else echo "ok    $1"; fi; }

mkdir -p "$T/glued/FXETennis" "$T/glued/clubs"; cp -R "$T/clubs/fxe" "$T/glued/clubs/"
echo 'let x = Text(Club.coach + " will call you tonight.")' > "$T/glued/FXETennis/G.swift"
if ( cd "$T/glued" && python3 "$REPO/scripts/extract-copy.py" ) >/dev/null 2>&1; then echo "MISS  a_glued_name_is_refused"; FAIL=1; else echo "ok    a_glued_name_is_refused"; fi
expect_in  the_coach_reads_as_the_name      "Ask Tara about the courts."
expect_in  the_coach_in_capitals            "FROM TARA"
expect_in  the_coach_with_no_full_stop      "Message Tara for a private lesson"
expect_in  the_coach_on_the_website         "Only Tara reads this page."
expect_in  swift_returned_sentence          "Couldn't load guests."
# 2026-12-27: a one-line function with no "return" was invisible to the gate.
expect_in  swift_one_line_function          'Register \(child) for this class?'
expect_in  swift_assigned_to_a_line         "Keep the message under 500 characters."
expect_in  swift_fallback_after_qq          "Your profile didn't save."
expect_in  swift_ternary_true_side          "Charged 1 card."
expect_in  swift_ternary_false_interpolated 'Charged \(paid) cards.'
expect_in  swift_labelled_argument          "No clinics today."
expect_in  swift_interpolation_with_call    'Reminder sent to \(model.count(of: x)).'
expect_in  swift_refusal_line               "That name is too long."
expect_in  swift_first_argument             'Remove \(child.firstName) from your account?'
expect_in  swift_notification_body          "Awesome! Your spot is confirmed."
expect_in  swift_ternary_label_true_side    "Yes, cancel my spot"
expect_in  swift_ternary_label_false_side   "Yes, leave the pool"
expect_in  swift_ternary_label_interpolated 'Moving \(entry.name) in'
expect_in  swift_ternary_label_beside_it    "Move In"
expect_in  swift_toggle_label               "Show canceled"
expect_out swift_ternary_symbol_name        "chevron."
expect_out swift_error_code                 "name_too_long"
expect_out swift_rpc_name                   "admin_send_message"
expect_out swift_sf_symbol                  "checkmark.circle"
expect_out swift_accessibility_identifier   "clinic.primaryAction"
expect_out swift_log_format                 "APNs registration failed"
expect_out swift_time_zone                  "America/New_York"
expect_out swift_date_format                "EEEE, MMM d"
expect_out swift_label_without_end_mark     "Waitlist"
expect_out swift_comment                    "Commented out."
expect_out swift_notification_trigger_doc   "invite_from_pool"
expect_out swift_test_sample                "Courts are wet."
expect_in  web_ternary_true_side            "Copied."
expect_in  web_ternary_false_side           "Couldn't copy."
expect_in  web_short_confirm                "Refund?"
expect_in  web_template_literal             'Reminder sent to ${n}.'
expect_in  web_returned_refusal             "That note is too long."
expect_out web_error_code                   "name_too_long"
expect_out web_log_line                     "loaded"
expect_out web_rest_path                    "/rest/v1/clinics"
exit $FAIL
