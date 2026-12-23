//
//  CardStepView.swift
//  FXETennis
//
//  The card, asked for when Register, Accept, a late request or a child's
//  sign-up is refused for no card or a declined one, never before: "It
//  stopped me from even looking" (Tara, decision 0041). The screen is
//  CardOnFileView (the permission box, Tara's sentence, Stripe's sheet); this
//  wraps it as a step that closes itself once the webhook has recorded a
//  card. It can always be closed: the rest of the app works without one.
//
//  Sign out and Delete my account are here too (AccountExitFooter, as on the
//  profile form and the waiver).
//

import SwiftUI

struct CardStepView: View {
    /// The juniors sentence when a junior session sign-up or drop-in request
    /// opened the step (SessionStore.cardStepPolicy).
    var policy: CardPolicy = .clinics
    @Environment(SessionStore.self) private var session

    var body: some View {
        NavigationStack {
            ZStack {
                CourtBackdrop(strength: .front)
                ScrollView {
                    VStack(alignment: .leading, spacing: Brand.Spacing.lg) {
                        CardOnFileView(policy: policy)
                        AccountExitFooter(signOutID: "cardStep.signOut", deleteID: "cardStep.delete")
                    }
                    .padding(Brand.Spacing.pageMargin)
                }
            }
            .crispTopEdge()
            .navyTitle("Add a card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { session.closeCardStep() }
                        .accessibilityIdentifier("cardStep.close")
                        .tint(Brand.textOnNavy)
                }
                .onNavy()
            }
        }
    }
}

/// Shows the step a refusal asked for (SessionStore.stepSheet), if this is
/// the top screen that can.
private struct StepGates: ViewModifier {
    @Environment(SessionStore.self) private var session
    @State private var id = UUID()

    func body(content: Content) -> some View {
        let step = session.stepHosts.last == id ? session.stepSheet : nil
        content
            .onAppear { if !session.stepHosts.contains(id) { session.stepHosts.append(id) } }
            .onDisappear { session.stepHosts.removeAll { $0 == id } }
            // Signing, Not now and a saved card all close it by changing the
            // session; only a swipe on the card step comes through here.
            .sheet(item: Binding(get: { step }, set: { if $0 == nil { session.closeCardStep() } })) { step in
                switch step {
                case .waiver: WaiverView()
                case .card: CardStepView(policy: session.cardStepPolicy)
                }
            }
    }
}

extension View {
    /// The waiver and card steps, over this screen. On every screen that is a
    /// sheet itself and can be refused one of them.
    func stepGates() -> some View { modifier(StepGates()) }
}
