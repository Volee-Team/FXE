//
//  UnsavedGuard.swift
//  FXETennis
//
//  A swipe down, or Cancel, threw away a message or a round of courts without
//  a word. While there is something unsaved a sheet does not swipe away, and
//  Cancel asks once.
//

import SwiftUI

extension View {
    /// `asking`: set by the sheet's own Cancel when there is something to lose.
    func keepsUnsaved(_ unsaved: Bool, asking: Binding<Bool>, question: String, discard: @escaping () -> Void) -> some View {
        interactiveDismissDisabled(unsaved)
            .alert(question, isPresented: asking) {
                Button("Discard", role: .destructive, action: discard)
                Button("Keep editing", role: .cancel) {}
            }
    }
}
