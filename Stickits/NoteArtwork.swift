import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum ArtworkSlot: String, CaseIterable {
    case desktop = "Desktop icon"
    case done = "Done mark"

    var defaultSymbol: String { self == .desktop ? "note.text" : "checkmark.square.fill" }
}

enum NoteArtwork: Codable, Equatable {
    case emoji(String)
    case symbol(String)
    case picture(Data)

    static func imported(from url: URL) throws -> Self {
        // Keep a single oriented thumbnail, including its alpha channel, independent of the source file.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 192
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw StickitsError.message("This picture couldn’t be opened. Try a PNG, JPEG, or HEIC image.")
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw StickitsError.message("Couldn’t prepare the picture for this note.")
        }
        CGImageDestinationAddImage(destination, thumbnail, nil)
        guard CGImageDestinationFinalize(destination) else { throw StickitsError.message("Couldn’t save this picture.") }
        return .picture(data as Data)
    }
}

extension Memo {
    func artwork(for slot: ArtworkSlot) -> NoteArtwork? {
        let data = slot == .desktop ? desktopIconData : doneMarkData
        return data.flatMap { try? PropertyListDecoder().decode(NoteArtwork.self, from: $0) }
    }
    func setArtwork(_ artwork: NoteArtwork?, for slot: ArtworkSlot) throws {
        let data = try artwork.map { try PropertyListEncoder().encode($0) }
        switch slot {
        case .desktop: desktopIconData = data
        case .done: doneMarkData = data
        }
    }
}

struct ArtworkGlyph: View {
    let artwork: NoteArtwork?
    let slot: ArtworkSlot
    let size: CGFloat
    private static let appIcon = Bundle.main.url(forResource: "Stickits", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        Group {
            switch artwork {
            case .emoji(let value):
                Text(verbatim: value).font(.system(size: size * 0.83)).lineLimit(1)
            case .picture(let bytes):
                if let image = NSImage(data: bytes) {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                } else { defaultGlyph }
            case .symbol(let name): symbol(name)
            case nil: defaultGlyph
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
    @ViewBuilder private var defaultGlyph: some View {
        if slot == .desktop, let image = Self.appIcon {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
        } else {
            symbol(slot.defaultSymbol)
        }
    }
    private func symbol(_ name: String) -> some View {
        Image(systemName: name).resizable().scaledToFit().padding(size * 0.12)
    }
}

struct ArtworkPicker: View {
    let memo: Memo
    let workspace: Workspace
    @State private var slot: ArtworkSlot = .desktop
    @State private var typed = ""
    @State private var error = ""
    private let emoji = ["🐸", "🌻", "🦋", "🍓", "🐈", "✨"]
    private let symbols = [
        ("star.fill", "Star"), ("heart.fill", "Heart"), ("leaf.fill", "Leaf"),
        ("flag.fill", "Flag"), ("bolt.fill", "Bolt"), ("checkmark.seal.fill", "Seal")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Customize", selection: $slot) {
                ForEach(ArtworkSlot.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .onChange(of: slot) { _, _ in typed = ""; error = "" }
            let current = memo.artwork(for: slot)
            HStack {
                ArtworkGlyph(artwork: current, slot: slot, size: 32)
                Text(slot.rawValue).font(.headline)
                Spacer()
                Button("Reset") { choose(nil) }.disabled(current == nil)
            }
            HStack {
                ForEach(emoji, id: \.self) { value in choice(.emoji(value), label: value, current: current) }
            }
            HStack {
                ForEach(symbols, id: \.0) { name, label in choice(.symbol(name), label: label, current: current) }
            }
            HStack {
                TextField("Type or paste an emoji", text: $typed)
                    .onSubmit { if let glyph { choose(.emoji(glyph)) } }
                Button("Use") { if let glyph { choose(.emoji(glyph)) } }.disabled(glyph == nil)
            }
            Button("Choose picture…", systemImage: "photo") { importImage() }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
        }.padding(16).frame(width: 272)
    }
    private var glyph: String? {
        let value = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.count == 1 ? value : nil
    }
    private func choice(_ artwork: NoteArtwork, label: String, current: NoteArtwork?) -> some View {
        Button { choose(artwork) } label: {
            ArtworkGlyph(artwork: artwork, slot: slot, size: 23)
                .frame(width: 32, height: 31)
                .background(artwork == current ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(label)
        .accessibilityAddTraits(artwork == current ? .isSelected : [])
        .help(label)
    }
    private func choose(_ artwork: NoteArtwork?) {
        do {
            try memo.setArtwork(artwork, for: slot)
            workspace.save(sync: false)
            error = ""
        } catch { self.error = error.localizedDescription }
    }
    private func importImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "Use picture"
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { choose(try NoteArtwork.imported(from: url)) }
        catch { self.error = error.localizedDescription }
    }
}
