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

    /// False once something was changed after this load was sent.
    func isLive(_ load: Int) -> Bool { load > dropped }

    /// The load whose answer for `part` is on screen; 0 before the first.
    func shownLoad(_ part: Part) -> Int { shown[part, default: 0] }

    /// Something was just changed: every load already out is from before it.
    mutating func dropStarted() { dropped = started }
}
