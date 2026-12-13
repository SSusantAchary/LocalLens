#if DEBUG
import AppKit
import Foundation
import LocalLensKit
import PDFKit

@MainActor
enum NativeUISmoke {
    static func runIfRequested(state: AppState, panel: PanelController) async {
        guard let folder = ProcessInfo.processInfo.environment["LOCALLENS_UI_SMOKE_DIR"] else { return }
        let output = URL(filePath: folder, directoryHint: .isDirectory)
        do {
            try await wait { workspaceWindow != nil }
            if let window = workspaceWindow {
                window.setContentSize(NSSize(width: 1360, height: 960))
                window.center()
            }
            try await Task.sleep(for: .milliseconds(350))

            PanelController.applyAppearance("Light")
            try await Task.sleep(for: .milliseconds(250))
            try capture("welcome-light.png", in: output)

            PanelController.applyAppearance("Dark")
            try await Task.sleep(for: .milliseconds(250))
            try capture("welcome-dark.png", in: output)

            state.trySampleFiles()
            try await wait(seconds: 90) {
                state.hits.contains { $0.name == "Workshop Handbook.pdf" && $0.page == 2 }
            }
            state.fileType = .pdf
            try await wait(seconds: 30) {
                state.hits.contains { $0.isPDF } && state.previewURL != nil
            }
            try await Task.sleep(for: .milliseconds(400))
            try capture("workspace-dark.png", in: output)

            if let pdf = state.hits.first(where: { $0.isPDF }) {
                state.openDocument(pdf)
                try await Task.sleep(for: .milliseconds(700))
                try capture("document.png", in: output)
                state.closeWorkspace()
            }

            state.openSearch()
            state.query = "type:pdf revenue by segment"
            try await wait { state.hits.contains { $0.name == "Market Snapshot.pdf" && $0.page == 2 } }
            guard let market = state.hits.first(where: { $0.name == "Market Snapshot.pdf" && $0.page == 2 }) else {
                throw SearchFailure("The market fixture was not located.")
            }
            let passages = try await state.answer("Which segment grew fastest?", in: market)
            guard passages.contains(where: { $0.page == 1 && $0.text.contains("Enterprise") }) else {
                throw SearchFailure("The market fixture did not produce the expected page-one citation.")
            }
            guard let data = await state.previewData(for: market), let document = PDFDocument(data: data),
                  let page = document.page(at: 1),
                  withExtendedLifetime(document, { DocumentInsights.tables(on: page).contains { $0.rows.count == 4 } }) else {
                throw SearchFailure("The market fixture did not produce its four-row table.")
            }
            state.openDocument(market)
            try await Task.sleep(for: .milliseconds(550))
            try capture("document-table.png", in: output)
            state.closeWorkspace()

            state.openSearch()
            PanelController.applyAppearance("Light")
            state.fileType = .all
            state.query = "the"
            try await wait(seconds: 30) {
                state.hits.contains { $0.kind == .image } && state.hits.contains { $0.kind != .image }
            }
            if let image = state.hits.first(where: { $0.kind == .image }) {
                state.select(image)
                try await Task.sleep(for: .milliseconds(500))
                try capture("workspace-light.png", in: output)
            }

            PanelController.applyAppearance("Dark")
            state.mediaQuery = "attention"
            try await wait(seconds: 30) { !state.mediaResults.isEmpty }
            if let media = state.mediaResults.first(where: { $0.hit.kind == .video }) ?? state.mediaResults.first {
                state.openMedia(media.hit)
                try await Task.sleep(for: .milliseconds(900))
                try capture("media.png", in: output)
            }

            state.closeWorkspace()
            panel.togglePanel()
            try await Task.sleep(for: .milliseconds(600))
            guard let overlay = NSApp.windows.first(where: { $0 is SearchPanel }),
                  let minimize = overlay.standardWindowButton(.miniaturizeButton), minimize.isEnabled,
                  let close = overlay.standardWindowButton(.closeButton), close.isEnabled else {
                throw SearchFailure("The search overlay window controls are unavailable.")
            }
            try capture(window: overlay, name: "overlay.png", in: output)
            minimize.performClick(nil)
            try await wait(seconds: 5) { overlay.isMiniaturized }
            panel.togglePanel()
            try await wait(seconds: 5) { !overlay.isMiniaturized && overlay.isVisible }
            close.performClick(nil)
            try await wait(seconds: 5) { !overlay.isVisible }

            var report = """
            Passed: Welcome (light/dark), dark workspace, document intelligence, cited answers and table extraction, light workspace, media intelligence, and search overlay close, minimize, and restore.
            Display: \(displayDescription)
            Appearance: \(UserDefaults.standard.string(forKey: "appearance") ?? "System")
            Query: \(state.query)
            Selected: \(state.selectedHit?.name ?? "none")
            Media query: \(state.mediaQuery)
            Indexed files: \(state.count)
            Git revision: \(gitRevision)
            """
            if ProcessInfo.processInfo.environment["LOCALLENS_UI_VERIFY_DOWNLOAD"] == "1" {
                state.installModel()
                try await wait(seconds: 180) { !state.installing }
                guard state.modelInstalled else { throw SearchFailure(state.notice ?? "The model was unavailable after download.") }
                try capture("model-installed.png", in: output)
                report += "\nPassed: model download, checksum verification, and installed state."
            }
            try Data(report.utf8).write(to: output.appending(path: "result.txt"), options: .atomic)
        } catch {
            try? Data(error.localizedDescription.utf8).write(to: output.appending(path: "error.txt"), options: .atomic)
        }
        NSApp.terminate(nil)
    }

    private static var workspaceWindow: NSWindow? {
        NSApp.windows.first { window in
            !(window is SearchPanel) && window.isVisible && (window.contentView?.bounds.width ?? 0) > 500
        }
    }

    private static var displayDescription: String {
        guard let screen = NSScreen.main else { return "unknown" }
        return "\(Int(screen.frame.width))x\(Int(screen.frame.height)) @\(screen.backingScaleFactor)x"
    }

    private static var gitRevision: String {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/git")
        process.arguments = ["rev-parse", "--short", "HEAD"]
        process.currentDirectoryURL = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let pipe = Pipe()
        process.standardOutput = pipe
        try? process.run()
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown"
    }

    private static func wait(seconds: Int = 20, _ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let timeout = clock.now + .seconds(seconds)
        while !condition() {
            guard clock.now < timeout else { throw SearchFailure("The native workflow timed out.") }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private static func capture(_ name: String, in directory: URL) throws {
        guard let window = workspaceWindow else { throw SearchFailure("The workspace window is unavailable.") }
        try capture(window: window, name: name, in: directory)
    }

    private static func capture(window: NSWindow, name: String, in directory: URL) throws {
        guard let view = window.contentView else { throw SearchFailure("The window content is unavailable.") }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let bounds = view.bounds
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: bounds) else {
            throw SearchFailure("The current window could not render to a bitmap.")
        }
        view.cacheDisplay(in: bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw SearchFailure("The screenshot could not be encoded.")
        }
        try png.write(to: directory.appending(path: name), options: .atomic)
    }
}
#endif
