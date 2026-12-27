//
//  ProWalkInSheet.swift
//  FXETennis
//
//  A pro's Add Walk-In on today's juniors class (Tara's spec 05,
//  20261210000005): "Select existing child OR enter child name, parent name
//  and parent phone ... Include an optional note." A child in the app becomes
//  a Drop-In at the session's drop-in price; one not in the app waits on
//  Tara's Action Needed. The pro never sees or sets a price.
//

import SwiftUI

struct ProWalkInSheet: View {
    let juniorClass: ProJuniorClass
    let onAdded: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var found = NameSearch<ProWalkinChild>()
    @State private var first = ""
    @State private var last = ""
    @State private var parent = ""
    @State private var phone = ""
    @State private var note = ""
    @State private var busy = false
    @State private var error: String?
    /// The child picked from search, waiting for Add: one tap makes a
    /// drop-in the family is charged for, so a mis-tap is caught here.
    @State private var confirming: ProWalkinChild?
    @State private var confirmDiscard = false
    private var typed: Bool { ProJuniors.walkinTyped([first, last, parent, phone, note]) }

    var body: some View {
        NavigationStack {
            Form {
                Section("In the app") {
                    TextField("Search children by name", text: $query)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("pro.walkin.search")
                        .onChange(of: query) { _, name in
                            error = nil
                            found.search(name) { try await ProRepository.walkinChildren($0) }
                        }
                    if let line = found.error {
                        Text(line)
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.Status.canceled.ink)
                    } else if found.foundNobody {
                        Text("No child by that name.")
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.textSecondary)
                    }
                    ForEach(found.results) { child in
                        Button { confirming = child } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(child.name)
                                    .brandFont(.bodyEmphasis)
                                    .foregroundStyle(Brand.textPrimary)
                                Text([ProJuniors.ageLine(child.age),
                                      PersonName.full(child.parentFirstName, child.parentLastName)]
                                        .compactMap { $0 }.joined(separator: ", "))
                                    .brandFont(.caption)
                                    .foregroundStyle(Brand.textSecondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: Brand.Layout.minTapTarget, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)
                        .accessibilityIdentifier("pro.walkin.child")
                    }
                }
                Section("Not in the app") {
                    TextField("Child's first name", text: $first)
                        .textInputAutocapitalization(.words)
                        .accessibilityIdentifier("pro.walkin.first")
                    TextField("Child's last name", text: $last)
                        .textInputAutocapitalization(.words)
                        .accessibilityIdentifier("pro.walkin.last")
                    TextField("Parent's name", text: $parent)
                        .textInputAutocapitalization(.words)
                        .accessibilityIdentifier("pro.walkin.parent")
                    TextField("Parent's phone", text: $phone)
                        .keyboardType(.phonePad)
                        .accessibilityIdentifier("pro.walkin.phone")
                    TextField("Note", text: $note, axis: .vertical)
                        .onChange(of: note) { _, v in
                            if v.count > ProJuniors.walkinNoteLimit { note = String(v.prefix(ProJuniors.walkinNoteLimit)) }
                        }
                        .accessibilityIdentifier("pro.walkin.note")
                    Button("Add") { add(child: nil) }
                        .disabled(busy || !ProJuniors.walkinReady(first: first, last: last, parent: parent, phone: phone))
                        .accessibilityIdentifier("pro.walkin.add")
                }
                if let error {
                    Text(error)
                        .brandFont(.subheadline)
                        .foregroundStyle(Brand.Status.canceled.ink)
                        .accessibilityIdentifier("pro.walkin.error")
                }
            }
            .confirmationDialog(confirming.map { "Add \($0.name)?" } ?? "",
                                isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                                titleVisibility: .visible) {
                Button("Add") {
                    if let c = confirming { add(child: c.id) }
                    confirming = nil
                }
                .accessibilityIdentifier("pro.walkin.confirm")
                Button("Cancel", role: .cancel) { confirming = nil }
            } message: {
                // The note box is the other section's: a drop-in keeps none.
                if !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { Text("The note won't be sent.") }
            }
            .crispTopEdge()
            .navyTitle("Add Walk-In")
            .navigationBarTitleDisplayMode(.inline)
            .keepsUnsaved(typed, asking: $confirmDiscard, question: "Discard your changes?") { dismiss() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCancelButton(unsaved: typed, sending: busy, asking: $confirmDiscard) { dismiss() }
                }
                .onNavy()
            }
        }
    }

    private func add(child: UUID?) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await ProRepository.addWalkin(session: juniorClass.sessionId, classDate: juniorClass.classDate,
                                                  child: child, first: first, last: last,
                                                  parent: parent, phone: phone, note: child == nil ? note : "")
                // Closed first: she must not wait here for the page to reload.
                dismiss()
                await onAdded()
            } catch {
                self.error = ProJuniors.walkinLine(for: error)
            }
        }
    }
}
