#if DEBUG
import AppKit
import Foundation
import LocalLensKit

@MainActor
enum DemoDriver {
    static func runIfRequested(state: AppState, panel: PanelController) async {
        guard ProcessInfo.processInfo.environment["LOCALLENS_UI_DEMO"] == "1" else { return }
        do {
            try await wait { workspaceWindow != nil }
            guard let window = workspaceWindow else { throw SearchFailure("The workspace window is unavailable.") }
            window.setContentSize(NSSize(width: 1360, height: 960))
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            writeWindowFrame(window)
            PanelController.applyAppearance("Light")
            try await pause(3.0)

            state.showingWelcome = true
            try await pause(3.0)

            state.trySampleFiles()
            try await wait(seconds: 120) { !state.hits.isEmpty }
            try await pause(2.5)

            state.openSearch()
            try await type("revenue by segment", into: state)
            try await wait(seconds: 30) { state.hits.contains { $0.name == "Market Snapshot.pdf" } }
            try await pause(2.5)

            if let market = state.hits.first(where: { $0.name == "Market Snapshot.pdf" }) {
                state.select(market)
                try await pause(1.0)
                state.openDocument(market)
                try await pause(4.0)
                state.openSearch()
                try await pause(1.0)
            }

            try await type("attention", into: state, keyPath: \.mediaQuery)
            try await wait(seconds: 30) { !state.mediaResults.isEmpty }
            try await pause(2.0)
            if let media = state.mediaResults.first(where: { $0.hit.kind == .video }) ?? state.mediaResults.first {
                state.openMedia(media.hit)
                try await pause(4.0)
                state.openSearch()
                try await pause(1.0)
            }

            panel.togglePanel()
            try await pause(1.2)
            try await type("attention", into: state)
            try await pause(3.0)
            panel.togglePanel()
            try await pause(1.0)
        } catch {
            let directory = ProcessInfo.processInfo.environment["LOCALLENS_UI_DEMO_DIR"] ?? "/tmp"
            try? Data(error.localizedDescription.utf8)
                .write(to: URL(filePath: directory).appending(path: "locallens-demo-error.txt"), options: .atomic)
        }
        NSApp.terminate(nil)
    }

    private static var workspaceWindow: NSWindow? {
        NSApp.windows.first { window in
            !(window is SearchPanel) && window.isVisible && (window.contentView?.bounds.width ?? 0) > 500
        }
    }

    private static func writeWindowFrame(_ window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let frame = window.frame
        let top = screen.frame.maxY - frame.maxY
        let payload: [String: Double] = [
            "x": frame.minX,
            "y": top,
            "width": frame.width,
            "height": frame.height,
            "scale": Double(screen.backingScaleFactor)
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return }
        let directory = ProcessInfo.processInfo.environment["LOCALLENS_UI_DEMO_DIR"] ?? "/tmp"
        try? data.write(to: URL(filePath: directory).appending(path: "locallens-demo-window.json"), options: .atomic)
    }

    private static func type(_ text: String, into state: AppState,
                             keyPath: ReferenceWritableKeyPath<AppState, String> = \.query) async throws {
        state[keyPath: keyPath] = ""
        for character in text {
            state[keyPath: keyPath].append(character)
            try await Task.sleep(for: .milliseconds(55))
        }
    }

    private static func pause(_ seconds: Double) async throws {
        try await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    private static func wait(seconds: Int = 20, _ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let timeout = clock.now + .seconds(seconds)
        while !condition() {
            guard clock.now < timeout else { throw SearchFailure("The demo workflow timed out.") }
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}
#endif
