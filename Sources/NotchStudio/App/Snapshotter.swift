import AppKit
import SwiftUI

/// Renders the interface to PNG files so CI can show what the app draws: `NotchStudio --snapshot <dir>`.
@MainActor
enum Snapshotter {
    static func run(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let model = AppModel.shared
        // MacBook Air 13" default scaled resolution with a camera housing.
        let geometry = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1470, height: 956), safeTop: 32, leftArea: 642, rightArea: 643)
        model.batteryPercent = 80
        model.loadWeather()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            let island = IslandRootView(geometry: geometry).environmentObject(model)
            model.isExpanded = false
            await render(island, size: geometry.compactSize, to: directory.appendingPathComponent("compact.png"))
            model.isExpanded = true
            for (module, name) in [(IslandModule.music, "music"), (.weather, "weather"), (.notes, "notes"), (.clipboard, "clipboard"), (.characters, "characters"), (.connectivity, "connectivity")] {
                model.activeModule = module
                await render(island, size: geometry.expandedSize, to: directory.appendingPathComponent("expanded-\(name).png"))
            }
            await render(SettingsRootView().environmentObject(model), size: CGSize(width: 820, height: 620), to: directory.appendingPathComponent("settings.png"))
            exit(0)
        }
    }

    private static func render<V: View>(_ view: V, size: CGSize, to url: URL) async {
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        try? await Task.sleep(nanoseconds: 800_000_000)
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
        window.close()
    }
}
