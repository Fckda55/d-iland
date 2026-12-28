import XCTest
import SwiftUI
import PDFKit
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
        XCTAssertTrue(AppModel(defaults: defaults).enabledModules.isSuperset(of: [.music, .ai]))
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

final class SwipeTests: XCTestCase {
    func testHorizontalSwipeFiresOnceAndVerticalChangesVolume() {
        var swipe = SwipeTracker()
        XCTAssertNil(swipe.move(right: -10, up: 1))
        XCTAssertNil(swipe.move(right: -20, up: 0))
        XCTAssertEqual(swipe.move(right: -30, up: 0), .next)
        XCTAssertNil(swipe.move(right: -80, up: 0))
        swipe.begin()
        _ = swipe.move(right: 10, up: 0)
        XCTAssertEqual(swipe.move(right: 60, up: 0), .previous)
        swipe.begin()
        XCTAssertNil(swipe.move(right: 0, up: 10))
        XCTAssertEqual(swipe.move(right: 5, up: 26), .volume(0.1))
    }
}

final class LyricsTests: XCTestCase {
    func testParsesTimestampsAndFindsTheCurrentLine() {
        let lines = LRC.parse("[ar:Band]\n[00:10.50]First\n[00:20.00][01:00.00]Chorus\n[00:30.00]")
        XCTAssertEqual(lines.map(\.time), [10.5, 20, 30, 60])
        XCTAssertEqual(lines[3].text, "Chorus")
        XCTAssertNil(LRC.index(at: 3, in: lines))
        XCTAssertEqual(LRC.index(at: 25, in: lines), 1)
    }

    func testReadsArtistFromUploadTitles() {
        let guesses = TrackGuess.candidates(title: "1oneam - need no one (prod. tdf)", artist: "love4you")
        XCTAssertEqual(guesses[0].artist, "1oneam")
        XCTAssertEqual(guesses[0].title, "need no one")
        let plain = TrackGuess.candidates(title: "Get Lucky [Official Video]", artist: "Daft Punk - Topic")
        XCTAssertEqual(plain.count, 1)
        XCTAssertEqual(plain[0].artist, "Daft Punk")
        XCTAssertEqual(plain[0].title, "Get Lucky")
    }
}

final class PrompterTests: XCTestCase {
    private let script = "Привет сегодня я покажу как сделал остров для ноутбука он понимает музыку и переводит видео на лету".split(separator: " ").map { VoiceMatcher.normalize(String($0)) }

    func testFollowsTheVoice() {
        XCTAssertEqual(VoiceMatcher.advance(script: script, from: 0, heard: ["Привет,", "сегодня"]), 2)
        XCTAssertEqual(VoiceMatcher.advance(script: script, from: 2, heard: ["сегодня", "я", "покажу,", "как"]), 5)
    }

    func testIgnoresSpeechOutsideTheScriptAndNeverGoesBack() {
        XCTAssertEqual(VoiceMatcher.advance(script: script, from: 5, heard: ["подождите", "секунду", "пожалуйста"]), 5)
        XCTAssertEqual(VoiceMatcher.advance(script: script, from: 8, heard: ["Привет", "сегодня"]), 8)
        // One short common word must not cause a jump across the text.
        XCTAssertEqual(VoiceMatcher.advance(script: script, from: 3, heard: ["и"]), 3)
    }

    func testRecoversAfterASkippedPart() {
        XCTAssertEqual(VoiceMatcher.advance(script: script, from: 2, heard: ["он", "понимает", "музыку"]), 12)
    }

    func testLayoutKeepsEveryWord() {
        let text = "Раз два три четыре пять шесть семь восемь девять десять\nНовый абзац"
        let layout = PrompterLayout(text: text, fontSize: 20, width: 200)
        XCTAssertGreaterThan(layout.lines.count, 2)
        XCTAssertEqual(layout.words.count, 12)
        XCTAssertEqual(layout.line(atWord: 0), 0)
        XCTAssertEqual(layout.line(atWord: 10), Double(layout.lines.count - 1))
    }

    func testLanguageOfTheScript() {
        XCTAssertEqual(Prompter.language(of: "Привет, это проверка"), "ru-RU")
        XCTAssertEqual(Prompter.language(of: "Привіт, це їжа"), "uk-UA")
        XCTAssertEqual(Prompter.language(of: "Hello there"), "en-US")
        XCTAssertEqual(Prompter.language(of: "Bună ziua, vă arăt"), "ro-RO")
    }
}

final class AgentLogTests: XCTestCase {
    private let call = #"{"type":"assistant","cwd":"/Users/a/site","entrypoint":"cli","message":{"stop_reason":"tool_use","content":[{"type":"tool_use","name":"Bash"}]}}"#
    private let answer = #"{"type":"assistant","cwd":"/Users/a/site","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"ok"}]}}"#
    private let prompt = #"{"type":"user","cwd":"/Users/a/site","message":{"content":"do it"}}"#

    func testClaudeStates() {
        XCTAssertEqual(AgentLog.claude([answer, prompt], idle: 2)?.state, .working)
        XCTAssertEqual(AgentLog.claude([prompt, call], idle: 2)?.state, .working)
        XCTAssertEqual(AgentLog.claude([prompt, call], idle: 60)?.state, .waiting)
        XCTAssertEqual(AgentLog.claude([prompt, answer, #"{"type":"system","subtype":"turn_duration"}"#], idle: 2)?.state, .done)
        XCTAssertEqual(AgentLog.claude([prompt], idle: 2)?.project, "site")
        XCTAssertNil(AgentLog.claude(["broken", "{}"], idle: 2))
    }

    func testCodexStates() {
        let line = { (kind: String) in #"{"type":"event_msg","payload":{"type":"\#(kind)"}}"# }
        XCTAssertEqual(AgentLog.codex([line("task_started"), line("token_count")], idle: 2), .working)
        XCTAssertEqual(AgentLog.codex([line("task_started"), line("task_complete")], idle: 2), .done)
        XCTAssertEqual(AgentLog.codex([line("function_call")], idle: 60), .waiting)
    }
}

final class FileToolsTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func picture(_ name: String, transparent: Bool = false) throws -> URL {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 900, pixelsHigh: 300, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        if !transparent { NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 900, height: 300).fill() }
        ("Invoice 1250" as NSString).draw(at: NSPoint(x: 60, y: 100), withAttributes: [.font: NSFont.systemFont(ofSize: 90), .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        let url = folder.appending(path: name)
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
        return url
    }

    func testResultsNeverOverwriteFiles() throws {
        let source = folder.appending(path: "photo.png")
        let first = FileTools.destination(for: source, suffix: "сжатое", ext: "jpg")
        XCTAssertEqual(first.lastPathComponent, "photo сжатое.jpg")
        try Data([1]).write(to: first)
        XCTAssertEqual(FileTools.destination(for: source, suffix: "сжатое", ext: "jpg").lastPathComponent, "photo сжатое 2.jpg")
    }

    func testPDFJoinsPicturesAndDocuments() throws {
        let one = try picture("one.png")
        let made = try FileTools.pdf(from: [one, one])
        XCTAssertEqual(PDFDocument(url: made)?.pageCount, 2)
        XCTAssertEqual(PDFDocument(url: try FileTools.pdf(from: [made, one]))?.pageCount, 3)
    }

    func testReadsTextEvenOnTransparentPictures() throws {
        XCTAssertTrue(try FileTools.text(in: picture("solid.png")).contains("1250"))
        XCTAssertTrue(try FileTools.text(in: picture("clear.png", transparent: true)).contains("1250"))
    }
}

@MainActor
final class NewFeatureModelTests: XCTestCase {
    private func freshDefaults() -> UserDefaults { UserDefaults(suiteName: "NotchStudioTests-\(UUID().uuidString)")! }

    func testUpdateAddsNewTabsOnceAndRespectsTheirRemoval() {
        let defaults = freshDefaults()
        defaults.set(["Музыка", "Громкость"], forKey: "modules")
        let updated = AppModel(defaults: defaults)
        XCTAssertEqual(updated.enabledModules, [.music, .hud, .shelf, .subtitles, .prompter, .agents])
        updated.toggle(.prompter)
        XCTAssertFalse(AppModel(defaults: defaults).enabledModules.contains(.prompter))
    }

    func testCompanionMoods() {
        func mood(playing: Bool = false, waiting: Bool = false, working: Bool = false, battery: Int = 80, charging: Bool = false, hour: Int = 14) -> CompanionMood {
            .current(playing: playing, waiting: waiting, working: working, battery: battery, charging: charging, hour: hour)
        }
        XCTAssertEqual(mood(), .calm)
        XCTAssertEqual(mood(playing: true, hour: 2), .dancing)
        XCTAssertEqual(mood(playing: true, waiting: true), .alert)
        XCTAssertEqual(mood(hour: 2), .sleeping)
        XCTAssertEqual(mood(battery: 10), .tired)
        XCTAssertEqual(mood(battery: 10, charging: true), .calm)
    }

    func testHistorySearchAndPersistence() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/history.json")
        let history = MusicHistory(file: file)
        func track(_ title: String) throws -> FavoriteTrack { FavoriteTrack(try XCTUnwrap(NowPlaying(state: ["title": title, "artist": "Band"])), source: "Safari", artwork: nil) }
        history.add(try track("Night Drive"))
        history.add(try track("Night Drive"))
        history.add(try track("Morning"))
        XCTAssertEqual(history.items.map(\.track.title), ["Morning", "Night Drive"])
        XCTAssertEqual(history.search("band drive").count, 1)
        history.save()
        XCTAssertEqual(MusicHistory(file: file).items.count, 2)
    }

    func testSubtitleTailCutsAtAWord() {
        XCTAssertEqual(Subtitles.tail("коротко", limit: 20), "коротко")
        XCTAssertEqual(Subtitles.tail("один два три четыре пять", limit: 12), "четыре пять")
    }

    func testBannersFitTheFixedWindow() {
        let air = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1470, height: 956), safeTop: 32, leftArea: 642, rightArea: 643)
        for banner in [IslandBanner.prompter, .subtitles("a"), .lyrics("a"), .hud(.volume(1)), .hud(.message(icon: "x", text: "a"))] {
            XCTAssertTrue(air.windowFrame(scale: 0.9).contains(air.bannerFrame(banner.size)), banner.kind)
            XCTAssertLessThanOrEqual(banner.size.width, IslandBanner.maxWidth)
        }
    }
}

final class SpeechLanguageTests: XCTestCase {
    func testModelIsChosenOnlyForLanguagesItReallyCovers() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("macOS 26") }
        let large = ["en_GB", "en_US", "de_DE"].map(Locale.init(identifier:))
        XCTAssertNil(SpeechFeed.match(Locale(identifier: "ru-RU"), in: large))
        XCTAssertEqual(SpeechFeed.match(Locale(identifier: "en-US"), in: large)?.identifier, "en_US")
        XCTAssertEqual(SpeechFeed.match(Locale(identifier: "de-AT"), in: large)?.identifier, "de_DE")
    }
}

final class WaveLineTests: XCTestCase {
    func testStaysInRangeAndRestsWhenStopped() {
        for bar in 0..<120 {
            let moving = WaveLine.height(bar: bar, played: true, near: 1, time: Double(bar) * 0.1, level: 1)
            XCTAssertTrue((0...1).contains(moving))
            XCTAssertEqual(WaveLine.height(bar: bar, played: true, near: 1, time: nil, level: 1),
                           WaveLine.height(bar: bar, played: true, near: 0, time: nil, level: nil))
        }
    }

    func testBarsNearPlayheadJumpHigherOnLoudSound() {
        XCTAssertGreaterThan(WaveLine.height(bar: 5, played: true, near: 1, time: 2, level: 1),
                             WaveLine.height(bar: 5, played: true, near: 0, time: 2, level: 1))
    }
}

final class SectionSwitchTests: XCTestCase {
    @MainActor func testSwitchingStopsAtTheEnds() {
        let model = AppModel(defaults: UserDefaults(suiteName: "switch-\(UUID().uuidString)")!)
        let modules = model.visibleModules
        model.activeModule = modules[0]
        model.switchModule(by: -1)
        XCTAssertEqual(model.activeModule, modules[0])
        model.switchModule(by: 1)
        XCTAssertEqual(model.activeModule, modules[1])
    }

    func testOnlyRealCommandsCountAsCloudWork() {
        let lines = ["2026-12-26 10:00:00 [info] [remote-tools-device] served start_process",
                     "2026-12-26 10:05:00 [info] [remote-tools-device] served get_device_info"]
        XCTAssertEqual(AgentLog.lastServed(lines), AgentLog.lastServed([lines[0]]))
        XCTAssertNotNil(AgentLog.lastServed(lines))
        XCTAssertNil(AgentLog.lastServed([lines[1]]))
    }
}

final class SitePlayerTests: XCTestCase {
    func testTitleCannotBreakOutOfTheScript() {
        let code = SitePlayer.javaScript(for: .soundCloud, control: .like, title: "a\"); alert(1); (\"", want: true)
        XCTAssertTrue(code.contains(#"a\"); alert(1); (\""#))
        XCTAssertFalse(code.contains("a\"); alert"))
    }

    func testLookingNeverAsksForAChange() {
        for control in [SitePlayer.Control.like, .shuffle, .repeatMode] {
            XCTAssertTrue(SitePlayer.javaScript(for: .spotify, control: control, title: "x", want: nil).hasSuffix("(\"x\",null)"))
        }
    }

    func testReadsWhatSafariAnswers() {
        XCTAssertEqual(SitePlayer.outcome(output: "done\n", error: ""), .done)
        XCTAssertEqual(SitePlayer.outcome(output: "one\n", error: ""), .one)
        XCTAssertEqual(SitePlayer.outcome(output: "", error: "You must enable 'Allow JavaScript from Apple Events' (8)"), .needsJavaScript)
        XCTAssertEqual(SitePlayer.outcome(output: "", error: "Not authorized to send Apple events to Safari. (-1743)"), .needsAutomation)
        XCTAssertEqual(SitePlayer.outcome(output: "missing value", error: ""), .failed)
    }

    func testMessagesNameWhatChanged() {
        XCTAssertEqual(SitePlayer.message(.done, control: .like, site: .soundCloud, want: true), "♥ Лайк поставлен в SoundCloud")
        XCTAssertEqual(SitePlayer.message(.one, control: .repeatMode, site: .soundCloud, want: true), "Повтор одного трека")
        XCTAssertEqual(SitePlayer.message(.off, control: .shuffle, site: .spotify, want: true), "Перемешивание выключено")
    }
}

@MainActor final class SleepPauseTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func song(playing: Bool) -> NowPlaying? {
        NowPlaying(state: ["title": "Песня", "playing": playing, "bundleIdentifier": "com.apple.Safari"])
    }

    private func model(playing: Bool) -> AppModel {
        let defaults = UserDefaults(suiteName: "SleepPauseTests")!
        defaults.removePersistentDomain(forName: "SleepPauseTests")
        let model = AppModel(defaults: defaults)
        model.show(song(playing: playing))
        return model
    }

    func testClosingTheLidPauses() {
        let model = model(playing: true)
        model.pauseForSleep()
        XCTAssertEqual(model.nowPlaying?.playing, false)
    }

    func testPageThatStartsItselfAfterWakingIsPaused() {
        let model = model(playing: false)
        model.pauseForSleep()
        model.stayQuietAfterWake(now: start)
        model.show(song(playing: true), at: start + 0.3)
        XCTAssertEqual(model.nowPlaying?.playing, false)
        model.show(song(playing: true), at: start + AppModel.quietAfterWake + 1)
        XCTAssertEqual(model.nowPlaying?.playing, true)
    }

    func testPlayPressedInTheIslandIsKept() {
        let model = model(playing: false)
        model.pauseForSleep()
        model.stayQuietAfterWake(now: start)
        model.media(.toggle)
        model.show(song(playing: true), at: start + 1)
        XCTAssertEqual(model.nowPlaying?.playing, true)
    }

    func testScreenWakingWithoutSleepChangesNothing() {
        let model = model(playing: true)
        model.screensWoke(now: start)
        model.show(song(playing: true), at: start + 1)
        XCTAssertEqual(model.nowPlaying?.playing, true)
    }

    func testCanBeSwitchedOff() {
        let model = model(playing: true)
        model.pauseOnSleep = false
        model.pauseForSleep()
        model.stayQuietAfterWake(now: start)
        XCTAssertEqual(model.nowPlaying?.playing, true)
    }
}
