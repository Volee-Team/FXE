//
//  LatestLoad.swift
//  FXETennis
//
//  A screen's loads overlap: a push, a tap, coming back to the app. For each
//  thing a screen reads, the load that started last wins, whichever answers
//  last. A read that failed wins nothing, so an older load's good answer may
//  still draw.
//

struct LatestLoad<Part: Hashable> {
    private var started = 0
    private var dropped = 0
    private var shown: [Part: Int] = [:]
    private var failed: [Part: Int] = [:]
    /// What could not be read, until an answer for it arrives.
    private(set) var missed: Set<Part> = []

    mutating func start() -> Int { started += 1; return started }

    /// One read has come back, nil when it failed. Returns the answer when it
    /// may draw: nothing newer has, and nothing has changed since it was sent.
    mutating func take<Answer>(_ load: Int, _ part: Part, _ answer: Answer?) -> Answer? {
        guard isLive(load), load > shown[part, default: 0] else { return nil }
        guard let answer else { missed.insert(part); return nil }
        shown[part] = load
        missed.remove(part)
        return answer
    }

    /// A load failed. True when it may say so: nothing newer has come back.
    mutating func fail(_ load: Int, _ part: Part) -> Bool {
        guard load > max(shownLoad(part), failed[part, default: 0]) else { return false }
        failed[part] = load
        return true
    }

    /// A newer load than the one on screen failed: what is shown may be from
    /// before a change, so the line that says so stays.
    func isBehind(_ part: Part) -> Bool { failed[part, default: 0] > shownLoad(part) }

    /// False once something was changed after this load was sent.
    func isLive(_ load: Int) -> Bool { load > dropped }

    /// The load whose answer for `part` is on screen; 0 before the first.
    func shownLoad(_ part: Part) -> Int { shown[part, default: 0] }

    /// Something was just changed: every load already out is from before it.
    mutating func dropStarted() { dropped = started }
}
