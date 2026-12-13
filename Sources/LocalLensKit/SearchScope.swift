import Foundation

public enum SearchFileType: String, CaseIterable, Identifiable, Sendable {
    case all = "All Files"
    case documents = "Documents"
    case pdf = "PDFs"
    case image = "Images"
    case audio = "Audio"
    case video = "Video"
    case media = "Media"
    case code = "Source Code"
    case data = "Data"

    public var id: Self { self }

    var extensions: Set<String>? {
        switch self {
        case .all: nil
        case .documents: ["txt", "md", "markdown", "pdf", "rtf"]
        case .pdf: ["pdf"]
        case .image: Documents.imageExtensions
        case .audio: Documents.audioExtensions
        case .video: Documents.videoExtensions
        case .media: Documents.mediaExtensions
        case .code: Documents.codeExtensions
        case .data: ["csv", "tsv", "json", "yaml", "yml"]
        }
    }
}

public enum SearchDateRange: String, CaseIterable, Identifiable, Sendable {
    case anytime = "Any Time"
    case lastWeek = "Past Week"
    case lastMonth = "Past Month"
    case lastYear = "Past Year"

    public var id: Self { self }

    public var since: Date? {
        switch self {
        case .anytime: nil
        case .lastWeek: Calendar.current.date(byAdding: .day, value: -7, to: .now)
        case .lastMonth: Calendar.current.date(byAdding: .month, value: -1, to: .now)
        case .lastYear: Calendar.current.date(byAdding: .year, value: -1, to: .now)
        }
    }
}

public struct SearchScope: Equatable, Sendable {
    public var type: SearchFileType
    public var source: String?
    public var after: Date?
    public var before: Date?

    public init(type: SearchFileType = .all, source: String? = nil, after: Date? = nil, before: Date? = nil) {
        self.type = type
        self.source = source
        self.after = after
        self.before = before
    }

    public var isFiltered: Bool { self != SearchScope() }

    func predicate() -> QueryPredicate {
        var result = QueryPredicate()
        if let extensions = type.extensions { result.only(extensions: extensions) }
        if let source { result.add("files.source = ?", [.text(source)]) }
        if let after { result.add("files.modified >= ?", [.real(after.timeIntervalSinceReferenceDate)]) }
        if let before { result.add("files.modified < ?", [.real(before.timeIntervalSinceReferenceDate)]) }
        return result
    }
}

struct QueryPredicate {
    var terms: [String] = []
    var values: [Database.Value] = []
    var sql: String { terms.isEmpty ? "1" : terms.joined(separator: " AND ") }

    mutating func add(_ sql: String, _ bindings: [Database.Value]) {
        terms.append(sql)
        values.append(contentsOf: bindings)
    }

    mutating func only(extensions: Set<String>) {
        let extensions = extensions.sorted()
        let placeholders = Array(repeating: "?", count: extensions.count).joined(separator: ", ")
        add("files.extension IN (\(placeholders))", extensions.map(Database.Value.text))
    }
}

struct ParsedSearch {
    let text: String
    let lexical: String
    let scope: QueryPredicate
    var hasFilters: Bool { !scope.terms.isEmpty }

    init(_ raw: String, scope: SearchScope) throws {
        var predicate = scope.predicate()
        let input = String(raw.prefix(500))
        let regex = try NSRegularExpression(pattern: #"(?i)(?:\s|^)(type|folder|after|before):(?:"([^"]+)"|([^\s"]+))|("([^"]*)")|(\S+)"#)
        let matches = regex.matches(in: input, range: NSRange(input.startIndex..., in: input))
        var words: [String] = []
        var tokens: [String] = []
        for token in matches {
            func part(_ slot: Int) -> String? { Range(token.range(at: slot), in: input).map { String(input[$0]) } }
            if let field = part(1), let value = part(2) ?? part(3) {
                switch field.lowercased() {
                case "type":
                    let value = value.lowercased()
                    if let type = SearchFileType.allCases.first(where: {
                        $0.rawValue.lowercased() == value || ($0 == .image && value == "image")
                            || ($0 == .documents && value == "document") || ($0 == .code && value == "code")
                    }), let extensions = type.extensions {
                        predicate.only(extensions: extensions)
                    } else {
                        guard Documents.supported.contains(value) else { throw SearchFailure("Unknown file type: \(value)") }
                        predicate.only(extensions: [value])
                    }
                case "folder":
                    let pattern = "%/" + value.replacingOccurrences(of: "\\", with: "\\\\")
                        .replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
                    predicate.add("(files.source = ? OR files.source LIKE ? ESCAPE '\\')", [.text(value), .text(pattern)])
                default:
                    let date = try Self.parseDay(value)
                    let comparison = field.lowercased() == "after" ? ">=" : "<"
                    predicate.add("files.modified \(comparison) ?", [.real(date.timeIntervalSinceReferenceDate)])
                }
                continue
            }
            if let phrase = part(5) {
                let items = Self.components(phrase)
                if !items.isEmpty {
                    words.append(phrase)
                    tokens.append("\"\(items.joined(separator: " "))\"")
                }
            } else if let term = part(6) {
                let items = Self.components(term)
                words += items
                tokens += items.map { "\"\($0)\"" }
            }
        }
        if !input.hasSuffix("\""), !input.hasSuffix(" "), let last = tokens.last,
           last.dropFirst().dropLast().count >= 2, !last.contains(" "), words.last.map(input.hasSuffix) == true {
            tokens[tokens.count - 1] += "*"
        }
        text = words.joined(separator: " ")
        lexical = tokens.prefix(20).joined(separator: " AND ")
        self.scope = predicate
    }

    private static func components(_ value: String) -> [String] {
        value.unicodeScalars.split { !CharacterSet.alphanumerics.contains($0) }.map(String.init)
    }

    private static func parseDay(_ value: String) throws -> Date {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        guard let day = formatter.date(from: value), formatter.string(from: day) == value else {
            throw SearchFailure("Use YYYY-MM-DD for search dates.")
        }
        return day
    }
}
