//
//  LatestLoad.swift
//  FXETennis
//
//  A screen's loads overlap: a push, a tap, coming back to the app. The one
//  that started last wins, whichever answers last.
//

struct LatestLoad {
    private var started = 0
    private var shown = 0

    mutating func start() -> Int { started += 1; return started }

    /// True when this load may draw: nothing newer has, and nothing has
    /// changed since it was sent.
    mutating func show(_ load: Int) -> Bool {
        guard load > shown else { return false }
        shown = load
        return true
    }

    /// Something was just changed: every load already out is from before it.
    mutating func dropStarted() { shown = started }
}
