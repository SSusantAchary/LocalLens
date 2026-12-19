import AppKit
import LocalLensKit
import SwiftUI

struct WelcomeDashboard: View {
    @Bindable var state: AppState
    var onShortcutChange: (SearchShortcut) -> Void = { _ in }
    @AppStorage("appearance") private var appearance = "System"
    @State private var newCollectionName = ""
    @State private var showNewCollection = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().overlay(LensDesign.divider)
            content
        }
        .background(LensDesign.window)
        .tint(LensDesign.accent)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 30)
            VStack(spacing: 9) {
                BrandMark(size: 66)
                Text("LocalLens")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(LensDesign.textPrimary)
                Text("Private AI for your files")
                    .font(.system(size: 12))
                    .foregroundStyle(LensDesign.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 16)
            .padding(.bottom, 24)

            VStack(spacing: 2) {
                SidebarRow(title: "Search", icon: "magnifyingglass", selected: false) {
                    state.openSearch()
                }
                Divider().overlay(LensDesign.divider).padding(.vertical, 4)
                ForEach(WorkspacePage.allCases) { page in
                    SidebarRow(title: page.rawValue, icon: page.icon, selected: state.page == page) {
                        state.page = page
                    }
                }
            }
            .padding(.horizontal, 12)

            Spacer(minLength: 12)

            HStack(spacing: 10) {
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 16))
                    .foregroundStyle(LensDesign.textSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("On-device only")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LensDesign.textPrimary)
                    Text("All processing happens on your Mac.")
                        .font(.system(size: 10))
                        .foregroundStyle(LensDesign.textSecondary)
                }
                Spacer(minLength: 2)
                Circle().fill(LensDesign.sageGreen).frame(width: 8, height: 8)
            }
            .padding(12)
            .background(LensDesign.card.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LensDesign.cardStroke)
            }
            .padding(12)
        }
        .frame(width: 250)
        .background(LensDesign.sidebar)
    }

    // MARK: Content

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch state.page {
                case .settings:
                    hero
                    grid
                case .welcome:
                    hero
                    welcomeIntro
                case .sources:
                    pageHeader("Choose Folders", "Select the folders LocalLens will analyze.")
                    sourcesCard
                case .models:
                    pageHeader("Download Models", "Get the on-device AI models that power LocalLens.")
                    modelCard
                case .privacy:
                    pageHeader("Privacy", "Your files stay on your Mac, always.")
                    privacyCard
                case .performance:
                    pageHeader("Performance", "Control how LocalLens uses your Mac's resources.")
                    performanceCard
                case .keyboard:
                    pageHeader("Keyboard Shortcut", "Open LocalLens from anywhere on your Mac.")
                    keyboardCard
                case .appearance:
                    pageHeader("Appearance", "Choose how LocalLens looks on your Mac.")
                    appearanceCard
                }
            }
            .padding(24)
            .frame(maxWidth: 1120)
            .frame(maxWidth: .infinity)
        }
        .background(LensDesign.window)
    }

    private func pageHeader(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 26, weight: .bold)).foregroundStyle(LensDesign.textPrimary)
            Text(subtitle).font(.system(size: 13)).foregroundStyle(LensDesign.textSecondary)
        }
        .padding(.bottom, 2)
    }

    private var hero: some View {
        ZStack(alignment: .leading) {
            LensDesign.heroLavender
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HeroArtwork()
                        .frame(width: proxy.size.width * 0.58, height: proxy.size.height)
                        .clipped()
                        .overlay(alignment: .leading) {
                            LinearGradient(colors: [LensDesign.heroLavender, LensDesign.heroLavender.opacity(0)],
                                           startPoint: .leading, endPoint: .trailing)
                                .frame(width: proxy.size.width * 0.16)
                        }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("WELCOME TO LOCALLENS")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(2.2)
                    .foregroundStyle(LensDesign.accent)
                Text("Your files, locally intelligent.")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Color(hex: 0x1B1D23))
                    .accessibilityAddTraits(.isHeader)
                Text("Find, understand, and explore your files with powerful AI —\ncompletely on your Mac.")
                    .font(.system(size: 15))
                    .foregroundStyle(Color(hex: 0x4A4E58))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    heroPill("On-device", icon: "laptopcomputer")
                    heroPill("No cloud upload", icon: "icloud.slash")
                    heroPill("Powered by MLX-One", icon: "cpu")
                    Spacer(minLength: 8)
                    Button {
                        state.openSearch()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold))
                            Text("Search Files").font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(LensDesign.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
                Text("Type a filename or a phrase. Results update as you type.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(hex: 0x4A4E58).opacity(0.75))
            }
            .padding(28)
        }
        .frame(height: 265)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(LensDesign.cardStroke)
        }
    }

    private func heroPill(_ title: String, icon: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium))
            Text(title).font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(Color(hex: 0x2A2E36))
        .padding(.horizontal, 13)
        .padding(.vertical, 7)
        .background(.white.opacity(0.78), in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.95)) }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)],
                  alignment: .leading, spacing: 18) {
            sourcesCard
            modelCard
            privacyCard
            performanceCard
            keyboardCard
            appearanceCard
        }
    }

    private var welcomeIntro: some View {
        WelcomeCard(icon: "sparkles", title: "Start with your own files",
                    subtitle: "LocalLens indexes only the folders you choose.") {
            Text("Add a folder to search documents, PDFs, images, and source code. Everything runs on this Mac, and your original files never move.")
                .font(.system(size: 13))
                .foregroundStyle(LensDesign.textSecondary)
            HStack(spacing: 10) {
                Button("Choose Folder") { state.chooseFolder(goToSearch: true) }
                    .buttonStyle(.borderedProminent)
                Button("Try Sample Files") { state.trySampleFiles() }
                    .buttonStyle(.bordered)
                    .disabled(state.preparingSamples)
            }
        }
    }

    // MARK: Cards

    private var sourcesCard: some View {
        WelcomeCard(icon: "folder", title: "Choose Folders",
                    subtitle: "Select the folders LocalLens will analyze.") {
            VStack(spacing: 8) {
                if state.sources.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 18))
                            .foregroundStyle(LensDesign.textTertiary)
                        Text("No folders indexed yet.")
                            .font(.system(size: 12))
                            .foregroundStyle(LensDesign.textSecondary)
                        Spacer()
                    }
                    .padding(12)
                    .background(LensDesign.surface, in: RoundedRectangle(cornerRadius: 10))
                } else {
                    ForEach(state.sources) { source in
                        sourceRow(source)
                    }
                }
            }
            indexingStatusRow
            HStack(spacing: 8) {
                Button("Add Folder…") { state.chooseFolder() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Try Sample Files") { state.trySampleFiles() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(state.preparingSamples)
                Spacer()
                if state.indexing {
                    Button("Pause") { state.pauseIndexing() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                Button {
                    state.refresh()
                } label: {
                    Label("Rescan Now", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!state.canRescan)
                .help(state.rescanHint ?? "Scan the selected folders again.")
            }
        }
    }

    private var indexingStatusRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(state.indexingStatusText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(LensDesign.textSecondary)
                Spacer()
                if state.isPaused {
                    Button("Resume") { state.resumeIndexing() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            if case .indexing(let processed, let total) = state.indexingPhase, total > 0 {
                ProgressView(value: Double(processed), total: Double(total))
                    .progressViewStyle(.linear)
                    .tint(LensDesign.accent)
            }
        }
        .padding(10)
        .background(LensDesign.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var statusColor: Color {
        switch state.indexingPhase {
        case .ready: LensDesign.sageGreen
        case .paused: .orange
        case .noSources: LensDesign.textTertiary
        default: LensDesign.accent
        }
    }

    private func sourceRow(_ source: Source) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(LensDesign.accentSoft)
                Image(systemName: "folder.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(LensDesign.accent)
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(state.title(for: source))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LensDesign.textPrimary)
                    .lineLimit(1)
                Text(abbreviated(source.path))
                    .font(.system(size: 10))
                    .foregroundStyle(LensDesign.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                state.requestRemoval(of: source)
            } label: {
                Image(systemName: "checkmark.square.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(LensDesign.accent)
            }
            .buttonStyle(.plain)
            .help("Remove source")
        }
        .padding(9)
        .background(LensDesign.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LensDesign.cardStroke)
        }
    }

    private var modelCard: some View {
        WelcomeCard(icon: "arrow.down.circle", title: "Download Models",
                    subtitle: "Get the on-device AI models that power LocalLens.") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(LensDesign.accentSoft)
                        Image(systemName: "cpu").font(.system(size: 16)).foregroundStyle(LensDesign.accent)
                    }
                    .frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("MLX-One Document Model")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(LensDesign.textPrimary)
                        Text("Semantic search for documents and screenshots.")
                            .font(.system(size: 10))
                            .foregroundStyle(LensDesign.textSecondary)
                    }
                    Spacer()
                    Text(Fmt.bytes(state.modelBytes))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(LensDesign.textSecondary)
                }

                ProgressView(value: modelProgress)
                    .tint(LensDesign.accent)
                    .controlSize(.small)

                HStack {
                    Text(modelStatus)
                        .font(.system(size: 10))
                        .foregroundStyle(LensDesign.textSecondary)
                    Spacer()
                    if state.installing {
                        Button("Cancel") { state.cancelInstallation() }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                    } else if state.modelInstalled {
                        Button("Remove") { state.confirmModelRemoval = true }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            .disabled(!state.modelCanBeRemoved)
                    } else {
                        Button("Download") { state.installModel() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    private var modelProgress: Double {
        if state.modelInstalled { return 1 }
        guard let total = state.modelBytes, total > 0, let downloaded = state.downloadedModelBytes else { return 0 }
        return min(1, Double(downloaded) / Double(total))
    }

    private var modelStatus: String {
        if state.installing {
            guard let total = state.modelBytes, let downloaded = state.downloadedModelBytes else {
                return "Preparing download…"
            }
            let percent = total > 0 ? Int(Double(downloaded) / Double(total) * 100) : 0
            return "Downloading… \(percent)% (\(Fmt.bytes(downloaded)) of \(Fmt.bytes(total)))"
        }
        if state.removingModel { return "Removing model…" }
        if state.modelInstalled { return "Installed · Keyword and semantic search available" }
        return "Not downloaded · Keyword search stays available"
    }

    private var privacyCard: some View {
        WelcomeCard(icon: "lock", title: "Privacy",
                    subtitle: "Your files stay on your Mac, always.") {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 9) {
                    privacyRow("On-device processing only")
                    privacyRow("No cloud upload, ever")
                    privacyRow("Your files and metadata never leave your Mac")
                }
                Spacer(minLength: 4)
                VStack(spacing: 4) {
                    Image(systemName: "cpu").font(.system(size: 18)).foregroundStyle(LensDesign.accent)
                    Text("Powered by").font(.system(size: 9)).foregroundStyle(LensDesign.textSecondary)
                    Text("MLX-One").font(.system(size: 12, weight: .bold)).foregroundStyle(LensDesign.textPrimary)
                }
                .padding(12)
                .background(LensDesign.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private func privacyRow(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(LensDesign.sageGreen)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(LensDesign.textPrimary)
        }
    }

    private var performanceCard: some View {
        WelcomeCard(icon: "gauge.with.dots.needle.67percent", title: "Performance",
                    subtitle: "Control how LocalLens uses your Mac's resources.") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Parallel Indexing")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LensDesign.textPrimary)
                    Spacer()
                    Button(state.processingLimit == 0 ? "Automatic" : "Reset to Automatic") {
                        state.processingLimit = 0
                    }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(LensDesign.textSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(LensDesign.chip, in: RoundedRectangle(cornerRadius: 6))
                        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(LensDesign.chipStroke) }
                }
                HStack {
                    Text("4")
                    Slider(value: Binding(get: { state.processingLimit == 6 ? 6.0 : 4.0 },
                                          set: { state.processingLimit = Int($0) }), in: 4...6, step: 2)
                        .accessibilityLabel("Parallel indexing limit")
                        .accessibilityValue(state.processingLimit == 0 ? "Automatic" : String(state.processingLimit))
                        .tint(LensDesign.accent)
                    Text("6")
                }
                .font(.caption)
                .foregroundStyle(LensDesign.textSecondary)
                Text(state.processingLimit == 0
                     ? "Automatic uses up to 4 parallel files. Changes apply to the next scan."
                     : "Index up to \(state.processingLimit) files at once. Changes apply to the next scan.")
                    .font(.system(size: 10))
                    .foregroundStyle(LensDesign.textTertiary)
                Divider().overlay(LensDesign.divider)
                HStack(spacing: 10) {
                    Image(systemName: "leaf").font(.system(size: 14)).foregroundStyle(LensDesign.textSecondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Use GPU (Apple Silicon)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(LensDesign.textPrimary)
                        Text("Choose GPU or CPU for local model inference.")
                            .font(.system(size: 10))
                            .foregroundStyle(LensDesign.textSecondary)
                    }
                    Spacer()
                    Toggle("Use GPU (Apple Silicon)", isOn: $state.useGPU)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(LensDesign.accent)
                }
            }
        }
    }

    private var keyboardCard: some View {
        WelcomeCard(icon: "keyboard", title: "Keyboard Shortcut",
                    subtitle: "Open LocalLens from anywhere on your Mac.") {
            HStack(spacing: 8) {
                ForEach(shortcutKeys, id: \.self) { key in
                    Keycap(text: key)
                }
                Spacer()
                Menu("Change…") {
                    ForEach(SearchShortcut.allCases) { choice in
                        Button(choice.rawValue) { onShortcutChange(choice) }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .controlSize(.small)
            }
        }
    }

    private var shortcutKeys: [String] {
        switch state.shortcut {
        case .controlOption: ["⌃", "⌥", "Space"]
        case .controlShift: ["⌃", "⇧", "Space"]
        case .controlOptionShift: ["⌃", "⌥", "⇧", "Space"]
        }
    }

    private var appearanceCard: some View {
        WelcomeCard(icon: "paintpalette", title: "Appearance",
                    subtitle: "Choose how LocalLens looks on your Mac.") {
            HStack(spacing: 10) {
                appearanceTile("Light", value: "Light", scheme: .light)
                appearanceTile("Dark", value: "Dark", scheme: .dark)
                appearanceTile("System", value: "System", scheme: nil)
            }
        }
    }

    private func appearanceTile(_ title: String, value: String, scheme: ColorScheme?) -> some View {
        let selected = appearance == value
        return Button {
            appearance = value
            PanelController.applyAppearance(value)
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tileBackground(scheme))
                    VStack(spacing: 0) {
                        HStack(spacing: 3) {
                            Circle().fill(Color(hex: 0xFF5F57)).frame(width: 5, height: 5)
                            Circle().fill(Color(hex: 0xFEBC2E)).frame(width: 5, height: 5)
                            Circle().fill(Color(hex: 0x28C840)).frame(width: 5, height: 5)
                            Spacer()
                        }
                        .padding(6)
                        Spacer()
                        VStack(alignment: .leading, spacing: 3) {
                            RoundedRectangle(cornerRadius: 2).fill(tileInk(scheme).opacity(0.55)).frame(width: 34, height: 4)
                            RoundedRectangle(cornerRadius: 2).fill(tileInk(scheme).opacity(0.28)).frame(width: 46, height: 3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(7)
                    }
                }
                .frame(height: 54)
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(selected ? LensDesign.accent : LensDesign.cardStroke,
                                      lineWidth: selected ? 2 : 1)
                }
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(LensDesign.accent)
                            .padding(4)
                    }
                }
                Text(title)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? LensDesign.textPrimary : LensDesign.textSecondary)
            }
        }
        .buttonStyle(.plain)
    }

    private func tileBackground(_ scheme: ColorScheme?) -> Color {
        switch scheme {
        case .light: Color(hex: 0xF7F6F2)
        case .dark: Color(hex: 0x2A2E36)
        default: Color(hex: 0xE7E5EF)
        }
    }

    private func tileInk(_ scheme: ColorScheme?) -> Color {
        scheme == .dark ? .white : Color(hex: 0x2A2E36)
    }

    private func abbreviated(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}

// MARK: - Shared welcome card

struct WelcomeCard<Content: View>: View {
    let icon: String
    let title: String
    let subtitle: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(LensDesign.textPrimary)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(LensDesign.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(LensDesign.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LensDesign.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(LensDesign.cardStroke)
        }
    }
}

struct HeroArtwork: View {
    var body: some View {
        if let url = Bundle.main.url(forResource: "HeroMountain", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
        } else {
            LinearGradient(colors: [LensDesign.heroLavender, Color(hex: 0xC9C2E8)],
                           startPoint: .leading, endPoint: .trailing)
        }
    }
}

// MARK: - Compact settings scene

struct SettingsPane: View {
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

struct ModelControls: View {
    @Bindable var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Adds semantic results for document and screenshot text.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if state.installing {
                if let bytes = state.modelBytes, let downloaded = state.downloadedModelBytes {
                    ProgressView(value: Double(min(downloaded, bytes)), total: Double(bytes)) {
                        Text(downloaded >= bytes ? "Verifying model…" : "Downloading model…")
                    }
                } else {
                    ProgressView("Preparing download…")
                }
                Button("Cancel Download") { state.cancelInstallation() }
            } else if state.removingModel {
                ProgressView("Removing model…")
            } else {
                if state.modelInstalled {
                    Label("Installed", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                if let bytes = state.modelBytes {
                    Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + " · MIT · Hugging Face")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let available = state.modelDiskAvailable {
                        Text(ByteCountFormatter.string(fromByteCount: available, countStyle: .file) + " available")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Button(state.modelInstalled ? "Download Again" : "Download Model", systemImage: "arrow.down.circle") {
                            state.installModel()
                        }
                        if state.modelCanBeRemoved {
                            Button("Remove", role: .destructive) { state.confirmModelRemoval = true }
                        }
                    }
                } else {
                    Label("Model information unavailable", systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .confirmationDialog("Remove the English document model?", isPresented: $state.confirmModelRemoval) {
            Button("Remove Model", role: .destructive) { state.removeModel() }
        } message: {
            Text("LocalLens clears the model and its embeddings. Keyword search stays available.")
        }
    }
}
