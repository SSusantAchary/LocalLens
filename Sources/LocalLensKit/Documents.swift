import Darwin
import Foundation
import ImageIO
import PDFKit
import Vision

struct DocumentChunk: Sendable {
    let page: Int?
    let text: String
}

struct DocumentCandidate: Sendable {
    let url: URL
    let fingerprint: String
    let modified: Date
}

public struct MediaCue: Identifiable, Sendable, Hashable {
    public let id: Int
    public let start: Double
    public let end: Double
    public let text: String

    public init(id: Int, start: Double, end: Double, text: String) {
        self.id = id
        self.start = start
        self.end = end
        self.text = text
    }
}

enum Documents {
    static let maximumBytes = 12 * 1024 * 1024
    private static let maximumCaptionBytes = 4 * 1024 * 1024
    static let imageExtensions = Set(["png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "webp"])
    static let audioExtensions = Set(["mp3", "m4a", "wav", "aac", "flac", "aiff", "aif"])
    static let videoExtensions = Set(["mp4", "mov", "m4v", "avi", "mkv"])
    static let mediaExtensions = audioExtensions.union(videoExtensions)
    static let codeExtensions: Set<String> = ["swift", "py", "js", "ts", "go", "rs", "c", "cpp", "h", "java", "kt", "rb", "sh", "sql"]
    static let supported = Set(["txt", "md", "markdown", "pdf", "rtf", "csv", "tsv", "json", "yaml", "yml"])
        .union(imageExtensions).union(codeExtensions).union(mediaExtensions)
    static let excluded = Set(["node_modules", "Library", "vendor", "DerivedData", "__pycache__", "build"])

    static func canonicalDirectory(_ url: URL) throws -> URL {
        URL(filePath: try canonicalPath(url), directoryHint: .isDirectory)
    }

    static func canonicalPath(_ url: URL) throws -> String {
        guard let path = realpath(url.path, nil) else {
            throw SearchFailure("The selected item is unavailable.")
        }
        defer { free(path) }
        return String(cString: path)
    }

    static func scan(_ root: URL) throws -> [DocumentCandidate] {
        let manager = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey,
                                      .isPackageKey, .fileSizeKey, .contentModificationDateKey]
        var scanError: (any Error)?
        guard let enumerator = manager.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles],
                                                  errorHandler: { _, error in scanError = error; return false }) else {
            throw SearchFailure("The selected folder cannot be read.")
        }
        var files: [DocumentCandidate] = []
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true || values.isPackage == true || excluded.contains(url.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            let name = url.lastPathComponent.lowercased()
            let suffix = url.pathExtension.lowercased()
            let isMedia = mediaExtensions.contains(suffix)
            guard values.isRegularFile == true, let size = values.fileSize, isMedia || size <= maximumBytes,
                  let modified = values.contentModificationDate, supported.contains(suffix),
                  !name.hasPrefix("credentials."), !name.hasPrefix("secrets.") else { continue }
            let readerVersion: String
            if isMedia {
                readerVersion = ":media-2:" + captionPaths(for: url).map { captionSignature($0, root: root) }.joined(separator: "|")
            } else {
                readerVersion = suffix == "pdf" ? ":pdf-ocr-1" : ""
            }
            files.append(DocumentCandidate(url: url, fingerprint: "\(size):\(modified.timeIntervalSinceReferenceDate)\(readerVersion)",
                                           modified: modified))
        }
        if let scanError { throw scanError }
        return files.sorted { $0.url.path < $1.url.path }
    }

    static func read(_ candidate: DocumentCandidate, root: URL) throws -> [DocumentChunk] {
        let fileExtension = candidate.url.pathExtension.lowercased()
        if mediaExtensions.contains(fileExtension) {
            let descriptor = try openFile(candidate.url, root: root)
            close(descriptor)
            return mediaCues(for: candidate.url, root: root).map {
                DocumentChunk(page: $0.id, text: $0.text)
            }
        }
        let data = try readData(candidate.url, root: root)
        if imageExtensions.contains(fileExtension) {
            return chunks(try recognizedText(in: data), page: nil)
        }
        switch fileExtension {
        case "pdf":
            guard let pdf = PDFDocument(data: data), !pdf.isLocked else { return [] }
            var output: [DocumentChunk] = []
            var scanned = 0
            for index in 0..<min(pdf.pageCount, 1_000) {
                try Task.checkCancellation()
                guard let page = pdf.page(at: index) else { continue }
                let text = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    output += chunks(text, page: index + 1)
                } else if scanned < 60, let rendered = pageImage(page) {
                    scanned += 1
                    output += chunks(try recognizedText(in: rendered), page: index + 1)
                }
            }
            return output
        case "rtf":
            guard let attributed = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                           documentAttributes: nil) else { return [] }
            return chunks(attributed.string, page: nil)
        default:
            guard let text = String(data: data, encoding: .utf8) ?? decodeUTF16(data) else { return [] }
            return chunks(text, page: nil)
        }
    }

    private static func recognizedText(in data: Data) throws -> String {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        let thumbnailOptions = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                kCGImageSourceCreateThumbnailWithTransform: true,
                                kCGImageSourceThumbnailMaxPixelSize: 3072] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else { return "" }
        return try recognizedText(in: image)
    }

    private static func recognizedText(in image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private static func pageImage(_ page: PDFPage) -> CGImage? {
        let rect = page.bounds(for: .cropBox)
        guard rect.width > 0, rect.height > 0, rect.width.isFinite, rect.height.isFinite else { return nil }
        let scale = min(3, 2048 / max(rect.width, rect.height))
        let width = Int(ceil(rect.width * scale))
        let height = Int(ceil(rect.height * scale))
        guard let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        canvas.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: canvas)
        return canvas.makeImage()
    }

    private static func decodeUTF16(_ data: Data) -> String? {
        guard data.starts(with: [0xFE, 0xFF]) || data.starts(with: [0xFF, 0xFE]) else { return nil }
        return String(data: data, encoding: .utf16)
    }

    private static func captionPaths(for url: URL) -> [URL] {
        let base = url.deletingPathExtension()
        return ["srt", "vtt"].map { base.appendingPathExtension($0) }
    }

    private static func captionSignature(_ url: URL, root: URL) -> String {
        guard let descriptor = try? openFile(url, root: root) else { return "-" }
        defer { close(descriptor) }
        var attributes = stat()
        guard fstat(descriptor, &attributes) == 0, attributes.st_size <= maximumCaptionBytes else { return "-" }
        let modified = attributes.st_mtimespec
        let changed = attributes.st_ctimespec
        return "\(attributes.st_ino):\(attributes.st_size):\(modified.tv_sec):\(modified.tv_nsec):\(changed.tv_sec):\(changed.tv_nsec)"
    }

    static func mediaCues(for url: URL, root: URL) -> [MediaCue] {
        for sidecar in captionPaths(for: url) {
            guard let data = try? readData(sidecar, root: root, limit: maximumCaptionBytes),
                  let text = String(data: data, encoding: .utf8) ?? decodeUTF16(data) else { continue }
            let cues = parseCues(text)
            if !cues.isEmpty { return cues }
        }
        return []
    }

    static func readData(_ url: URL, root: URL, limit: Int = maximumBytes) throws -> Data {
        let descriptor = try openFile(url, root: root)
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var before = stat()
        guard fstat(descriptor, &before) == 0, before.st_size <= limit else {
            throw SearchFailure("This file exceeds the local preview size limit.")
        }
        var data = Data()
        while data.count <= limit {
            try Task.checkCancellation()
            let length = min(64 * 1024, limit + 1 - data.count)
            guard let block = try file.read(upToCount: length), !block.isEmpty else { break }
            data.append(block)
        }
        var after = stat()
        guard data.count <= limit, fstat(descriptor, &after) == 0, before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else {
            throw SearchFailure("The file changed while it was being read.")
        }
        return data
    }

    static func parseCues(_ text: String) -> [MediaCue] {
        var cues: [MediaCue] = []
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for block in normalized.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard let timeLine = lines.first(where: { $0.contains("-->") }) else { continue }
            let parts = timeLine.components(separatedBy: "-->")
            guard parts.count == 2, let start = parseTime(parts[0]), let end = parseTime(parts[1]), end > start else { continue }
            let content = lines.drop { !$0.contains("-->") }.dropFirst()
                .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { continue }
            cues.append(MediaCue(id: cues.count + 1, start: start, end: end, text: content))
        }
        return cues
    }

    private static func parseTime(_ raw: String) -> Double? {
        guard let timestamp = raw.split(whereSeparator: \.isWhitespace).first else { return nil }
        let parts = timestamp.replacingOccurrences(of: ",", with: ".").split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count), let seconds = Double(parts[parts.count - 1]),
              let minutes = Double(parts[parts.count - 2]), let hours = (parts.count == 3 ? Double(parts[0]) : 0),
              seconds.isFinite, (0..<60).contains(seconds), (0..<60).contains(minutes),
              hours.isFinite, hours >= 0 else { return nil }
        return hours * 3600 + minutes * 60 + seconds
    }

    private static func chunks(_ text: String, page: Int?) -> [DocumentChunk] {
        var cleaned = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")[...]
        var result: [DocumentChunk] = []
        while !cleaned.isEmpty, result.count < 1500 {
            let window = cleaned.prefix(800)
            let end = window.count < 800 ? window.endIndex : (window.lastIndex(of: " ") ?? window.endIndex)
            let piece = cleaned[..<end]
            if !piece.isEmpty { result.append(DocumentChunk(page: page, text: String(piece))) }
            if end == cleaned.endIndex { break }
            cleaned = cleaned.dropFirst(max(1, piece.count - 90))
        }
        return result
    }

    static func openFile(_ url: URL, root: URL) throws -> Int32 {
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard url.path.hasPrefix(prefix) else { throw SearchFailure("The file is outside the selected source.") }
        let components = url.path.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty, components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix(".") })
        else { throw SearchFailure("The file is outside the selected source.") }
        var descriptor = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw SearchFailure("The selected source is unavailable.") }
        let directories = root.path.split(separator: "/") + components.dropLast()
        for directory in directories {
            let next = openat(descriptor, String(directory), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(descriptor)
            guard next >= 0 else { throw SearchFailure("A folder is unavailable or is a symbolic link.") }
            descriptor = next
        }
        defer { close(descriptor) }
        let file = openat(descriptor, String(components[components.count - 1]), O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard file >= 0 else { throw SearchFailure("The file is unavailable or is a symbolic link.") }
        var attributes = stat()
        guard fstat(file, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG else {
            close(file)
            throw SearchFailure("Only regular files are supported.")
        }
        return file
    }
}
