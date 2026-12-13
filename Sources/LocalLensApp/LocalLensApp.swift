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
            Workspace(state: panel.state)
                .frame(minWidth: 760, minHeight: 420)
                .task { await panel.state.start() }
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

private struct Workspace: View {
    @Bindable var state: AppState

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: LensDesign.spacing) {
                Text("Sources").font(.headline).padding(.horizontal, LensDesign.rowPadding)
                List {
                    ForEach(state.sources) { source in
                        Label(source.url.lastPathComponent, systemImage: "folder")
                            .help(source.path)
                            .contextMenu { Button("Remove Source") { state.remove(source) } }
                    }
                }
                .listStyle(.sidebar)
                Button("Add Folder", systemImage: "folder.badge.plus") { state.chooseFolder() }
                    .padding(.horizontal, LensDesign.rowPadding)
            }
            .padding(.vertical, LensDesign.margin)
            .frame(minWidth: 155, idealWidth: 200, maxWidth: 270)
            VStack(spacing: 0) {
                SearchField(state: state).padding(LensDesign.margin)
                Divider()
                Results(state: state)
                Divider()
                Footer(state: state).padding(LensDesign.rowPadding)
            }
            .frame(minWidth: 300, idealWidth: 455)
            Preview(state: state).frame(minWidth: 280, idealWidth: 390)
        }
        .tint(LensDesign.indigo)
        .toolbar {
            Button("Refresh Index", systemImage: "arrow.clockwise") { state.refresh() }
                .disabled(state.indexing || state.sources.isEmpty)
        }
        .alert("LocalLens", isPresented: Binding(get: { state.notice != nil }, set: { if !$0 { state.notice = nil } })) {
            Button("OK", role: .cancel) { state.notice = nil }
        } message: { Text(state.notice ?? "") }
    }
}

private struct Overlay: View {
    @Bindable var state: AppState
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            SearchField(state: state).padding(LensDesign.margin)
            Divider()
            Results(state: state)
            Divider()
            Footer(state: state).padding(LensDesign.rowPadding)
        }
        .background(.regularMaterial)
        .tint(LensDesign.indigo)
        .onExitCommand(perform: dismiss)
        .frame(width: 630, height: 432)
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

private struct Results: View {
    @Bindable var state: AppState

    var body: some View {
        if state.hits.isEmpty {
            VStack(spacing: LensDesign.spacing) {
                if state.sources.isEmpty {
                    ContentUnavailableView("Search your folders", systemImage: "folder", description: Text("Choose a folder to index its documents."))
                    Button("Choose Folder") { state.chooseFolder() }
                } else if state.query.isEmpty {
                    ContentUnavailableView("Search your files", systemImage: "magnifyingglass")
                } else if state.searching {
                    ProgressView("Searching by meaning…")
                } else {
                    ContentUnavailableView.search(text: state.query)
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
                            Button("Show in Finder") { state.select(hit); state.openSelected(reveal: true) }
                        }
                    }
                }
                .listStyle(.plain)
                .onChange(of: state.selected) { _, id in if let id { proxy.scrollTo(id) } }
            }
        }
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
                        Button("Show in Finder") { state.openSelected(reveal: true) }
                        Button("Copy Path") { state.copyPath() }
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
                if state.installing {
                    ProgressView("Downloading and verifying…")
                    Button("Cancel Download") { state.cancelInstallation() }
                } else {
                    if state.modelInstalled {
                        Label("English document model installed", systemImage: "checkmark.circle").foregroundStyle(LensDesign.sage)
                    }
                    if let bytes = state.modelBytes {
                        Button(state.modelInstalled ? "Download Model Again" : "Download English Document Model") {
                            state.installModel()
                        }
                        Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + " · Hugging Face")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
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
