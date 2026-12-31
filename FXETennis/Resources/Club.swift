//
//  Club.swift
//  Written by scripts/apply-club.py from clubs/fxe/club.json. Do not edit.
//
//  Everything that belongs to one club. A screen that names the club or its
//  coach reads it from here, never from a word typed into the screen.
//

import Foundation

enum Club {
    static let name = "FXE Tennis"
    static let shortName = "FXE"
    /// The club whose members get member prices.
    static let memberOf = "Foxcroft East Racquet & Swim Club"
    static let coach = "Tara"
    static let contactEmail = "fersctennispro@gmail.com"

    static let urlScheme = "fxetennis"
    static let storeURL = URL(string: "https://apps.apple.com/app/id6814658300")!
    static let privacyURL = URL(string: "https://fxe-tennis-admin.vercel.app/privacy.html")!
    static let resetURL = URL(string: "https://fxe-tennis-admin.vercel.app/reset.html")!

    static let supabaseURL = URL(string: "https://amnaxvznkadkgzdxzegw.supabase.co")!
    /// The publishable key: safe in an app (SupabaseClient.swift).
    static let supabaseKey = "sb_publishable_J-UBIJSqeljvVuyb4P27Jg_jLngLuBW"

    enum Features {
        static let juniors = true
    }

    enum Colors {
        static let primary: UInt32 = 0x0A1B3D
        static let accent: UInt32 = 0x4F7A38
        static let accentText: UInt32 = 0x446A30
        static let page: UInt32 = 0xF2F0EC
        static let pageWarm: UInt32 = 0xEAE6DF
    }
}
