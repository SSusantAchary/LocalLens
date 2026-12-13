import AppKit
import Carbon
import LocalLensKit
import PDFKit
import Quartz
import SwiftUI

@main
struct LocalLensApplication: App {
    @NSApplicationDelegateAdaptor(PanelController.self) private var panel

    var body: some Scene {
        Window("LocalLens", id: "workspace") {
            MainWindow(state: panel.state)
                .frame(minWidth: 780, minHeight: 490)
                .task {
                    await panel.state.start()
                    #if DEBUG
                    await NativeUISmoke.runIfRequested(state: panel.state)
                    #endif
                }
        }
        .defaultSize(width: 1080, height: 660)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Search LocalLens") { panel.togglePanel() }
                    .keyboardShortcut(" ", modifiers: panel.state.shortcut.modifiers)
            }
        }

        MenuBarExtra("LocalLens", systemImage: "magnifyingglass") {
            MenuContents(panel: panel)
        }
        Settings {
            SettingsPane(state: panel.state, shortcut: Binding(get: { panel.state.shortcut }, set: { choice in
                panel.changeShortcut(choice)
            }))
                .padding(20).frame(width: 420)
        }
    }
}

private struct MenuContents: View {
    let panel: PanelController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Search LocalLens") { panel.togglePanel() }
        Button("Open Workspace") {
            panel.state.page = .search
            openWindow(id: "workspace")
            NSApp.activate()
        }
        Divider()
        SettingsLink()
        Button("Quit LocalLens") { NSApp.terminate(nil) }
    }
}

@MainActor
final class PanelController: NSObject, NSApplicationDelegate {
    let state = AppState()
    private var panel: SearchPanel?
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.applyAppearance(UserDefaults.standard.string(forKey: "appearance") ?? "System")
        #if DEBUG
        if ProcessInfo.processInfo.environment["LOCALLENS_UI_SMOKE_DIR"] != nil { return }
        #endif
        var specification = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            let controller = Unmanaged<PanelController>.fromOpaque(userData).takeUnretainedValue()
            MainActor.assumeIsolated { controller.togglePanel() }
            return noErr
        }, 1, &specification, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
        if status != noErr || !register(state.shortcut) {
            state.notice = "The global shortcut is unavailable. Open search from the menu bar."
        }
    }

    func changeShortcut(_ choice: SearchShortcut) {
        guard choice != state.shortcut else { return }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        if register(choice) {
            state.shortcut = choice
            UserDefaults.standard.set(choice.rawValue, forKey: "searchShortcut")
        } else {
            _ = register(state.shortcut)
            state.notice = "That shortcut is in use. Choose another combination."
        }
    }

    private func register(_ choice: SearchShortcut) -> Bool {
        RegisterEventHotKey(UInt32(kVK_Space), choice.carbonModifiers,
                            EventHotKeyID(signature: 0x4C4C4E53, id: 1),
                            GetApplicationEventTarget(), 0, &hotKey) == noErr
    }

    static func applyAppearance(_ value: String) {
        NSApp.appearance = value == "System" ? nil : NSAppearance(named: value == "Dark" ? .darkAqua : .aqua)
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    func togglePanel() {
        if let panel, panel.isVisible {
            panel.orderOut(nil)
            return
        }
        let panel = self.panel ?? SearchPanel(contentRect: NSRect(x: 0, y: 0, width: 630, height: 432),
                                               styleMask: [.titled, .fullSizeContentView, .closable],
                                               backing: .buffered, defer: false)
        panel.title = "LocalLens Search"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.contentView = NSHostingView(rootView: Overlay(state: state, dismiss: { [weak panel] in panel?.orderOut(nil) }))
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameTopLeftPoint(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - frame.height * 0.20))
        }
        self.panel = panel
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }
}

enum SearchShortcut: String, CaseIterable, Identifiable {
    case controlOption = "⌃⌥Space"
    case controlShift = "⌃⇧Space"
    case controlOptionShift = "⌃⌥⇧Space"

    var id: String { rawValue }

    var modifiers: SwiftUI.EventModifiers {
        switch self {
        case .controlOption: [.control, .option]
        case .controlShift: [.control, .shift]
        case .controlOptionShift: [.control, .option, .shift]
        }
    }

    var carbonModifiers: UInt32 {
        var flags = controlKey
        if modifiers.contains(.option) { flags |= optionKey }
        if modifiers.contains(.shift) { flags |= shiftKey }
        return UInt32(flags)
    }
}

final class SearchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private struct MainWindow: View {
    @Bindable var state: AppState

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { Optional(state.page) }, set: { value in
                if let value { state.page = value }
            })) {
                ForEach(WorkspacePage.allCases) { page in
                    Label(page.rawValue, systemImage: page.icon)
                        .tag(page)
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 5) {
                    Label("On-device search", systemImage: "lock.shield")
                        .font(.caption)
                    Text("Powered by MLX-One")
                        .font(.caption2)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .navigationSplitViewColumnWidth(min: 148, ideal: 178, max: 230)
        } detail: {
            Group {
                if state.page == .search {
                    Workspace(state: state)
                } else {
                    WelcomeDashboard(state: state, page: state.page)
                }
            }
            .navigationTitle(state.page.rawValue)
        }
        .tint(LensDesign.indigo)
        .alert("LocalLens", isPresented: Binding(get: { state.notice != nil }, set: { if !$0 { state.notice = nil } })) {
            Button("OK", role: .cancel) { state.notice = nil }
        } message: { Text(state.notice ?? "") }
        .confirmationDialog("Remove indexed source?", isPresented: Binding(get: { state.pendingRemoval != nil }, set: {
            if !$0 { state.pendingRemoval = nil }
        }), presenting: state.pendingRemoval) { source in
            Button("Remove Source", role: .destructive) { state.remove(source) }
        } message: { source in
            Text("LocalLens will clear its search data for \(state.title(for: source)). Your original files stay in place.")
        }
    }
}

private struct Workspace: View {
    @Bindable var state: AppState
    @AppStorage("previewVisible") private var previewVisible = true
    @State private var previewItem: URL?

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                SearchField(state: state).padding(LensDesign.margin)
                FilterBar(state: state).padding([.horizontal, .bottom], LensDesign.rowPadding)
                Divider()
                if let related = state.relatedTo {
                    HStack {
                        Label("Related to \(related)", systemImage: "doc.on.doc").lineLimit(1)
                        Spacer()
                        Button("Back to Search") { state.closeRelated() }
                    }
                    .font(.callout)
                    .padding(LensDesign.rowPadding)
                }
                Results(state: state, quickLook: $previewItem)
                Divider()
                Footer(state: state).padding(LensDesign.rowPadding)
            }
            .frame(minWidth: 285, idealWidth: 455)
            if previewVisible {
                Preview(state: state).frame(minWidth: 245, idealWidth: 390)
            }
        }
        .modifier(QuickLookPopover(url: $previewItem))
        .toolbar {
            Button("Add Folder", systemImage: "folder.badge.plus") { state.chooseFolder() }
            Button("Toggle Preview", systemImage: "sidebar.right") { previewVisible.toggle() }
        }
    }
}

private struct Overlay: View {
    @Bindable var state: AppState
    let dismiss: () -> Void
    @State private var previewItem: URL?

    var body: some View {
        VStack(spacing: 0) {
            SearchField(state: state).padding(LensDesign.margin)
            FilterBar(state: state).padding([.horizontal, .bottom], LensDesign.rowPadding)
            Divider()
            Results(state: state, quickLook: $previewItem)
            Divider()
            Footer(state: state).padding(LensDesign.rowPadding)
        }
        .background(.regularMaterial)
        .tint(LensDesign.indigo)
        .onExitCommand(perform: dismiss)
        .modifier(QuickLookPopover(url: $previewItem))
        .frame(width: 630, height: 432)
    }
}

private struct FilterBar: View {
    @Bindable var state: AppState

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: LensDesign.spacing) { kind; folder; date; mode }
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: LensDesign.spacing) {
                HStack { kind; folder }
                HStack { date; mode }
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var kind: some View {
        Picker("File Type", selection: $state.fileType) {
            ForEach(SearchFileType.allCases) { Text($0.rawValue).tag($0) }
        }
        .accessibilityLabel("File Type")
    }

    private var folder: some View {
        Picker("Source Folder", selection: $state.sourceFilter) {
            Text("All Sources").tag(nil as String?)
            ForEach(state.sources) { source in
                Text(state.title(for: source)).tag(Optional(source.path))
            }
        }
        .accessibilityLabel("Source Folder")
    }

    private var date: some View {
        Picker("Modified", selection: $state.timeFilter) {
            ForEach(SearchDateRange.allCases) { Text($0.rawValue).tag($0) }
        }
        .accessibilityLabel("Modified")
    }

    private var mode: some View {
        Picker("Search Mode", selection: $state.mode) {
            ForEach(SearchMode.allCases) { choice in
                Text(choice.rawValue).tag(choice).disabled(choice == .meaning && !state.modelInstalled)
            }
        }
        .accessibilityLabel("Search Mode")
    }
}

private struct SearchField: View {
    @Bindable var state: AppState
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: LensDesign.spacing) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search your files", text: $state.query)
                .font(.title3)
                .textFieldStyle(.plain)
                .focused($focused)
                .onKeyPress(keys: [.return], phases: .down) { press in
                    if press.modifiers.contains(.command) {
                        state.openSelected(reveal: true)
                        return .handled
                    }
                    return .ignored
                }
                .onSubmit { state.openSelected() }
                .onKeyPress(.upArrow) { state.moveSelection(-1); return .handled }
                .onKeyPress(.downArrow) { state.moveSelection(1); return .handled }
                .accessibilityLabel("Search your files")
            if !state.query.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill") { state.query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
            }
        }
        .task { focused = true }
    }
}

private struct QuickLookPopover: ViewModifier {
    @Binding var url: URL?

    func body(content: Content) -> some View {
        content.popover(isPresented: Binding(get: { url != nil }, set: { if !$0 { url = nil } })) {
            if let url {
                QuickLookPreview(url: url)
                    .frame(width: 540, height: 420)
            }
        }
    }
}

private struct Results: View {
    @Bindable var state: AppState
    @Binding var quickLook: URL?

    var body: some View {
        if state.hits.isEmpty {
            VStack(spacing: LensDesign.spacing) {
                if let issue = state.queryIssue {
                    ContentUnavailableView("Check your filters", systemImage: "line.3.horizontal.decrease.circle",
                                           description: Text(issue))
                } else if state.relatedTo != nil {
                    ContentUnavailableView("No related files yet", systemImage: "doc.on.doc",
                                           description: Text("Index the file with the English document model to find similar documents."))
                } else if state.sources.isEmpty {
                    ContentUnavailableView("Search your folders", systemImage: "folder", description: Text("Choose a folder to index its documents."))
                    Button("Choose Folder") { state.chooseFolder() }
                    Button("Try Sample Files") { state.trySampleFiles() }
                } else if !state.hasSearch {
                    ContentUnavailableView("Search your files", systemImage: "magnifyingglass")
                    if state.hasSampleSource {
                        HStack {
                            Button("Thermocouple") { state.query = "thermocouple" }
                            Button("GPU warning") { state.query = "type:image warning" }
                        }
                    }
                } else if state.searching {
                    ProgressView("Searching by meaning…")
                } else {
                    ContentUnavailableView("No matching files", systemImage: "magnifyingglass")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                List(selection: Binding(get: { state.selected }, set: { id in
                    if let hit = state.hits.first(where: { $0.id == id }) { state.select(hit) }
                })) {
                    ForEach(state.hits) { hit in
                        HStack(alignment: .top, spacing: LensDesign.spacing) {
                            Image(systemName: hit.isImage ? "photo" : (hit.page == nil ? "doc.text" : "doc.richtext"))
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(hit.name).fontWeight(.medium).lineLimit(1)
                                if !hit.excerpt.isEmpty {
                                    Text(hit.excerpt).lineLimit(2).font(.callout).foregroundStyle(.secondary)
                                }
                                Text([hit.page.map { "Page \($0)" }, Optional(hit.match)].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                        .tag(hit.id)
                        .onTapGesture(count: 2) { state.select(hit); state.openSelected() }
                        .contextMenu {
                            Button("Open") { state.select(hit); state.openSelected() }
                            Button("Quick Look") { openQuickLook(hit) }
                            Button("Show in Finder") { state.select(hit); state.openSelected(reveal: true) }
                            Button("Copy Path") { state.copyPath(of: hit) }
                        }
                    }
                }
                .listStyle(.plain)
                .onKeyPress(.space) {
                    guard let hit = state.selectedHit else { return .ignored }
                    openQuickLook(hit)
                    return .handled
                }
                .onChange(of: state.selected) { _, id in if let id { proxy.scrollTo(id) } }
            }
        }
    }

    private func openQuickLook(_ hit: SearchHit) {
        Task { quickLook = await state.previewItem(for: hit) }
    }
}

private struct Footer: View {
    @Bindable var state: AppState

    var body: some View {
        HStack {
            if state.indexing || state.searching { ProgressView().controlSize(.small) }
            if state.indexing { Text("Indexing…") }
            else if state.searching { Text("Searching by meaning…") }
            else { Text("\(state.count.formatted()) indexed") }
            Spacer()
            if let issue = state.semanticStatus {
                Label("Keyword search available", systemImage: "info.circle").help(issue)
            } else if !state.modelInstalled && !state.sources.isEmpty {
                SettingsLink { Text("Enable Semantic Search") }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

private struct Preview: View {
    @Bindable var state: AppState

    var body: some View {
        if let hit = state.selectedHit, let url = state.previewURL {
            VStack(spacing: 0) {
                HStack {
                    Text(hit.name).font(.headline).lineLimit(1)
                    Spacer()
                    Button("Open") { state.openSelected() }
                    Menu("More", systemImage: "ellipsis.circle") {
                        Button("Find Related Files") { state.findRelated(to: hit) }
                            .disabled(!state.modelInstalled)
                        Button("Show in Finder") { state.openSelected(reveal: true) }
                        Button("Copy Path") { state.copyPath(of: hit) }
                    }
                    .labelStyle(.iconOnly)
                }
                .padding(LensDesign.rowPadding)
                Divider()
                if url.pathExtension.lowercased() == "pdf" {
                    PDFPreview(url: url, page: hit.page).id(hit.id + String(hit.page ?? 0))
                } else {
                    QuickLookPreview(url: url).id(hit.id)
                }
            }
        } else {
            ContentUnavailableView("Select a result", systemImage: "doc.text.magnifyingglass")
        }
    }
}

private struct PDFPreview: NSViewRepresentable {
    let url: URL
    let page: Int?
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = page == nil ? .singlePageContinuous : .singlePage
        let pdf = PDFDocument(url: url)
        view.document = pdf
        if let page, let target = pdf?.page(at: page - 1) { view.go(to: target) }
        return view
    }
    func updateNSView(_ view: PDFView, context: Context) {}
}

private struct QuickLookPreview: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = true
        view.previewItem = url as NSURL
        return view
    }
    func updateNSView(_ view: QLPreviewView, context: Context) {}
}

private struct SettingsPane: View {
    @Bindable var state: AppState
    @Binding var shortcut: SearchShortcut
    @AppStorage("appearance") private var appearance = "System"

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Appearance", selection: $appearance) {
                    ForEach(["System", "Light", "Dark"], id: \.self, content: Text.init)
                }
                .onChange(of: appearance, initial: true) { _, value in
                    PanelController.applyAppearance(value)
                }
            }
            Section("Semantic Search") {
                ModelControls(state: state)
            }
            Section("Keyboard") {
                Picker("Search LocalLens", selection: $shortcut) {
                    ForEach(SearchShortcut.allCases) { choice in Text(choice.rawValue).tag(choice) }
                }
            }
        }
        .formStyle(.grouped)
    }
}
