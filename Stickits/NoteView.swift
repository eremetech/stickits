import AppKit
import SwiftUI

struct DragStrip: NSViewRepresentable {
    var openLabel: String?
    let collapse: () -> Void
    class Handle: NSView {
        var collapse: (() -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func accessibilityPerformPress() -> Bool { collapse?(); return true }
        override func keyDown(with event: NSEvent) {
            if [36, 49, 76].contains(event.keyCode) { collapse?() } else { super.keyDown(with: event) }
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        private var press: NSEvent?
        override func mouseDown(with event: NSEvent) {
            window?.makeKeyAndOrderFront(nil)
            window?.makeFirstResponder(self)
            press = event
        }
        override func mouseDragged(with event: NSEvent) {
            guard let press else { return }
            let start = press.locationInWindow, current = event.locationInWindow
            guard hypot(current.x - start.x, current.y - start.y) >= 3 else { return }
            self.press = nil
            window?.performDrag(with: press)
        }
        override func mouseUp(with event: NSEvent) {
            let doubleClick = press?.clickCount == 2
            press = nil
            if doubleClick { collapse?() }
        }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {
        view.collapse = collapse
        view.setAccessibilityElement(openLabel != nil)
        if let openLabel {
            view.setAccessibilityRole(.button)
            view.setAccessibilityLabel(openLabel)
            view.toolTip = openLabel
        }
    }
}
struct NoteView: View {
    @Bindable var memo: Memo
    @ObservedObject var workspace: Workspace
    @ObservedObject var editing: NoteEditing
    @State private var renaming = false
    @State private var formatting = false
    @State private var customizingIcons = false
    @State private var hoveredLine: UUID?
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.colorScheme) private var systemAppearance
    @State private var proposedTitle = ""
    private var color: NoteColor { NoteColor(stored: memo.paper) }
    @ViewBuilder var body: some View {
        if memo.collapsed && workspace.collapseToIcon {
            let art = memo.artwork(for: .desktop)
            let palette = color.palette(dark: systemAppearance == .dark)
            ZStack {
                // A nearly clear hit surface also makes transparent PNG margins draggable.
                Color.primary.opacity(0.005)
                ArtworkGlyph(artwork: art, slot: .desktop, size: art == nil ? 54 : 46)
                    .foregroundStyle(Color(nsColor: palette.accent))
                    .background {
                        if isSymbol(art) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(nsColor: palette.paper))
                        }
                    }
                if activeState == .key {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .padding(1).allowsHitTesting(false)
                }
                DragStrip(openLabel: "Open \(memo.title)") { collapse() }
            }
            .contextMenu {
                Button("Open note") { collapse() }
                Button("Customize icons…") { customizingIcons = true }
            }
            .popover(isPresented: $customizingIcons) { ArtworkPicker(memo: memo, workspace: workspace) }
        } else { noteBody }
    }
    private func isSymbol(_ artwork: NoteArtwork?) -> Bool {
        if case .symbol = artwork { return true }
        return false
    }
    private var noteBody: some View {
        let palette = color.palette(dark: systemAppearance == .dark)
        let lines = memo.ordered
        let tasks = lines.filter(\.isTask)
        let completed = tasks.filter(\.done)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                HStack(spacing: 2) {
                    Text(memo.title)
                        .font(.system(size: memo.collapsed ? 12.5 : 13.5, weight: .semibold))
                        .foregroundStyle(Color(nsColor: palette.ink))
                        .lineLimit(1).truncationMode(.tail)
                        .padding(.leading, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if memo.collapsed, let summary = summary(tasks) {
                        Text(summary.text)
                            .font(.system(size: 11, weight: summary.late ? .medium : .regular)).monospacedDigit()
                            .foregroundStyle(Color(nsColor: summary.late ? palette.lateInk : palette.secondary))
                            .fixedSize().padding(.horizontal, 6)
                    }
                }
                .padding(.top, memo.collapsed ? 0 : 9)
                .frame(maxHeight: .infinity)
                .overlay {
                    DragStrip(openLabel: "\(memo.collapsed ? "Expand" : "Collapse") \(memo.title)") { collapse() }
                }
                icon(memo.pinned ? "pin.fill" : "pin", memo.pinned ? "Unpin note" : "Pin note") {
                    memo.pinned.toggle(); workspace.windowChanged?(memo); workspace.save(sync: false)
                }
                .foregroundStyle(Color(nsColor: memo.pinned ? palette.accent : palette.secondary))
                .padding(.top, memo.collapsed ? 0 : 9)
                Menu {
                    if !memo.collapsed {
                        Button("Toggle checklist", action: convertActive)
                            .keyboardShortcut("l", modifiers: [.shift, .command])
                        Button("Format text…") { ensureEditor(); formatting = true }
                    }
                    colorMenu
                    Picker("Collapse notes into", selection: $workspace.collapseToIcon) {
                        Text("Desktop icon").tag(true)
                        Text("Title bar").tag(false)
                    }.pickerStyle(.menu)
                    Button("Customize icons…") { customizingIcons = true }
                    Divider()
                    Button("Rename…") { proposedTitle = memo.title; renaming = true }
                    Button(memo.collapsed ? "Expand note" : (workspace.collapseToIcon ? "Collapse to desktop icon" : "Collapse to title bar")) { collapse() }
                    Menu("Task destination") {
                        Button { memo.target = nil; workspace.save() } label: { selected("Use app default", memo.target == nil) }
                        ForEach(workspace.lists) { list in
                            Button { memo.target = list; workspace.save() } label: { selected(list.name, memo.target?.id == list.id) }
                        }
                        Divider(); Button("Manage accounts…") { workspace.showSettings?() }
                    }
                    Divider()
                    Button("New note") { workspace.createNote?() }.keyboardShortcut("n")
                    Button("Delete note…", role: .destructive) { workspace.deleteNote?(memo) }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 12, weight: .medium)).frame(width: 22, height: 22)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .foregroundStyle(Color(nsColor: palette.secondary))
                .padding(.top, memo.collapsed ? 0 : 9)
                .help("Note options").accessibilityLabel("Note options")
                .popover(isPresented: $customizingIcons) { ArtworkPicker(memo: memo, workspace: workspace) }
            }
            .padding(.trailing, 8)
            .frame(height: memo.collapsed ? 32 : 31)
            .popover(isPresented: $formatting) { FormatPanel(editing: editing) }
            if !memo.collapsed {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(lines.filter { !$0.done }) { line in row(line, palette).id(line.id) }
                            if !completed.isEmpty {
                                Rectangle().fill(Color(nsColor: palette.rule)).frame(height: 0.5)
                                    .padding(.top, 4).accessibilityHidden(true)
                                Button {
                                    memo.showDone.toggle()
                                    workspace.save(sync: false)
                                } label: {
                                    HStack {
                                        Text("\(completed.count) completed")
                                        Spacer()
                                        Text(memo.showDone ? "Hide" : "Show")
                                    }
                                    .font(.system(size: 11.5)).monospacedDigit()
                                    .foregroundStyle(Color(nsColor: palette.secondary))
                                    .frame(height: 26).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(memo.showDone ? "Hide completed tasks" : "Show completed tasks")
                                .accessibilityValue(memo.showDone ? "Expanded" : "Collapsed")
                                if memo.showDone {
                                    ForEach(completed) { line in row(line, palette).id(line.id) }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 14).padding(.trailing, 10).padding(.top, 3).padding(.bottom, 8)
                    }
                    .scrollIndicators(.never)
                    .onChange(of: editing.scrollTo) { _, id in
                        if let id { DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center); editing.scrollTo = nil } }
                    }
                    .onChange(of: memo.showDone) { _, expanded in
                        if expanded, let first = completed.first {
                            proxy.scrollTo(first.id, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: palette.paper))
        .overlay {
            RoundedRectangle(cornerRadius: memo.collapsed ? 9 : 12, style: .continuous)
                .strokeBorder(Color(nsColor: palette.edge), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .environment(\.colorScheme, palette.isDark ? .dark : .light)
        .alert("Rename note", isPresented: $renaming) {
            TextField("Title", text: $proposedTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let value = proposedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    memo.title = value
                    for line in memo.lines where line.alert != nil { workspace.alerts.schedule(line) }
                    workspace.save(sync: false); workspace.notesChanged?()
                }
            }
        }
    }
    /// The presets, the last custom colour when there is one, and the colour panel.
    @ViewBuilder private var colorMenu: some View {
        let dark = systemAppearance == .dark
        let current = color
        let last = UserDefaults.standard.string(forKey: NoteColor.lastCustomKey).map(NoteColor.init(stored:))
        let custom = current.isCustom ? current : (last?.isCustom == true ? last : nil)
        Menu("Note color") {
            ForEach(Paper.allCases, id: \.self) { paper in
                Toggle(isOn: paperBinding(paper.rawValue)) {
                    Label { Text(paper.rawValue) } icon: { Image(nsImage: swatch(NoteColor.preset(paper).palette(dark: dark).paper)) }
                }
            }
            if let custom {
                Divider()
                Toggle(isOn: paperBinding(custom.stored)) {
                    Label { Text("Custom") } icon: { Image(nsImage: swatch(custom.palette(dark: dark).paper)) }
                }
            } else {
                Divider()
            }
            Button("Choose Color…") { ColorChooser.shared.open(for: memo, workspace: workspace) }
        }
    }
    private func paperBinding(_ value: String) -> Binding<Bool> {
        Binding(get: { memo.paper == value }, set: { on in
            guard on else { return }
            memo.paper = value; workspace.save(sync: false)
        })
    }
    private func swatch(_ color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
            color.setFill(); circle.fill()
            NSColor(white: 0, alpha: 0.22).setStroke(); circle.lineWidth = 0.5; circle.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }
    /// The collapsed strip's count: overdue first, then open tasks, then "All done".
    private func summary(_ tasks: [Line]) -> (text: String, late: Bool)? {
        guard !tasks.isEmpty else { return nil }
        let open = tasks.filter { !$0.done }
        let today = Day(.now).value
        let late = open.filter { ($0.due.flatMap { Day(wire: $0) }?.value ?? today) < today }.count
        if late > 0 { return ("\(late) overdue", true) }
        return (open.isEmpty ? "All done" : "\(open.count) open", false)
    }
    @ViewBuilder private func selected(_ name: String, _ yes: Bool) -> some View {
        if yes { Label(name, systemImage: "checkmark") } else { Text(name) }
    }
    private func collapse() { memo.collapsed.toggle(); workspace.windowChanged?(memo); workspace.save(sync: false) }
    private func ensureEditor() {
        if editing.active == nil, let first = memo.ordered.first(where: { !$0.done }) { editing.focus(first.id) }
    }
    private func icon(_ name: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 11.5, weight: .medium)).frame(width: 22, height: 22).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
    private func convertActive() {
        if let id = editing.active?.lineID, let line = memo.lines.first(where: { $0.id == id && !$0.done }) { convert(line) }
        else if let line = memo.ordered.first(where: { !$0.done }) { convert(line) }
        else { let new = workspace.insert(after: nil, in: memo, task: true); editing.focus(new.id) }
    }
    private func convert(_ line: Line) {
        if line.isTask {
            line.isTask = false; line.due = nil; line.alert = nil; workspace.alerts.cancel(line.id)
        } else {
            var current = NSAttributedString(string: line.text, attributes: PaperEditor.base)
            if let rich = line.rich, let decoded = NSAttributedString(rtf: rich, documentAttributes: nil) { current = decoded }
            let text = current.string as NSString
            let location = min(editing.active?.lineID == line.id ? editing.active?.selectedRange().location ?? 0 : 0, text.length)
            let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
            var range = paragraph
            while range.length > 0 && CharacterSet.newlines.contains(UnicodeScalar(text.character(at: NSMaxRange(range) - 1)) ?? UnicodeScalar(0)) { range.length -= 1 }
            let taskText = current.attributedSubstring(from: range)
            let target: Line
            if paragraph.location > 0 {
                var prefix = NSRange(location: 0,length: paragraph.location)
                if prefix.length > 0 { prefix.length -= 1 }
                line.replaceText(current.attributedSubstring(from: prefix))
                target = workspace.insert(after: line, in: memo, task: true)
            } else { line.isTask = true; target = line }
            target.replaceText(taskText)
            if NSMaxRange(paragraph) < text.length {
                let after = workspace.insert(after: target, in: memo, task: false)
                after.replaceText(current.attributedSubstring(from: NSRange(location: NSMaxRange(paragraph), length: text.length - NSMaxRange(paragraph))))
            }
            editing.focus(target.id)
        }
        workspace.save()
    }
    @ViewBuilder private func row(_ line: Line, _ palette: Palette) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if line.isTask {
                Button { workspace.toggle(line) } label: {
                    Group {
                        if line.done, let mark = memo.artwork(for: .done) {
                            ArtworkGlyph(artwork: mark, slot: .done, size: 15)
                                .foregroundStyle(Color(nsColor: palette.accent))
                        } else {
                            TaskCheck(done: line.done, palette: palette)
                        }
                    }
                    .frame(width: 16, height: 17).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(line.done ? "Reopen \(line.text)" : "Complete \(line.text)")
            }
            VStack(alignment: .leading, spacing: 1) {
                if line.done {
                    Text(line.text).strikethrough(color: Color(nsColor: palette.secondary).opacity(0.7))
                        .font(.system(size: 12.5)).foregroundStyle(Color(nsColor: palette.secondary))
                        .frame(maxWidth: .infinity, minHeight: 17, alignment: .leading)
                } else {
                    LineEditor(line: line, workspace: workspace, editing: editing, ink: palette.ink, dark: palette.isDark) { convert(line) }
                        .overlay(alignment: .topLeading) {
                            if line.text.isEmpty && memo.lines.count == 1 {
                                Text(line.isTask ? "New task" : "Write a note. Press ⇧⌘L to start a checklist.")
                                    .font(.system(size: 12.5)).padding(.top, 1)
                                    .foregroundStyle(Color(nsColor: palette.secondary)).allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                }
            }
            if line.isTask && !line.done {
                ScheduleButton(line: line, workspace: workspace, palette: palette, hovered: hoveredLine == line.id)
            }
        }
        .padding(.vertical, line.isTask ? 4.5 : 2)
        .background {
            if line.isTask && !line.done && hoveredLine == line.id {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(nsColor: palette.hover)).padding(.horizontal, -5)
            }
        }
        .onHover { inside in
            if inside { hoveredLine = line.id }
            else if hoveredLine == line.id { hoveredLine = nil }
        }
        .contextMenu { Button("Delete \(line.isTask ? "task" : "paragraph")", role: .destructive) { workspace.remove(line) } }
    }
}

/// A 14 pt rounded-square checkbox. Finished tasks fill with the note's accent.
private struct TaskCheck: View {
    let done: Bool
    let palette: Palette
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color(nsColor: done ? palette.accent : palette.checkFill))
            if done {
                Image(systemName: "checkmark").font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Color(nsColor: palette.onAccent))
            } else {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color(nsColor: palette.check), lineWidth: 1.25)
            }
        }
        .frame(width: 14, height: 14).contentShape(Rectangle())
    }
}

struct FormatPanel: View {
    let editing: NoteEditing
    @State private var ink = Color(nsColor: Paper.ink)
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(TextFace.allCases, id: \.self) { face in
                Button(face.rawValue) { editing.style(font: face) }
                    .font(.system(size: 15, design: face == .serif ? .serif : face == .mono ? .monospaced : .default))
                    .buttonStyle(.plain)
            }
            Divider()
            HStack {
                Button { editing.style(trait: .boldFontMask) } label: { Image(systemName: "bold") }.accessibilityLabel("Bold")
                Button { editing.style(trait: .italicFontMask) } label: { Image(systemName: "italic") }.accessibilityLabel("Italic")
                Button { editing.style(underline: true) } label: { Image(systemName: "underline") }.accessibilityLabel("Underline")
                Menu("Size") { ForEach([12, 15, 18, 22, 28], id: \.self) { n in Button("\(n) pt") { editing.style(size: CGFloat(n)) } } }
            }
            ColorPicker("Text color", selection: $ink, supportsOpacity: false).onChange(of: ink) { _, value in editing.style(color: NSColor(value)) }
        }.padding(16).frame(width: 215)
    }
}

struct ScheduleButton: View {
    let line: Line
    let workspace: Workspace
    let palette: Palette
    let hovered: Bool
    @State private var open = false
    @FocusState private var focused: Bool
    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 4) {
                if let date = Day(wire: line.due)?.date {
                    let style = dueStyle(date)
                    chip(style.text, icon: "calendar", fill: style.fill, ink: style.ink)
                }
                if let alert = line.alert {
                    chip(alertText(alert), icon: "bell", fill: palette.alert, ink: palette.alertInk)
                }
                if line.due == nil && line.alert == nil {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar")
                        Image(systemName: "bell")
                    }
                    .font(.system(size: 11)).foregroundStyle(Color(nsColor: palette.secondary))
                    .opacity(hovered || focused || open ? 1 : 0)
                    .padding(.horizontal, 2)
                }
            }
            .fixedSize().frame(minHeight: 17).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focused($focused)
        .help("Deadline and notification").accessibilityLabel("Deadline and notification")
        .popover(isPresented: $open) { SchedulePanel(line: line, workspace: workspace) { open = false } }
    }
    private func chip(_ text: String, icon: String, fill: NSColor, ink: NSColor) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 8.5, weight: .semibold))
            Text(text).font(.system(size: 11, weight: .medium)).monospacedDigit()
        }
        .foregroundStyle(Color(nsColor: ink))
        .padding(.horizontal, 6).frame(height: 17)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(nsColor: fill)))
    }
    /// Past due is red, due today uses the ink, anything later is a quiet chip.
    private func dueStyle(_ date: Date) -> (text: String, fill: NSColor, ink: NSColor) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        if date < today { return (dayText(date), palette.overdue, palette.overdueInk) }
        if calendar.isDateInToday(date) { return ("Today", palette.ink, palette.paper) }
        return (dayText(date), palette.chip, palette.chipInk)
    }
    private func dayText(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let sameYear = calendar.isDate(date, equalTo: .now, toGranularity: .year)
        return date.formatted(sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.year().month(.abbreviated).day())
    }
    /// An alert on the due day shows only its time. Otherwise the day comes first.
    private func alertText(_ alert: Date) -> String {
        let time = alert.formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        if let due = Day(wire: line.due)?.date, calendar.isDate(alert, inSameDayAs: due) { return time }
        if calendar.isDateInToday(alert) { return "Today \(time)" }
        return "\(dayText(alert)) \(time)"
    }
}
struct SchedulePanel: View {
    let line: Line
    let workspace: Workspace
    let close: () -> Void
    @State private var hasDay: Bool
    @State private var day: Date
    @State private var notify: Bool
    @State private var alert: Date
    @State private var error = ""
    init(line: Line, workspace: Workspace, close: @escaping () -> Void) {
        self.line = line; self.workspace = workspace; self.close = close
        _hasDay = State(initialValue: line.due != nil); _day = State(initialValue: Day(wire: line.due)?.date ?? Date())
        _notify = State(initialValue: line.alert != nil); _alert = State(initialValue: line.alert ?? Date().addingTimeInterval(3600))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Deadline", isOn: $hasDay)
            if hasDay { DatePicker("Due", selection: $day, displayedComponents: .date) }
            Toggle("Notify me", isOn: $notify)
            if notify { DatePicker("Alert", selection: $alert, displayedComponents: [.date,.hourAndMinute]) }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
            HStack { Spacer(); Button("Save") {
                Task { @MainActor in
                    if notify {
                        guard alert > Date() else { error = "Choose a future notification time."; return }
                        do { try await workspace.alerts.authorize() } catch { self.error = error.localizedDescription; return }
                    }
                    line.due = hasDay ? Day(day).value : nil; line.alert = notify ? alert : nil
                    workspace.save(); workspace.alerts.schedule(line); close()
                }
            }.keyboardShortcut(.defaultAction) }
        }.padding(16).frame(width: 280)
    }
}

