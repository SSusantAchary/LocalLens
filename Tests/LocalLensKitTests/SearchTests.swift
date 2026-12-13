import CoreGraphics
import CoreText
import Foundation
import ImageIO
import LocalLensKit
import SQLite3
import Testing
import UniformTypeIdentifiers

private struct Fixture {
    let root: URL
    let source: URL
    let store: LocalSearch

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        source = root.appending(path: "Documents")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        store = try LocalSearch(database: root.appending(path: "index/index.sqlite"))
    }

    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

@Test func indexesAndReconcilesRevisionsWithoutFollowingSymlinks() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let original = fixture.source.appending(path: "Report.md")
    let outside = fixture.root.appending(path: "outside.txt")
    let secret = fixture.source.appending(path: ".env.txt")
    try "zephyr invoice reference".write(to: original, atomically: true, encoding: .utf8)
    try "outsidecanary".write(to: outside, atomically: true, encoding: .utf8)
    try "secretcanary".write(to: secret, atomically: true, encoding: .utf8)
    try FileManager.default.createSymbolicLink(at: fixture.source.appending(path: "shortcut.txt"), withDestinationURL: outside)
    let source = try await fixture.store.addSource(fixture.source)
    let report = try await fixture.store.index(source, semantic: false)
    #expect(report.files == 1)
    #expect(report.updated == 1)
    #expect(try await fixture.store.keyword("zephyr").map(\.name) == ["Report.md"])
    #expect(try await fixture.store.keyword("rep").map(\.name) == ["Report.md"])
    #expect(try await fixture.store.keyword("outsidecanary").isEmpty)
    #expect(try await fixture.store.keyword("secretcanary").isEmpty)
    #expect(try await fixture.store.keyword("\" OR * \"").isEmpty)
    #expect(try await fixture.store.index(source, semantic: false).updated == 0)

    let renamed = fixture.source.appending(path: "Ledger.txt")
    try FileManager.default.moveItem(at: original, to: renamed)
    try "revision pangolin general ledger".write(to: renamed, atomically: true, encoding: .utf8)
    _ = try await fixture.store.index(source, semantic: false)
    #expect(try await fixture.store.keyword("zephyr").isEmpty)
    #expect(try await fixture.store.keyword("pangolin").map(\.name) == ["Ledger.txt"])
    let hit = try #require(await fixture.store.keyword("pangolin").first)
    try FileManager.default.removeItem(at: renamed)
    try FileManager.default.createSymbolicLink(at: renamed, withDestinationURL: outside)
    await #expect(throws: SearchFailure.self) { _ = try await fixture.store.verifiedURL(for: hit) }
    _ = try await fixture.store.index(source, semantic: false)
    #expect(try await fixture.store.fileCount() == 0)
}

@Test func keepsPDFPageAndRemovesSourceData() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let pdf = fixture.source.appending(path: "Manual.pdf")
    try createPDF(at: pdf, pages: ["Introduction", "Troubleshooting thermocouple"])
    let source = try await fixture.store.addSource(fixture.source)
    _ = try await fixture.store.index(source, semantic: false)
    let hit = try #require(await fixture.store.keyword("thermocouple").first)
    #expect(hit.page == 2)
    #expect(try await fixture.store.verifiedURL(for: hit) == hit.url)
    try await fixture.store.removeSource(source)
    #expect(try await fixture.store.fileCount() == 0)
    #expect(try await fixture.store.keyword("thermocouple").isEmpty)
    await #expect(throws: SearchFailure.self) { _ = try await fixture.store.verifiedURL(for: hit) }
}

@Test func findsAnImageByTextThatDoesNotAppearInItsFileName() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let url = fixture.source.appending(path: "Capture.png")
    let context = try #require(CGContext(data: nil, width: 1000, height: 360, bitsPerComponent: 8,
                                         bytesPerRow: 4000, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 1000, height: 360))
    context.setFillColor(gray: 0, alpha: 1)
    let font = CTFontCreateWithName("Helvetica" as CFString, 64, nil)
    let line = NSAttributedString(string: "Thermal calibration log", attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
    ])
    context.textPosition = CGPoint(x: 75, y: 190)
    CTLineDraw(CTLineCreateWithAttributedString(line), context)
    let image = try #require(context.makeImage())
    let writer = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(writer, image, nil)
    #expect(CGImageDestinationFinalize(writer))

    let source = try await fixture.store.addSource(fixture.source)
    _ = try await fixture.store.index(source, semantic: false)
    let hit = try #require(await fixture.store.keyword("calibration").first)
    #expect(hit.name == "Capture.png")
    #expect(hit.isImage)
    #expect(hit.match == "Image text")
    #expect(try await fixture.store.verifiedURL(for: hit) == hit.url)
}

@Test func skipsWatcherEventsFromExcludedDirectories() {
    let roots = ["/Users/example"]
    #expect(LocalSearch.handlesChange(at: "/Users/example/Documents/Report.pdf", in: roots))
    #expect(LocalSearch.handlesChange(at: "/Users/example", in: roots))
    #expect(!LocalSearch.handlesChange(at: "/Users/example/Library/Application Support/LocalLens/index/index.sqlite", in: roots))
    #expect(!LocalSearch.handlesChange(at: "/Users/example/.config/credentials.json", in: roots))
    #expect(!LocalSearch.handlesChange(at: "/Users/examples/Report.pdf", in: roots))
}

private func createPDF(at url: URL, pages: [String]) throws {
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    let font = CTFontCreateWithName("Helvetica" as CFString, 16, nil)
    for text in pages {
        context.beginPDFPage(nil)
        context.textPosition = CGPoint(x: 40, y: 740)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text,
                       attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])), context)
        context.endPDFPage()
    }
    context.closePDF()
}

@Test func appliesFolderFileTypeDateAndPhraseFilters() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let other = fixture.root.appending(path: "Research Notes")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    let current = fixture.source.appending(path: "Budget.txt")
    let older = fixture.source.appending(path: "Old Budget.txt")
    let data = other.appending(path: "Budget.csv")
    try "north ridge budget".write(to: current, atomically: true, encoding: .utf8)
    try "ridge budget from the north".write(to: older, atomically: true, encoding: .utf8)
    try "north ridge budget".write(to: data, atomically: true, encoding: .utf8)
    let oldDate = Date(timeIntervalSince1970: 1_700_000_000)
    try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: older.path)
    let source = try await fixture.store.addSource(fixture.source)
    let alternate = try await fixture.store.addSource(other)
    _ = try await fixture.store.index(source, semantic: false)
    _ = try await fixture.store.index(alternate, semantic: false)

    #expect(try await fixture.store.keyword("budget").count == 3)
    #expect(try await fixture.store.keyword("budget", scope: SearchScope(type: .data)).map(\.name) == ["Budget.csv"])
    #expect(try await fixture.store.keyword("folder:\"Research Notes\" budget").map(\.name) == ["Budget.csv"])
    #expect(try await fixture.store.keyword("type:csv").map(\.name) == ["Budget.csv"])
    let phrase = try await fixture.store.keyword("\"north ridge\"", scope: SearchScope(source: source.path))
    #expect(phrase.map(\.name) == ["Budget.txt"])
    #expect(try await fixture.store.keyword("before:2024-01-01 budget").map(\.name) == ["Old Budget.txt"])
    await #expect(throws: SearchFailure.self) { _ = try await fixture.store.keyword("after:2026-02-31 budget") }
}

@Test func packagedSamplesCoverKeywordPDFAndScreenshotWorkflows() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let project = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let contents = try FileManager.default.contentsOfDirectory(at: project.appending(path: "Resources/Demo"),
                                                                 includingPropertiesForKeys: nil)
    for file in contents {
        try FileManager.default.copyItem(at: file, to: fixture.source.appending(path: file.lastPathComponent))
    }
    let source = try await fixture.store.addSource(fixture.source)
    let report = try await fixture.store.index(source, semantic: false)
    #expect(report.unavailable == 0)
    #expect(report.files == contents.count)
    let result = try #require(await fixture.store.keyword("type:pdf thermocouple").first)
    #expect(result.name == "Workshop Handbook.pdf")
    #expect(result.page == 2)
    #expect(try await fixture.store.keyword("type:image warning").map(\.name) == ["Capture.png"])
}

@Test func indexesOCRFromImageOnlyPDFPages() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let project = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let source = try #require(CGImageSourceCreateWithURL(project.appending(path: "Resources/Demo/Capture.png") as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let pdf = fixture.source.appending(path: "Scanned maintenance.pdf")
    var box = CGRect(x: 0, y: 0, width: 700, height: 410)
    let writer = try #require(CGContext(pdf as CFURL, mediaBox: &box, nil))
    writer.beginPDFPage(nil)
    writer.draw(image, in: box)
    writer.endPDFPage()
    writer.closePDF()

    let indexed = try await fixture.store.addSource(fixture.source)
    let report = try await fixture.store.index(indexed, semantic: false)
    #expect(report.unavailable == 0)
    let result = try #require(await fixture.store.keyword("temperature warning").first)
    #expect(result.name == "Scanned maintenance.pdf")
    #expect(result.page == 1)
}

@Test func upgradesThePreviousIndexInPlace() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let db = root.appending(path: "index.sqlite")
    var handle: OpaquePointer?
    try #require(sqlite3_open(db.path, &handle) == SQLITE_OK)
    defer { sqlite3_close(handle) }
    let schema = """
        CREATE TABLE sources(path TEXT PRIMARY KEY, bookmark BLOB);
        CREATE TABLE files(id INTEGER PRIMARY KEY, source TEXT NOT NULL, path TEXT NOT NULL, fingerprint TEXT NOT NULL);
        CREATE TABLE chunks(id INTEGER PRIMARY KEY, file INTEGER NOT NULL, page INTEGER, text TEXT NOT NULL);
        CREATE VIRTUAL TABLE keyword USING fts5(name, text);
        INSERT INTO sources VALUES('/example/Docs', NULL);
        INSERT INTO files VALUES(1, '/example/Docs', '/example/Docs/Manual.PDF', '200:0');
        INSERT INTO chunks VALUES(1, 1, 4, 'Copper thermocouple calibration');
        INSERT INTO keyword(rowid, name, text) VALUES(1, '', 'Copper thermocouple calibration');
        PRAGMA user_version=1;
        """
    try #require(sqlite3_exec(handle, schema, nil, nil, nil) == SQLITE_OK)
    let store = try LocalSearch(database: db)
    #expect(try await store.fileCount() == 1)
    let hit = try #require(await store.keyword("type:pdf before:2002-01-01 thermocouple").first)
    #expect(hit.name == "Manual.PDF")
    #expect(hit.page == 4)
}
