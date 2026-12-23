//
//  WaiverView.swift
//  FXETennis
//
//  Tara's Adult Tennis Participation Waiver and Release (decision 0013 §4),
//  signed electronically the way her document's last page specifies: a
//  required checkbox with her sentence, the participant's full legal name
//  typed as the signature, the email taken from the signed-in account, the
//  time recorded by the server, and the version stored with the record.
//
//  The text is hers, served by current_waiver(); nothing on this screen is
//  ours except the field labels and the button. Before the app, as its own
//  screen (RootView), until signed or Not now; and in a sheet over the page
//  whenever the server answers waiver_required there (stepGates).
//
//  It cannot be swiped away, so it carries its own exits: Try again
//  when the text fails to load, and Sign out and Delete my account at the
//  foot (AccountExitFooter).
//

import SwiftUI

struct WaiverView: View {
    @Environment(SessionStore.self) private var session
    @State private var waiver: Waiver?
    @State private var loading = false
    /// The text could not be loaded; shown with Try again.
    @State private var loadError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Brand.Spacing.lg) {
                    if let w = waiver {
                        // Her required-checkbox sentence, verbatim.
                        WaiverForm(waiver: w, id: "waiver",
                                   agreement: "I have read and agree to the Adult Tennis Participation Waiver and Release.",
                                   nameLabel: "Full legal name", signLabel: "Agree and sign",
                                   sign: { name in
                                       try await ProfileRepository.acceptWaiver(version: w.version, legalName: name,
                                                                                appVersion: ProfileView.versionLine)
                                       // Closes this screen, wall or sheet.
                                       session.waiverSigned()
                                   }, reload: load)
                    } else if let loadError, !loading {
                        // A failed load used to end here, with no button, on a
                        // sheet that cannot be swiped away (MVP audit item 7).
                        Text(loadError)
                            .brandFont(.body)
                            .foregroundStyle(Brand.Status.canceled.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("waiver.loadError")
                        Button {
                            Task { await load() }
                        } label: {
                            Text("Try again")
                                .brandFont(.button)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: Brand.Layout.comfortableTapTarget)
                                .foregroundStyle(Brand.textOnNavy)
                                .background(Brand.navy, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("waiver.retry")
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }

                    // Not now (John, 2026-12-10): into the app unsigned, until
                    // the next launch; signing up for a clinic asks again.
                    Button("Not now") { session.deferWaiver() }
                        .brandFont(.bodyEmphasis)
                        .foregroundStyle(Brand.navy)
                        .frame(maxWidth: .infinity, minHeight: Brand.Layout.minTapTarget)
                        .accessibilityIdentifier("waiver.notNow")

                    // The way off this sheet that is not signing: whatever
                    // state the text is in, including a load that failed.
                    AccountExitFooter(signOutID: "waiver.signOut", deleteID: "waiver.delete")
                }
                .padding(Brand.Spacing.pageMargin)
            }
            // The screen itself, for a UI test to wait on before scrolling to
            // the box at the end (iOS 17 builds only what is near the screen).
            .accessibilityIdentifier("waiver.screen")
            .background(Brand.surfaceGradient)
            .crispTopEdge()
            .navyTitle("Waiver")
            .navigationBarTitleDisplayMode(.inline)
            .task { await load() }
        }
        .interactiveDismissDisabled()
    }

    /// No signal says so in the approved line; anything else, or no published
    /// waiver at all (which used to spin forever), says the waiver did not load.
    private func load() async {
        loading = true
        defer { loading = false }
        loadError = nil
        do {
            waiver = try await ProfileRepository.currentWaiver()
            if waiver == nil { loadError = "Couldn't load the waiver." }
        } catch {
            let failure = RequestFailure(error)
            guard failure != .cancelled else { return }
            loadError = failure.line ?? "Couldn't load the waiver."
        }
    }
}
