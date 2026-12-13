import AppKit
import LocalLensKit
import PDFKit
import SwiftUI

enum DocumentTab: String, CaseIterable, Identifiable {
    case insights = "AI Insights"
    case notes = "Notes"
    case metadata = "Metadata"

    var id: Self { self }

    var icon: String {
        switch self {
        case .insights: "sparkles"
        case .notes: "note.text"
        case .metadata: "info.circle"
        }
    }
}

struct DocumentWorkspace: View {
    @Bindable var state: AppState
    @State private var document: PDFDocument?
    @State private var pageIndex = 0
    @State private var zoom: CGFloat = 1
    @State private var tab: DocumentTab = .insights
    @State private var railMode: RailMode = .pages
    @State private var relatedPages: [Int] = []
    @State private var findings: [String] = []
    @State private var question = ""
    @State private var answer: [DocumentPassage] = []
    @State private var answerState: AnswerState = .idle
    @State private var answerTask: Task<Void, Never>?
    @State private var tables: [DocumentTable] = []
    @State private var documentUnavailable = false

    private enum AnswerState: Equatable { case idle, working, finished, failed(String) }

    enum RailMode: String, CaseIterable, Identifiable {
        case pages = "Pages"
        case outline = "Outline"
        var id: Self { self }
        var icon: String { self == .pages ? "square.grid.2x2" : "list.bullet.indent" }
    }

    private var hit: SearchHit? { state.selectedHit }

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            Divider().overlay(LensDesign.divider)
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    leftRail.frame(width: proxy.size.width * 0.17)
                    Divider().overlay(LensDesign.divider)
                    center.frame(maxWidth: .infinity)
                    Divider().overlay(LensDesign.divider)
                    rightRail.frame(width: proxy.size.width * 0.36)
                }
            }
        }
        .background(LensDesign.window)
        .tint(LensDesign.accent)
        .task(id: hit?.id) { await load() }
        .onDisappear { answerTask?.cancel() }
        .onChange(of: pageIndex) { _, _ in updatePageInsights() }
    }

    // MARK: Title bar

    private var titleBar: some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: 66)
            Button { state.closeWorkspace() } label: {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(LensDesign.textSecondary)
            BrandMark(size: 28)
            Text("LocalLens")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(LensDesign.textPrimary)
            Text("Document Intelligence · PDF Understanding")
                .font(.system(size: 11))
                .foregroundStyle(LensDesign.textSecondary)
            Spacer()
            StatusPill(text: "Powered by MLX-One", icon: "bolt.fill")
            Button { } label: { Image(systemName: "rectangle.split.3x1") }
                .buttonStyle(.plain)
                .foregroundStyle(LensDesign.textSecondary)
            Button { } label: { Image(systemName: "slider.horizontal.3") }
                .buttonStyle(.plain)
                .foregroundStyle(LensDesign.textSecondary)
            Menu {
                Button("Open in Preview") { openSource() }
                Button("Reveal in Finder") { state.openSelected(reveal: true) }
                Divider()
                Button("Back to Search") { state.closeWorkspace() }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(LensDesign.textSecondary)
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
        .background(LensDesign.window)
    }

    // MARK: Left rail

    private var leftRail: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let hit {
                HStack(spacing: 10) {
                    FileThumbnail(hit: hit, size: 38, corner: 7)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hit.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(LensDesign.textPrimary)
                            .lineLimit(2)
                        Text("\(document?.pageCount ?? 0) pages · \(Fmt.bytes(hit.fileSize))")
                            .font(.system(size: 10))
                            .foregroundStyle(LensDesign.textSecondary)
                    }
                }
                .padding(10)
                .background(LensDesign.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LensDesign.cardStroke)
                }
            }

            HStack(spacing: 4) {
                ForEach(RailMode.allCases) { mode in
                    Button {
                        railMode = mode
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: mode.icon).font(.system(size: 10))
                            Text(mode.rawValue).font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(railMode == mode ? .white : LensDesign.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(railMode == mode ? LensDesign.accent : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(LensDesign.chip, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            if railMode == .pages {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            if let document {
                                ForEach(0..<document.pageCount, id: \.self) { index in
                                    PageThumbnail(document: document, index: index, selected: pageIndex == index)
                                        .id(index)
                                        .onTapGesture { pageIndex = index }
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .onChange(of: pageIndex) { _, index in
                        withAnimation { proxy.scrollTo(index, anchor: .center) }
                    }
                }
            } else {
                outlineList
            }
        }
        .padding(12)
        .background(LensDesign.sidebar)
    }

    private var outlineList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                if let document, let root = document.outlineRoot {
                    ForEach(Array(flatten(root).enumerated()), id: \.offset) { _, item in
                        Button {
                            pageIndex = item.page
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "doc.text").font(.system(size: 9))
                                Text(item.title)
                                    .font(.system(size: 11))
                                    .lineLimit(1)
                                Spacer()
                                Text("\(item.page + 1)")
                                    .font(.system(size: 9))
                                    .foregroundStyle(LensDesign.textTertiary)
                            }
                            .foregroundStyle(LensDesign.textSecondary)
                            .padding(.leading, CGFloat(item.depth) * 12)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Text("This PDF has no outline.")
                        .font(.system(size: 11))
                        .foregroundStyle(LensDesign.textTertiary)
                }
            }
        }
    }

    private func flatten(_ outline: PDFOutline, depth: Int = 0) -> [(title: String, page: Int, depth: Int)] {
        var result: [(String, Int, Int)] = []
        for index in 0..<outline.numberOfChildren {
            guard let child = outline.child(at: index) else { continue }
            let page = child.destination?.page.flatMap { document?.index(for: $0) } ?? 0
            result.append((child.label ?? "Untitled", page, depth))
            result += flatten(child, depth: depth + 1)
        }
        return result
    }

    // MARK: Center

    private var center: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { pageIndex = max(0, pageIndex - 1) } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(pageIndex == 0)
                Text("\(pageIndex + 1) of \(document?.pageCount ?? 0)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(LensDesign.textSecondary)
                    .frame(minWidth: 64)
                Button { pageIndex = min((document?.pageCount ?? 1) - 1, pageIndex + 1) } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(pageIndex >= (document?.pageCount ?? 1) - 1)
                Spacer()
                Button { } label: { Image(systemName: "magnifyingglass") }
                Menu {
                    ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { value in
                        Button("\(Int(value * 100))%") { zoom = value }
                    }
                } label: {
                    Text("\(Int(zoom * 100))%")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 52)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Button { zoom = max(0.5, zoom / 1.25) } label: { Image(systemName: "minus.magnifyingglass") }
                Button { zoom = min(3, zoom * 1.25) } label: { Image(systemName: "plus.magnifyingglass") }
                Button { zoom = 1 } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                Button { } label: { Image(systemName: "rotate.right") }
                Button { openSource() } label: { Image(systemName: "square.and.arrow.up") }
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(LensDesign.textSecondary)
            .padding(.horizontal, 16)
            .frame(height: 44)

            Divider().overlay(LensDesign.divider)

            if let document {
                PDFPreview(document: document, pageIndex: pageIndex, zoom: zoom)
                    .background(LensDesign.window)
            } else if documentUnavailable {
                ContentUnavailableView("PDF unavailable", systemImage: "doc", description: Text("Check that the file is still in an indexed folder."))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(LensDesign.window)
    }

    // MARK: Right rail

    private var rightRail: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(DocumentTab.allCases) { item in
                    Button {
                        tab = item
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: item.icon).font(.system(size: 10))
                            Text(item.rawValue).font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(tab == item ? .white : LensDesign.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(tab == item ? LensDesign.accent : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(LensDesign.chip, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .padding(12)

            Divider().overlay(LensDesign.divider)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch tab {
                    case .insights: insights
                    case .notes: notes
                    case .metadata: metadata
                    }
                }
                .padding(14)
            }
        }
        .background(LensDesign.surface)
    }

    private var insights: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Label("LocalLens", systemImage: "sparkles")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LensDesign.textPrimary)
                Text("Ask, analyze, and understand this document.")
                    .font(.system(size: 11))
                    .foregroundStyle(LensDesign.textSecondary)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(LensDesign.textTertiary)
                TextField("Ask this document", text: $question)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .onSubmit { ask() }
                Button("Ask", systemImage: "paperplane.fill") { ask() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || answerState == .working)
            }
            .padding(9)
            .background(LensDesign.field, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(LensDesign.chipStroke) }

            PanelCard {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Answer from the document", systemImage: "text.bubble")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LensDesign.textPrimary)
                    switch answerState {
                    case .idle:
                        Text("Ask a question to find relevant passages with page citations.")
                    case .working:
                        ProgressView("Finding evidence…").controlSize(.small)
                    case .finished:
                        if answer.isEmpty {
                            Text("No passage with enough evidence was found in this PDF.")
                        }
                        ForEach(answer) { passage in
                            Text(passage.text).textSelection(.enabled)
                            Button("Page \(passage.page)", systemImage: "doc.text") {
                                pageIndex = passage.page - 1
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(LensDesign.accent)
                        }
                    case .failed(let reason):
                        Text(reason)
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(LensDesign.textSecondary)
            }

            PanelCard {
                VStack(alignment: .leading, spacing: 7) {
                    Label("Key Findings", systemImage: "list.bullet")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LensDesign.textPrimary)
                    if findings.isEmpty {
                        Text("No findings on this page.")
                            .font(.system(size: 10))
                            .foregroundStyle(LensDesign.textTertiary)
                    } else {
                        ForEach(findings, id: \.self) { finding in
                            HStack(alignment: .top, spacing: 6) {
                                Circle().fill(LensDesign.accent).frame(width: 4, height: 4).padding(.top, 5)
                                Text(finding)
                                    .font(.system(size: 10))
                                    .foregroundStyle(LensDesign.textSecondary)
                                    .lineLimit(3)
                            }
                        }
                    }
                }
            }

            PanelCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Extracted Tables", systemImage: "tablecells")
                            .font(.system(size: 11, weight: .semibold))
                        Spacer()
                        Text("Page \(pageIndex + 1)").font(.system(size: 9)).foregroundStyle(LensDesign.textTertiary)
                    }
                    if tables.isEmpty {
                        Text("No aligned text table found on this page.")
                            .font(.system(size: 10))
                            .foregroundStyle(LensDesign.textSecondary)
                    }
                    ForEach(tables) { table in
                        ScrollView(.horizontal) {
                            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                                ForEach(Array(table.rows.enumerated()), id: \.offset) { index, row in
                                    GridRow {
                                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                            Text(cell)
                                                .font(.system(size: 10, weight: index == 0 ? .semibold : .regular))
                                                .fixedSize(horizontal: true, vertical: false)
                                        }
                                    }
                                }
                            }
                            .textSelection(.enabled)
                        }
                        Button("Copy Table", systemImage: "doc.on.doc") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(table.tabSeparated, forType: .string)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            PanelCard {
                VStack(alignment: .leading, spacing: 7) {
                    Label("Related Pages", systemImage: "link")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LensDesign.textPrimary)
                    if relatedPages.isEmpty {
                        Text("No related pages found.")
                            .font(.system(size: 10))
                            .foregroundStyle(LensDesign.textTertiary)
                    } else {
                        ForEach(relatedPages, id: \.self) { index in
                            Button {
                                pageIndex = index
                            } label: {
                                HStack(spacing: 8) {
                                    Text("p. \(index + 1)")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(LensDesign.accent)
                                        .frame(width: 34, alignment: .leading)
                                    Text(pageTitle(index))
                                        .font(.system(size: 10))
                                        .foregroundStyle(LensDesign.textSecondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 8))
                                        .foregroundStyle(LensDesign.textTertiary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ActionTile(title: "Summarize", icon: "text.alignleft", enabled: !findings.isEmpty) {
                    answer = findings.map { DocumentPassage(page: pageIndex + 1, text: $0) }
                    answerState = .finished
                }
                ActionTile(title: "Copy Table", icon: "tablecells", enabled: !tables.isEmpty) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(tables.map(\.tabSeparated).joined(separator: "\n\n"), forType: .string)
                }
                ActionTile(title: "Find Related", icon: "point.3.connected.trianglepath.dotted") {
                    if let hit { state.findRelated(to: hit); state.openSearch() }
                }
                ActionTile(title: "Open Source Page", icon: "arrow.up.forward.app", prominent: true) {
                    openSource()
                }
            }
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Notes", systemImage: "note.text")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LensDesign.textPrimary)
            Text("Notes are stored locally for this file.")
                .font(.system(size: 10))
                .foregroundStyle(LensDesign.textTertiary)
            if let hit {
                TextEditor(text: Binding(get: { state.note(for: hit.path) },
                                         set: { state.setNote($0, for: hit.path) }))
                    .font(.system(size: 11))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(minHeight: 320)
                    .background(LensDesign.field, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(LensDesign.chipStroke) }
            }
        }
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Metadata", systemImage: "info.circle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LensDesign.textPrimary)
            if let hit {
                metadataRow("File", hit.name)
                metadataRow("Folder", hit.relativeFolder)
                metadataRow("Size", Fmt.bytes(hit.fileSize))
                metadataRow("Modified", Fmt.date(hit.modified))
                metadataRow("Pages", "\(document?.pageCount ?? 0)")
                if let attributes = document?.documentAttributes {
                    if let title = attributes[PDFDocumentAttribute.titleAttribute] as? String, !title.isEmpty {
                        metadataRow("Title", title)
                    }
                    if let author = attributes[PDFDocumentAttribute.authorAttribute] as? String, !author.isEmpty {
                        metadataRow("Author", author)
                    }
                    if let subject = attributes[PDFDocumentAttribute.subjectAttribute] as? String, !subject.isEmpty {
                        metadataRow("Subject", subject)
                    }
                    if let keywords = attributes[PDFDocumentAttribute.keywordsAttribute] as? [String], !keywords.isEmpty {
                        metadataRow("Keywords", keywords.joined(separator: ", "))
                    }
                }
                metadataRow("Path", hit.path)
            }
        }
    }

    private func metadataRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(LensDesign.textTertiary)
            Text(value)
                .font(.system(size: 11))
                .foregroundStyle(LensDesign.textSecondary)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(LensDesign.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(LensDesign.cardStroke) }
    }

    // MARK: Data

    private func load() async {
        answerTask?.cancel()
        answer = []
        question = ""
        answerState = .idle
        document = nil
        documentUnavailable = false
        guard let hit else { documentUnavailable = true; return }
        let data = await state.previewData(for: hit)
        guard !Task.isCancelled else { return }
        document = data.flatMap(PDFDocument.init(data:))
        documentUnavailable = document == nil || document?.isLocked == true
        if documentUnavailable { document = nil }
        pageIndex = max(0, min((hit.page ?? 1) - 1, (document?.pageCount ?? 1) - 1))
        updatePageInsights()
    }

    private func ask() {
        guard let hit, !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let query = question
        answerTask?.cancel()
        answerState = .working
        answer = []
        answerTask = Task {
            do {
                let passages = try await state.answer(query, in: hit)
                guard !Task.isCancelled else { return }
                answer = passages
                answerState = .finished
            } catch {
                if !Task.isCancelled { answerState = .failed(error.localizedDescription) }
            }
        }
    }

    private func updatePageInsights() {
        guard let document, let page = document.page(at: pageIndex) else {
            findings = []
            relatedPages = []
            tables = []
            return
        }
        let text = page.string ?? ""
        findings = Self.findings(from: text)
        tables = DocumentInsights.tables(on: page)
        relatedPages = Self.relatedPages(in: document, to: pageIndex, text: text)
    }

    private func pageTitle(_ index: Int) -> String {
        guard let text = document?.page(at: index)?.string else { return "Page \(index + 1)" }
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let cleaned = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Page \(index + 1)" : String(cleaned.prefix(48))
    }

    private func openSource() {
        guard let hit else { return }
        state.select(hit)
        state.openSelected()
    }

    private static func findings(from text: String) -> [String] {
        let sentences = text
            .replacingOccurrences(of: "\n", with: " ")
            .split(whereSeparator: { ".!?".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count > 40 }
        let scored = sentences.filter { sentence in
            sentence.contains(where: \.isNumber)
                || sentence.localizedCaseInsensitiveContains("revenue")
                || sentence.localizedCaseInsensitiveContains("growth")
                || sentence.localizedCaseInsensitiveContains("increase")
                || sentence.localizedCaseInsensitiveContains("result")
        }
        return Array((scored.isEmpty ? sentences : scored).prefix(4))
    }

    private static func relatedPages(in document: PDFDocument, to index: Int, text: String) -> [Int] {
        let stop: Set<String> = ["the", "and", "for", "with", "that", "this", "from", "were", "was", "are",
                                 "has", "have", "its", "our", "their", "which", "into", "than", "over", "also"]
        let words = text.lowercased()
            .split { !$0.isLetter }
            .map(String.init)
            .filter { $0.count > 4 && !stop.contains($0) }
        var frequency: [String: Int] = [:]
        for word in words { frequency[word, default: 0] += 1 }
        let terms = frequency.sorted { $0.value > $1.value }.prefix(8).map(\.key)
        guard !terms.isEmpty else { return [] }
        var scores: [(Int, Int)] = []
        for page in 0..<min(document.pageCount, 60) where page != index {
            guard let candidate = document.page(at: page)?.string?.lowercased() else { continue }
            let score = terms.reduce(0) { $0 + (candidate.contains($1) ? 1 : 0) }
            if score > 0 { scores.append((page, score)) }
        }
        return scores.sorted { $0.1 > $1.1 }.prefix(3).map(\.0)
    }
}

struct PageThumbnail: View {
    let document: PDFDocument
    let index: Int
    let selected: Bool
    @State private var image: NSImage?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(index + 1)")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(selected ? LensDesign.accent : LensDesign.textTertiary)
                .frame(width: 18, alignment: .trailing)
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white)
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(3)
                }
            }
            .frame(width: 118, height: 150)
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(selected ? LensDesign.accent : LensDesign.cardStroke,
                                  lineWidth: selected ? 2 : 1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .task(id: index) {
            guard image == nil, let page = document.page(at: index) else { return }
            image = page.thumbnail(of: NSSize(width: 236, height: 300), for: .cropBox)
        }
    }
}
