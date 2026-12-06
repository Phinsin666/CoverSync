import CoverSyncCore
import SwiftUI

struct SettingsView: View {
    @Bindable var viewModel: CoverSyncViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("CoverSync 偏好设置", systemImage: "slider.horizontal.3")
                    .font(.headline)
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding()
            .background(.ultraThinMaterial)

            Divider()

            Form {
                Section("数据源优先级（勾选启用）") {
                    ForEach(CoverSource.allCases) { source in
                        HStack {
                            Toggle(isOn: Binding(
                                get: { viewModel.config.enabledSources.contains(source) },
                                set: { _ in viewModel.toggleSource(source) }
                            )) {
                                HStack(spacing: 8) {
                                    Image(systemName: source.symbolName)
                                        .foregroundStyle(Color(hex: source.badgeHex))
                                    Text(source.rawValue)
                                    if source.requiresCredentials {
                                        Text("需 Client ID")
                                            .font(.caption2)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(.secondary.opacity(0.18), in: Capsule())
                                    }
                                }
                            }
                            Spacer()
                            if let order = viewModel.config.enabledSources.firstIndex(of: source) {
                                Text("#\(order + 1)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Spotify Web API 凭证（可选）") {
                    TextField("Client ID", text: $viewModel.config.spotifyClientID)
                        .textFieldStyle(.roundedBorder)
                    SecureField("Client Secret", text: $viewModel.config.spotifyClientSecret)
                        .textFieldStyle(.roundedBorder)
                    Text("未填写 Spotify 凭证时，将自动使用网易云音乐 / QQ音乐 / 酷狗 / Apple Music / MusicBrainz 等免鉴权高清源。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("视觉规范与匹配算法") {
                    Picker("最低接受分辨率", selection: $viewModel.config.minResolution) {
                        Text("300 × 300").tag(300)
                        Text("500 × 500 (推荐)").tag(500)
                        Text("640 × 640 (Spotify HD)").tag(640)
                        Text("800 × 800").tag(800)
                    }

                    Picker("输出目标尺寸 (1:1 JPEG)", selection: $viewModel.config.targetOutputSize) {
                        Text("640 × 640").tag(640)
                        Text("800 × 800").tag(800)
                        Text("1000 × 1000 (推荐)").tag(1000)
                        Text("1200 × 1200").tag(1200)
                    }

                    Toggle("自动裁剪纯色多余边框（Spotify 无边框规范）", isOn: $viewModel.config.autoTrimBorders)
                    Toggle("启用感知哈希 (pHash) 视觉模糊匹配回退", isOn: $viewModel.config.usePHashFallback)
                    Toggle("覆盖 MP3 中已存在的旧封面", isOn: $viewModel.config.overwriteExistingCover)
                }

                Section("并发性能") {
                    Stepper(
                        "后台并发任务数：\(viewModel.config.maxConcurrency)",
                        value: $viewModel.config.maxConcurrency,
                        in: 1...8
                    )
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 520, height: 560)
    }
}
