import AppKit
import SwiftUI
import SwiftData

final class NotePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
@MainActor final class NoteWindow: NSObject, NSWindowDelegate {
    static let collapsedHeight: CGFloat = 32
    static let iconSize = NSSize(width: 56, height: 56)
    let memo: Memo
    let workspace: Workspace
    let window: NotePanel
    let editing = NoteEditing()
    private var host: NSHostingView<AnyView>?
    private var adjusting = false
    private var expanded: NSRect
    private var wasCollapsed = false
    private var isIcon = false
    private var didDetach = false
    init(memo: Memo, workspace: Workspace, offset: Int) {
        self.memo = memo; self.workspace = workspace
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let step = CGFloat(offset % 8) * 24
        let initial = NSRect(x: visible.midX - 170 + step, y: visible.midY - 100 - step, width: 336, height: 224)
        let stored = NSRectFromString(memo.frame)
        expanded = stored.width >= 230 && stored.height >= 130 ? stored : initial
        window = NotePanel(contentRect: expanded, styleMask: [.borderless,.resizable], backing: .buffered, defer: false)
        super.init()
        window.isFloatingPanel = false; window.hidesOnDeactivate = false; window.isReleasedWhenClosed = false
        window.title = memo.title; window.isExcludedFromWindowsMenu = true
        window.minSize = NSSize(width: 230, height: 130)
        window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = true
        let host = NSHostingView(rootView: AnyView(NoteView(memo: memo, workspace: workspace, editing: editing)))
        host.sizingOptions = []; host.wantsLayer = true; host.layer?.cornerRadius = 12; host.layer?.cornerCurve = .continuous; host.layer?.masksToBounds = true
        self.host = host
        window.contentView = host; window.delegate = self
        apply(); keepVisible(); window.orderFront(nil)
    }
    /// Drops the SwiftUI host before SwiftData can reset the note. A later display
    /// cycle otherwise renders `NoteView` against models the context has already invalidated.
    func detach() {
        guard !didDetach else { return }
        didDetach = true
        window.delegate = nil
        releaseHost()
        window.close()
    }
    private func releaseHost() {
        guard let host else { return }
        editing.active = nil
        if window.firstResponder != nil { window.makeFirstResponder(nil) }
        host.rootView = AnyView(Color.clear.frame(width: 1, height: 1))
        host.layoutSubtreeIfNeeded()
        if window.contentView === host { window.contentView = nil }
        host.removeFromSuperview()
        self.host = nil
    }
    func windowWillClose(_ notification: Notification) {
        guard !didDetach else { return }
        didDetach = true
        releaseHost()
    }
    func apply(placement: PinPlacement? = nil) {
        adjusting = true
        defer { adjusting = false }
        let pin = placement ?? PinPlacement(rawValue: UserDefaults.standard.string(forKey: "pinPlacement") ?? "") ?? .desktops
        window.level = memo.pinned ? .floating : (window.isKeyWindow ? .normal : NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1))
        var behavior: NSWindow.CollectionBehavior = [.stationary, .ignoresCycle]
        if !memo.pinned || pin != .current { behavior.insert(.canJoinAllSpaces) }
        behavior.insert(memo.pinned && pin == .fullscreen ? .fullScreenAuxiliary : .fullScreenNone)
        if memo.pinned && pin == .fullscreen { behavior.insert(.canJoinAllApplications) }
        window.collectionBehavior = behavior
        if memo.collapsed {
            if !wasCollapsed { expanded = window.frame }
            isIcon = workspace.collapseToIcon
            let size = isIcon ? Self.iconSize : NSSize(width: expanded.width, height: Self.collapsedHeight)
            window.maxSize = NSSize(width: 10000, height: 10000)
            window.minSize = isIcon ? size : NSSize(width: 230, height: size.height)
            window.maxSize = isIcon ? size : NSSize(width: 4000, height: size.height)
            window.setFrame(NSRect(origin: NSPoint(x: expanded.minX, y: expanded.maxY - size.height), size: size), display: true)
            keepVisible()
            expanded.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - expanded.height)
        } else {
            isIcon = false
            window.maxSize = NSSize(width: 10000,height: 10000); window.minSize = NSSize(width: 230,height: 130)
            if wasCollapsed {
                window.setFrame(expanded, display: true)
                keepVisible()
                expanded = window.frame
            }
        }
        host?.layer?.cornerRadius = memo.collapsed ? 9 : 12
        window.invalidateShadow()
        wasCollapsed = memo.collapsed; memo.frame = NSStringFromRect(expanded)
    }
    func keepVisible() {
        let frame = window.frame
        let best = NSScreen.screens.filter { $0.visibleFrame.intersects(frame) }.max { a, b in
            let aa = frame.intersection(a.visibleFrame), bb = frame.intersection(b.visibleFrame)
            return aa.width * aa.height < bb.width * bb.height
        }
        guard let screen = best ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        var fixed = frame
        fixed.size.width = min(area.width, frame.width); fixed.size.height = min(area.height, frame.height)
        fixed.origin.x = min(max(frame.minX, area.minX), area.maxX - fixed.width)
        fixed.origin.y = min(max(frame.minY, area.minY), area.maxY - fixed.height)
        if fixed != frame {
            window.setFrame(fixed, display: true)
            remember()
        }
    }
    func remember() {
        guard !adjusting else { return }
        let now = window.frame
        if memo.collapsed {
            expanded.origin = NSPoint(x: now.minX, y: now.maxY - expanded.height)
            if !isIcon { expanded.size.width = now.width }
        }
        else { expanded = now }
        memo.frame = NSStringFromRect(expanded); workspace.save(sync: false)
    }
    func windowDidMove(_ notification: Notification) { remember() }
    func windowDidEndLiveResize(_ notification: Notification) { remember() }
    func windowDidBecomeKey(_ notification: Notification) {
        if !memo.pinned { window.level = .normal }
    }
    func windowDidResignKey(_ notification: Notification) {
        if !memo.pinned { window.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1) }
    }
    func blink() {
        guard let layer = host?.layer else { return }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let pulse = CAKeyframeAnimation(keyPath: "borderWidth")
        pulse.values = reduced ? [3, 3] : [0, 3, 0, 3, 0]
        pulse.duration = 2
        layer.borderColor = NSColor.systemOrange.cgColor
        layer.add(pulse, forKey: "taskReminder")
    }
    func reveal(_ line: UUID? = nil) {
        if memo.collapsed { memo.collapsed = false; apply(); workspace.save(sync: false) }
        if !memo.pinned { window.level = .normal }
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        if let line { editing.focus(line) }
    }
}

@MainActor func discardNote(_ memo: Memo, window: NoteWindow?, workspace: Workspace) {
    for line in memo.lines { workspace.alerts.cancel(line.id) }
    window?.detach()
    workspace.context.delete(memo)
    workspace.save()
}

@MainActor final class Desktop: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var workspace: Workspace!
    private var windows = [UUID: NoteWindow]()
    private var statusItem: NSStatusItem!
    private var prefs: NSWindow?
    func applicationDidFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        do {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let folder = support.appending(path: "org.stickits.desktop", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let store = ModelConfiguration(url: folder.appending(path: "Stickits.store"), cloudKitDatabase: .none)
            let container = try ModelContainer(for: Memo.self, Line.self, TaskLink.self, configurations: store)
            let alerts = Alerts()
            workspace = Workspace(container: container, alerts: alerts)
            alerts.configure(); alerts.reveal = { [weak self] id in self?.revealTask(id) }
            alerts.blink = { [weak self] id in
                self?.windows.values.first { controller in
                    controller.memo.lines.contains { $0.id == id && $0.isTask && !$0.done }
                }?.blink()
            }
            alerts.report = { [weak self] message in self?.showError(message) }
            workspace.windowChanged = { [weak self] memo in self?.windows[memo.id]?.apply() }
            workspace.collapseStyleChanged = { [weak self] in
                self?.windows.values.filter { $0.memo.collapsed }.forEach { $0.apply() }
            }
            workspace.notesChanged = { [weak self] in self?.restore() }
            workspace.createNote = { [weak self] in self?.createNote() }
            workspace.showSettings = { [weak self] in self?.settings() }
            workspace.deleteNote = { [weak self] memo in self?.confirmDelete(memo) }
            installMenus()
            restore()
            if windows.isEmpty { createNote() }
            workspace.start()
        } catch { showError("Stickits could not open its local note store. \(error.localizedDescription)"); NSApp.terminate(nil) }
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) { windows.values.forEach { $0.keepVisible() } }
    func applicationWillTerminate(_ notification: Notification) {
        for controller in windows.values { controller.detach() }
        windows.removeAll()
        workspace?.save(sync: false)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if windows.isEmpty { createNote() } else { windows.values.sorted { $0.memo.created > $1.memo.created }.first?.reveal() }
        return true
    }
    func restore() {
        do {
            for memo in try workspace.context.fetch(FetchDescriptor<Memo>(sortBy: [SortDescriptor(\.created)])) {
                if let controller = windows[memo.id] { controller.window.title = memo.title }
                else {
                    windows[memo.id] = NoteWindow(memo: memo, workspace: workspace, offset: windows.count)
                    for line in memo.lines where line.alert != nil { workspace.alerts.scheduleBlink(for: line) }
                }
            }
        } catch { showError(error.localizedDescription) }
    }
    private func revealTask(_ id: UUID) {
        for controller in windows.values {
            if let line = controller.memo.lines.first(where: { $0.id == id }) {
                if line.done { controller.memo.showDone = true }
                controller.reveal(id); return
            }
        }
    }
    @objc func createNote() {
        let memo = workspace.newMemo()
        windows[memo.id]?.reveal(memo.lines.first?.id)
    }
    @objc private func selectNote(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { windows[id]?.reveal() }
    }
    private func confirmDelete(_ memo: Memo) {
        let alert = NSAlert(); alert.messageText = "Delete “\(memo.title)”?"; alert.informativeText = "This also removes its linked tasks from their lists."
        alert.addButton(withTitle: "Cancel"); alert.addButton(withTitle: "Delete")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        discardNote(memo, window: windows.removeValue(forKey: memo.id), workspace: workspace)
    }
    private func showError(_ message: String) {
        let alert = NSAlert(); alert.messageText = "Stickits"; alert.informativeText = message; alert.runModal()
    }
    @objc func settings() {
        if prefs == nil {
            let root = Preferences(workspace: workspace) { [weak self] in self?.windows.values.forEach { $0.apply() } }
            let window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.styleMask = [.titled,.closable]; window.title = "Stickits Settings"; window.isReleasedWhenClosed = false
            window.center(); prefs = window
        }
        NSApp.activate(ignoringOtherApps: true); prefs?.makeKeyAndOrderFront(nil)
    }
    private func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key); i.target = self; return i
    }
    private func installMenus() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Stickits")
        statusItem.button?.toolTip = "Stickits"
        let menu = NSMenu(); menu.delegate = self; statusItem.menu = menu
        let main = NSMenu(), app = NSMenu(), edit = NSMenu(title: "Edit")
        let appItem = NSMenuItem(); main.addItem(appItem); appItem.submenu = app
        app.addItem(item("New note", #selector(createNote), "n")); app.addItem(item("Settings…", #selector(settings), ","))
        app.addItem(withTitle: "Quit Stickits", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let editItem = NSMenuItem(); main.addItem(editItem); editItem.submenu = edit
        for (title, selector, shortcut) in [("Undo","undo:","z"),("Redo","redo:","Z"),("Cut","cut:","x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: shortcut)
        }
        NSApp.mainMenu = main
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems(); menu.addItem(item("New note", #selector(createNote), "n"))
        if !windows.isEmpty {
            menu.addItem(.separator())
            for w in windows.values.sorted(by: { $0.memo.created < $1.memo.created }) {
                let i = item(w.memo.title, #selector(selectNote(_:))); i.representedObject = w.memo.id; menu.addItem(i)
            }
        }
        menu.addItem(.separator()); menu.addItem(item("Settings…", #selector(settings), ","))
        menu.addItem(withTitle: "Quit Stickits", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }
}

