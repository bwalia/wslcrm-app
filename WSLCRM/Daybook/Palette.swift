import SwiftUI
import UIKit

/// Daybook's colours, from daybook.co.uk (navy, gold and warm paper). Stands in for the shared
/// `Palette` in WSLCRM/DesignSystem/Theme.swift, so every shared screen draws in them.
enum Palette {
    static let navy = rgb(0x14213D)
    static let navyAlt = rgb(0x0A1220)
    static let indigo = rgb(0x1D3A5F)
    static let indigo2 = rgb(0x274B78)

    static let onDarkInk = rgb(0xEEF1F6)
    static let onDarkMuted = rgb(0xB3BDCE)
    /// Gold on the navy band.
    static let onDarkGold = rgb(0xD4B26A)

    static let canvas = pair(light: 0xF6F4EE, dark: 0x0E1626)
    static let card = pair(light: 0xFFFFFF, dark: 0x141F33)
    static let hairline = pair(light: 0xDDD6C6, dark: 0x2A3852)
    /// Gold words and icons on paper: at least 4.5:1 in both appearances.
    static let gold = pair(light: 0x7A5C1A, dark: 0xD4B26A)
    static let goldTint = pair(light: 0xF4ECD8, dark: 0x33291A)

    static let heroGradient = LinearGradient(colors: [navy, indigo], startPoint: .topLeading, endPoint: .bottomTrailing)

    /// White glyphs on each are above 4.5:1. Eight, as in the shared palette: screens pick some by position.
    static let tileColors: [Color] = [
        rgb(0x1D3A5F), rgb(0x7A5C1A), rgb(0x2F6299), rgb(0x1F6F5C), rgb(0x5847C2), rgb(0x8F5000), rgb(0x59637A), rgb(0x8A3B4C),
    ]

    /// A stable colour for a key, the same on every launch.
    static func tile(for key: String) -> Color {
        let sum = key.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return tileColors[sum % tileColors.count]
    }

    private static func rgb(_ hex: UInt32) -> Color { Color(uiColor: ui(hex)) }

    private static func pair(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? ui(dark) : ui(light) })
    }

    private static func ui(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
