import AppKit
import SwiftUI

struct DragStrip: NSViewRepresentable {
    let collapse: () -> Void
    class Handle: NSView {
        var collapse: (() -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { collapse?() } else { window?.performDrag(with: event) }
        }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.collapse = collapse }
}
struct NoteView: View {
    @Bindable var memo: Memo
    @ObservedObject var workspace: Workspace
    @ObservedObject var editing: NoteEditing
    @State private var renaming = false
    @State private var formatting = false
    @State private var choosingPaper = false
    @State private var proposedTitle = ""
    private var paper: Paper { Paper(rawValue: memo.paper) ?? .butter }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ZStack(alignment: .leading) {
                    Text(memo.title).font(.system(size: 15, weight: .semibold, design: .serif)).lineLimit(1)
                        .padding(.leading, 16)
                    DragStrip { collapse() }.accessibilityLabel("Note title, \(memo.title)")
                }
                icon(memo.pinned ? "pin.fill" : "pin", memo.pinned ? "Unpin note" : "Pin note") {
                    memo.pinned.toggle(); workspace.windowChanged?(memo); workspace.save(sync: false)
                }
                Menu {
                    Button("Rename…") { proposedTitle = memo.title; renaming = true }
                    Button(memo.collapsed ? "Expand note" : "Collapse note") { collapse() }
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
                } label: { Image(systemName: "ellipsis").frame(width: 18, height: 24) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Note options").accessibilityLabel("Note options")
            }
            .padding(.trailing, 10).frame(height: 36).background(Color(nsColor: paper.header))
            if !memo.collapsed {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(memo.ordered.filter { !$0.done }) { line in row(line).id(line.id) }
                            let done = memo.ordered.filter(\.done)
                            if !done.isEmpty {
                                Button {
                                    memo.showDone.toggle(); workspace.save(sync: false)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: memo.showDone ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold))
                                        Text("Done (\(done.count))").font(.system(size: 12, weight: .medium))
                                    }.foregroundStyle(Paper.secondary).padding(.vertical, 5)
                                }.buttonStyle(.plain).padding(.top, 9)
                                if memo.showDone { ForEach(done) { line in row(line).id(line.id) } }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 13)
                    }
                    .onChange(of: editing.scrollTo) { _, id in
                        if let id { DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center); editing.scrollTo = nil } }
                    }
                }
                HStack(spacing: 9) {
                    icon("checklist", "Toggle checklist for this paragraph (⇧⌘L)") { convertActive() }
                    Button { ensureEditor(); formatting.toggle() } label: {
                        Text("Aa").font(.system(size: 15, weight: .medium, design: .serif)).frame(width: 26, height: 25)
                    }.buttonStyle(.plain).help("Format text").accessibilityLabel("Format text")
                        .popover(isPresented: $formatting) { FormatPanel(editing: editing) }
                    Spacer()
                    icon("paintpalette", "Note color") { choosingPaper.toggle() }
                        .popover(isPresented: $choosingPaper) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(Paper.allCases, id: \.self) { option in
                                    Button {
                                        memo.paper = option.rawValue; workspace.save(sync: false); choosingPaper = false
                                    } label: {
                                        HStack { Circle().fill(Color(nsColor: option.tint)).frame(width: 15,height: 15)
                                            Text(option.rawValue); Spacer(); if option == paper { Image(systemName: "checkmark") } }
                                    }.buttonStyle(.plain)
                                }
                            }.padding(14).frame(width: 140)
                        }
                }.foregroundStyle(Paper.secondary).padding(.horizontal, 12).padding(.bottom, 6)
            }
        }.foregroundStyle(Paper.inkColor).background(Color(nsColor: paper.tint))
        .environment(\.colorScheme, .light)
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
    @ViewBuilder private func selected(_ name: String, _ yes: Bool) -> some View {
        if yes { Label(name, systemImage: "checkmark") } else { Text(name) }
    }
    private func collapse() { memo.collapsed.toggle(); workspace.windowChanged?(memo); workspace.save(sync: false) }
    private func ensureEditor() {
        if editing.active == nil, let first = memo.ordered.first(where: { !$0.done }) { editing.focus(first.id) }
    }
    private func icon(_ name: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 13, weight: .medium)).frame(width: 24, height: 24) }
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
    @ViewBuilder private func row(_ line: Line) -> some View {
        HStack(alignment: .top, spacing: 7) {
            if line.isTask {
                Button { workspace.toggle(line) } label: {
                    Image(systemName: line.done ? "checkmark.square.fill" : "square").font(.system(size: 15)).frame(height: 21)
                }.buttonStyle(.plain).accessibilityLabel(line.done ? "Reopen \(line.text)" : "Complete \(line.text)")
            }
            VStack(alignment: .leading, spacing: 1) {
                if line.done {
                    Text(line.text).strikethrough().font(.system(size: 15)).foregroundStyle(Paper.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    LineEditor(line: line, workspace: workspace, editing: editing) { convert(line) }
                        .overlay(alignment: .topLeading) {
                            if line.text.isEmpty && memo.lines.count == 1 {
                                Text(line.isTask ? "New task" : "Write a note…").font(.system(size: 15))
                                    .foregroundStyle(Paper.secondary.opacity(0.75)).allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                }
                if line.isTask, !line.done, let date = Day(wire: line.due)?.date {
                    Text(date.formatted(date: .abbreviated, time: .omitted)).font(.system(size: 11)).foregroundStyle(Paper.secondary)
                }
            }
            if line.isTask && !line.done { ScheduleButton(line: line, workspace: workspace) }
        }
        .contextMenu { Button("Delete \(line.isTask ? "task" : "paragraph")", role: .destructive) { workspace.remove(line) } }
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
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: line.alert == nil ? "calendar" : "bell.fill").font(.system(size: 12)).frame(width: 20,height: 21)
        }.buttonStyle(.plain).foregroundStyle(Paper.secondary).help("Deadline and notification").accessibilityLabel("Deadline and notification")
            .popover(isPresented: $open) { SchedulePanel(line: line, workspace: workspace) { open = false } }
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

