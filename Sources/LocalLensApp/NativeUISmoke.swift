#if DEBUG
import AppKit
import Foundation
import LocalLensKit

@MainActor
enum NativeUISmoke {
    static func runIfRequested(state: AppState) async {
        guard let folder = ProcessInfo.processInfo.environment["LOCALLENS_UI_SMOKE_DIR"] else { return }
        let output = URL(filePath: folder, directoryHint: .isDirectory)
        do {
            try await wait { workspaceWindow?.contentView?.bounds.width ?? 0 > 500 }
            try await Task.sleep(for: .milliseconds(120))
            try capture("welcome.png", in: output)
            PanelController.applyAppearance("Light")
            try await Task.sleep(for: .milliseconds(160))
            try capture("welcome-light.png", in: output)
            state.trySampleFiles()
            try await wait {
                state.page == .search && state.hits.contains { $0.name == "Workshop Handbook.pdf" && $0.page == 2 }
            }
            state.fileType = .pdf
            try await wait {
                state.hits.count == 1 && state.hits.first?.page == 2 && state.previewURL != nil
            }
            try await Task.sleep(for: .milliseconds(200))
            try capture("workspace.png", in: output)
            state.page = .models
            try await Task.sleep(for: .milliseconds(150))
            try capture("models.png", in: output)
            var report = "Passed: Welcome, sample-file onboarding, PDF scope, and page-2 preview.\n"
            if ProcessInfo.processInfo.environment["LOCALLENS_UI_VERIFY_DOWNLOAD"] == "1" {
                state.installModel()
                try await wait(seconds: 180) { !state.installing }
                guard state.modelInstalled else { throw SearchFailure(state.notice ?? "The model was unavailable after download.") }
                try capture("model-installed.png", in: output)
                report += "Passed: model download, checksum verification, and installed state.\n"
            }
            try Data(report.utf8)
                .write(to: output.appending(path: "result.txt"), options: .atomic)
        } catch {
            try? Data(error.localizedDescription.utf8).write(to: output.appending(path: "error.txt"), options: .atomic)
        }
        NSApp.terminate(nil)
    }

    private static var workspaceWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.contentView?.bounds.width ?? 0 > 500 }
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
        guard let view = workspaceWindow?.contentView else { throw SearchFailure("The workspace window is unavailable.") }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let bounds = view.bounds
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: bounds) else {
            throw SearchFailure("The current workspace could not render to a bitmap.")
        }
        view.cacheDisplay(in: bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw SearchFailure("The workspace screenshot could not be encoded.")
        }
        try png.write(to: directory.appending(path: name), options: .atomic)
    }
}
#endif
