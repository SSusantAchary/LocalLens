import AppKit
import Carbon
import LocalLensKit
import SwiftUI

@main
struct LocalLensApplication: App {
    @NSApplicationDelegateAdaptor(PanelController.self) private var panel

    var body: some Scene {
        Window("LocalLens", id: "workspace") {
            RootView(state: panel.state, onShortcutChange: { panel.changeShortcut($0) })
                .environment(panel.state)
                .frame(minWidth: 980, minHeight: 620)
                .task {
                    await panel.state.start()
                    #if DEBUG
                    await NativeUISmoke.runIfRequested(state: panel.state, panel: panel)
                    await DemoDriver.runIfRequested(state: panel.state, panel: panel)
                    #endif
                }
        }
        .defaultSize(width: 1360, height: 960)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Search LocalLens") { panel.togglePanel() }
                    .keyboardShortcut(" ", modifiers: panel.state.shortcut.modifiers)
                Button("Open Workspace") {
                    panel.state.openSearch()
                    NSApp.activate()
                }
                .keyboardShortcut("k", modifiers: [.command])
            }
        }

        MenuBarExtra("LocalLens", systemImage: "camera.aperture") {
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

struct RootView: View {
    @Bindable var state: AppState
    var onShortcutChange: (SearchShortcut) -> Void

    var body: some View {
        Group {
            if state.showingWelcome {
                WelcomeDashboard(state: state, onShortcutChange: onShortcutChange)
            } else {
                switch state.workspaceMode {
                case .search:
                    WorkspaceView(state: state)
                case .document:
                    DocumentWorkspace(state: state)
                case .media:
                    MediaWorkspace(state: state)
                }
            }
        }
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

private struct MenuContents: View {
    let panel: PanelController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Search LocalLens") { panel.togglePanel() }
        Button("Open Workspace") {
            panel.state.openSearch()
            openWindow(id: "workspace")
            NSApp.activate()
        }
        Button("Settings") {
            panel.state.closeWorkspace()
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
        if let panel, panel.isMiniaturized {
            NSApp.activate()
            panel.deminiaturize(nil)
            panel.makeKeyAndOrderFront(nil)
            return
        }
        if let panel, panel.isVisible {
            panel.orderOut(nil)
            return
        }
        let panel = self.panel ?? SearchPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 600),
                                               styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                               backing: .buffered, defer: false)
        panel.title = "LocalLens Search"
        panel.contentMinSize = NSSize(width: 540, height: 390)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = NSHostingView(rootView: SearchOverlay(state: state, dismiss: { [weak panel] in panel?.orderOut(nil) }).environment(state))
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let frame = screen.visibleFrame
            let width = min(panel.frame.width, frame.width)
            let height = min(panel.frame.height, frame.height)
            let top = max(frame.minY + height, frame.maxY - frame.height * 0.12)
            panel.setFrame(NSRect(x: frame.midX - width / 2, y: top - height, width: width, height: height),
                           display: true)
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
