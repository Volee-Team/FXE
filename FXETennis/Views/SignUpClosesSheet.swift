//
//  SignUpClosesSheet.swift
//  FXETennis
//
//  Tara moves when sign-up closes for one clinic, from her phone. The laptop
//  has it since pull request 268. Nothing else about the clinic changes.
//

import SwiftUI

struct SignUpClosesSheet: View {
    let clinic: ClinicAdmin
    /// The clinic's day and time, as her page says it.
    let when: String
    let onSaved: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var edit: SignUpClose.Edit
    @State private var saving = false
    @State private var error: String?
    @State private var confirmDiscard = false

    init(clinic: ClinicAdmin, when: String, onSaved: @escaping () async -> Void) {
        self.clinic = clinic
        self.when = when
        self.onSaved = onSaved
        _edit = State(initialValue: SignUpClose.Edit(clinic))
    }

    private var unsaved: Bool { edit.changed }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Brand.Spacing.md) {
                    Text(clinic.name)
                        .brandFont(.headline)
                        .foregroundStyle(Brand.navy)
                    Text(when)
                        .brandFont(.subheadline)
                        .foregroundStyle(Brand.textSecondary)

                    // Charlotte's clock, wherever her phone is.
                    DatePicker("Sign-up closes", selection: $edit.closes, in: edit.offered(starts: clinic.startsAt),
                               displayedComponents: [.date, .hourAndMinute])
                        .datePickerStyle(.graphical)
                        .tint(Brand.navy)
                        .environment(\.timeZone, ClubTime.zone)
                        .accessibilityIdentifier("admin.closes.picker")

                    if let error {
                        Text(error)
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.Status.canceled.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("admin.closes.error")
                    }
                }
                .padding(Brand.Spacing.pageMargin)
            }
            .background(Brand.surfaceGradient.ignoresSafeArea())
            .crispTopEdge()
            .navyTitle("Sign-up closes")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: edit) { error = nil }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCancelButton(unsaved: unsaved, sending: saving, asking: $confirmDiscard) { dismiss() }
                }
                .onNavy()
                ToolbarItem(placement: .confirmationAction) {
                    Button { save() } label: { NavyBarLabel(saving ? "Saving…" : "Save") }
                        .disabled(saving || !unsaved)
                        .accessibilityIdentifier("admin.closes.save")
                        .tint(Brand.textOnNavy)
                }
                .onNavy()
            }
            .keepsUnsaved(unsaved, asking: $confirmDiscard, question: "Discard your changes?") { dismiss() }
        }
    }

    private func save() {
        let opens = [clinic.memberOpensAt, clinic.publicOpensAt].compactMap { $0 }.min()
        error = SignUpClose.refusal(edit.closes, was: edit.was, starts: clinic.startsAt, opens: opens)
        guard error == nil else { return }
        saving = true
        Task {
            error = await ServerRefusal.change(reload: onSaved, line: ServerRefusal.saveLine) {
                try await AdminRepository.setCloses(clinic: clinic.id, at: edit.closes)
            }
            if error == nil { dismiss() }
            saving = false
        }
    }
}
