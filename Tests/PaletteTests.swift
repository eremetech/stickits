import XCTest
import AppKit
@testable import Stickits

final class PaletteTests: XCTestCase {
    /// Presets in both modes, plus custom picks across the spectrum: pastel, bright, deep, grey, black and white.
    private var everyPaper: [(String, Palette)] {
        var papers = [(String, Palette)]()
        for paper in Paper.allCases {
            for dark in [false, true] { papers.append(("\(paper.rawValue) \(dark ? "dark" : "light")", NoteColor.preset(paper).palette(dark: dark))) }
        }
        let picks = [0xE6E0F5, 0xFFA24C, 0x24345F, 0xFFF200, 0x00FF00, 0xFF0000, 0x0000FF, 0x808080, 0x9E9E9E, 0x000000, 0xFFFFFF, 0x7FD1C3, 0xC0392B]
        for hex in picks {
            for dark in [false, true] { papers.append((String(format: "#%06X %@", hex, dark ? "dark" : "light"), NoteColor.custom(hex).palette(dark: dark))) }
        }
        return papers
    }

    func testEveryPaperKeepsTextReadable() {
        for (name, p) in everyPaper {
            XCTAssertGreaterThanOrEqual(Palette.contrast(p.ink, p.paper), 7, "\(name) title")
            XCTAssertGreaterThanOrEqual(Palette.contrast(p.body, p.paper), 4.5, "\(name) body")
            XCTAssertGreaterThanOrEqual(Palette.contrast(p.secondary, p.paper), 4.5, "\(name) secondary")
            XCTAssertGreaterThanOrEqual(Palette.contrast(p.check, p.paper), 3, "\(name) check")
            XCTAssertGreaterThanOrEqual(Palette.contrast(p.chipInk, p.chip), 4.5, "\(name) chip")
            XCTAssertGreaterThanOrEqual(Palette.contrast(p.accent, p.paper), 3, "\(name) accent")
            XCTAssertGreaterThanOrEqual(Palette.contrast(p.overdueInk, p.overdue), 4.5, "\(name) overdue")
            XCTAssertGreaterThanOrEqual(Palette.contrast(p.alertInk, p.alert), 4.5, "\(name) alert")
            XCTAssertGreaterThanOrEqual(Palette.contrast(p.lateInk, p.paper), 4.5, "\(name) overdue count")
        }
    }

    func testDeepPicksGetLightTextAndLightPicksDeepenInDarkMode() {
        XCTAssertTrue(NoteColor.custom(0x24345F).palette(dark: false).isDark)
        XCTAssertFalse(NoteColor.custom(0xE6E0F5).palette(dark: false).isDark)
        XCTAssertTrue(NoteColor.custom(0xE6E0F5).palette(dark: true).isDark)
        XCTAssertEqual(NoteColor.hex(NoteColor.custom(0x24345F).paper(dark: true)), "#24345F")
        let deepened = OKLCH(NoteColor.custom(0xE6E0F5).paper(dark: true))
        XCTAssertEqual(deepened.l, 0.28, accuracy: 0.01)
        XCTAssertEqual(deepened.h, OKLCH(srgb(0xE6E0F5)).h, accuracy: 2)
    }

    func testStoredColoursRoundTrip() {
        XCTAssertEqual(NoteColor(stored: "Rain"), .preset(.blue))
        XCTAssertEqual(NoteColor(stored: "#E6E0F5"), .custom(0xE6E0F5))
        XCTAssertEqual(NoteColor.custom(0xE6E0F5).stored, "#E6E0F5")
        XCTAssertEqual(NoteColor(stored: "Lilac"), .preset(.system))
        XCTAssertEqual(NoteColor(stored: "#12345"), .preset(.system))
        XCTAssertEqual(NoteColor.hex(srgb(0xFFA24C)), "#FFA24C")
    }

    func testEditorShowsCompactTextAndStoresItUnchanged() throws {
        let ink = NoteColor.custom(0x24345F).palette(dark: false).ink
        let red = NSColor(srgbRed: 0.8, green: 0.1, blue: 0.1, alpha: 1)
        let stored = NSMutableAttributedString(string: "Plain ", attributes: PaperEditor.base)
        stored.append(NSAttributedString(string: "Big red", attributes: [.font: NSFont.boldSystemFont(ofSize: 22), .foregroundColor: red]))

        let shown = PaperEditor.display(stored, ink: ink)
        let plainFont = try XCTUnwrap(shown.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(plainFont.pointSize, 12.5, accuracy: 0.01)
        let plainInk = try XCTUnwrap(shown.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
        XCTAssertEqual(NoteColor.hex(plainInk), NoteColor.hex(ink))
        let redShown = try XCTUnwrap(shown.attribute(.foregroundColor, at: 7, effectiveRange: nil) as? NSColor)
        XCTAssertEqual(NoteColor.hex(redShown), NoteColor.hex(red))

        let back = PaperEditor.stored(shown, ink: ink)
        let backPlain = try XCTUnwrap(back.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(backPlain.pointSize, 15, accuracy: 0.01)
        let backBig = try XCTUnwrap(back.attribute(.font, at: 7, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(backBig.pointSize, 22, accuracy: 0.01)
        XCTAssertTrue(NSFontManager.shared.traits(of: backBig).contains(.boldFontMask))
        let backInk = try XCTUnwrap(back.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
        XCTAssertEqual(NoteColor.hex(backInk), NoteColor.hex(Paper.ink))
    }
}
