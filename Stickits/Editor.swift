import AppKit
import SwiftUI

enum TextFace: String, CaseIterable { case sans = "System Sans", serif = "New York", mono = "Menlo" }

@MainActor final class NoteEditing: ObservableObject {
    weak var active: PaperEditor?
    var requested: UUID?
    @Published var scrollTo: UUID?
    func focus(_ id: UUID) {
        requested = id; scrollTo = id
        if active?.lineID == id, let view = active { settle(view) }
    }
    func settle(_ view: PaperEditor) {
        guard requested == view.lineID, let window = view.window else { return }
        requested = nil; window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
    }
    func style(font: TextFace? = nil, size: CGFloat? = nil, trait: NSFontTraitMask? = nil, underline: Bool = false, color: NSColor? = nil) {
        guard let view = active, let storage = view.textStorage else { return }
        let selection = view.selectedRange()
        func change(_ original: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
            var attrs = original
            let manager = NSFontManager.shared
            let current = attrs[.font] as? NSFont ?? PaperEditor.bodyFont
            var updated = current
            if let font {
                let desc = NSFont.systemFont(ofSize: current.pointSize).fontDescriptor
                switch font {
                case .sans: updated = .systemFont(ofSize: current.pointSize)
                case .serif: updated = NSFont(descriptor: desc.withDesign(.serif) ?? desc, size: current.pointSize) ?? current
                case .mono: updated = NSFont(name: "Menlo", size: current.pointSize) ?? .monospacedSystemFont(ofSize: current.pointSize, weight: .regular)
                }
                updated = manager.convert(updated, toHaveTrait: manager.traits(of: current).intersection([.boldFontMask, .italicFontMask]))
            }
            if let size { updated = manager.convert(updated, toSize: size) }
            if let trait { updated = manager.traits(of: updated).contains(trait) ? manager.convert(updated, toNotHaveTrait: trait) : manager.convert(updated, toHaveTrait: trait) }
            attrs[.font] = updated
            if underline { attrs[.underlineStyle] = (attrs[.underlineStyle] as? Int ?? 0) == 0 ? NSUnderlineStyle.single.rawValue : 0 }
            if let color { attrs[.foregroundColor] = color }
            return attrs
        }
        if selection.length == 0 { view.typingAttributes = change(view.typingAttributes); return }
        guard view.shouldChangeText(in: selection, replacementString: nil) else { return }
        let source = NSAttributedString(attributedString: storage)
        storage.beginEditing()
        source.enumerateAttributes(in: selection) { attrs, range, _ in storage.setAttributes(change(attrs), range: range) }
        storage.endEditing(); view.didChangeText()
    }
}

final class PaperEditor: NSTextView {
    var lineID: UUID?
    weak var editing: NoteEditing?
    var returnAction: (() -> Void)?
    var emptyDelete: (() -> Void)?
    var convertAction: (() -> Void)?
    static let bodyFont = NSFont.systemFont(ofSize: 15)
    static var base: [NSAttributedString.Key: Any] { [.font: bodyFont, .foregroundColor: Paper.ink] }
    override func becomeFirstResponder() -> Bool {
        let success = super.becomeFirstResponder()
        if success { editing?.active = self }
        return success
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { DispatchQueue.main.async { [weak self] in if let self { editing?.settle(self) } } }
    }
    override func insertNewline(_ sender: Any?) {
        if let returnAction { returnAction() } else { super.insertNewline(sender) }
    }
    override func deleteBackward(_ sender: Any?) {
        if string.isEmpty, let emptyDelete { emptyDelete() } else { super.deleteBackward(sender) }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "l" {
            convertAction?(); return true
        }
        return super.performKeyEquivalent(with: event)
    }
    func load(_ line: Line) {
        if let data = line.rich, let rich = NSAttributedString(rtf: data, documentAttributes: nil), rich.string == line.text {
            textStorage?.setAttributedString(rich)
        } else { textStorage?.setAttributedString(NSAttributedString(string: line.text, attributes: Self.base)) }
        if line.text.isEmpty { typingAttributes = Self.base }
    }
}

extension Line {
    func replaceText(_ value: NSAttributedString) {
        text = value.string
        rich = value.length == 0 ? nil : try? value.data(from: NSRange(location: 0, length: value.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }
}

struct LineEditor: NSViewRepresentable {
    let line: Line
    let workspace: Workspace
    let editing: NoteEditing
    let convert: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var owner: LineEditor
        var rendered: Data?
        init(_ owner: LineEditor) { self.owner = owner }
        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? PaperEditor, let storage = editor.textStorage else { return }
            owner.line.replaceText(storage); rendered = owner.line.rich
            owner.workspace.save()
            if owner.line.alert != nil { owner.workspace.alerts.schedule(owner.line) }
            editor.invalidateIntrinsicContentSize()
        }
    }
    func makeNSView(context: Context) -> PaperEditor {
        let view = PaperEditor(frame: .zero)
        view.lineID = line.id; view.editing = editing; view.delegate = context.coordinator
        view.drawsBackground = false; view.isRichText = true; view.importsGraphics = false
        view.usesAdaptiveColorMappingForDarkAppearance = false
        view.isVerticallyResizable = true; view.isHorizontallyResizable = false
        view.textContainer?.widthTracksTextView = true; view.textContainer?.lineFragmentPadding = 0
        view.textContainerInset = NSSize(width: 0, height: 1); view.allowsUndo = true
        view.insertionPointColor = Paper.ink; view.typingAttributes = PaperEditor.base
        view.setAccessibilityLabel(line.isTask ? "Task text" : "Note text")
        view.load(line); context.coordinator.rendered = line.rich
        return view
    }
    func updateNSView(_ view: PaperEditor, context: Context) {
        context.coordinator.owner = self
        if view.string != line.text || context.coordinator.rendered != line.rich {
            let selection = view.selectedRange()
            view.load(line); context.coordinator.rendered = line.rich
            view.setSelectedRange(NSRange(location: min(selection.location, (line.text as NSString).length), length: 0))
        }
        view.convertAction = convert
        view.returnAction = line.isTask ? { [weak view] in
            guard let view, let memo = line.memo else { return }
            if line.text.isEmpty {
                line.isTask = false; line.due = nil; line.alert = nil; workspace.alerts.cancel(line.id); workspace.save(); return
            }
            let text = view.attributedString(), range = view.selectedRange()
            let right = text.attributedSubstring(from: NSRange(location: NSMaxRange(range), length: text.length - NSMaxRange(range)))
            line.replaceText(text.attributedSubstring(from: NSRange(location: 0, length: range.location)))
            let next = workspace.insert(after: line, in: memo, task: true); next.replaceText(right)
            workspace.save(); editing.focus(next.id)
        } : nil
        view.emptyDelete = { [weak view] in
            guard view != nil, let memo = line.memo else { return }
            if line.isTask { convert(); return }
            let previous = memo.ordered.prefix { $0.id != line.id }.last { !$0.done }
            if let previous { workspace.remove(line); editing.focus(previous.id) }
        }
        if editing.requested == line.id { DispatchQueue.main.async { [weak view] in if let view { editing.settle(view) } } }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PaperEditor, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        let string = NSMutableAttributedString(attributedString: nsView.attributedString())
        if string.length == 0 || string.string.hasSuffix("\n") { string.append(NSAttributedString(string: " ", attributes: nsView.typingAttributes)) }
        let height = string.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        return CGSize(width: width, height: max(21, ceil(height) + 3))
    }
}

