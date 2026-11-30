//
//  AppVersion.swift
//  FXETennis
//
//  The required-update gate's comparison (20261130000005). The server keeps
//  a minimum version in app_settings.min_app_version; an app below it shows
//  UpdateRequiredView instead of the app. The minimum is raised only for a
//  release players must have, so an ordinary release never triggers this.
//
//  Versions compare number by number, never as text: 1.0.10 is newer than
//  1.0.9, and a missing part is 0 (1.0 equals 1.0.0). A string that is not a
//  version (empty, a letter, a suffix like "-beta", a part too large for an
//  Int) parses to nil, and the gate then blocks nobody: a typo in the
//  setting, or a read that failed, must never lock members out.
//

import Foundation

struct AppVersion: Comparable, Equatable {
    let parts: [Int]

    /// nil unless `string` is one or more dot-separated runs of ASCII digits.
    init?(_ string: String) {
        let pieces = string.split(separator: ".", omittingEmptySubsequences: false)
        var parts: [Int] = []
        for piece in pieces {
            guard !piece.isEmpty,
                  piece.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let number = Int(piece)
            else { return nil }
            parts.append(number)
        }
        self.parts = parts
    }

    static func == (a: AppVersion, b: AppVersion) -> Bool {
        compare(a, b) == 0
    }

    static func < (a: AppVersion, b: AppVersion) -> Bool {
        compare(a, b) < 0
    }

    private static func compare(_ a: AppVersion, _ b: AppVersion) -> Int {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0
            let y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    /// True only when both strings are versions and `current` is below
    /// `minimum`. Anything unreadable, on either side, is false: fail open.
    static func updateRequired(current: String?, minimum: String?) -> Bool {
        guard let current = current.flatMap(AppVersion.init),
              let minimum = minimum.flatMap(AppVersion.init)
        else { return false }
        return current < minimum
    }

    /// This build's marketing version (CFBundleShortVersionString). In a
    /// DEBUG build, the launch environment's FXE_FAKE_APP_VERSION stands in
    /// for it, so a UI test can act as an old app; a release build ignores it.
    static var bundleVersion: String? {
        #if DEBUG
        if let fake = ProcessInfo.processInfo.environment["FXE_FAKE_APP_VERSION"] { return fake }
        #endif
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    /// This build's number (CFBundleVersion).
    static var bundleBuild: String? {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String
    }

    /// Where Update sends someone: FXE Tennis on the App Store.
    static let storeURL = URL(string: "https://apps.apple.com/app/id6814658300")!
}
