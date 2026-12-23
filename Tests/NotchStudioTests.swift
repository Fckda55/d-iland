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

    func testScreenWithoutNotch() {
        let external = NotchGeometry(screenFrame: CGRect(x: 1470, y: 0, width: 1920, height: 1080), safeTop: 0, leftArea: nil, rightArea: nil)
        XCTAssertFalse(external.hasNotch)
        XCTAssertEqual(external.frame(expanded: false).midX, 1470 + 960)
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
