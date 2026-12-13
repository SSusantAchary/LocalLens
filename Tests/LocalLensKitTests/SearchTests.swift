import CoreGraphics
import CoreText
import Foundation
import ImageIO
import LocalLensKit
import PDFKit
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
    let documents = contents.filter { !["srt", "vtt"].contains($0.pathExtension.lowercased()) }
    for file in contents {
        try FileManager.default.copyItem(at: file, to: fixture.source.appending(path: file.lastPathComponent))
    }
    let source = try await fixture.store.addSource(fixture.source)
    let report = try await fixture.store.index(source, semantic: false)
    #expect(report.unavailable == 0)
    #expect(report.files == documents.count)
    let result = try #require(await fixture.store.keyword("type:pdf thermocouple").first)
    #expect(result.name == "Workshop Handbook.pdf")
    #expect(result.page == 2)
    #expect(try await fixture.store.keyword("type:image warning").map(\.name) == ["Capture.png"])
}

@Test func indexesMediaTranscriptCues() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let project = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let media = project.appending(path: "Resources/Demo/Attention-Lecture.m4a")
    let captions = project.appending(path: "Resources/Demo/Attention-Lecture.srt")
    try FileManager.default.copyItem(at: media, to: fixture.source.appending(path: media.lastPathComponent))
    try FileManager.default.copyItem(at: captions, to: fixture.source.appending(path: captions.lastPathComponent))
    let source = try await fixture.store.addSource(fixture.source)
    let report = try await fixture.store.index(source, semantic: false)
    #expect(report.files == 1)
    let hit = try #require(await fixture.store.keyword("mechanism").first)
    #expect(hit.name == "Attention-Lecture.m4a")
    #expect(hit.page == 1)
    let cues = try await fixture.store.transcript(for: hit)
    #expect(cues.count == 6)
    #expect(cues.first?.start == 0)
    #expect(cues.last?.end == 26.4)
}

@Test func indexesOCRFromImageOnlyPDFPages() async throws {    let fixture = try Fixture()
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

@Test func refreshesLargeMediaWhenItsCaptionsChange() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let video = fixture.source.appending(path: "Extended.mov")
    FileManager.default.createFile(atPath: video.path, contents: Data([0]))
    let file = try FileHandle(forWritingTo: video)
    try file.truncate(atOffset: 16 * 1024 * 1024)
    try file.close()
    let captions = fixture.source.appending(path: "Extended.vtt")
    let source = try await fixture.store.addSource(fixture.source)
    let initial = try await fixture.store.index(source, semantic: false)
    #expect(initial.files == 1)
    #expect(initial.updated == 1)
    let hits = try await fixture.store.keyword("type:video")
    #expect(hits.map(\.name) == ["Extended.mov"])

    try "WEBVTT\n\n00:01.250 --> 00:03.500 align:start\nUnique transcript wording.\n"
        .write(to: captions, atomically: true, encoding: .utf8)
    #expect(try await fixture.store.index(source, semantic: false).updated == 1)
    let first = try #require(await fixture.store.keyword("type:video wording").first)
    let cue = try #require(await fixture.store.transcript(for: first).first)
    #expect(cue.start == 1.25)
    #expect(cue.end == 3.5)

    try "WEBVTT\n\n00:01.250 --> 00:03.500\nRevised caption content.\n"
        .write(to: captions, atomically: true, encoding: .utf8)
    #expect(try await fixture.store.index(source, semantic: false).updated == 1)
    #expect(try await fixture.store.keyword("wording").isEmpty)
    #expect(try await fixture.store.keyword("revised").first?.name == "Extended.mov")

    try FileManager.default.removeItem(at: captions)
    #expect(try await fixture.store.index(source, semantic: false).updated == 1)
    #expect(try await fixture.store.keyword("revised").isEmpty)
    #expect(try await fixture.store.transcript(for: first).isEmpty)
}

@Test func requiresSelectedFolderAccessForCaptionsAndPreviewData() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let video = fixture.source.appending(path: "Recording.m4a")
    try Data([0]).write(to: video)
    let note = fixture.source.appending(path: "Owned.txt")
    try "verified local preview".write(to: note, atomically: true, encoding: .utf8)
    let outside = fixture.root.appending(path: "outside.srt")
    try "1\n00:00:01,000 --> 00:00:03,000\nExternal transcript example.\n"
        .write(to: outside, atomically: true, encoding: .utf8)
    try FileManager.default.createSymbolicLink(at: fixture.source.appending(path: "Recording.srt"), withDestinationURL: outside)
    let source = try await fixture.store.addSource(fixture.source)
    _ = try await fixture.store.index(source, semantic: false)

    let media = try #require(await fixture.store.keyword("type:audio").first)
    #expect(try await fixture.store.transcript(for: media).isEmpty)
    #expect(try await fixture.store.keyword("external").isEmpty)
    let hit = try #require(await fixture.store.keyword("verified").first)
    #expect(try await fixture.store.previewData(for: hit) == Data("verified local preview".utf8))
    try FileManager.default.removeItem(at: note)
    try FileManager.default.createSymbolicLink(at: note, withDestinationURL: outside)
    await #expect(throws: SearchFailure.self) { _ = try await fixture.store.previewData(for: hit) }
    try await fixture.store.removeSource(source)
    await #expect(throws: SearchFailure.self) { _ = try await fixture.store.transcript(for: media) }
}

@Test func answersFromTheSelectedPDFWithActualPageCitations() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let handbook = fixture.source.appending(path: "Manual.pdf")
    try createPDF(at: handbook, pages: [
        "Start with a disconnected power supply before any inspection.",
        "Use a calibrated thermocouple to check the terminal temperature."
    ])
    try createPDF(at: fixture.source.appending(path: "Other.pdf"),
                  pages: ["A calibrated infrared camera also measures temperature."])
    let source = try await fixture.store.addSource(fixture.source)
    _ = try await fixture.store.index(source, semantic: false)
    let hit = try #require(await fixture.store.keyword("thermocouple").first)
    let answer = try #require(await fixture.store.answer("How should I check the terminal temperature?", in: hit).first)
    #expect(answer.page == 2)
    #expect(answer.text.contains("thermocouple"))
    #expect(!answer.text.contains("infrared"))
    #expect(try await fixture.store.answer("Where is the nearest train station?", in: hit).isEmpty)
}

@Test func extractsAlignedPDFTableRowsAndRejectsAProsePage() throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let url = fixture.source.appending(path: "Table.pdf")
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    let font = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
    let rows = [["Segment", "Revenue", "Growth"], ["Enterprise", "$213.0M", "15.2%"],
                ["Consumer", "$77.8M", "10.0%"]]
    context.beginPDFPage(nil)
    for (index, row) in rows.enumerated() {
        for (column, text) in row.enumerated() {
            context.textPosition = CGPoint(x: 45 + column * 155, y: 730 - index * 28)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text,
                       attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])), context)
        }
    }
    context.endPDFPage()
    context.closePDF()

    let document = try #require(PDFDocument(url: url))
    let page = try #require(document.page(at: 0))
    let table = try #require(DocumentInsights.tables(on: page).first)
    #expect(table.rows == rows)
    #expect(table.tabSeparated.contains("Enterprise\t$213.0M\t15.2%"))

    let prose = fixture.source.appending(path: "Prose.pdf")
    try createPDF(at: prose, pages: ["This is a prose paragraph with no columns."])
    let proseDocument = try #require(PDFDocument(url: prose))
    let prosePage = try #require(proseDocument.page(at: 0))
    #expect(DocumentInsights.tables(on: prosePage).isEmpty)
}
