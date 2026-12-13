import AppKit
import SwiftUI

/// The preset note colours. Raw values are what notes store, so they never change.
enum Paper: String, CaseIterable {
    case system = "System", chalk = "Chalk", butter = "Butter", sage = "Sage", rose = "Rose", blue = "Rain"
    case graphite = "Graphite"
    var light: Int {
        switch self {
        case .graphite: 0x232326
        case .system: 0xF7F7F8
        case .chalk: 0xF4F3EF
        case .butter: 0xF8F1DC
        case .sage: 0xECF1E6
        case .rose: 0xF7EAE5
        case .blue: 0xE7EFF2
        }
    }
    var dark: Int {
        switch self {
        case .graphite, .system: 0x232326
        case .chalk: 0x2A2926
        case .butter: 0x2D2A1F
        case .sage: 0x222923
        case .rose: 0x2D2322
        case .blue: 0x1F282C
        }
    }
    /// The default ink as stored in rich text. Editors show it in the note's own ink instead.
    static let ink = srgb(0x302F29)
}

/// A note's colour: a preset, or any colour the person picked, stored as `#RRGGBB`.
enum NoteColor: Equatable {
    case preset(Paper)
    case custom(Int)

    static let lastCustomKey = "customPaper"

    init(stored: String) {
        if let paper = Paper(rawValue: stored) { self = .preset(paper) }
        else if let hex = Self.parse(stored) { self = .custom(hex) }
        else { self = .preset(.system) }
    }
    var stored: String {
        switch self {
        case .preset(let paper): paper.rawValue
        case .custom(let hex): String(format: "#%06X", hex)
        }
    }
    var isCustom: Bool { if case .custom = self { true } else { false } }
    /// The colour as picked, for the colour panel and the menu swatch.
    var picked: NSColor {
        switch self {
        case .preset(let paper): srgb(paper.light)
        case .custom(let hex): srgb(hex)
        }
    }
    /// Light picks get a deep version of the same hue in dark mode. Deep picks stay as they are.
    func paper(dark: Bool) -> NSColor {
        switch self {
        case .preset(let paper): return srgb(dark ? paper.dark : paper.light)
        case .custom(let hex):
            let pick = OKLCH(srgb(hex))
            guard dark, pick.l >= Palette.darkBelow else { return srgb(hex) }
            return OKLCH(l: 0.28, c: min(pick.c, 0.035), h: pick.h).color
        }
    }
    func palette(dark: Bool) -> Palette { Palette(paper: paper(dark: dark)) }

    static func parse(_ text: String) -> Int? {
        guard text.count == 7, text.hasPrefix("#") else { return nil }
        return Int(text.dropFirst(), radix: 16)
    }
    static func hex(_ color: NSColor) -> String? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        let parts = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { Int(($0 * 255).rounded()).clamped(0, 255) }
        return String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}

/// Every colour a note draws with, worked out from its paper so text stays readable.
/// Text meets WCAG AA (title 7:1, other text 4.5:1) and controls meet 3:1.
struct Palette {
    /// In dark mode, picks at or above this OKLCH lightness get a deep version of their hue.
    static let darkBelow = 0.62
    static let blue = srgb(0x3455AD), lightBlue = srgb(0xA1B8FF)

    let paper: NSColor
    let isDark: Bool
    let ink: NSColor
    let body: NSColor
    let secondary: NSColor
    let check: NSColor
    let checkFill: NSColor
    let chip: NSColor
    let chipInk: NSColor
    let accent: NSColor
    let onAccent: NSColor
    let edge: NSColor
    let rule: NSColor
    let hover: NSColor
    let overdue: NSColor
    let overdueInk: NSColor
    /// Overdue text drawn straight on the paper, as in the collapsed strip.
    let lateInk: NSColor
    let alert: NSColor
    let alertInk: NSColor

    init(paper picked: NSColor) {
        let pick = picked.usingColorSpace(.sRGB) ?? picked
        // Text goes light or dark, whichever stands out more from the pick.
        let dark = Self.contrast(.white, pick) > Self.contrast(.black, pick)
        // A mid-tone pick can't give a 7:1 title either way, so it moves just far
        // enough toward light or dark for the text to pass. The hue stays.
        var base = OKLCH(pick), paper = pick
        while base.l > 0 && base.l < 1 {
            let probe = OKLCH(l: dark ? 0.97 : 0.22, c: min(base.c, dark ? 0.012 : 0.03), h: base.h).color
            if Self.contrast(probe, paper) >= 7.5 { break }
            base.l += dark ? -0.01 : 0.01
            paper = base.color
        }
        base = OKLCH(paper)
        self.paper = paper
        isDark = dark
        /// Same hue, starting at `lightness`, moved away from the paper until it reaches `contrast`.
        func tone(_ lightness: Double, _ chroma: Double, _ contrast: Double) -> NSColor {
            var l = lightness
            while true {
                let color = OKLCH(l: l, c: min(base.c, chroma), h: base.h).color
                if Palette.contrast(color, paper) >= contrast || l <= 0 || l >= 1 { return color }
                l += dark ? 0.01 : -0.01
            }
        }
        if dark {
            ink = tone(0.97, 0.012, 7)
            body = tone(0.85, 0.03, 4.5)
            secondary = tone(0.76, 0.035, 4.5)
            check = tone(base.l + 0.2, 0.05, 3)
            checkFill = .clear
            chip = OKLCH(l: base.l + 0.06, c: base.c, h: base.h).color
            edge = NSColor(white: 1, alpha: 0.10)
            rule = NSColor(white: 1, alpha: 0.10)
            hover = NSColor(white: 1, alpha: 0.06)
        } else {
            ink = tone(0.27, 0.03, 7)
            body = tone(0.43, 0.045, 4.5)
            secondary = tone(0.50, 0.045, 4.5)
            check = tone(base.l - 0.2, 0.05, 3)
            checkFill = NSColor(white: 1, alpha: 0.75)
            chip = OKLCH(l: base.l - 0.045, c: base.c * 1.1 + 0.005, h: base.h).color
            edge = NSColor(white: 0, alpha: 0.12)
            rule = NSColor(white: 0, alpha: 0.10)
            hover = NSColor(white: 0, alpha: 0.05)
        }
        // Status chips mix red or blue into the note's own paper, so they sit right on any colour.
        // Each status ink tries a brighter and a deeper shade before falling back to the plain ink.
        let reds = dark ? [srgb(0xFFB4AB), srgb(0xFFDAD5)] : [srgb(0xB3261E), srgb(0x7F1D1D)]
        let blues = dark ? [srgb(0xC9D6FF), srgb(0xE3E9FF)] : [srgb(0x2C4A9A), srgb(0x1E2F6B)]
        let firstReadable = { (inks: [NSColor], on: NSColor, fallback: NSColor) in
            inks.first { Self.contrast($0, on) >= 4.5 } ?? fallback
        }
        overdue = paper.blended(withFraction: dark ? 0.28 : 0.16, of: srgb(0xE5484D)) ?? paper
        overdueInk = firstReadable(reds, overdue, ink)
        alert = paper.blended(withFraction: dark ? 0.24 : 0.14, of: dark ? Self.lightBlue : Self.blue) ?? paper
        alertInk = firstReadable(blues, alert, ink)
        lateInk = firstReadable(reds, paper, ink)
        let chipText = dark ? tone(0.9, 0.03, 4.5) : body
        chipInk = Self.contrast(chipText, chip) >= 4.5 ? chipText : ink
        let blue = dark ? Self.lightBlue : Self.blue
        if Self.contrast(blue, paper) >= 3 {
            accent = blue; onAccent = dark ? srgb(0x1C2440) : .white
        } else {
            accent = ink; onAccent = self.paper
        }
    }

    static func luminance(_ color: NSColor) -> Double {
        guard let c = color.usingColorSpace(.sRGB) else { return 0 }
        func linear(_ v: CGFloat) -> Double { let v = Double(v); return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
    }
    static func contrast(_ a: NSColor, _ b: NSColor) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}

/// OKLCH lightness, chroma and hue, used so derived shades keep the paper's hue.
struct OKLCH {
    var l: Double, c: Double, h: Double
    init(l: Double, c: Double, h: Double) { self.l = l; self.c = c; self.h = h }
    init(_ color: NSColor) {
        let rgb = color.usingColorSpace(.sRGB) ?? .black
        func linear(_ v: CGFloat) -> Double { let v = Double(v); return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let r = linear(rgb.redComponent), g = linear(rgb.greenComponent), b = linear(rgb.blueComponent)
        let lc = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let mc = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let sc = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        l = 0.2104542553 * lc + 0.7936177850 * mc - 0.0040720468 * sc
        let a = 1.9779984951 * lc - 2.4285922050 * mc + 0.4505937099 * sc
        let bb = 0.0259040371 * lc + 0.7827717662 * mc - 0.8086757660 * sc
        c = hypot(a, bb)
        h = (atan2(bb, a) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }
    /// The sRGB colour, with chroma reduced until it fits the sRGB gamut.
    var color: NSColor {
        let lightness = min(max(l, 0), 1)
        var chroma = max(c, 0)
        while true {
            let a = chroma * cos(h * .pi / 180), b = chroma * sin(h * .pi / 180)
            let lc = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
            let mc = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
            let sc = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
            let r = 4.0767416621 * lc - 3.3077115913 * mc + 0.2309699292 * sc
            let g = -1.2684380046 * lc + 2.6097574011 * mc - 0.3413193965 * sc
            let bl = -0.0041960863 * lc - 0.7034186147 * mc + 1.7076147010 * sc
            if [r, g, bl].allSatisfy({ $0 >= -0.0005 && $0 <= 1.0005 }) || chroma < 0.001 {
                func encode(_ v: Double) -> CGFloat {
                    let v = min(max(v, 0), 1)
                    return CGFloat(v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055)
                }
                return NSColor(srgbRed: encode(r), green: encode(g), blue: encode(bl), alpha: 1)
            }
            chroma *= 0.95
        }
    }
}

private extension Int {
    func clamped(_ low: Int, _ high: Int) -> Int { Swift.min(Swift.max(self, low), high) }
}
func srgb(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

/// Opens the macOS colour panel for one note and recolours it live while the person drags.
@MainActor final class ColorChooser: NSObject {
    static let shared = ColorChooser()
    private weak var memo: Memo?
    private weak var workspace: Workspace?
    private var pendingSave: DispatchWorkItem?

    func open(for memo: Memo, workspace: Workspace) {
        self.memo = memo; self.workspace = workspace
        let panel = NSColorPanel.shared
        panel.setTarget(nil); panel.setAction(nil)
        panel.showsAlpha = false; panel.isContinuous = true
        panel.color = NoteColor(stored: memo.paper).picked
        panel.setTarget(self); panel.setAction(#selector(changed(_:)))
        NSApp.activate(ignoringOtherApps: true)
        panel.orderFront(nil)
    }
    @objc private func changed(_ panel: NSColorPanel) {
        guard let memo, memo.modelContext != nil, let hex = NoteColor.hex(panel.color) else { return }
        memo.paper = hex
        UserDefaults.standard.set(hex, forKey: NoteColor.lastCustomKey)
        pendingSave?.cancel()
        let save = DispatchWorkItem { [weak self] in self?.workspace?.save(sync: false) }
        pendingSave = save
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: save)
    }
}
