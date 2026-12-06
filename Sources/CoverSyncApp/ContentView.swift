import AppKit
import CoverSyncCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var viewModel: CoverSyncViewModel
    @State private var isDropTargeted = false

    var body: some View {
        NavigationSplitView {
            sidebarView
                .navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 250)
        } content: {
            trackListView
                .navigationSplitViewColumnWidth(min: 350, ideal: 430)
        } detail: {
            inspectorView
                .navigationSplitViewColumnWidth(min: 380, ideal: 420)
        }
        .toolbarBackground(.visible, for: .windowToolbar)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    viewModel.chooseFolder()
                } label: {
                    Label("导入", systemImage: "folder.badge.plus")
                        .labelStyle(.titleAndIcon)
                }
                .help("选择 MP3 文件或音乐文件夹 (⌘O)")

                if viewModel.batchMode == .matching || viewModel.batchMode == .applying {
                    Button {
                        viewModel.togglePause()
                    } label: {
                        Label(
                            viewModel.isPaused ? "恢复" : "暂停",
                            systemImage: viewModel.isPaused ? "play.fill" : "pause.fill"
                        )
                        .labelStyle(.titleAndIcon)
                    }

                    Button(role: .destructive) {
                        viewModel.cancelCurrentBatch()
                    } label: {
                        Label("停止", systemImage: "stop.fill")
                            .labelStyle(.titleAndIcon)
                    }
                } else {
                    Button {
                        viewModel.startBatchMatch()
                    } label: {
                        Label("智能匹配", systemImage: "sparkles")
                            .labelStyle(.titleAndIcon)
                    }
                    .disabled(viewModel.tracks.isEmpty)
                    .help("多源并发搜索并匹配高清封面 (⌘R)")

                    Button {
                        viewModel.applyAllMatched()
                    } label: {
                        Label(
                            viewModel.matchedReadyCount > 0 ? "应用全部 (\(viewModel.matchedReadyCount))" : "应用全部",
                            systemImage: "checkmark.circle.fill"
                        )
                        .labelStyle(.titleAndIcon)
                    }
                    .disabled(viewModel.matchedReadyCount == 0)
                    .help("将所有已匹配封面写入 MP3 ID3 标签")
                }
            }

            ToolbarItem(placement: .automatic) {
                Button {
                    viewModel.showSettings = true
                } label: {
                    Label("设置", systemImage: "gearshape")
                }
                .help("偏好设置与数据源配置 (⌘,)")
            }
        }
        .sheet(isPresented: $viewModel.showSettings) {
            SettingsView(viewModel: viewModel)
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .overlay {
            if isDropTargeted {
                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(Color(hex: "#1DB954"), style: StrokeStyle(lineWidth: 3, dash: [8]))
                        .background(Color(hex: "#1DB954").opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    VStack(spacing: 8) {
                        Image(systemName: "arrow.down.doc.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(Color(hex: "#1DB954"))
                        Text("松开以导入 MP3 文件或文件夹")
                            .font(.headline)
                    }
                    .padding(20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
                .padding(12)
                .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Sidebar

    private var sidebarView: some View {
        List(selection: $viewModel.filter) {
            Section("音乐库") {
                ForEach(TrackFilter.allCases) { item in
                    HStack {
                        Label(item.rawValue, systemImage: item.symbol)
                            .lineLimit(1)
                        Spacer()
                        Text("\(viewModel.count(for: item))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                    .tag(item)
                }
            }

            Section("已启用封面源") {
                ForEach(CoverSource.allCases) { source in
                    let isEnabled = viewModel.config.enabledSources.contains(source)
                    Button {
                        viewModel.toggleSource(source)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: source.symbolName)
                                .foregroundStyle(isEnabled ? Color(hex: source.badgeHex) : .secondary)
                            Text(source.rawValue)
                                .foregroundStyle(isEnabled ? .primary : .secondary)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: isEnabled ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isEnabled ? Color(hex: "#1DB954") : .secondary)
                                .font(.caption)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            if let folder = viewModel.selectedFolderURL {
                Section("当前目录") {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(folder.lastPathComponent, systemImage: "folder.fill")
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Text(folder.path)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .listStyle(.sidebar)
    }

    // MARK: - Track List

    private var trackListView: some View {
        VStack(spacing: 0) {
            // Inline search bar scoped directly to the track list column
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("搜索曲名、歌手或文件名...", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(.callout)
                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if viewModel.tracks.isEmpty && viewModel.batchMode == .idle {
                emptyStateView
            } else {
                List(viewModel.filteredTracks, selection: $viewModel.selectedTrackID) { track in
                    TrackRowView(
                        track: track,
                        isSelected: track.id == viewModel.selectedTrackID
                    )
                    .tag(track.id)
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }

            // Bottom progress / status bar
            statusFooterBar
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(Color(hex: "#1DB954").opacity(0.14))
                    .frame(width: 84, height: 84)
                Image(systemName: "opticaldisc.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(Color(hex: "#1DB954"))
            }

            Text("拖入 MP3 文件或文件夹，或点击下方按钮开始")
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)

            Text("支持直接拖入单个/多个 MP3 或整个音乐文件夹。内置 Spotify、网易云音乐、QQ音乐、酷狗音乐、Apple Music 与 MusicBrainz 多源匹配。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)

            Button {
                viewModel.chooseFolder()
            } label: {
                Label("选择 MP3 文件或文件夹", systemImage: "folder.badge.plus")
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(hex: "#1DB954"))
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private var statusFooterBar: some View {
        VStack(spacing: 6) {
            if viewModel.batchMode != .idle {
                ProgressView(value: viewModel.batchMode == .scanning ? nil : viewModel.progress)
                    .progressViewStyle(.linear)
                    .tint(Color(hex: "#1DB954"))
            }

            HStack(spacing: 10) {
                if viewModel.batchMode != .idle {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "waveform")
                        .foregroundStyle(Color(hex: "#1DB954"))
                        .font(.caption)
                }

                Text(viewModel.statusBanner ?? "就绪 · 支持拖入 MP3 文件或文件夹")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer()

                if viewModel.batchMode == .matching || viewModel.batchMode == .applying {
                    Text("\(viewModel.completedCount) / \(viewModel.totalCount)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: - Inspector / Detail View

    @ViewBuilder
    private var inspectorView: some View {
        if let track = viewModel.selectedTrack {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    // Header
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(track.displayTitle)
                                .font(.title2.weight(.bold))
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("\(track.displayArtist) · \(track.displayAlbum)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(track.fileName)
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        StatusPill(status: track.status, onBlueSelection: false)
                            .fixedSize()
                    }

                    // Responsive Before vs After Artwork Comparison
                    HStack(spacing: 12) {
                        ArtworkComparisonCard(
                            title: "当前内嵌封面",
                            subtitle: track.metadata.embeddedCoverData == nil ? "无封面" : "原始 ID3",
                            imageData: track.metadata.embeddedCoverData
                        )

                        Image(systemName: "arrow.right.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Color(hex: "#1DB954"))
                            .fixedSize()

                        ArtworkComparisonCard(
                            title: "匹配高清封面",
                            subtitle: track.matchedCoverDimensions ?? (track.selectedCandidate?.source.rawValue ?? "未匹配"),
                            imageData: track.matchedCoverData
                        )
                    }
                    .frame(maxWidth: .infinity)

                    // Score & Match Metrics
                    if let candidate = track.selectedCandidate {
                        GroupBox {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) {
                                    Label(candidate.source.rawValue, systemImage: candidate.source.symbolName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Color(hex: candidate.source.badgeHex))
                                        .lineLimit(1)
                                    Spacer(minLength: 8)
                                    Text("综合置信度 \(Int(candidate.finalScore * 100))%")
                                        .font(.caption.monospacedDigit().weight(.medium))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color(hex: "#1DB954").opacity(0.16), in: Capsule())
                                        .fixedSize()
                                }

                                Divider()

                                VStack(alignment: .leading, spacing: 6) {
                                    MetadataKeyValueRow(label: "匹配曲名", value: candidate.title)
                                    MetadataKeyValueRow(label: "匹配歌手", value: candidate.artist)
                                    MetadataKeyValueRow(label: "所属专辑", value: candidate.album)
                                    MetadataKeyValueRow(label: "文本相似度", value: "\(Int(candidate.textScore * 100))%", isMonospaced: true)
                                    if let pHash = candidate.pHashSimilarity {
                                        MetadataKeyValueRow(
                                            label: "pHash 视觉相似",
                                            value: "\(Int(pHash * 100))%",
                                            isMonospaced: true,
                                            valueColor: Color(hex: "#1DB954")
                                        )
                                    }
                                }
                            }
                            .padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        Button {
                            viewModel.applySingleTrack(track.id)
                        } label: {
                            Label("将此封面写入 MP3 ID3 标签", systemImage: "square.and.arrow.down.fill")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: "#1DB954"))
                        .controlSize(.large)
                        .disabled(track.status == .applying)
                    }

                    // Alternative Candidates Switcher
                    if track.candidates.count > 1 {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("其他候选封面（点击切换）")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)

                            ForEach(track.candidates.prefix(5)) { cand in
                                let isSelected = cand.id == track.selectedCandidate?.id
                                Button {
                                    viewModel.selectCandidate(cand, for: track.id)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: cand.source.symbolName)
                                            .foregroundStyle(Color(hex: cand.source.badgeHex))
                                            .fixedSize()
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("\(cand.title) — \(cand.artist)")
                                                .font(.caption.weight(.medium))
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                            Text("\(cand.source.rawValue) · \(cand.album)")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                        Text("\(Int(cand.finalScore * 100))%")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .fixedSize()
                                        if isSelected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(Color(hex: "#1DB954"))
                                                .fixedSize()
                                        }
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8)
                                            .fill(isSelected ? Color(hex: "#1DB954").opacity(0.12) : Color.secondary.opacity(0.06))
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Version tags if detected
                    if !track.query.versions.isEmpty {
                        HStack(spacing: 6) {
                            Text("检测到版本标签:")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(Array(track.query.versions), id: \.self) { v in
                                Text(v.displayName)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(.orange.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView(
                "选择一首曲目查看封面对比",
                systemImage: "photo.on.rectangle.angled",
                description: Text("支持原始封面与高清匹配封面的实时对比、pHash 相似度分析及候选封面切换。")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Drop Handling (MP3 Files + Folders)

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }

        Task {
            var droppedURLs: [URL] = []
            for provider in fileProviders {
                if let url = await loadDroppedURL(from: provider) {
                    droppedURLs.append(url)
                }
            }
            guard !droppedURLs.isEmpty else { return }
            await MainActor.run {
                let isSingleFolderOnly = droppedURLs.count == 1 && {
                    var isDir: ObjCBool = false
                    return FileManager.default.fileExists(atPath: droppedURLs[0].path, isDirectory: &isDir) && isDir.boolValue
                }()
                // Dropping a single folder replaces the workspace; dropping MP3 files merges them into the list
                viewModel.importURLs(droppedURLs, replaceExisting: isSingleFolderOnly && viewModel.tracks.isEmpty)
            }
        }
        return true
    }

    private func loadDroppedURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

// MARK: - Subviews

private struct TrackRowView: View {
    let track: AudioTrack
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            // Side-by-side mini covers (Existing -> Matched)
            HStack(spacing: 4) {
                CoverThumbnailView(data: track.metadata.embeddedCoverData, size: 38, placeholderIcon: "music.note")
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(isSelected ? .white.opacity(0.75) : .secondary)
                CoverThumbnailView(data: track.matchedCoverData, size: 38, placeholderIcon: "sparkles")
            }
            .fixedSize()

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(track.displayTitle)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    ForEach(Array(track.query.versions), id: \.self) { v in
                        Text(v.displayName)
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                isSelected ? Color.white.opacity(0.22) : Color.orange.opacity(0.18),
                                in: Capsule()
                            )
                            .foregroundStyle(isSelected ? .white : .orange)
                            .fixedSize()
                    }
                }

                HStack(spacing: 5) {
                    Text(track.displayArtist)
                        .font(.caption)
                        .foregroundStyle(isSelected ? .white.opacity(0.85) : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let cand = track.selectedCandidate {
                        Text("·")
                            .foregroundStyle(isSelected ? .white.opacity(0.6) : .secondary)
                        Text(cand.source.rawValue)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                isSelected
                                    ? Color.white.opacity(0.20)
                                    : Color(hex: cand.source.badgeHex).opacity(0.14),
                                in: Capsule()
                            )
                            .foregroundStyle(isSelected ? .white : Color(hex: cand.source.badgeHex))
                            .fixedSize()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            StatusPill(status: track.status, onBlueSelection: isSelected)
                .fixedSize()
        }
        .padding(.vertical, 4)
    }
}

private struct MetadataKeyValueRow: View {
    let label: String
    let value: String
    var isMonospaced: Bool = false
    var valueColor: Color = .primary

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)

            Text(value.isEmpty ? "—" : value)
                .font(isMonospaced ? .caption.monospacedDigit() : .caption)
                .foregroundStyle(valueColor)
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct CoverThumbnailView: View {
    let data: Data?
    let size: CGFloat
    let placeholderIcon: String

    var body: some View {
        Group {
            if let data, let cgImg = CoverImageProcessor.makeThumbnail(from: data, maxPixelSize: Int(size * 2)) {
                Image(decorative: cgImg, scale: 2.0)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(.quaternary)
                    Image(systemName: placeholderIcon)
                        .font(.system(size: size * 0.36))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
        )
    }
}

private struct ArtworkComparisonCard: View {
    let title: String
    let subtitle: String
    let imageData: Data?

    var body: some View {
        VStack(spacing: 8) {
            Group {
                if let imageData, let cgImg = CoverImageProcessor.makeThumbnail(from: imageData, maxPixelSize: 320) {
                    Image(decorative: cgImg, scale: 2.0)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(.quaternary)
                        Image(systemName: "photo")
                            .font(.system(size: 32))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 132)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)

            VStack(spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct StatusPill: View {
    let status: TrackStatus
    let onBlueSelection: Bool

    var body: some View {
        HStack(spacing: 4) {
            if status == .searching || status == .applying {
                ProgressView().controlSize(.mini)
            } else {
                Circle()
                    .fill(onBlueSelection ? .white : color)
                    .frame(width: 6, height: 6)
            }
            Text(status.label)
                .font(.caption2.weight(.medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            onBlueSelection ? Color.white.opacity(0.22) : color.opacity(0.15),
            in: Capsule()
        )
        .foregroundStyle(onBlueSelection ? .white : color)
    }

    private var color: Color {
        switch status {
        case .idle: return .secondary
        case .searching, .applying: return .blue
        case .matched: return Color(hex: "#1DB954")
        case .needsReview: return .orange
        case .applied: return .mint
        case .failed: return .red
        }
    }
}

// MARK: - Color Hex Helper

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
