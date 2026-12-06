import AppKit
import SwiftUI

@main
struct CoverSyncApp: App {
    @State private var viewModel = CoverSyncViewModel()

    var body: some Scene {
        WindowGroup("CoverSync") {
            ContentView(viewModel: viewModel)
                .frame(minWidth: 1040, minHeight: 640)
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    if let icon = Self.loadAppIcon() {
                        NSApp.applicationIconImage = icon
                    }
                    NSApp.activate(ignoringOtherApps: true)
                }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("导入 MP3 或文件夹...") {
                    viewModel.chooseFolder()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("开始智能匹配") {
                    viewModel.startBatchMatch()
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(viewModel.tracks.isEmpty)
            }
        }

        Settings {
            SettingsView(viewModel: viewModel)
        }
    }

    private static func loadAppIcon() -> NSImage? {
        if let icnsURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let img = NSImage(contentsOf: icnsURL) {
            return img
        }
        // Fallback when launched via `swift run` during local development
        let devPath = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/AppIcon.icns")
        if let img = NSImage(contentsOf: devPath) {
            return img
        }
        return nil
    }
}
