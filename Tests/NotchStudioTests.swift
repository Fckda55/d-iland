import XCTest
import SwiftUI
@testable import NotchStudio

final class NotchGeometryTests: XCTestCase {
    private let air = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1470, height: 956), safeTop: 32, leftArea: 642, rightArea: 643)

    func testCompactIslandExtendsBeyondTheCameraHousing() {
        XCTAssertTrue(air.hasNotch)
        XCTAssertEqual(air.notchWidth, 185)
        XCTAssertEqual(air.frame(expanded: false).width, 185 + 2 * NotchGeometry.wingWidth)
        XCTAssertEqual(air.frame(expanded: false).maxY, 956)
        XCTAssertEqual(air.frame(expanded: true).maxY, 956)
    }

    func testPointerAtTopEdgeCountsAsHover() {
        XCTAssertTrue(air.isHovering(CGPoint(x: 735, y: 956), expanded: false))
        XCTAssertFalse(air.isHovering(CGPoint(x: 735, y: 700), expanded: false))
        XCTAssertTrue(air.isHovering(CGPoint(x: 735, y: 700), expanded: true))
    }

    func testEveryModuleFitsInsideTheFixedWindow() {
        for module in IslandModule.allCases {
            XCTAssertTrue(air.windowFrame().contains(air.frame(expanded: true, bodyHeight: module.bodyHeight)), module.rawValue)
        }
    }

    func testScreenWithoutNotch() {
        let external = NotchGeometry(screenFrame: CGRect(x: 1470, y: 0, width: 1920, height: 1080), safeTop: 0, leftArea: nil, rightArea: nil)
        XCTAssertFalse(external.hasNotch)
        XCTAssertEqual(external.frame(expanded: false).midX, 1470 + 960)
    }
}

final class NowPlayingTests: XCTestCase {
    func testBrowserPlayersGetPlainPlayAndPause() throws {
        let safari = try XCTUnwrap(NowPlaying(state: ["title": "Track", "playing": true, "bundleIdentifier": "com.apple.WebKit.GPU",
            "supportedCommands": [["id": 0, "enabled": true], ["id": 1, "enabled": true], ["id": 17, "enabled": true], ["id": 106, "enabled": false]]]))
        XCTAssertEqual(safari.commands, [0, 1, 17])
        XCTAssertEqual(MediaCommand.toggle(for: safari), MediaCommand.pause)
        var paused = safari; paused.playing = false
        XCTAssertEqual(MediaCommand.toggle(for: paused), MediaCommand.play)
        let music = try XCTUnwrap(NowPlaying(state: ["title": "Track", "playing": true, "bundleIdentifier": "com.apple.Music",
            "supportedCommands": [["id": 2], ["id": 4]]]))
        XCTAssertEqual(MediaCommand.toggle(for: music), MediaCommand.togglePlayPause)
    }

    func testStreamDiffsAreMerged() throws {
        var state: [String: Any] = [:]
        let full = #"{"type":"data","diff":false,"payload":{"title":"Song","artist":"Band","playing":true,"bundleIdentifier":"com.apple.WebKit.GPU","parentApplicationBundleIdentifier":"com.apple.Safari","durationMicros":200000000,"elapsedTimeMicros":10000000,"timestampEpochMicros":1000000000,"playbackRate":1,"artworkData":"aGk="}}"#
        XCTAssertTrue(NowPlaying.apply(line: Data(full.utf8), to: &state))
        var item = try XCTUnwrap(NowPlaying(state: state))
        XCTAssertEqual(item.bundleID, "com.apple.Safari")
        XCTAssertEqual(item.artwork, Data("hi".utf8))
        XCTAssertEqual(item.position(at: Date(timeIntervalSince1970: 1005)), 15, accuracy: 0.001)
        XCTAssertEqual(item.position(at: Date(timeIntervalSince1970: 9999)), 200, accuracy: 0.001)

        XCTAssertTrue(NowPlaying.apply(line: Data(#"{"type":"data","diff":true,"payload":{"playing":false,"artworkData":null}}"#.utf8), to: &state))
        item = try XCTUnwrap(NowPlaying(state: state))
        XCTAssertEqual(item.title, "Song")
        XCTAssertFalse(item.playing)
        XCTAssertNil(item.artwork)

        XCTAssertTrue(NowPlaying.apply(line: Data(#"{"type":"data","diff":false,"payload":{}}"#.utf8), to: &state))
        XCTAssertNil(NowPlaying(state: state))
        XCTAssertFalse(NowPlaying.apply(line: Data("noise".utf8), to: &state))
    }
}

@MainActor
final class AppModelTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let name = "NotchStudioTests-\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    func testSettingsAndNotesSurviveRestart() {
        let defaults = freshDefaults()
        let first = AppModel(defaults: defaults)
        first.notes = "заметка"; first.character = "Fox"; first.hoverEnabled = false
        first.accent = Color(hex: "FF8800")!
        first.toggle(.music)
        let second = AppModel(defaults: defaults)
        XCTAssertEqual(second.notes, "заметка")
        XCTAssertEqual(second.character, "Fox")
        XCTAssertFalse(second.hoverEnabled)
        XCTAssertEqual(second.accent.hexString, "FF8800")
        XCTAssertFalse(second.visibleModules.contains(.music))
        XCTAssertNotEqual(second.activeModule, .music)
    }

    func testCustomisationSurvivesRestartAndResets() {
        let defaults = freshDefaults()
        let first = AppModel(defaults: defaults)
        first.motionStyle = .bouncy; first.glassStyle = .solid; first.cornerRadius = 20; first.rightWing = .clock
        first.aiProvider = .claude; first.notes = "keep"
        first.move(.weather, by: -1)
        let second = AppModel(defaults: defaults)
        XCTAssertEqual(second.motionStyle, .bouncy)
        XCTAssertEqual(second.glassStyle, .solid)
        XCTAssertEqual(second.cornerRadius, 20)
        XCTAssertEqual(second.rightWing, .clock)
        XCTAssertEqual(second.aiProvider, .claude)
        XCTAssertEqual(Array(second.moduleOrder.prefix(2)), [.weather, .music])
        XCTAssertEqual(Array(second.visibleModules.prefix(2)), [.weather, .music])
        second.resetSettings()
        let third = AppModel(defaults: defaults)
        XCTAssertEqual(third.motionStyle, .mac)
        XCTAssertEqual(third.moduleOrder, IslandModule.allCases)
        XCTAssertEqual(third.notes, "keep")
    }

    func testShelfKeepsOnlyExistingFilesAndNewTrackIsAnnounced() {
        let defaults = freshDefaults()
        let model = AppModel(defaults: defaults)
        let real = URL(fileURLWithPath: "/usr/bin/perl")
        model.addToShelf([real, real, URL(fileURLWithPath: "/no/such/file"), URL(string: "https://example.com")!])
        XCTAssertEqual(model.activeModule, .shelf)
        XCTAssertEqual(AppModel(defaults: defaults).shelf, [real])
        model.isExpanded = false
        model.show(NowPlaying(state: ["title": "A", "playing": true]))
        XCTAssertTrue(model.announcing)
        model.activeModule = .music
        model.musicPage = .cover
        XCTAssertLessThanOrEqual(model.openBodyHeight, NotchGeometry.maxBodyHeight)
        model.activeModule = .weather
        XCTAssertEqual(model.musicPage, .player)
    }

    func testFavoritesToggleAndSurviveRestart() throws {
        let defaults = freshDefaults()
        let model = AppModel(defaults: defaults)
        model.show(NowPlaying(state: ["title": "need no one", "artist": "love4you", "playing": true, "bundleIdentifier": "com.apple.Safari"]))
        XCTAssertFalse(model.isFavorite)
        model.toggleFavorite()
        XCTAssertTrue(model.isFavorite)
        let again = AppModel(defaults: defaults)
        let saved = try XCTUnwrap(again.favorites.first)
        XCTAssertEqual(saved.title, "need no one")
        XCTAssertEqual(saved.searchURL("https://soundcloud.com/search")?.absoluteString, "https://soundcloud.com/search?q=love4you%20need%20no%20one")
        model.toggleFavorite()
        XCTAssertTrue(model.favorites.isEmpty)
    }

    func testOldAIModuleNameStillEnablesTheTab() {
        let defaults = freshDefaults()
        defaults.set(["Музыка", "AI: Gemini / DeepSeek"], forKey: "modules")
        XCTAssertEqual(AppModel(defaults: defaults).enabledModules, [.music, .ai])
    }

    func testClipboardHistorySkipsConcealedItemsAndDuplicates() {
        let model = AppModel(defaults: freshDefaults())
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func put(_ text: String, concealed: Bool = false) {
            board.clearContents()
            board.setString(text, forType: .string)
            if concealed { board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) }
            model.captureClipboard(from: board)
        }
        put("one"); put("two"); put("password", concealed: true); put("one")
        XCTAssertEqual(model.clipboardItems, ["one", "two"])
    }

    func testClipboardHistoryIsLimited() {
        let model = AppModel(defaults: freshDefaults())
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        for i in 0..<40 { board.clearContents(); board.setString("\(i)", forType: .string); model.captureClipboard(from: board) }
        XCTAssertEqual(model.clipboardItems.count, 30)
        XCTAssertEqual(model.clipboardItems.first, "39")
    }

    func testWeatherDecoding() throws {
        let json = #"{"current":{"temperature_2m":3.4,"relative_humidity_2m":80,"pressure_msl":1018.2,"wind_speed_10m":11,"wind_direction_10m":200},"daily":{"sunrise":["2026-12-22T07:50"],"sunset":["2026-12-22T16:27"],"uv_index_max":[1.2]}}"#
        let weather = try WeatherSnapshot(data: Data(json.utf8))
        XCTAssertEqual(weather.temp, 3.4)
        XCTAssertEqual(weather.sunset, "2026-12-22T16:27")
    }

    func testTwentyFiveCompanions() {
        XCTAssertEqual(Set(Companion.all).count, 25)
        XCTAssertEqual(Companion.emoji("Octopus"), "🐙")
    }

    func testModuleIconsExist() {
        for module in IslandModule.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: module.icon, accessibilityDescription: nil), module.icon)
        }
    }

    func testPanelAcceptsKeyboardAndStaysAtScreenTop() {
        let panel = IslandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        XCTAssertTrue(panel.canBecomeKey)
        let frame = NSRect(x: 0, y: 5000, width: 100, height: 40)
        XCTAssertEqual(panel.constrainFrameRect(frame, to: NSScreen.main), frame)
    }
}
