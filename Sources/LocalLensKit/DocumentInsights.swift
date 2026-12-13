import Foundation
import NaturalLanguage
import PDFKit

public struct DocumentPassage: Identifiable, Sendable, Hashable {
    public let page: Int
    public let text: String
    public var id: Self { self }

    public init(page: Int, text: String) {
        self.page = page
        self.text = text
    }
}

public struct DocumentTable: Identifiable, Sendable {
    public let id: Int
    public let rows: [[String]]
    public var tabSeparated: String { rows.map { $0.joined(separator: "\t") }.joined(separator: "\n") }
}

public enum DocumentInsights {
    private static let stop: Set<String> = [
        "a", "an", "and", "are", "be", "can", "could", "did", "do", "does", "for", "from",
        "how", "i", "in", "is", "it", "of", "on", "or", "should", "the", "this", "to",
        "was", "were", "what", "when", "where", "which", "who", "why", "with", "would", "you",
    ]

    static func terms(_ text: String) -> Set<String> {
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = text
        var result: Set<String> = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lemma,
                             options: [.omitWhitespace, .omitPunctuation, .omitOther]) { term, range in
            let normalized = (term?.rawValue ?? String(text[range])).lowercased()
            if normalized.count >= 3, !stop.contains(normalized) { result.insert(normalized) }
            return true
        }
        return result
    }

    static func excerpts(from text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        let items = tokenizer.tokens(for: text.startIndex..<text.endIndex).map {
            String(text[$0]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return items.filter { $0.count >= 24 }
    }

    public static func tables(on page: PDFPage) -> [DocumentTable] {
        guard page.numberOfCharacters > 0 else { return [] }
        // PDFKit's text can contain synthesized spaces and line breaks. Build cell rectangles
        // from glyph bounds and ask PDFKit to extract the text inside each rectangle.
        var glyphs: [CGRect] = []
        for index in 0..<min(page.numberOfCharacters, 24_000) {
            let bounds = page.characterBounds(at: index)
            guard !bounds.isEmpty, !bounds.isNull, !bounds.isInfinite else { continue }
            if bounds.width > max(20, bounds.height * 2.8),
               let content = page.selection(for: bounds)?.string,
               content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            glyphs.append(bounds)
        }
        glyphs.sort { left, right in
            if left.midY == right.midY { return left.minX < right.minX }
            return left.midY > right.midY
        }
        var lines: [[CGRect]] = []
        for glyph in glyphs {
            if let first = lines.last?.first, abs(first.midY - glyph.midY) <= max(5, first.height * 0.47) {
                lines[lines.count - 1].append(glyph)
            } else {
                lines.append([glyph])
            }
        }

        var result: [DocumentTable] = []
        var group: [[Cell]] = []
        var previousY: CGFloat?
        func finish() {
            if group.count >= 3 {
                result.append(DocumentTable(id: result.count, rows: group.map { $0.map(\.text) }))
            }
            group = []
        }

        for line in lines {
            let cells = cells(on: line, page: page)
            let y = line[0].midY
            guard cells.count >= 2 else {
                finish()
                previousY = nil
                continue
            }
            if let anchors = group.first, let last = previousY,
               y < last - max(56, line[0].height * 4) || !aligned(cells, with: anchors) {
                finish()
            }
            group.append(cells)
            previousY = y
        }
        finish()
        return result
    }

    private struct Cell {
        let text: String
        let bounds: CGRect
    }

    private static func cells(on line: [CGRect], page: PDFPage) -> [Cell] {
        var rectangles: [CGRect] = []
        for glyph in line.sorted(by: { $0.minX < $1.minX }) {
            if let previous = rectangles.last, glyph.minX - previous.maxX <= max(15, previous.height * 1.1) {
                rectangles[rectangles.count - 1] = previous.union(glyph)
            } else {
                rectangles.append(glyph)
            }
        }
        guard rectangles.count >= 2 else { return [] }
        return rectangles.compactMap { bounds in
            guard let selection = page.selection(for: bounds.insetBy(dx: -1.5, dy: -1.5)),
                  let text = selection.string else { return nil }
            let cleaned = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return cleaned.isEmpty ? nil : Cell(text: cleaned, bounds: bounds)
        }
    }

    private static func aligned(_ row: [Cell], with anchors: [Cell]) -> Bool {
        guard row.count == anchors.count else { return false }
        return zip(row, anchors).allSatisfy { cell, anchor in
            let left = abs(cell.bounds.minX - anchor.bounds.minX)
            let right = abs(cell.bounds.maxX - anchor.bounds.maxX)
            let center = abs(cell.bounds.midX - anchor.bounds.midX)
            return min(left, right, center) <= 15
        }
    }
}
