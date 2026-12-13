import AppKit
import SwiftData
import SwiftUI
import XCTest
@testable import Stickits

final class ArtworkTests: XCTestCase {
    @MainActor func testMovingAnIconKeepsExpandedSizeAcrossModeChanges() throws {
        let store = try ModelContainer(for: Memo.self, Line.self, TaskLink.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let workspace = Workspace(container: store, defaults: defaults, alerts: Alerts())
        let note = workspace.newMemo()
        XCTAssertEqual(note.paper, Paper.graphite.rawValue)
        for dark in [false, true] {
            XCTAssertEqual(NoteColor.hex(NoteColor(stored: note.paper).palette(dark: dark).paper), "#232326")
        }
        note.paper = Paper.sage.rawValue
        XCTAssertEqual(workspace.newMemo().paper, Paper.graphite.rawValue)
        XCTAssertEqual(note.paper, Paper.sage.rawValue)
        note.title = "Garden"
        let basil = try XCTUnwrap(note.lines.first)
        basil.text = "Water the basil"; basil.isTask = true
        let planted = workspace.insert(after: basil, in: note, task: true)
        planted.text = "Plant the seedlings"; planted.done = true
        note.showDone = true
        try note.setArtwork(.emoji("🌻"), for: .done)
        let controller = NoteWindow(memo: note, workspace: workspace, offset: 0)
        defer {
            controller.detach()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            withExtendedLifetime(store) {}
        }
        workspace.windowChanged = { [weak controller] _ in controller?.apply() }
        workspace.collapseStyleChanged = { [weak controller] in controller?.apply() }
        XCTAssertTrue(workspace.collapseToIcon)
        let original = controller.window.frame
        try note.setArtwork(.emoji("🐸"), for: .desktop)
        workspace.collapseToIcon = false
        let host = try XCTUnwrap(controller.window.contentView)
        func clickHandle(_ label: String, count: Int) throws {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            host.layoutSubtreeIfNeeded()
            let handle = try XCTUnwrap(host.subviewsRecursive.compactMap { $0 as? DragStrip.Handle }.first { $0.accessibilityLabel() == label })
            let location = handle.convert(NSPoint(x: handle.bounds.midX, y: handle.bounds.midY), to: nil)
            for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1))
                controller.window.sendEvent(event)
            }
            if count == 1 { XCTAssertTrue(controller.window.firstResponder === handle) }
        }
        try clickHandle("Collapse Garden", count: 1)
        XCTAssertFalse(note.collapsed)
        try clickHandle("Collapse Garden", count: 2)
        XCTAssertEqual(controller.window.frame.height, NoteWindow.collapsedHeight)
        workspace.collapseToIcon = true
        XCTAssertEqual(controller.window.frame.size, NoteWindow.iconSize)
        XCTAssertEqual(controller.window.frame.maxY, original.maxY, accuracy: 1)
        XCTAssertTrue(defaults.bool(forKey: "collapseToIcon"))

        let icon = controller.window.frame.offsetBy(dx: 10, dy: -10)
        controller.window.setFrame(icon, display: true)
        controller.remember()
        XCTAssertEqual(NSRectFromString(note.frame).size, original.size)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()
        let handle = host.subviewsRecursive.compactMap { $0 as? DragStrip.Handle }.first { $0.accessibilityLabel() == "Open Garden" }
        XCTAssertNotNil(handle)
        if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let attachment = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), uniformTypeIdentifier: "public.png")
            attachment.name = "Collapsed frog"; attachment.lifetime = .keepAlways; add(attachment)
        }
        workspace.collapseToIcon = false
        XCTAssertEqual(controller.window.frame.width, original.width, accuracy: 1)
        workspace.collapseToIcon = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try clickHandle("Open Garden", count: 1)
        XCTAssertTrue(note.collapsed)
        try clickHandle("Open Garden", count: 2)
        XCTAssertFalse(note.collapsed)
        XCTAssertEqual(controller.window.frame, original.offsetBy(dx: 10, dy: -10))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let attachment = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), uniformTypeIdentifier: "public.png")
        attachment.name = "Garden with custom done mark"; attachment.lifetime = .keepAlways; add(attachment)
    }

    @MainActor func testSettingsCanSelectEitherCollapseStyle() throws {
        let store = try ModelContainer(for: Memo.self, Line.self, TaskLink.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let workspace = Workspace(container: store, defaults: defaults, alerts: Alerts())
        let note = workspace.newMemo()
        note.collapsed = true
        let controller = NoteWindow(memo: note, workspace: workspace, offset: 0)
        workspace.collapseStyleChanged = { [weak controller] in controller?.apply() }
        let settings = NSWindow(contentViewController: NSHostingController(rootView: Preferences(workspace: workspace, applyWindowSettings: {})))
        settings.isReleasedWhenClosed = false
        settings.makeKeyAndOrderFront(nil)
        defer { settings.close(); controller.detach() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let picker = try XCTUnwrap(settings.contentView?.subviewsRecursive.compactMap { $0 as? NSSegmentedControl }.first { $0.label(forSegment: 0) == "Desktop icon" })
        XCTAssertTrue(picker.isEnabled)
        for index in [1, 0] {
            picker.selectedSegment = index
            XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertEqual(workspace.collapseToIcon, index == 0)
            XCTAssertEqual(defaults.object(forKey: "collapseToIcon") as? Bool, index == 0)
            XCTAssertEqual(controller.window.frame.height, index == 0 ? NoteWindow.iconSize.height : NoteWindow.collapsedHeight)
        }
    }

    @MainActor func testArtworkPersistsIndependentlyAfterOriginalImageIsRemoved() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "source.png")
        let storeURL = folder.appending(path: "notes.store")
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600, pixelsHigh: 300,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: source)
        let picture = try NoteArtwork.imported(from: source)
        try FileManager.default.removeItem(at: source)
        let openStore = { try ModelContainer(for: Memo.self, Line.self, TaskLink.self, configurations: ModelConfiguration(url: storeURL, cloudKitDatabase: .none)) }
        do {
            let box = try openStore()
            let frog = Memo(title: "Pond"), photo = Memo(title: "Garden")
            box.mainContext.insert(frog); box.mainContext.insert(photo)
            try frog.setArtwork(.emoji("🐸"), for: .desktop)
            try frog.setArtwork(picture, for: .done)
            try photo.setArtwork(picture, for: .desktop)
            try photo.setArtwork(.symbol("star.fill"), for: .done)
            try box.mainContext.save()
        }
        let box = try openStore()
        let notes = try box.mainContext.fetch(FetchDescriptor<Memo>(sortBy: [SortDescriptor(\.title)]))
        XCTAssertEqual(notes.map { $0.artwork(for: .desktop) }, [picture, .emoji("🐸")])
        XCTAssertEqual(notes.map { $0.artwork(for: .done) }, [.symbol("star.fill"), picture])
        guard case .picture(let png) = notes[1].artwork(for: .done) else { return XCTFail("Missing picture") }
        let image = try XCTUnwrap(NSBitmapImageRep(data: png))
        XCTAssertEqual(image.pixelsWide, 192)
        XCTAssertEqual(image.pixelsHigh, 96)
        try notes[1].setArtwork(nil, for: .done)
        XCTAssertNil(notes[1].artwork(for: .done))
        XCTAssertEqual(notes[1].artwork(for: .desktop), .emoji("🐸"))
    }
}
private extension NSView {
    var subviewsRecursive: [NSView] { subviews + subviews.flatMap(\.subviewsRecursive) }
}
