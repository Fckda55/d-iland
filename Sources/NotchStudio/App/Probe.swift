import AppKit
import SwiftUI

enum Probe {
    static let flags = Set((ProcessInfo.processInfo.environment["PROBE"] ?? "").split(separator: ",").map(String.init))
    static func on(_ f: String) -> Bool { flags.contains(f) }

    @MainActor static func run() {
        let model = AppModel.shared
        let screen = NSScreen.main!.frame
        let side = (screen.width - 185) / 2
        let geometry = NotchGeometry(screenFrame: screen, safeTop: 32, leftArea: side, rightArea: side)
        model.shelf = on("empty") ? [] : [URL(fileURLWithPath: "/System/Applications/Music.app"), URL(fileURLWithPath: "/System/Applications/Notes.app")]
        model.musicPage = .player
        if on("bare") {
            _ = Snapshotter.window(ShelfView().environmentObject(model).frame(width: 300, height: 140), frame: CGRect(x: 100, y: 100, width: 300, height: 140))
        } else {
            model.activeModule = .music
            if !on("nomusic") { model.show(NowPlaying(state: ["title": "Song", "artist": "Band", "playing": true, "durationMicros": 215_000_000])) }
            _ = Snapshotter.window(IslandRootView(geometry: geometry).environmentObject(model), frame: geometry.windowFrame())
        }
        var beat = Date(); let lock = NSLock()
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in lock.lock(); beat = Date(); lock.unlock() }
        Thread.detachNewThread {
            let start = Date()
            while true {
                Thread.sleep(forTimeInterval: 0.5)
                lock.lock(); let gap = Date().timeIntervalSince(beat); lock.unlock()
                if gap > 6 { print("RESULT \(flags.sorted()) HANG"); fflush(stdout); _exit(3) }
                if Date().timeIntervalSince(start) > 9 { print("RESULT \(flags.sorted()) ok"); fflush(stdout); _exit(0) }
            }
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            model.isExpanded = true
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            model.activeModule = on("weather") ? .weather : .shelf
        }
    }
}
