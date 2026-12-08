//
//  ProgramColor.swift
//  FXETennis
//
//  A juniors program's colour, read from its name (decision 0065). Tara,
//  2026-12-06: "Can we label the orange dot Tuesdays with an orange
//  line/bar/background color behind the words? ... color coordinate these".
//  Her programs are named for the ball (Red Dot, Orange Dot, Recreational
//  Yellow), so the name is the one place the colour already lives; a program
//  with no colour in its name (the Elites, camps) gets navy.
//
//  Each colour carries white or navy text at 5:1 or better (measured
//  2026-12-06: red 6.5, orange 5.2, yellow with navy 10.5, green 6.3).
//

import SwiftUI

enum ProgramColor: Equatable {
    case red, orange, yellow, green, plain

    /// The first ball colour named, as a word: "Recreational Yellow
    /// Thursdays" is yellow, "Junior Elite" is plain.
    static func of(_ name: String) -> ProgramColor {
        let words = Set(name.lowercased().split { !$0.isLetter }.map(String.init))
        if words.contains("red") { return .red }
        if words.contains("orange") { return .orange }
        if words.contains("yellow") { return .yellow }
        if words.contains("green") { return .green }
        return .plain
    }

    var band: Color {
        switch self {
        case .red: Brand.programRed
        case .orange: Brand.programOrange
        case .yellow: Brand.programYellow
        case .green: Brand.courtText
        case .plain: Brand.navy
        }
    }

    var text: Color {
        self == .yellow ? Brand.navy : Brand.textOnNavy
    }
}
