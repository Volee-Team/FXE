//
//  WaiverForm.swift
//  FXETennis
//
//  A waiver's text and the signature under it, for the adult's own
//  (WaiverView) and a child's (ChildWaiverView): a required checkbox, the
//  signer's full legal name typed as the signature, and the button. The text
//  is Tara's, served by the database; the email, the time and the version are
//  recorded there too.
//

import SwiftUI

struct WaiverForm: View {
    let waiver: Waiver
    /// "waiver" or "childWaiver": the start of each accessibility identifier.
    let id: String
    let agreement: String
    let nameLabel: String
    let signLabel: String
    /// Signs with the typed name. The caller closes the screen on success.
    let sign: (String) async throws -> Void
    /// Loads the text again, after a new version was published.
    let reload: () async -> Void

    @State private var agreed = false
    @State private var legalName = ""
    @State private var sending = false
    /// The signature could not be saved.
    @State private var error: String?

    private var trimmedName: String { legalName.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var nameLooksFull: Bool { trimmedName.count >= 3 && trimmedName.contains(" ") }
    private var canSign: Bool { agreed && nameLooksFull && !sending }

    var body: some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
            Text(waiver.title)
                .brandFont(.title)
                .foregroundStyle(Brand.navy)
            Text(waiver.organizer)
                .brandFont(.subheadline)
                .foregroundStyle(Brand.textSecondary)
        }
        ForEach(Array(waiver.paragraphs.enumerated()), id: \.offset) { _, paragraph in
            Text(paragraph.text)
                .brandFont(paragraph.isHeading ? .bodyEmphasis : .body)
                .foregroundStyle(Brand.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        signature
    }

    private var signature: some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.md) {
            // The box and its sentence share one tap target. A Button rather
            // than a styled Toggle, so it is a button with this identifier to
            // XCUITest and VoiceOver.
            Button { agreed.toggle() } label: {
                HStack(alignment: .top, spacing: Brand.Spacing.sm) {
                    Image(systemName: agreed ? "checkmark.square.fill" : "square")
                        .font(.title2)
                        .foregroundStyle(agreed ? Brand.navy : Brand.textSecondary)
                    Text(agreement)
                        .brandFont(.body)
                        .foregroundStyle(Brand.textPrimary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(agreed ? [.isSelected] : [])
            .accessibilityIdentifier("\(id).agree")

            VStack(alignment: .leading, spacing: Brand.Spacing.xxs) {
                Text(nameLabel)
                    .brandFont(.caption)
                    .foregroundStyle(Brand.textSecondary)
                TextField("First and last name", text: $legalName)
                    .textContentType(.name)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("\(id).name")
            }

            if let error {
                Text(error)
                    .brandFont(.caption)
                    .foregroundStyle(Brand.Status.canceled.ink)
                    .accessibilityIdentifier("\(id).error")
            }

            Button {
                Task { await send() }
            } label: {
                Group {
                    if sending { ProgressView().tint(Brand.textOnNavy) }
                    else { Text(signLabel).brandFont(.button) }
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: Brand.Layout.comfortableTapTarget)
                .foregroundStyle(Brand.textOnNavy)
                .background(canSign ? Brand.navy : Brand.textSecondary, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
            }
            .buttonStyle(.plain)
            .disabled(!canSign)
            .accessibilityIdentifier("\(id).sign")
        }
        .padding(Brand.Spacing.cardPadding)
        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))
    }

    private func send() async {
        sending = true
        defer { sending = false }
        error = nil
        do {
            try await sign(trimmedName)
        } catch {
            self.error = Self.line(for: error)
            if Self.isStale(error) {
                agreed = false
                await reload()
            }
        }
    }

    /// Tara published a new version while this one was open.
    static func isStale(_ error: Error) -> Bool { String(describing: error).contains("waiver_version_stale") }

    /// Which refusal it was; nil for a request that was only cancelled.
    static func line(for error: Error) -> String? {
        if isStale(error) { return "The waiver was updated. Read it again and sign." }
        let text = String(describing: error)
        if text.contains("legal_name_required") { return "Type your first and last name." }
        if text.contains("account_not_found") || text.contains("not_authenticated") {
            return "Couldn't find your account. Sign out and sign in again."
        }
        return JuniorCopy.line(for: error, fallback: "Couldn't save your signature.")
    }
}
