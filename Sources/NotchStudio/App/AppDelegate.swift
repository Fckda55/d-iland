import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var islandController: IslandWindowController?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--snapshot"), arguments.count > index + 1 {
            Snapshotter.run(directory: URL(fileURLWithPath: arguments[index + 1]))
            return
        }
        if let index = arguments.firstIndex(of: "--check"), arguments.count > index + 1 {
            SelfCheck.run(Array(arguments[(index + 1)...]))
            return
        }
        AppModel.shared.startMonitoring()
        islandController = IslandWindowController()
        islandController?.show()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Notch Studio")
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Показать / скрыть панель", action: #selector(toggleIsland), keyEquivalent: "i"))
        menu.addItem(NSMenuItem(title: "Живой перевод: включить / выключить", action: #selector(toggleSubtitles), keyEquivalent: "t"))
        menu.addItem(NSMenuItem(title: "Суфлёр", action: #selector(openPrompter), keyEquivalent: "p"))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Открыть настройки Notch Studio", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Перезагрузить остров", action: #selector(reloadIsland), keyEquivalent: "r"))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Завершить Notch Studio", action: #selector(quit), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
        item.menu = menu
        statusItem = item
    }

    func applicationWillTerminate(_ notification: Notification) { AppModel.shared.saveNotes(); AppModel.shared.stopMusic() }

    @objc private func toggleIsland() {
        let model = AppModel.shared
        model.openedManually = !model.isExpanded
        model.isExpanded.toggle()
    }
    @objc private func toggleSubtitles() { Subtitles.shared.toggle() }
    @objc private func openPrompter() { AppModel.shared.open(.prompter) }
    @objc private func openSettings() { SettingsWindow.show() }
    @objc private func reloadIsland() { islandController?.show() }
    @objc private func quit() { NSApp.terminate(nil) }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        SettingsWindow.show()
        return false
    }
}

/// The private `showSettingsWindow:` selector no longer works on macOS 14+, so the window is owned here.
@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsRootView().environmentObject(AppModel.shared)))
            w.title = "Notch Studio"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        AppModel.shared.isExpanded = false
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
