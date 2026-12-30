//
//  EditProfileView.swift
//  FXETennis
//
//  Fix a typo in your name, change your phone or your rating (the player's
//  own again since 2026-12-03, Tara; decision 0048 amended). Membership
//  is shown but not editable here: it decides which registration window opens
//  first and which rate is shown, so after sign-up it is Tara's to correct
//  (for-tara.md q5). The same fields and the same rating pills as the profile
//  screen a new player fills in, so the two never drift apart.
//

import SwiftUI

struct EditProfileView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var firstName = ""
    @State private var lastName = ""
    @State private var phone = ""
    @State private var rating: NTRPRating?
    /// The parent who does not play (Tara, 2026-12-07); saves no rating.
    @State private var notPlaying = false
    @State private var showNTRP = false
    @State private var levelNote = ""
    @State private var saving = false
    @State private var error: String?
    @State private var loaded = false
    @FocusState private var typing: TypedField?
    /// Return moves first name to last name to phone, as at sign-up.
    private enum TypedField { case firstName, lastName, phone }

    /// Phone and rating are required at sign-up (decision 0012), so editing
    /// cannot clear them either (audit 2026-10-12).
    private var canSave: Bool {
        !firstName.trimmingCharacters(in: .whitespaces).isEmpty
            && !lastName.trimmingCharacters(in: .whitespaces).isEmpty
            && !phone.trimmingCharacters(in: .whitespaces).isEmpty
            && (rating != nil || notPlaying)
            && !saving
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Brand.surfaceGradient.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: Brand.Spacing.lg) {
                        field("First Name", text: $firstName, content: .givenName, id: "edit.firstName",
                              name: .firstName, next: .lastName)
                        field("Last Name", text: $lastName, content: .familyName, id: "edit.lastName",
                              name: .lastName, next: .phone)
                        field("Phone", text: $phone, content: .telephoneNumber, keyboard: .phonePad, id: "edit.phone",
                              name: .phone, next: nil)

                        VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
                            Text("Note for \(Club.coach) (optional)")
                                .brandFont(.bodyEmphasis)
                                .foregroundStyle(Brand.textPrimary)
                            TextField("Just coming back from a back injury - probably a low 3.5", text: $levelNote, axis: .vertical)
                                .lineLimit(2...4)
                                .textFieldStyle(.roundedBorder)
                                .accessibilityIdentifier("edit.levelNote")
                                .onChange(of: levelNote) { _, new in levelNote = ClinicNote.limited(new, to: ClinicNote.levelLimit) }
                            Text("Only \(Club.coach) sees this.")
                                .brandFont(.caption)
                                .foregroundStyle(Brand.textSecondary)
                        }

                        VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
                            HStack(spacing: Brand.Spacing.xxs) {
                                Text("Your tennis rating")
                                    .brandFont(.bodyEmphasis)
                                    .foregroundStyle(Brand.textPrimary)
                                RatingGuideButton(identifier: "edit.ratingGuide") { showNTRP = true }
                                Spacer()
                            }
                            // The player sets their own rating (Tara,
                            // 2026-12-03, 20261204000001); from 2026-11-05 a
                            // set rating was shown here as text only.
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: Brand.Spacing.xs) {
                                    ForEach(NTRPRating.displayOrdered) { level in
                                        Button {
                                            rating = (rating == level) ? nil : level
                                            if rating != nil { notPlaying = false }
                                            typing = nil
                                        } label: {
                                            Text(level.label)
                                                .brandFont(.chip)
                                                .padding(.horizontal, Brand.Spacing.sm)
                                                .frame(minHeight: Brand.Layout.minTapTarget)
                                                .foregroundStyle(rating == level ? Brand.textOnNavy : Brand.textPrimary)
                                                .background(Capsule().fill(rating == level ? Brand.navy : Brand.surfaceRaised))
                                                .overlay(Capsule().stroke(Brand.border, lineWidth: Brand.Layout.hairlineWidth))
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("USTA \(level.label)")
                                        .accessibilityAddTraits(rating == level ? [.isButton, .isSelected] : .isButton)
                                    }
                                }
                                .padding(.vertical, Brand.Spacing.xxs)
                            }

                            NotPlayingChoice(selected: $notPlaying, identifier: "edit.notPlaying") {
                                if notPlaying { rating = nil }
                                typing = nil
                            }
                        }

                        HStack {
                            Text(session.activePlayer?.isMember == true ? "\(Club.shortName) Member" : "Non-member")
                                .brandFont(.body)
                                .foregroundStyle(Brand.textPrimary)
                            Spacer()
                            // No caption. It was "Set by Tara", then "Only Tara can
                            // change this."; Tara, 2026-09-28: "Remove “set my Tara”
                            // from view by user." (decision 0024). The row still
                            // cannot be changed here: membership is hers (decision 5).
                        }
                        .padding(Brand.Spacing.cardPadding)
                        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))

                        if let error {
                            Text(error)
                                .brandFont(.subheadline)
                                .foregroundStyle(Brand.Status.canceled.ink)
                        }
                    }
                    .padding(Brand.Spacing.pageMargin)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .crispTopEdge()
            .navyTitle("Edit details")
            .sheet(isPresented: $showNTRP) { NTRPExplainerSheet() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("edit.cancel")
                    .tint(Brand.textOnNavy)
                }
                .onNavy()
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Save") { save() }
                        .disabled(!canSave)
                        .accessibilityIdentifier("edit.save")
                    .tint(Brand.textOnNavy)
                }
                .onNavy()
            }
            .task {
                guard !loaded else { return }
                firstName = session.account?.firstName ?? ""
                lastName = session.account?.lastName ?? ""
                phone = session.account?.phone ?? ""
                if let r = session.activePlayer?.adultRating { rating = NTRPRating(rating: r) }
                // Someone with a profile and no rating chose "not playing"
                // (or signed up before ratings were required).
                notPlaying = session.activePlayer != nil && rating == nil
                levelNote = session.activePlayer?.levelNote ?? ""
                loaded = true
            }
        }
    }

    private func field(_ label: String, text: Binding<String>, content: UITextContentType,
                       keyboard: UIKeyboardType = .default, id: String,
                       name: TypedField, next: TypedField?) -> some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.xxs) {
            Text(label)
                .brandFont(.subheadline)
                .foregroundStyle(Brand.textSecondary)
            TextField("", text: text)
                .focused($typing, equals: name)
                .submitLabel(next == nil ? .done : .next)
                .onSubmit { typing = next }
                .brandFont(.body)
                .foregroundStyle(Brand.textPrimary)
                .textContentType(content)
                .keyboardType(keyboard)
                .autocorrectionDisabled()
                .padding(Brand.Spacing.sm)
                .frame(minHeight: Brand.Layout.comfortableTapTarget)
                .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.sm))
                .overlay(RoundedRectangle(cornerRadius: Brand.Radius.sm).stroke(Brand.border, lineWidth: Brand.Layout.borderWidth))
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        }
    }

    private func save() {
        guard let player = session.activePlayer?.id else { return }
        saving = true
        error = nil
        Task {
            do {
                try await ProfileRepository.updateMyProfile(
                    firstName: firstName.trimmingCharacters(in: .whitespaces),
                    lastName: lastName.trimmingCharacters(in: .whitespaces),
                    phone: phone.trimmingCharacters(in: .whitespaces).isEmpty ? nil : phone.trimmingCharacters(in: .whitespaces),
                    adultRating: rating?.rawValue,
                    levelNote: ClinicNote.cleaned(levelNote),
                    player: player
                )
                await session.loadProfile()
                dismiss()
            } catch {
                self.error = RequestFailure(error).line ?? "Something went wrong. Please try again."
            }
            saving = false
        }
    }
}
