import AppKit
import SwiftUI

enum Paper: String, CaseIterable {
    case butter = "Butter", sage = "Sage", rose = "Rose", blue = "Rain", chalk = "Chalk"
    var tint: NSColor {
        switch self {
        case .butter: color(0xF4E6AA)
        case .sage: color(0xD9E5CA)
        case .rose: color(0xF2D7CD)
        case .blue: color(0xD6E5E9)
        case .chalk: color(0xEDEAE1)
        }
    }
    var header: NSColor { tint.blended(withFraction: 0.055, of: Self.ink)! }
    static let ink = color(0x302F29)
    static let inkColor = Color(nsColor: ink)
    static let secondary = Color(nsColor: color(0x57564B))
}
private func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

