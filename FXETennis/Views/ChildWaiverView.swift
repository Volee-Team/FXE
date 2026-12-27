//
//  ChildWaiverView.swift
//  FXETennis
//
//  The parent/guardian waiver, signed by the parent for one child (spec 01:
//  "Require a parent-signed waiver for each child"; decision 0061). The same
//  mechanism as the adult waiver (WaiverView, decision 0013 §4): the text is
//  Tara's, served by current_junior_waiver(); a checkbox; the parent's full
//  legal name typed as the signature; email, time and version recorded by the
//  server. A new version each year means a new signature (question 145:
//  "once per child per year").
//
//  Until Tara's parent/guardian text is published there is nothing to sign:
//  the child's page says so and never opens this sheet. If it opens anyway
//  (the text was withdrawn meanwhile), it says the same and offers Close.
//
//  Unlike the adult waiver, this sheet can be closed: nothing waits on it
//  until phase 2's sign-up.
//

import SwiftUI

struct ChildWaiverView: View {
    let child: Child
    @Environment(\.dismiss) private var dismiss
    @State private var waiver: Waiver?
    @State private var loading = true
    @State private var loadError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Brand.Spacing.lg) {
                    // Whose waiver this is, above everything else.
                    Text("For \(child.fullName)")
                        .brandFont(.headline)
                        .foregroundStyle(Brand.navy)
                        .accessibilityIdentifier("childWaiver.for")
                    if let w = waiver {
                        WaiverForm(waiver: w, id: "childWaiver",
                                   agreement: "I confirm that I am this child’s parent or legal guardian, that I have read and agree to this form, and that I intend my typed name and selection of Sign agreement to serve as my electronic signature.",
                                   nameLabel: "Your full legal name", signLabel: "Sign agreement",
                                   sign: { name in
                                       try await JuniorsRepository.acceptWaiver(child: child.id, version: w.version, legalName: name,
                                                                                appVersion: ProfileView.versionLine)
                                       dismiss()
                                   }, reload: load)
                    } else if loading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text(loadError ?? JuniorCopy.waiverNotAvailableLine)
                            .brandFont(.body)
                            .foregroundStyle(loadError == nil ? Brand.textSecondary : Brand.Status.canceled.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("childWaiver.unavailable")
                        if loadError != nil {
                            Button("Try again") { Task { await load() } }
                                .brandFont(.button)
                                .accessibilityIdentifier("childWaiver.retry")
                        }
                    }
                }
                .padding(Brand.Spacing.pageMargin)
            }
            .accessibilityIdentifier("childWaiver.screen")
            .background(Brand.surfaceGradient)
            .crispTopEdge()
            .navyTitle("Waiver")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .accessibilityIdentifier("childWaiver.close")
                        .tint(Brand.textOnNavy)
                }
                .onNavy()
            }
            .task { await load() }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        loadError = nil
        do {
            waiver = try await JuniorsRepository.currentWaiver()
        } catch {
            let failure = RequestFailure(error)
            guard failure != .cancelled else { return }
            loadError = failure.line ?? "Couldn't load the waiver."
        }
    }
}
