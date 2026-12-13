import XCTest
import SwiftData
import AppKit
@testable import Stickits

@MainActor private final class TestProvider: TaskProvider {
    var rows = [RemoteTask]()
    var writes = 0
    var loseResponse = false
    func lists() async throws -> [ListTarget] { [] }
    func tasks(_ target: ListTarget) async throws -> [RemoteTask] { rows }
    func save(_ fields: TaskFields, marker: UUID, existing: RemoteTask?, target: ListTarget) async throws -> RemoteTask {
        writes += 1
        let value = RemoteTask(id: existing?.id ?? UUID().uuidString, fields: fields, marker: marker.uuidString)
        rows.removeAll { $0.id == value.id }; rows.append(value)
        if loseResponse { loseResponse = false; throw URLError(.networkConnectionLost) }
        return value
    }
    func remove(_ remote: RemoteTask, target: ListTarget) async throws { rows.removeAll { $0.id == remote.id } }
}

final class StickitsTests: XCTestCase {
    @MainActor private func finish(_ container: ModelContainer, _ windows: NoteWindow...) {
        for note in windows { note.detach() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        withExtendedLifetime(container) {}
    }
    @MainActor private func editor(in controller: NoteWindow, id: UUID) throws -> PaperEditor {
        func find(_ view: NSView) -> PaperEditor? {
            if let editor = view as? PaperEditor, editor.lineID == id { return editor }
            return view.subviews.lazy.compactMap(find).first
        }
        controller.window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        return try XCTUnwrap(controller.window.contentView.flatMap(find))
    }
    @MainActor private func session() throws -> (ModelContainer, Workspace) {
        let container = try ModelContainer(for: Memo.self, Line.self, TaskLink.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let workspace = Workspace(container: container, defaults: UserDefaults(suiteName: UUID().uuidString)!, alerts: Alerts())
        return (container, workspace)
    }
    func testCalendarDaysStayLocal() throws {
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-04-02T00:15:00Z"))
        var west = Calendar(identifier: .gregorian); west.timeZone = TimeZone(secondsFromGMT: -7 * 3600)!
        XCTAssertEqual(Day(instant, calendar: west).value, "2026-04-01")
        XCTAssertEqual(Day(wire: "2026-04-01T00:00:00.000Z")?.value, "2026-04-01")
        XCTAssertNil(Day(wire: "2026-02-30"))
    }
    @MainActor func testReopenRestoresPositionAndFormatting() throws {
        let (container, w) = try session()
        let memo = w.newMemo(), first = try XCTUnwrap(memo.lines.first)
        first.text = "Before"
        let middle = w.insert(after: first, in: memo, task: true)
        middle.replaceText(NSAttributedString(string: "Call June", attributes: [.font: NSFont.boldSystemFont(ofSize: 18)]))
        let last = w.insert(after: middle, in: memo, task: false); last.text = "After"
        memo.pinned = true; memo.collapsed = true; memo.frame = "{{30, 45}, {320, 260}}"; memo.title = "Friday"
        w.toggle(middle); XCTAssertEqual(memo.ordered.filter { !$0.done }.map(\.text), ["Before","After"])
        w.toggle(middle)
        let reloaded = try XCTUnwrap(ModelContext(container).fetch(FetchDescriptor<Memo>()).first)
        XCTAssertEqual(reloaded.ordered.map(\.text), ["Before","Call June","After"])
        XCTAssertTrue(reloaded.pinned && reloaded.collapsed); XCTAssertEqual(reloaded.title, "Friday")
        let rich = try XCTUnwrap(NSAttributedString(rtf: try XCTUnwrap(middle.rich), documentAttributes: nil))
        let font = try XCTUnwrap(rich.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
    }
    @MainActor func testLostResponseRemoteEditsAndOfflineDeletion() async throws {
        let (container, w) = try session()
        defer { withExtendedLifetime(container) {} }
        let memo = w.newMemo(), line = try XCTUnwrap(memo.lines.first)
        line.isTask = true; line.text = "Call June"; line.due = "2026-04-01"
        let target = ListTarget(service: .google, account: "test", list: "test", name: "Work")
        let link = try TaskLink(line.id, target: target); w.context.insert(link); try w.context.save()
        let provider = TestProvider(); provider.loseResponse = true
        do { try await w.reconcile(link, target: target, all: [], adapter: provider); XCTFail("Expected a lost response") }
        catch is URLError {}
        try await w.reconcile(link, target: target, all: provider.rows, adapter: provider)
        XCTAssertEqual(provider.rows.count, 1); XCTAssertEqual(provider.writes, 1)
        line.text = "Call June after lunch"; provider.rows[0].fields.day = "2026-04-03"; provider.rows[0].fields.done = true
        try await w.reconcile(link, target: target, all: provider.rows, adapter: provider)
        XCTAssertTrue(line.done); XCTAssertEqual(line.due, "2026-04-03"); XCTAssertEqual(provider.rows.first?.fields.title, line.text)
        w.toggle(line)
        try await w.reconcile(link, target: target, all: provider.rows, adapter: provider)
        XCTAssertEqual(provider.rows.first?.fields.done, false)
        w.context.delete(memo); try w.context.save()
        try await w.reconcile(link, target: target, all: provider.rows, adapter: provider)
        XCTAssertTrue(provider.rows.isEmpty); XCTAssertEqual(try w.context.fetchCount(FetchDescriptor<TaskLink>()), 0)
    }
    @MainActor func testNativeEditorConvertsOneParagraphAndContinuesChecklist() throws {
        let (container, workspace) = try session()
        let note = workspace.newMemo()
        let controller = NoteWindow(memo: note, workspace: workspace, offset: 0)
        defer { finish(container, controller) }
        let first = try XCTUnwrap(note.lines.first)
        let body = try editor(in: controller, id: first.id)
        controller.window.makeFirstResponder(body)
        body.insertText("Morning\nCall June\nEvening", replacementRange: NSRange(location: 0, length: 0))
        body.setSelectedRange(NSRange(location: 9, length: 0))
        body.convertAction?()
        XCTAssertEqual(note.ordered.map(\.text), ["Morning", "Call June", "Evening"])
        XCTAssertEqual(note.ordered.map(\.isTask), [false, true, false])
        let task = note.ordered[1], view = try editor(in: controller, id: task.id)
        controller.window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: 0, length: 4))
        controller.editing.style(trait: .boldFontMask)
        let bold = try XCTUnwrap(view.attributedString().attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(NSFontManager.shared.traits(of: bold).contains(.boldFontMask))
        view.setSelectedRange(NSRange(location: 9, length: 0)); view.insertNewline(nil)
        XCTAssertEqual(note.ordered.map(\.isTask), [false, true, true, false])
        let empty = note.ordered[2]
        try editor(in: controller, id: empty.id).insertNewline(nil)
        XCTAssertFalse(empty.isTask)
    }
    @MainActor func testWindowCollapseAndPin() throws {
        let (container, w) = try session()
        w.collapseToIcon = false
        let memo = w.newMemo(); memo.title = "Studio errands"
        let first = try XCTUnwrap(memo.lines.first); first.text = "Use the uncoated stock."
        let task = w.insert(after: first, in: memo, task: true); task.text = "Pick up the proofs"; task.due = "2026-12-11"
        let next = w.insert(after: task, in: memo, task: true); next.text = "Email June"
        let completed = w.insert(after: next, in: memo, task: true); completed.text = "Send the artwork"; completed.done = true
        let controller = NoteWindow(memo: memo, workspace: w, offset: 0)
        defer { finish(container, controller) }
        let expanded = controller.window.frame
        XCTAssertLessThan(controller.window.level.rawValue, NSWindow.Level.normal.rawValue)
        memo.collapsed = true; memo.pinned = true; controller.apply()
        XCTAssertEqual(controller.window.frame.height, NoteWindow.collapsedHeight, accuracy: 1)
        XCTAssertEqual(controller.window.frame.maxY, expanded.maxY, accuracy: 1)
        XCTAssertEqual(controller.window.level, .floating)
        controller.apply(placement: .desktops)
        XCTAssertTrue(controller.window.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertFalse(controller.window.collectionBehavior.contains(.fullScreenAuxiliary))
        controller.apply(placement: .current)
        XCTAssertFalse(controller.window.collectionBehavior.contains(.canJoinAllSpaces))
        controller.apply(placement: .fullscreen)
        XCTAssertTrue(controller.window.collectionBehavior.contains([.fullScreenAuxiliary, .canJoinAllApplications]))
        memo.collapsed = false; controller.apply()
        XCTAssertEqual(controller.window.frame.height, expanded.height, accuracy: 1)
        let view = try XCTUnwrap(controller.window.contentView)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            controller.window.appearance = NSAppearance(named: appearance)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let attachment = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), uniformTypeIdentifier: "public.png")
            attachment.name = appearance == .aqua ? "Light note" : "Dark note"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
    @MainActor func testDeletingAnOpenNoteDetachesTheEditor() throws {
        let (container, workspace) = try session()
        let note = workspace.newMemo(); note.title = "Desk"
        let controller = NoteWindow(memo: note, workspace: workspace, offset: 0)
        defer { finish(container, controller) }
        let line = try XCTUnwrap(note.lines.first)
        let editor = try editor(in: controller, id: line.id)
        controller.window.makeFirstResponder(editor)
        editor.insertText("Private line", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(controller.window.firstResponder === editor)
        XCTAssertEqual(line.text, "Private line")
        discardNote(note, window: controller, workspace: workspace)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNil(controller.window.contentView)
        XCTAssertFalse(controller.window.isVisible)
        XCTAssertNil(controller.editing.active)
        XCTAssertEqual(try workspace.context.fetchCount(FetchDescriptor<Memo>()), 0)
        XCTAssertEqual(try workspace.context.fetchCount(FetchDescriptor<Line>()), 0)
    }

    @MainActor func testExpandingACollapsedNoteAfterItsDisplayDisappears() throws {
        let (container, workspace) = try session()
        let memo = workspace.newMemo()
        let screen = try XCTUnwrap(NSScreen.main)
        let original = NSRect(x: screen.visibleFrame.midX, y: screen.visibleFrame.minY - 900,
                              width: 320, height: 250)
        memo.frame = NSStringFromRect(original)
        memo.collapsed = true
        let controller = NoteWindow(memo: memo, workspace: workspace, offset: 0)
        defer { finish(container, controller) }
        XCTAssertTrue(NSScreen.screens.contains { $0.visibleFrame.contains(controller.window.frame) })
        memo.collapsed = false
        controller.apply()
        XCTAssertEqual(controller.window.frame.size, original.size)
        XCTAssertTrue(NSScreen.screens.contains { $0.visibleFrame.contains(controller.window.frame) })
    }
}

