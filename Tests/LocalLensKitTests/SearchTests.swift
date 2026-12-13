import CoreGraphics
import CoreText
import Foundation
import ImageIO
import LocalLensKit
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
