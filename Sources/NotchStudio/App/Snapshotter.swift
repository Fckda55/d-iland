import AppKit
import SwiftUI

/// Shows the interface over a sample desktop and saves PNG files so CI can prove what the app draws: `NotchStudio --snapshot <dir>`.
@MainActor
enum Snapshotter {
    static func run(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let screen = NSScreen.main?.frame else { exit(1) }
        let model = AppModel.shared
        // A notch the size of the one in a 13-inch MacBook Air, centered on whatever display is available.
        let side = (screen.width - 185) / 2
        let geometry = NotchGeometry(screenFrame: screen, safeTop: 32, leftArea: side, rightArea: side)
        model.batteryPercent = 80
        model.clipboardItems = ["Пример текста", "https://example.com"]
        model.loadWeather()
        model.show(NowPlaying(state: ["title": "Пример песни", "artist": "Исполнитель", "playing": true, "bundleIdentifier": "com.apple.Safari",
                                      "durationMicros": 215_000_000, "elapsedTimeMicros": 80_000_000, "artworkData": sampleArtwork()]))
        window(LinearGradient(colors: [.orange, .pink, .indigo, .teal], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(Text("Desktop background").font(.system(size: 60, weight: .bold)).foregroundStyle(.white)), frame: screen)
        let island = window(IslandRootView(geometry: geometry).environmentObject(model), frame: geometry.windowFrame())
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            await save(island, directory, "compact")
            model.isExpanded = true
            model.activeModule = .music
            model.toggleFavorite()
            model.libraryTab = .favorites
            model.musicPage = .library
            await save(island, directory, "expanded-favorites")
            model.musicPage = .cover
            await save(island, directory, "expanded-cover")
            model.musicPage = .player
            await save(island, directory, "expanded-player-after-cover")
            model.shelf = [URL(fileURLWithPath: "/System/Applications/Music.app"), URL(fileURLWithPath: "/System/Applications/Notes.app")]
            model.activeModule = .shelf
            await save(island, directory, "expanded-shelf")
            Lyrics.shared.loadSample()
            Subtitles.shared.loadSample()
            AgentMonitor.shared.loadSample()
            model.activeModule = .music
            model.musicPage = .lyrics
            await save(island, directory, "expanded-lyrics")
            for (module, name) in [(IslandModule.subtitles, "subtitles"), (.prompter, "prompter"), (.agents, "agents"), (.characters, "characters")] {
                model.activeModule = module
                await save(island, directory, "expanded-\(name)")
            }
            model.isExpanded = false
            await save(island, directory, "banner-subtitles")
            Subtitles.shared.stop()
            AgentMonitor.shared.apply([])
            await save(island, directory, "banner-lyrics")
            model.flash(.volume(0.6), for: 4)
            await save(island, directory, "banner-volume")
            Prompter.shared.loadSample()
            await save(island, directory, "banner-prompter")
            Prompter.shared.stop()
            model.isExpanded = true
            for (module, name) in [(IslandModule.music, "music"), (.weather, "weather"), (.notes, "notes"), (.clipboard, "clipboard")] {
                model.activeModule = module
                await save(island, directory, "expanded-\(name)")
            }
            island.close()
            let settings = window(SettingsRootView().environmentObject(model), frame: CGRect(x: screen.midX - 410, y: screen.midY - 310, width: 820, height: 620))
            await save(settings, directory, "settings")
            exit(0)
        }
    }

    @discardableResult
    private static func window<V: View>(_ view: V, frame: CGRect) -> NSWindow {
        let panel = IslandPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.orderFrontRegardless()
        return panel
    }

    private static func save(_ window: NSWindow, _ directory: URL, _ name: String) async {
        try? await Task.sleep(nanoseconds: 1_100_000_000)
        // The view's own drawing has no glass; the screen capture shows the composited result.
        if let host = window.contentView, let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(name).png"))
        }
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", directory.appendingPathComponent("screen-\(name).png").path]
        try? capture.run()
        try? await Task.sleep(nanoseconds: 900_000_000)
    }

    private static func sampleArtwork() -> String {
        let image = NSImage(size: NSSize(width: 200, height: 200), flipped: false) { rect in
            NSGradient(colors: [.systemPurple, .systemOrange])?.draw(in: rect, angle: 45)
            return true
        }
        return image.tiffRepresentation?.base64EncodedString() ?? ""
    }
}
