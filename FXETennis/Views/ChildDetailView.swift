//
//  ChildDetailView.swift
//  FXETennis
//
//  One child's page (decision 0061): their details, the waiver signed for
//  them, and Tara's programs with Request Approval on the ones that need her
//  yes (spec 01: "Junior Elite and Elite approvals are specific to the
//  program and carry between school-year and summer offerings"). The child's
//  name stays at the top of the page, as spec 06 asks.
//
//  Phase 2 (decision 0063): between the waiver and the programs, the child's
//  Sessions (ChildSessionsSection): Register for Session, Request Drop-In and
//  Can't Attend, as on the members' site.
//

import SwiftUI

struct ChildDetailView: View {
    let model: JuniorsModel
    let childId: UUID
    @Environment(\.dismiss) private var dismiss

    @State private var editing = false
    @State private var signing = false
    @State private var confirmRemove = false
    @State private var removing = false
    /// The program whose Request Approval sheet is open (decision 0066).
    @State private var asking: JuniorProgram?
    /// Why Remove was refused.
    @State private var detailsError: String?

    private var child: Child? { model.child(childId) }

    var body: some View {
        ZStack {
            CourtBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: Brand.Spacing.lg) {
                    if let child {
                        header(child)
                        detailsCard(child)
                        waiverCard(child)
                        ChildSessionsSection(model: model, child: child, openWaiver: { signing = true },
                                             requestApproval: { askAction($0, $1, child: child) })
                        ChildClinicsSection(model: model, child: child, openWaiver: { signing = true },
                                            requestApproval: { askAction($0, $1, child: child) })
                        programsSection(child)
                        removeButton(child)
                    } else if model.loaded {
                        // Removed on another screen, or no longer on the
                        // account: nothing to show.
                        EmptyLine(JuniorCopy.notYourChildLine)
                    } else if let loadError = model.loadError {
                        // Opened from a notification: no list behind it.
                        Text(loadError)
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.Status.canceled.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        TryAgainButton(id: "child.retry") { await reload() }
                    } else {
                        PlaceholderRows()
                    }
                }
                .padding(Brand.Spacing.pageMargin)
            }
            .crispTopEdge()
        }
        .navyTitle(child?.firstName ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.loadSessions(for: childId) }
        .refreshable { await reload() }
        // My Children, under this page, reloads itself; this page's own lists
        // are only asked for here.
        .reloadOnForeground { await model.loadSessions(for: childId) }
        .onChange(of: NotificationRouter.shared.reloads) { Task { await model.loadSessions(for: childId) } }
        // Both: a corrected birthday changes which programs and sessions fit.
        .sheet(isPresented: $editing, onDismiss: { Task { await reload() } }) {
            if let child { ChildFormView(child: child) }
        }
        .sheet(isPresented: $signing, onDismiss: { Task { await reload() } }) {
            if let child { ChildWaiverView(child: child) }
        }
        .sheet(item: $asking) { program in
            if let child {
                ApprovalRequestSheet(childFirstName: child.firstName, programName: program.name) { note in
                    await request(program: program, child: child, note: note)
                }
            }
        }
    }

    private func reload() async {
        async let all: Void = model.load()
        async let sessions: Void = model.loadSessions(for: childId)
        _ = await (all, sessions)
    }

    private func header(_ child: Child) -> some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
            Text(child.fullName)
                .brandFont(.display)
                .foregroundStyle(Brand.navy)
                .accessibilityIdentifier("child.name")
            if let age = child.age {
                Text("Age \(age)")
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.textSecondary)
            }
        }
    }

    private func detailsCard(_ child: Child) -> some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Birthday").brandFont(.caption).foregroundStyle(Brand.textSecondary)
                Text(JuniorCopy.birthdayLine(child.dateOfBirth))
                    .brandFont(.body).foregroundStyle(Brand.textPrimary)
                    .accessibilityIdentifier("child.birthdayLine")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { editing = true } label: {
                Text("Edit")
                    .brandFont(.button)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: Brand.Layout.minTapTarget)
                    .foregroundStyle(Brand.navy)
                    .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.navy, lineWidth: Brand.Layout.borderWidth))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("child.edit")
        }
        .padding(Brand.Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.lg))
        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.lg).stroke(Brand.hairline))
    }

    private func waiverCard(_ child: Child) -> some View {
        SectionBlock(title: "Waiver") {
            VStack(alignment: .leading, spacing: Brand.Spacing.sm) {
                Text(JuniorCopy.waiverLine(child.waiverStatus))
                    .brandFont(.bodyEmphasis)
                    .foregroundStyle(child.waiverStatus == .signed ? Brand.courtText : Brand.textPrimary)
                    .accessibilityIdentifier("child.waiverStatus")
                switch child.waiverStatus {
                case .needed:
                    Button { signing = true } label: {
                        Text("Sign the waiver")
                            .brandFont(.button)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: Brand.Layout.comfortableTapTarget)
                            .foregroundStyle(Brand.textOnNavy)
                            .background(Brand.navy, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("child.signWaiver")
                case .notAvailable:
                    // No dead end: nothing to do yet, and it says so.
                    Text(JuniorCopy.waiverNotAvailableLine)
                        .brandFont(.subheadline)
                        .foregroundStyle(Brand.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("child.waiverNotAvailable")
                case .signed:
                    EmptyView()
                }
            }
            .padding(Brand.Spacing.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.lg))
            .overlay(RoundedRectangle(cornerRadius: Brand.Radius.lg).stroke(Brand.hairline))
        }
    }

    /// A session or clinic card's Request Approval: the Programs card's sheet,
    /// only while this child may ask and never has (issue 203 ask 3).
    private func askAction(_ programId: UUID?, _ rowStatus: String?, child: Child) -> (() -> Void)? {
        guard let program = ProgramApprovalState.requestable(programId: programId, rowStatus: rowStatus, child: child.id,
                                                             programs: model.childPrograms[child.id] ?? [],
                                                             approvals: model.approvals)
        else { return nil }
        return { asking = program }
    }

    private func programsSection(_ child: Child) -> some View {
        SectionBlock(title: "Programs") {
            if let programs = model.childPrograms[child.id] {
                if programs.isEmpty {
                    EmptyLine("No programs yet.")
                } else {
                    VStack(alignment: .leading, spacing: Brand.Spacing.sm) {
                        ForEach(programs) { program in
                            programCard(program, child: child)
                        }
                    }
                }
            } else if let line = model.sessionsError[child.id] {
                Text(line)
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.Status.canceled.ink)
                    .fixedSize(horizontal: false, vertical: true)
                TryAgainButton(id: "programs.retry") { await reload() }
            } else {
                PlaceholderRows()
            }
        }
    }

    private func programCard(_ program: JuniorProgram, child: Child) -> some View {
        let state = ProgramApprovalState.state(program: program, child: child.id, approvals: model.approvals)
        return VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
            ProgramSummary(program: program)
            if let line = JuniorCopy.approvalLine(state) {
                Text(line)
                    .brandFont(.bodyEmphasis)
                    .foregroundStyle(state == .approved ? Brand.courtText
                                     : state == .declined ? Brand.Status.canceled.ink : Brand.textPrimary)
                    .accessibilityIdentifier("program.approvalStatus")
            }
            if state == .canRequest {
                Button {
                    asking = program
                } label: {
                    Text("Request Approval")
                        .brandFont(.button)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: Brand.Layout.comfortableTapTarget)
                        .foregroundStyle(Brand.textOnNavy)
                        .background(Brand.navy, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Request Approval for \(program.name)")
                .accessibilityIdentifier("program.requestApproval")
            }
        }
        .padding(Brand.Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.lg))
        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.lg).stroke(Brand.hairline))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("program.card")
    }

    private func removeButton(_ child: Child) -> some View {
        VStack(spacing: Brand.Spacing.xs) {
            Button(role: .destructive) { confirmRemove = true } label: {
                Text("Remove child")
                    .brandFont(.caption)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(Brand.Status.canceled.ink)
            }
            .buttonStyle(QuietLinkButtonStyle())
            .disabled(removing)
            .accessibilityIdentifier("child.remove")
            .confirmationDialog(Text("Remove \(child.firstName) from your account?"),
                                isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { Task { await remove(child) } }
                    .accessibilityIdentifier("child.confirmRemove")
                Button("Cancel", role: .cancel) {}
            }
            if let detailsError {
                Text(detailsError)
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.Status.canceled.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("child.removeError")
            }
        }
    }

    /// Returns the line to show, or nil once Tara has it.
    private func request(program: JuniorProgram, child: Child, note: String) async -> String? {
        var line: String?
        do {
            try await JuniorsRepository.requestApproval(child: child.id, program: program.id, note: note)
        } catch {
            line = JuniorCopy.line(for: error)
        }
        // After a refusal too: approval_declined means the status moved.
        await model.load()
        return line
    }

    private func remove(_ child: Child) async {
        removing = true
        detailsError = nil
        defer { removing = false }
        do {
            try await JuniorsRepository.removeChild(id: child.id)
            await model.load()
            dismiss()
        } catch {
            detailsError = JuniorCopy.line(for: error)
        }
    }
}

/// A program's name on its colour, Tara's age guidance in large type, and
/// her description behind a "?". Shared by a child's page and the
/// Programs list. Tara, 2026-12-06: "maybe we hide description and color
/// coordinate these w 'ages' being but larger so people see" (decision 0065).
struct ProgramSummary: View {
    let program: JuniorProgram
    @State private var showDetails = false

    // Her table, spec 01: "Tara approval required".
    private var approvalLine: some View {
        Text("\(Club.coach) approval required")
            .brandFont(.subheadline)
            .foregroundStyle(Brand.textSecondary)
    }

    var body: some View {
        let color = ProgramColor.of(program.name)
        VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
            Text(program.name)
                .brandFont(.headline)
                .foregroundStyle(color.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Brand.Spacing.sm)
                .padding(.vertical, Brand.Spacing.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(color.band, in: RoundedRectangle(cornerRadius: Brand.Radius.sm))
                .accessibilityIdentifier("program.name")
            // Tara, 2026-12-07: "minimize basically description unless you
            // click on the '?' and increase 'age'" (decision 0066).
            HStack(alignment: .center, spacing: Brand.Spacing.xs) {
                if !program.ageGuidance.isEmpty {
                    Text(program.ageGuidance)
                        .brandFont(.title)
                        .foregroundStyle(Brand.navy)
                        .accessibilityIdentifier("program.ages")
                } else if program.needsApproval {
                    approvalLine
                }
                Spacer(minLength: 0)
                if !program.description.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showDetails.toggle() }
                    } label: {
                        Image(systemName: showDetails ? "questionmark.circle.fill" : "questionmark.circle")
                            .font(.title2)
                            .foregroundStyle(Brand.navy)
                            .frame(minWidth: Brand.Layout.minTapTarget, minHeight: Brand.Layout.minTapTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showDetails ? "Hide details" : "Details")
                    .accessibilityIdentifier("program.details")
                }
            }
            if program.needsApproval && !program.ageGuidance.isEmpty {
                approvalLine
            }
            if !program.description.isEmpty {
                if showDetails {
                    Text(program.description)
                        .brandFont(.body)
                        .foregroundStyle(Brand.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("program.description")
                }
            }
        }
    }
}

/// Request Approval with the parent's note (decision 0066). Tara, 2026-12-07:
/// "have a box for parent to write message - about the child's background -
/// if they can be in junior elite based on this feedback they write in box".
/// Send waits for a note: she decides from it.
struct ApprovalRequestSheet: View {
    let childFirstName: String
    let programName: String
    /// Sends it. Returns the line to show, or nil when it is sent: the sheet
    /// keeps the note until then.
    let send: (String) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var sending = false
    @State private var error: String?
    @FocusState private var focused: Bool

    private var trimmed: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
            VStack(alignment: .leading, spacing: Brand.Spacing.sm) {
                Text(programName)
                    .brandFont(.headline)
                    .foregroundStyle(Brand.navy)
                Text("Tell \(Club.coach) about \(childFirstName)'s tennis background.")
                    .brandFont(.body)
                    .foregroundStyle(Brand.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $note)
                    .focused($focused)
                    .frame(minHeight: 140)
                    .padding(Brand.Spacing.xs)
                    .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                    .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.border))
                    .accessibilityLabel("Tell \(Club.coach) about \(childFirstName)'s tennis background")
                    .accessibilityIdentifier("approval.note")
                    .onChange(of: note) { _, new in if new.count > 1000 { note = String(new.prefix(1000)) } }
                if let error {
                    Text(error)
                        .brandFont(.subheadline)
                        .foregroundStyle(Brand.Status.canceled.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("approval.error")
                }
                Button {
                    sending = true
                    Task {
                        error = await send(trimmed)
                        sending = false
                        if error == nil { dismiss() }
                    }
                } label: {
                    Group {
                        if sending { ProgressView().tint(Brand.textOnNavy) }
                        else { Text("Send").brandFont(.button) }
                    }
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: Brand.Layout.comfortableTapTarget)
                        .foregroundStyle(Brand.textOnNavy)
                        .background(trimmed.isEmpty ? Brand.disabled : Brand.navy,
                                    in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                }
                .buttonStyle(.plain)
                .disabled(trimmed.isEmpty || sending)
                .accessibilityIdentifier("approval.send")
            }
            .padding(Brand.Spacing.pageMargin)
            }
            .background(Brand.surface.ignoresSafeArea())
            .crispTopEdge()
            .navyTitle("Request Approval")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(sending)
                        .accessibilityIdentifier("approval.cancel")
                        .tint(Brand.textOnNavy)
                }
                .onNavy()
            }
            .onAppear { focused = true }
        }
        .interactiveDismissDisabled(sending)
    }
}
