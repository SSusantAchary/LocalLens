import SwiftUI

enum WorkspacePage: String, CaseIterable, Identifiable {
    case welcome = "Welcome"
    case search = "Search"
    case sources = "Sources"
    case models = "Models"
    case privacy = "Privacy"
    case indexing = "Indexing"

    var id: Self { self }

    var icon: String {
        switch self {
        case .welcome: "house"
        case .search: "magnifyingglass"
        case .sources: "folder"
        case .models: "cpu"
        case .privacy: "lock.shield"
        case .indexing: "waveform.path"
        }
    }
}

struct WelcomeDashboard: View {
    @Bindable var state: AppState
    let page: WorkspacePage
    @AppStorage("appearance") private var appearance = "System"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                switch page {
                case .welcome:
                    hero
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 18) {
                            VStack(spacing: 18) { sources; privacy }
                            VStack(spacing: 18) { model; indexing }
                        }
                        .frame(minWidth: 665)
                        VStack(spacing: 18) { sources; model; privacy; indexing }
                    }
                    HStack(alignment: .center, spacing: 20) {
                        SettingsLink {
                            Label(state.shortcut.rawValue, systemImage: "keyboard")
                        }
                        Spacer(minLength: 4)
                        appearancePicker
                    }
                    .padding(.top, 2)
                case .sources:
                    sources
                case .models:
                    model
                case .privacy:
                    privacy
                case .indexing:
                    indexing
                case .search:
                    EmptyView()
                }
            }
            .frame(maxWidth: 960)
            .padding(26)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(LensDesign.indigo)
    }

    private var hero: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 19)
                .fill(.linearGradient(colors: [Color(red: 0.13, green: 0.15, blue: 0.23), Color(red: 0.29, green: 0.33, blue: 0.53)],
                                      startPoint: .bottomLeading, endPoint: .topTrailing))
            GeometryReader { proxy in
                let margin = proxy.size.width * 0.18
                Image(systemName: "viewfinder")
                    .font(.system(size: 136, weight: .ultraLight))
                    .rotationEffect(.degrees(-12))
                    .foregroundStyle(.white.opacity(0.13))
                    .position(x: proxy.size.width - margin, y: proxy.size.height * 0.51)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 12) {
                Label("LocalLens", systemImage: "magnifyingglass")
                    .font(.system(.headline, design: .rounded))
                Text("Find anything.\nStay local.")
                    .font(.system(size: 34, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Search across your files using on-device AI.")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.82))
                HStack(spacing: 12) {
                    if state.sources.isEmpty {
                        Button("Choose Folder", systemImage: "folder.badge.plus") { state.chooseFolder(goToSearch: true) }
                            .buttonStyle(.borderedProminent)
                        Button("Try Sample Files") { state.trySampleFiles() }
                            .buttonStyle(.bordered)
                            .disabled(state.preparingSamples)
                            .tint(.white)
                    } else {
                        Button("Open Search", systemImage: "magnifyingglass") { state.page = .search }
                            .buttonStyle(.borderedProminent)
                        if !state.hasSampleSource {
                            Button("Try Sample Files") { state.trySampleFiles() }
                                .buttonStyle(.bordered)
                                .disabled(state.preparingSamples)
                                .tint(.white)
                        }
                    }
                }
                .controlSize(.large)
            }
            .foregroundStyle(.white)
            .padding(24)
        }
        .clipShape(.rect(cornerRadius: 19))
    }

    private var sources: some View {
        DashboardSection(title: "Choose folders", icon: "folder") {
            Text("LocalLens searches the folders you select.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if !state.sources.isEmpty {
                ForEach(state.sources) { source in
                    HStack {
                        Label(state.title(for: source), systemImage: "folder")
                            .lineLimit(1)
                            .help(source.path)
                        Spacer()
                        Button("Remove Source", systemImage: "minus.circle") { state.requestRemoval(of: source) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 3)
                }
            }
            Button("Add Folder", systemImage: "plus") { state.chooseFolder() }
        }
    }

    private var model: some View {
        DashboardSection(title: "English document model", icon: "cpu") {
            ModelControls(state: state)
        }
    }

    private var privacy: some View {
        DashboardSection(title: "Privacy", icon: "lock.shield") {
            Label("Search and indexing run on this Mac.", systemImage: "checkmark.circle")
            Label("Your original files stay in place.", systemImage: "checkmark.circle")
            Text("Removing a source clears its searchable data.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Show LocalLens Data in Finder", systemImage: "folder") { state.revealLocalData() }
        }
    }

    private var indexing: some View {
        DashboardSection(title: "Indexing", icon: "waveform.path") {
            LabeledContent("Indexed files", value: state.count.formatted())
            if let storageBytes = state.storageBytes {
                LabeledContent("Search index storage", value: ByteCountFormatter.string(fromByteCount: storageBytes, countStyle: .file))
            }
            if let currentSource = state.currentSource {
                if let step = state.indexProgress, step.total > 0, !step.embedding {
                    ProgressView(value: Double(step.processed), total: Double(step.total)) {
                        Text("\(step.processed) of \(step.total) files in \(currentSource)")
                    }
                } else {
                    ProgressView {
                        Text(state.indexProgress?.embedding == true ? "Embedding \(currentSource)" : "Checking \(currentSource)")
                    }
                }
            } else {
                Label(state.isPaused ? "Indexing paused" : "Ready", systemImage: state.isPaused ? "pause.circle" : "checkmark.circle")
                    .foregroundStyle(.secondary)
            }
            HStack {
                if state.isPaused {
                    Button("Resume", systemImage: "play.fill") { state.resumeIndexing() }
                } else {
                    Button("Pause", systemImage: "pause.fill") { state.pauseIndexing() }
                        .disabled(!state.indexing)
                }
                Button("Refresh", systemImage: "arrow.clockwise") { state.refresh() }
                    .disabled(state.indexing || state.isPaused || state.sources.isEmpty)
            }
        }
    }

    private var appearancePicker: some View {
        Picker("Appearance", selection: $appearance) {
            ForEach(["System", "Light", "Dark"], id: \.self, content: Text.init)
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .onChange(of: appearance) { _, value in PanelController.applyAppearance(value) }
    }
}

private struct DashboardSection<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(title, systemImage: icon)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(17)
        .background(.regularMaterial, in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).strokeBorder(Color(nsColor: .separatorColor).opacity(0.35))
                .allowsHitTesting(false)
        }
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
