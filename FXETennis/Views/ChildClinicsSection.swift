//
//  ChildClinicsSection.swift
//  FXETennis
//
//  The Clinics section of a child's page (launch checklist J8, decision 0063
//  §5): each juniors clinic open to this child, such as an Elite day, with
//  its program, day, times and the child's price, and the one thing the
//  parent can do: Register, Accept or Decline, Leave Waitlist, Cancel
//  Registration (Tara's late-cancel sentence inside the cutoff), approval
//  first, when registration opens, or closed. The members' site's
//  juniorClinicCard, the same words.
//
//  Never a cap, a count, another child, a court or a place (hard rule 1):
//  junior_clinics_for_child has none to give. The server decides every write
//  (hard rule 3); a refusal is one line under its clinic, and a card or
//  waiver refusal opens the step that fixes it, as a session's does.
//

import SwiftUI

struct ChildClinicsSection: View {
    let model: JuniorsModel
    let child: Child
    let openWaiver: () -> Void
    /// Request Approval for a program, or nil when there is nothing to ask (issue 203 ask 3).
    let requestApproval: (UUID?, String?) -> (() -> Void)?

    @Environment(SessionStore.self) private var session

    @State private var working = false
    @State private var notice: (clinic: UUID, line: String)?
    @State private var pending: Pending?

    private enum Pending: Identifiable {
        case cancel(JuniorClinic, late: Bool)
        case leave(JuniorClinic)
        var id: String {
            switch self {
            case .cancel(let c, _): return "c\(c.id)"
            case .leave(let c): return "l\(c.id)"
            }
        }
    }

    private var clinics: [JuniorClinic] { model.clinics[child.id] ?? [] }

    var body: some View {
        if !clinics.isEmpty {
            SectionBlock(title: "Clinics") {
                VStack(alignment: .leading, spacing: Brand.Spacing.sm) {
                    ForEach(clinics) { c in card(c, now: .now) }
                }
            }
            .confirmationDialog(Text(question), isPresented: Binding(
                get: { pending != nil }, set: { if !$0 { pending = nil } }
            ), titleVisibility: .visible, presenting: pending) { p in
                switch p {
                case .cancel(let c, let late):
                    Button(late ? "Cancel my spot" : "Yes, cancel my spot", role: .destructive) {
                        Task { await run(c) { try await RegistrationRepository.cancelRegistration(registrationId: c.registrationId!) } }
                    }
                    .accessibilityIdentifier("jclinic.confirmCancel")
                    Button("Keep my spot", role: .cancel) {}
                case .leave(let c):
                    Button("Yes, leave the waitlist", role: .destructive) {
                        Task { await run(c) { try await RegistrationRepository.leavePool(registrationId: c.registrationId!) } }
                    }
                    .accessibilityIdentifier("jclinic.confirmLeave")
                    Button("Keep my spot", role: .cancel) {}
                }
            }
        }
    }

    private var question: String {
        switch pending {
        case .cancel(_, let late)?: return late ? JuniorClinicWords.lateCancelLine : "Cancel Registration"
        case .leave?: return "Leave Waitlist"
        case nil: return ""
        }
    }

    private func card(_ c: JuniorClinic, now: Date) -> some View {
        let color = ProgramColor.of(c.programName)
        return VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
            Text(c.programName)
                .brandFont(.headline)
                .foregroundStyle(color.text)
                .padding(.horizontal, Brand.Spacing.sm)
                .padding(.vertical, Brand.Spacing.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(color.band, in: RoundedRectangle(cornerRadius: Brand.Radius.sm))
                .accessibilityIdentifier("jclinic.program")
            Text(c.name)
                .brandFont(.headline)
                .foregroundStyle(Brand.navy)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("jclinic.name")
            if let status = JuniorClinicPlan.chip(c) {
                StatusChip(status.display)
                    .accessibilityIdentifier("jclinic.status")
            }
            line("calendar", JuniorClinicWords.dayLine(c), id: "jclinic.day")
            line("clock", JuniorClinicWords.timesLine(c), id: "jclinic.times")
            if let price = JuniorClinicWords.priceLine(c) {
                line("tennisball", price, id: "jclinic.price")
            }
            if let d = c.description, !d.isEmpty {
                Text(d)
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let notice, notice.clinic == c.id {
                Text(notice.line)
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.Status.canceled.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("jclinic.notice")
            }
            action(c, now: now)
                .padding(.top, Brand.Spacing.xs)
        }
        .padding(Brand.Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.lg))
        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.lg).stroke(Brand.hairline))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("jclinic.card")
    }

    private func line(_ symbol: String, _ text: String, id: String) -> some View {
        Label(text, systemImage: symbol)
            .brandFont(.subheadline)
            .foregroundStyle(Brand.textSecondary)
            .accessibilityIdentifier(id)
    }

    private func muted(_ text: String, id: String) -> some View {
        Text(text)
            .brandFont(.subheadline)
            .foregroundStyle(Brand.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(id)
    }

    private func button(_ title: String, primary: Bool, destructive: Bool = false, id: String,
                        _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            Text(title)
                .brandFont(.button)
                .frame(maxWidth: .infinity)
                .frame(minHeight: Brand.Layout.comfortableTapTarget)
                .foregroundStyle(primary ? Brand.textOnNavy : (destructive ? Brand.Status.canceled.ink : Brand.navy))
                .background(primary ? Brand.navy : Color.clear, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md)
                    .stroke(primary ? Color.clear : (destructive ? Brand.Status.canceled.ink : Brand.navy), lineWidth: Brand.Layout.borderWidth))
        }
        .buttonStyle(.plain)
        .disabled(working)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private func action(_ c: JuniorClinic, now: Date) -> some View {
        switch JuniorClinicPlan.action(c, now: now) {
        case .none:
            EmptyView()
        case .register:
            button("Register", primary: true, id: "jclinic.register") {
                Task { await run(c) { try await RegistrationRepository.register(clinicId: c.clinicId, playerId: child.id) } }
            }
        case .respond:
            HStack(spacing: Brand.Spacing.sm) {
                button("Accept", primary: true, id: "jclinic.accept") {
                    Task { await run(c) { try await RegistrationRepository.respondToInvitation(registrationId: c.registrationId!, accept: true) } }
                }
                button("Decline", primary: false, id: "jclinic.decline") {
                    Task { await run(c) { try await RegistrationRepository.respondToInvitation(registrationId: c.registrationId!, accept: false) } }
                }
            }
        case .leaveWaitlist:
            button("Leave Waitlist", primary: false, destructive: true, id: "jclinic.leave") { pending = .leave(c) }
        case .cancel:
            button("Cancel Registration", primary: false, destructive: true, id: "jclinic.cancel") {
                Task {
                    let hours = (try? await RegistrationRepository.cancelCutoffHours()) ?? 3
                    pending = .cancel(c, late: JuniorClinicPlan.isLateCancel(c, cutoffHours: hours, now: .now))
                }
            }
        case .askApproval:
            muted(JuniorSessionCopy.askApprovalLine, id: "jclinic.askApproval")
            if let ask = requestApproval(c.programId, c.approvalStatus) {
                button("Request Approval", primary: true, id: "jclinic.requestApproval", ask)
                    .accessibilityLabel("Request Approval for \(c.programName)")
            }
        case .opens(let moment):
            muted(JuniorSessionWords.opensLine(moment), id: "jclinic.opens")
        case .closed:
            muted("Registration has closed for this clinic.", id: "jclinic.closed")
        }
    }

    /// Every write: the reload shows what the server decided; a refusal is a
    /// line under its clinic; a card or waiver refusal opens its step.
    private func run(_ c: JuniorClinic, _ work: @escaping () async throws -> Void) async {
        working = true
        notice = nil
        defer { working = false }
        do {
            try await work()
            await model.loadSessions(for: child.id)
        } catch {
            let out = JuniorClinicPlan.outcome(for: error)
            await model.loadSessions(for: child.id)
            if let line = out.notice { notice = (c.id, line) }
            switch out.reopens {
            case .card?: await session.reopen(.card, policy: CardPolicy.forJuniorRefusal(.card) ?? .juniors)
            case .cardDeclined?: await session.reopen(.cardDeclined, policy: CardPolicy.forJuniorRefusal(.cardDeclined) ?? .juniors)
            case .waiver?: openWaiver()
            case nil: break
            }
        }
    }
}
