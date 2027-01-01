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

/// A sheet's Cancel. Off while the sheet is sending: closing then would not
/// stop it, and Discard would say it did.
struct SheetCancelButton: View {
    var title = "Cancel"
    let unsaved: Bool
    let sending: Bool
    @Binding var asking: Bool
    let close: () -> Void

    enum Tap { case nothing, ask, close }
    static func tap(unsaved: Bool, sending: Bool) -> Tap {
        sending ? .nothing : (unsaved ? .ask : .close)
    }
    private var tap: Tap { Self.tap(unsaved: unsaved, sending: sending) }

    var body: some View {
        Button {
            switch tap {
            case .nothing: break
            case .ask: asking = true
            case .close: close()
            }
        } label: {
            NavyBarLabel(title)
        }
        .disabled(tap == .nothing)
        .tint(Brand.textOnNavy)
    }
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
