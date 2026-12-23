//
//  UnsavedGuard.swift
//  FXETennis
//
//  A swipe down, or Cancel, threw away a message or a round of courts without
//  a word. While there is something unsaved a sheet does not swipe away, and
//  Cancel asks once.
//

import SwiftUI

/// Whether a page has something unsaved, for the sheet around it: its Done
/// must not close what the page's own Back would ask about.
struct UnsavedKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension View {
    /// `asking`: set by the sheet's own Cancel when there is something to lose.
    func keepsUnsaved(_ unsaved: Bool, asking: Binding<Bool>, question: String, discard: @escaping () -> Void) -> some View {
        interactiveDismissDisabled(unsaved)
            .preference(key: UnsavedKey.self, value: unsaved)
            .alert(question, isPresented: asking) {
                Button("Discard", role: .destructive, action: discard)
                Button("Keep editing", role: .cancel) {}
            }
    }
}
