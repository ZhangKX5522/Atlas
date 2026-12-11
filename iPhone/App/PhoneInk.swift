// What is in my travel journal? A printed world atlas sets the scale.
// Warm cotton paper and deep maritime ink give the geography the foreground.
import SwiftUI
import UIKit

enum PhoneInk {
    static let paper = pair(0xF8F6F0, 0x182125)
    static let surface = pair(0xFFFEFA, 0x253034)
    static let text = pair(0x182D31, 0xF3F1E7)
    static let muted = pair(0x516267, 0xB3C1BD)
    static let accent = pair(0x165B60, 0x8FD3C7)
    static let gold = pair(0x805A29, 0xE9C388)
    static let line = pair(0xD3D8CF, 0x445250)

    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((value >> 16) & 255) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }
}
