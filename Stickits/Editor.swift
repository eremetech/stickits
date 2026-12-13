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
            if let size { updated = manager.convert(updated, toSize: size * PaperEditor.displayScale) }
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
    /// The note's own ink. Text stored with the default ink is shown in it.
    var ink: NSColor = Paper.ink
    /// Notes store 15 pt text. The Compact note shows it at 12.5 pt, so saved notes need no migration.
    static let displayScale: CGFloat = 12.5 / 15
    static let bodyFont = NSFont.systemFont(ofSize: 15)
    /// Default attributes in stored form.
    static var base: [NSAttributedString.Key: Any] { [.font: bodyFont, .foregroundColor: Paper.ink] }
    /// Default attributes as shown on screen.
    var displayBase: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: Self.bodyFont.pointSize * Self.displayScale), .foregroundColor: ink]
    }
    /// Stored text as shown: scaled to the display size, default ink replaced by the note's ink.
    static func display(_ stored: NSAttributedString, ink: NSColor) -> NSAttributedString {
        map(stored, scale: displayScale) { color in color == nil || same(color!, Paper.ink) ? ink : color! }
    }
    /// Shown text as stored: the inverse of `display`.
    static func stored(_ shown: NSAttributedString, ink: NSColor) -> NSAttributedString {
        map(shown, scale: 1 / displayScale) { color in color == nil || same(color!, ink) ? Paper.ink : color! }
    }
    private static func map(_ text: NSAttributedString, scale: CGFloat, ink: (NSColor?) -> NSColor) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: text)
        let whole = NSRange(location: 0, length: result.length)
        result.enumerateAttribute(.font, in: whole) { value, range, _ in
            let font = value as? NSFont ?? (scale < 1 ? bodyFont : NSFont.systemFont(ofSize: bodyFont.pointSize * displayScale))
            let size = (font.pointSize * scale * 2).rounded() / 2
            result.addAttribute(.font, value: NSFontManager.shared.convert(font, toSize: size), range: range)
        }
        result.enumerateAttribute(.foregroundColor, in: whole) { value, range, _ in
            result.addAttribute(.foregroundColor, value: ink(value as? NSColor), range: range)
        }
        return result
    }
    private static func same(_ a: NSColor, _ b: NSColor) -> Bool {
        guard let a = a.usingColorSpace(.sRGB), let b = b.usingColorSpace(.sRGB) else { return false }
        return abs(a.redComponent - b.redComponent) < 0.004 && abs(a.greenComponent - b.greenComponent) < 0.004
            && abs(a.blueComponent - b.blueComponent) < 0.004 && abs(a.alphaComponent - b.alphaComponent) < 0.004
    }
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
        var stored = NSAttributedString(string: line.text, attributes: Self.base)
        if let data = line.rich, let rich = NSAttributedString(rtf: data, documentAttributes: nil), rich.string == line.text { stored = rich }
        textStorage?.setAttributedString(Self.display(stored, ink: ink))
        if line.text.isEmpty { typingAttributes = displayBase }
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
    let ink: NSColor
    let dark: Bool
    let convert: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var owner: LineEditor
        var rendered: Data?
        var ink: NSColor?
        init(_ owner: LineEditor) { self.owner = owner }
        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? PaperEditor, let storage = editor.textStorage else { return }
            owner.line.replaceText(PaperEditor.stored(storage, ink: editor.ink)); rendered = owner.line.rich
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
        view.ink = ink; view.insertionPointColor = ink; view.typingAttributes = view.displayBase
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.setAccessibilityLabel(line.isTask ? "Task text" : "Note text")
        view.load(line); context.coordinator.rendered = line.rich; context.coordinator.ink = ink
        return view
    }
    func updateNSView(_ view: PaperEditor, context: Context) {
        context.coordinator.owner = self
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        if view.string != line.text || context.coordinator.rendered != line.rich || context.coordinator.ink != ink {
            let selection = view.selectedRange()
            view.ink = ink; view.insertionPointColor = ink
            view.load(line); context.coordinator.rendered = line.rich; context.coordinator.ink = ink
            view.setSelectedRange(NSRange(location: min(selection.location, (line.text as NSString).length), length: 0))
        }
        view.convertAction = convert
        view.returnAction = line.isTask ? { [weak view] in
            guard let view, let memo = line.memo else { return }
            if line.text.isEmpty {
                line.isTask = false; line.due = nil; line.alert = nil; workspace.alerts.cancel(line.id); workspace.save(); return
            }
            let text = PaperEditor.stored(view.attributedString(), ink: view.ink), range = view.selectedRange()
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
        return CGSize(width: width, height: max(17, ceil(height) + 2))
    }
}

