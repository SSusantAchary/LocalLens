import AppKit
import LocalLensKit
import PDFKit
import SwiftUI

// MARK: - Color helpers

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }

    static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}

// MARK: - Design tokens

enum LensDesign {
    static let spaceGraphite = Color(hex: 0x191B20)
    static let titaniumGray = Color(hex: 0x30343B)
    static let brushedSilver = Color(hex: 0xC5C8D0)
    static let softIvory = Color(hex: 0xF5F4F0)
    static let mutedIndigo = Color(hex: 0x7888C9)
    static let sageGreen = Color(hex: 0x82B4A4)

    static let indigo = mutedIndigo
    static let sage = sageGreen

    static let spacing: CGFloat = 8
    static let margin: CGFloat = 16
    static let rowPadding: CGFloat = 12
    static let radius: CGFloat = 10
    static let cardRadius: CGFloat = 16

    static let heroLavender = Color(red: 0.886, green: 0.871, blue: 0.953)

    static let window = Color.adaptive(light: NSColor(hex: 0xF5F4F0), dark: NSColor(hex: 0x191B20))
    static let sidebar = Color.adaptive(light: NSColor(hex: 0xEFEDF6), dark: NSColor(hex: 0x1D1F26))
    static let surface = Color.adaptive(light: NSColor(hex: 0xFBFAF7), dark: NSColor(hex: 0x21242B))
    static let card = Color.adaptive(light: NSColor(hex: 0xFFFFFF), dark: NSColor(hex: 0x262A32))
    static let cardRaised = Color.adaptive(light: NSColor(hex: 0xFFFFFF), dark: NSColor(hex: 0x2B2F38))
    static let cardStroke = Color.adaptive(light: NSColor.black.withAlphaComponent(0.07),
                                           dark: NSColor.white.withAlphaComponent(0.08))
    static let divider = Color.adaptive(light: NSColor.black.withAlphaComponent(0.08),
                                        dark: NSColor.white.withAlphaComponent(0.08))
    static let textPrimary = Color.adaptive(light: NSColor(hex: 0x1B1D23), dark: NSColor(hex: 0xF2F3F5))
    static let textSecondary = Color.adaptive(light: NSColor(hex: 0x6B6F7A), dark: NSColor(hex: 0xA7ACB8))
    static let textTertiary = Color.adaptive(light: NSColor(hex: 0x8E929C), dark: NSColor(hex: 0x7C818D))
    static let selection = Color.adaptive(light: NSColor(hex: 0x7888C9, alpha: 0.16),
                                          dark: NSColor(hex: 0x7888C9, alpha: 0.30))
    static let selectionStrong = Color.adaptive(light: NSColor(hex: 0x7888C9, alpha: 0.24),
                                                dark: NSColor(hex: 0x7888C9, alpha: 0.42))
    static let chip = Color.adaptive(light: NSColor.white, dark: NSColor(hex: 0x2C3038))
    static let chipStroke = Color.adaptive(light: NSColor.black.withAlphaComponent(0.09),
                                           dark: NSColor.white.withAlphaComponent(0.10))
    static let field = Color.adaptive(light: NSColor.white, dark: NSColor(hex: 0x2A2E36))
    static let accent = mutedIndigo
    static let accentSoft = Color.adaptive(light: NSColor(hex: 0x7888C9, alpha: 0.14),
                                           dark: NSColor(hex: 0x7888C9, alpha: 0.22))
    static let sageSoft = Color.adaptive(light: NSColor(hex: 0x82B4A4, alpha: 0.18),
                                         dark: NSColor(hex: 0x82B4A4, alpha: 0.22))
    static let danger = Color(hex: 0xE5484D)
}

// MARK: - Brand mark

struct ApertureMark: View {
    var size: CGFloat = 28

    var body: some View {
        Canvas { context, canvasSize in
            let side = min(canvasSize.width, canvasSize.height)
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            let outer = side * 0.47
            let inner = side * 0.205
            let gap = side * 0.045

            var circle = Path()
            circle.addEllipse(in: CGRect(x: center.x - outer, y: center.y - outer,
                                         width: outer * 2, height: outer * 2))
            context.fill(circle, with: .color(.white))

            context.blendMode = .destinationOut
            var innerPoints: [CGPoint] = []
            for index in 0..<6 {
                let angle = -Double.pi / 2 + Double(index) * Double.pi / 3
                let outerPoint = CGPoint(x: center.x + outer * CGFloat(cos(angle)),
                                         y: center.y + outer * CGFloat(sin(angle)))
                let innerAngle = angle + Double.pi / 6
                let innerPoint = CGPoint(x: center.x + inner * CGFloat(cos(innerAngle)),
                                         y: center.y + inner * CGFloat(sin(innerAngle)))
                innerPoints.append(innerPoint)
                var line = Path()
                line.move(to: outerPoint)
                line.addLine(to: innerPoint)
                context.stroke(line, with: .color(.white),
                               style: StrokeStyle(lineWidth: gap, lineCap: .round))
            }
            var hexagon = Path()
            if let first = innerPoints.first {
                hexagon.move(to: first)
                for point in innerPoints.dropFirst() { hexagon.addLine(to: point) }
                hexagon.closeSubpath()
            }
            context.fill(hexagon, with: .color(.white))
            context.blendMode = .normal
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct BrandMark: View {
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x8B7BE8), Color(hex: 0x6555C6)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            ApertureMark(size: size * 0.74)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("LocalLens")
    }
}

// MARK: - File kinds

enum FileKind: String, Sendable {
    case pdf, document, markdown, image, audio, video, code, data, other

    static func of(_ url: URL) -> FileKind {
        switch url.pathExtension.lowercased() {
        case "pdf": .pdf
        case "md", "markdown": .markdown
        case "txt", "rtf", "doc", "docx", "pages": .document
        case "png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "webp": .image
        case "mp3", "m4a", "wav", "aac", "flac", "aiff", "aif": .audio
        case "mp4", "mov", "m4v", "avi", "mkv": .video
        case "swift", "py", "js", "ts", "go", "rs", "c", "cpp", "h", "java", "kt", "rb", "sh", "sql": .code
        case "csv", "tsv", "json", "yaml", "yml": .data
        default: .other
        }
    }

    var symbol: String {
        switch self {
        case .pdf: "doc.richtext"
        case .document: "doc.text"
        case .markdown: "text.alignleft"
        case .image: "photo"
        case .audio: "waveform"
        case .video: "film"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .data: "tablecells"
        case .other: "doc"
        }
    }

    var color: Color {
        switch self {
        case .pdf: Color(hex: 0xE5484D)
        case .document: Color(hex: 0x4C8DF6)
        case .markdown: Color(hex: 0x8E929C)
        case .image: Color(hex: 0x8B7BE8)
        case .audio: Color(hex: 0xD96BA8)
        case .video: Color(hex: 0x7888C9)
        case .code: Color(hex: 0x3FA9A0)
        case .data: Color(hex: 0x5FAE7E)
        case .other: Color(hex: 0x8E929C)
        }
    }

    var label: String {
        switch self {
        case .pdf: "PDF"
        case .document: "DOC"
        case .markdown: "MD"
        case .image: "IMG"
        case .audio: "AUDIO"
        case .video: "VIDEO"
        case .code: "CODE"
        case .data: "DATA"
        case .other: "FILE"
        }
    }
}

struct FileTypeBadge: View {
    let kind: FileKind
    var compact = false

    var body: some View {
        Text(kind.label)
            .font(.system(size: compact ? 8 : 9, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 4 : 5)
            .padding(.vertical, compact ? 1.5 : 2)
            .background(kind.color, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

// MARK: - Thumbnails

@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()

    func image(for url: URL, source: Data, maxSize: CGFloat) async -> NSImage? {
        let key = "\(url.path)#\(source.hashValue)#\(Int(maxSize))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let data: Data? = await Task.detached(priority: .utility) {
            Self.render(url: url, source: source, maxSize: maxSize)
        }.value
        guard let data, let image = NSImage(data: data) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }

    nonisolated private static func render(url: URL, source: Data, maxSize: CGFloat) -> Data? {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            guard let document = PDFDocument(data: source), let page = document.page(at: 0) else { return nil }
            let bounds = page.bounds(for: .cropBox)
            guard bounds.width > 0, bounds.height > 0 else { return nil }
            let scale = maxSize / max(bounds.width, bounds.height)
            let size = NSSize(width: bounds.width * scale, height: bounds.height * scale)
            let image = page.thumbnail(of: size, for: .cropBox)
            guard let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff) else { return nil }
            return rep.representation(using: .png, properties: [:])
        }
        guard FileKind.of(url) == .image else { return nil }
        guard let source = CGImageSourceCreateWithData(source as CFData, nil) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: Int(maxSize * 2)] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        return rep.representation(using: .png, properties: [:])
    }
}

struct FileThumbnail: View {
    @Environment(AppState.self) private var state
    let hit: SearchHit
    private var url: URL { hit.url }
    var size: CGFloat = 64
    var height: CGFloat?
    var corner: CGFloat = 8
    @State private var image: NSImage?

    private var kind: FileKind { FileKind.of(url) }
    private var resolvedHeight: CGFloat { height ?? size }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(LensDesign.surface)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: resolvedHeight)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            } else {
                VStack(spacing: size * 0.08) {
                    Image(systemName: kind.symbol)
                        .font(.system(size: min(size, resolvedHeight) * 0.34, weight: .regular))
                        .foregroundStyle(kind.color)
                    if min(size, resolvedHeight) >= 56 {
                        FileTypeBadge(kind: kind, compact: true)
                    }
                }
            }
        }
        .frame(width: size, height: resolvedHeight)
        .clipped()
        .overlay {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(LensDesign.cardStroke)
        }
        .task(id: url) {
            image = nil
            guard (hit.isPDF || hit.isImage), let source = await state.previewData(for: hit) else { return }
            let thumbnail = await ThumbnailCache.shared.image(for: url, source: source, maxSize: max(size, resolvedHeight))
            if !Task.isCancelled { image = thumbnail }
        }
    }
}

// MARK: - Small controls

struct Keycap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(LensDesign.textSecondary)
            .frame(minWidth: 21, minHeight: 21)
            .padding(.horizontal, 5)
            .background(LensDesign.chip, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(LensDesign.chipStroke)
            }
    }
}

struct Chip: View {
    let title: String
    var icon: String?
    var selected = false
    var trailingChevron = false
    var action: (() -> Void)?

    var body: some View {
        let content = HStack(spacing: 6) {
            if let icon {
                Image(systemName: icon).font(.system(size: 11, weight: .medium))
            }
            Text(title).font(.system(size: 12, weight: .medium))
            if trailingChevron {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
        }
        .foregroundStyle(selected ? Color.white : LensDesign.textSecondary)
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(selected ? LensDesign.accent : LensDesign.chip,
                    in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(selected ? Color.clear : LensDesign.chipStroke)
        }

        if let action {
            Button(action: action) { content }
                .buttonStyle(.plain)
        } else {
            content
        }
    }
}

struct StatusPill: View {
    let text: String
    var color: Color = LensDesign.sageGreen
    var icon: String?

    var body: some View {
        HStack(spacing: 6) {
            if let icon {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold))
            } else {
                Circle().fill(color).frame(width: 7, height: 7)
            }
            Text(text).font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(LensDesign.textSecondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(LensDesign.chip, in: Capsule(style: .continuous))
        .overlay { Capsule(style: .continuous).strokeBorder(LensDesign.chipStroke) }
    }
}

struct SectionLabel: View {
    let title: String
    var trailing: AnyView?

    init(_ title: String) {
        self.title = title
        self.trailing = nil
    }

    init<T: View>(_ title: String, @ViewBuilder trailing: () -> T) {
        self.title = title
        self.trailing = AnyView(trailing())
    }

    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(LensDesign.textTertiary)
            Spacer()
            if let trailing { trailing }
        }
    }
}

struct SidebarRow: View {
    let title: String
    let icon: String
    var count: Int?
    var selected = false
    var trailingCheck = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .regular))
                    .frame(width: 18)
                    .foregroundStyle(selected ? LensDesign.accent : LensDesign.textSecondary)
                Text(title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? LensDesign.textPrimary : LensDesign.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let count, count > 0 {
                    Text(count.formatted())
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(LensDesign.textTertiary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(LensDesign.chip, in: Capsule())
                }
                if trailingCheck {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(LensDesign.sageGreen)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(selected ? LensDesign.selection : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SearchFieldView: View {
    @Binding var text: String
    var placeholder = "Search anything on your Mac…"
    var large = true
    var focusTrigger = 0
    var onSubmit: (() -> Void)?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: large ? 17 : 13, weight: .regular))
                .foregroundStyle(LensDesign.textTertiary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: large ? 17 : 13, weight: .regular))
                .foregroundStyle(LensDesign.textPrimary)
                .focused($focused)
                .onSubmit { onSubmit?() }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(LensDesign.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, large ? 16 : 11)
        .padding(.vertical, large ? 12 : 8)
        .background(LensDesign.field, in: RoundedRectangle(cornerRadius: large ? 12 : 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: large ? 12 : 9, style: .continuous)
                .strokeBorder(focused ? LensDesign.accent.opacity(0.7) : LensDesign.chipStroke,
                              lineWidth: focused ? 1.5 : 1)
        }
        .onAppear { if large { focused = true } }
        .onChange(of: focusTrigger) { _, _ in focused = true }
    }
}

struct ActionTile: View {
    let title: String
    let icon: String
    var prominent = false
    var enabled = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 12, weight: .medium))
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .foregroundStyle(prominent ? Color.white : LensDesign.textPrimary)
            .background(prominent ? LensDesign.accent : LensDesign.chip,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(prominent ? Color.clear : LensDesign.chipStroke)
            }
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

struct PanelCard<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LensDesign.card, in: RoundedRectangle(cornerRadius: LensDesign.cardRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: LensDesign.cardRadius, style: .continuous)
                    .strokeBorder(LensDesign.cardStroke)
            }
    }
}

// MARK: - Highlighting

struct HighlightedText: View {
    let text: String
    let terms: [String]
    var font: Font = .system(size: 12)
    var color: Color = LensDesign.textSecondary

    var body: some View {
        Text(attributed)
            .font(font)
            .foregroundStyle(color)
    }

    private var attributed: AttributedString {
        var result = AttributedString(text)
        let cleaned = terms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 }
        for term in cleaned {
            var searchStart = result.startIndex
            while searchStart < result.endIndex,
                  let range = result[searchStart...].range(of: term, options: .caseInsensitive) {
                result[range].backgroundColor = LensDesign.accent.opacity(0.20)
                result[range].foregroundColor = LensDesign.accent
                searchStart = range.upperBound
            }
        }
        return result
    }
}

// MARK: - Formatting

enum Fmt {
    static func bytes(_ value: Int64?) -> String {
        guard let value else { return "—" }
        return ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static func date(_ value: Date?) -> String {
        guard let value else { return "—" }
        return value.formatted(.dateTime.month(.abbreviated).day().year())
    }

    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
        return String(format: "%d:%02d", minutes, secs)
    }

    static func timecode(_ seconds: Double) -> String {
        duration(seconds)
    }
}

// MARK: - Search hit helpers

extension SearchHit {
    var kind: FileKind { FileKind.of(url) }
    var isPDF: Bool { kind == .pdf }
    var isMedia: Bool { kind == .audio || kind == .video }

    var relativeFolder: String {
        let base = source.hasSuffix("/") ? source : source + "/"
        guard path.hasPrefix(base) else {
            return url.deletingLastPathComponent().lastPathComponent
        }
        let relative = String(path.dropFirst(base.count))
        let components = relative.split(separator: "/").dropLast()
        return components.isEmpty ? url.deletingLastPathComponent().lastPathComponent
            : components.joined(separator: "/")
    }

    var fileSize: Int64? {
        (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)??.int64Value
    }

    var modified: Date? {
        try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
    }
}
