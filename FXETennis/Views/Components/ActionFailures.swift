//
//  ActionFailures.swift
//  FXETennis
//
//  A tap on a row that did not go through, on Tara's and a pro's screens. The
//  line sits at the bottom of the screen, not at the top of a page she may
//  have scrolled past, and it stays until she closes it or that same row goes
//  through: charging the next player must not erase that the last one failed.
//

import SwiftUI

struct ActionFailures: Equatable {
    struct Line: Identifiable, Equatable {
        let id: AnyHashable
        let text: String
    }

    /// Oldest first, one per row.
    private(set) var lines: [Line] = []

    /// `who`: the person on the row, since the bar is not beside it.
    mutating func add(_ row: AnyHashable, who: String? = nil, _ text: String) {
        clear(row)
        lines.append(Line(id: row, text: who.map { "\($0): \(text)" } ?? text))
    }

    /// The row went through, or is being tried again.
    mutating func clear(_ row: AnyHashable) { lines.removeAll { $0.id == row } }

    /// The last few: more than that would cover the page.
    var shown: [Line] { lines.suffix(3) }

    /// OK. Only what she has read goes; earlier ones come up next.
    mutating func clearShown() { lines.removeLast(shown.count) }
}

private struct ActionFailureBar: ViewModifier {
    @Binding var failures: ActionFailures

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom) {
                if !failures.lines.isEmpty {
                    HStack(alignment: .center, spacing: Brand.Spacing.sm) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(failures.shown) { line in
                                Text(line.text)
                                    .brandFont(.subheadline)
                                    .foregroundStyle(Brand.Status.canceled.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityIdentifier("action.failure")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button { failures.clearShown() } label: {
                            Text("OK")
                                .brandFont(.button)
                                .foregroundStyle(Brand.navy)
                                .frame(minWidth: Brand.Layout.minTapTarget, minHeight: Brand.Layout.minTapTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("action.failure.ok")
                    }
                    .padding(.horizontal, Brand.Spacing.cardPadding)
                    .padding(.vertical, Brand.Spacing.xs)
                    .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                    .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.Status.canceled.ink))
                    .padding(.horizontal, Brand.Spacing.pageMargin)
                    .padding(.bottom, Brand.Spacing.xs)
                }
            }
            .onChange(of: failures) { old, new in
                guard let last = new.lines.last, last != old.lines.last else { return }
                AccessibilityNotification.Announcement(last.text).post()
            }
    }
}

extension View {
    func actionFailures(_ failures: Binding<ActionFailures>) -> some View {
        modifier(ActionFailureBar(failures: failures))
    }
}
