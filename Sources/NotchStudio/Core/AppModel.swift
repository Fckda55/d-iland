import os
import AppKit
import SwiftUI
import CoreWLAN
import IOKit.ps
import UserNotifications

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    private let defaults: UserDefaults

    // MARK: Settings (saved)
    @Published var accent: Color { didSet { defaults.set(accent.hexString, forKey: "accent") } }
    @Published var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: "appearance"); applyAppearance() } }
    @Published var enabledModules: Set<IslandModule> {
        didSet {
            defaults.set(enabledModules.map(\.rawValue), forKey: "modules")
            if !enabledModules.contains(activeModule), let first = visibleModules.first { activeModule = first }
        }
    }
    @Published var moduleOrder: [IslandModule] { didSet { defaults.set(moduleOrder.map(\.rawValue), forKey: "moduleOrder") } }
    @Published var hoverEnabled: Bool { didSet { defaults.set(hoverEnabled, forKey: "hover") } }
    @Published var reduceMotion: Bool { didSet { defaults.set(reduceMotion, forKey: "reduceMotion") } }
    @Published var islandScale: Double { didSet { defaults.set(islandScale, forKey: "islandScale") } }
    @Published var animationDuration: Double { didSet { defaults.set(animationDuration, forKey: "animationDuration") } }
    @Published var openDelay: Double { didSet { defaults.set(openDelay, forKey: "openDelay") } }
    @Published var closeDelay: Double { didSet { defaults.set(closeDelay, forKey: "closeDelay") } }
    @Published var motionStyle: MotionStyle { didSet { defaults.set(motionStyle.rawValue, forKey: "motionStyle") } }
    @Published var glassStyle: GlassStyle { didSet { defaults.set(glassStyle.rawValue, forKey: "glassStyle") } }
    @Published var glassTint: Double { didSet { defaults.set(glassTint, forKey: "glassTint") } }
    @Published var cornerRadius: Double { didSet { defaults.set(cornerRadius, forKey: "cornerRadius") } }
    @Published var showShadow: Bool { didSet { defaults.set(showShadow, forKey: "shadow") } }
    @Published var artworkGlow: Bool { didSet { defaults.set(artworkGlow, forKey: "artworkGlow") } }
    @Published var haptics: Bool { didSet { defaults.set(haptics, forKey: "haptics") } }
    @Published var leftWing: LeftWing { didSet { defaults.set(leftWing.rawValue, forKey: "leftWing") } }
    @Published var rightWing: RightWing { didSet { defaults.set(rightWing.rawValue, forKey: "rightWing") } }
    @Published var rememberTab: Bool { didSet { defaults.set(rememberTab, forKey: "rememberTab") } }
    @Published var showInFullScreen: Bool { didSet { defaults.set(showInFullScreen, forKey: "fullScreen") } }
    @Published var character: String { didSet { defaults.set(character, forKey: "character") } }
    @Published var aiProvider: AIProvider { didSet { defaults.set(aiProvider.rawValue, forKey: "aiProvider") } }
    @Published var notes: String { didSet { saveNotes() } }
    @Published private(set) var favorites: [FavoriteTrack] {
        didSet { defaults.set(try? JSONEncoder().encode(favorites), forKey: "favorites") }
    }
    @Published var musicPage: MusicPage = .player
    @Published var libraryTab = LibraryTab.favorites
    /// A new track briefly shows its name under the closed island.
    @Published private(set) var announcing = false
    @Published var announceTracks: Bool { didSet { defaults.set(announceTracks, forKey: "announceTracks") } }
    @Published var lyricsEnabled: Bool { didSet { defaults.set(lyricsEnabled, forKey: "lyrics"); syncMusicExtras() } }
    @Published var lyricsUnderNotch: Bool { didSet { defaults.set(lyricsUnderNotch, forKey: "lyricsUnderNotch") } }
    @Published var historyEnabled: Bool { didSet { defaults.set(historyEnabled, forKey: "history") } }
    @Published var reactToSound: Bool { didSet { defaults.set(reactToSound, forKey: "reactToSound"); syncMusicExtras() } }
    @Published var gesturesEnabled: Bool { didSet { defaults.set(gesturesEnabled, forKey: "gestures") } }
    /// Lets the heart, shuffle and repeat press the buttons of the site playing in Safari.
    @Published var siteControls: Bool { didSet { defaults.set(siteControls, forKey: "siteControls") } }
    /// What happened to the last press on the site, shown under the artist for a few seconds.
    @Published var siteNote: String?
    private var siteNoteTask: Task<Void, Never>?
    @Published var shuffleOn = false
    @Published var repeatMode = RepeatMode.off
    /// Keeps the Mac quiet when the lid is closed and opened again.
    @Published var pauseOnSleep: Bool { didSet { defaults.set(pauseOnSleep, forKey: "pauseOnSleep") } }
    private var slept = false
    /// Right after waking, a player that starts by itself is paused until this moment.
    private var quietUntil = Date.distantPast
    static let quietAfterWake: TimeInterval = 8
    private static let sleepLog = Logger(subsystem: "com.notchstudio.app", category: "sleep")
    @Published var agentAlerts: Bool { didSet { defaults.set(agentAlerts, forKey: "agentAlerts") } }
    @Published var shelf: [URL] { didSet { defaults.set(shelf.map(\.path), forKey: "shelf") } }
    private var announcement: Task<Void, Never>?
    @Published var activeModule: IslandModule {
        didSet {
            defaults.set(activeModule.rawValue, forKey: "activeModule")
            if activeModule != oldValue { musicPage = .player }
        }
    }

    // MARK: Live state
    @Published var isExpanded = false
    /// The pointer rests on the closed island; it swells slightly before opening.
    @Published var isHovering = false
    @Published var batteryPercent = 0
    @Published var isCharging = false
    @Published var clipboardItems: [String] = []
    @Published var weather: WeatherSnapshot?
    @Published var weatherFailed = false
    @Published var timerSeconds = 0
    @Published var timerRunning = false
    @Published private(set) var nowPlaying: NowPlaying? { didSet { syncMusicExtras() } }
    /// A short message or volume bar shown under the closed island.
    @Published private(set) var hud: IslandHUD?
    @Published var settingsSection: SettingsSection? = .general
    private var hudTask: Task<Void, Never>?
    private var historyTask: Task<Void, Never>?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var musicSource = ""
    @Published var systemVolume = 50.0
    @Published var wifiName = "Проверка…"
    /// Opened from the menu or settings: stay open until the pointer has visited the island.
    var openedManually = false

    static let defaultModules: Set<IslandModule> = [.music, .weather, .shelf, .clipboard, .notes, .ai, .subtitles, .prompter, .agents]
    static let defaultAccent = Color(red: 0.28, green: 0.72, blue: 1)
    private var adapter: MediaAdapter?
    private var countdown: Timer?
    private var pollers: [Timer] = []
    private var pasteboardChange = 0

    /// Height of the open island for the current tab.
    var openBodyHeight: CGFloat {
        guard activeModule == .music else { return activeModule.bodyHeight }
        switch musicPage { case .player: return activeModule.bodyHeight; case .library: return 300; case .cover, .lyrics: return 322 }
    }

    func addToShelf(_ urls: [URL]) {
        var updated = shelf
        for url in urls where url.isFileURL && !updated.contains(url) { updated.append(url) }
        shelf = updated
        revealShelf()
    }

    func open(_ module: IslandModule) {
        enabledModules.insert(module)
        activeModule = module
        openedManually = true
        isExpanded = true
    }

    func revealShelf() {
        enabledModules.insert(.shelf)
        activeModule = .shelf
        isExpanded = true
    }

    /// Brings the app or browser that is playing to the front.
    func openPlayer() {
        guard let id = nowPlaying?.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func announce() {
        announcement?.cancel()
        announcing = true
        announcement = Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if !Task.isCancelled { announcing = false }
        }
    }

    var isFavorite: Bool { nowPlaying.map { item in favorites.contains { $0.matches(item) } } ?? false }

    /// Saves the current track to the island's own playlist, or removes it.
    /// The like is also set on the SoundCloud or Spotify tab in Safari, or in players that support it (such as Apple Music).
    func toggleFavorite() {
        guard let item = nowPlaying else { return }
        if let index = favorites.firstIndex(where: { $0.matches(item) }) {
            favorites.remove(at: index)
            likeOnSite(item, want: false)
            return
        }
        favorites.insert(FavoriteTrack(item, source: musicSource, artwork: artwork), at: 0)
        if item.commands.contains(MediaCommand.like) { adapter?.send(MediaCommand.like) }
        likeOnSite(item, want: true)
    }

    /// Safari is only scripted while the app runs for real, so tests never touch a browser.
    private func playsInSafari(_ item: NowPlaying) -> Bool { siteControls && !pollers.isEmpty && item.bundleID.contains("Safari") }

    private func likeOnSite(_ item: NowPlaying, want: Bool) {
        guard playsInSafari(item) else { return }
        press(.like, title: item.title, want: want)
    }

    private func press(_ control: SitePlayer.Control, title: String, want: Bool) {
        Task {
            let answer = await SitePlayer.run(control, title: title, want: want)
            if answer.outcome.settled { defaults.set(true, forKey: "siteConnected") }
            apply(answer.outcome, to: control)
            note(SitePlayer.message(answer.outcome, control: control, site: answer.site, want: want))
        }
    }

    private func apply(_ outcome: SitePlayer.Outcome, to control: SitePlayer.Control) {
        switch control {
        case .shuffle: if outcome == .on || outcome == .off { shuffleOn = outcome == .on }
        case .repeatMode: if let mode = RepeatMode(rawValue: outcome.rawValue) { repeatMode = mode }
        case .like: break
        }
    }

    func toggleShuffle() {
        guard let item = nowPlaying else { return }
        if playsInSafari(item) { press(.shuffle, title: item.title, want: true); return }
        shuffleOn.toggle()
        adapter?.setShuffle(shuffleOn)
    }

    /// Off, whole queue, one track, and round again.
    func cycleRepeat() {
        guard let item = nowPlaying else { return }
        if playsInSafari(item) { press(.repeatMode, title: item.title, want: true); return }
        repeatMode = repeatMode == .off ? .all : repeatMode == .all ? .one : .off
        adapter?.setRepeat(repeatMode)
    }

    /// Reads how the site's buttons stand. Only after one press has worked, so opening the island never asks for permissions.
    func refreshSiteControls() {
        guard let item = nowPlaying, playsInSafari(item), defaults.bool(forKey: "siteConnected") else { return }
        Task {
            for control in [SitePlayer.Control.shuffle, .repeatMode] {
                apply(await SitePlayer.run(control, title: item.title, want: nil).outcome, to: control)
            }
        }
    }

    /// Presses nothing; reports whether the buttons can be reached.
    func checkSiteConnection() {
        siteNote = "Проверяю…"
        Task {
            let answer = await SitePlayer.run(.like, title: "", want: nil)
            if answer.outcome.settled { defaults.set(true, forKey: "siteConnected") }
            note(SitePlayer.message(answer.outcome, control: .like, site: answer.site, want: nil), for: 30)
        }
    }

    private func note(_ text: String, for seconds: Double = 6) {
        siteNote = text
        siteNoteTask?.cancel()
        siteNoteTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { siteNote = nil }
        }
    }

    /// Likes a track from the history, or takes the like back.
    func toggleFavorite(_ track: FavoriteTrack) {
        if let index = favorites.firstIndex(where: { $0.title == track.title && $0.artist == track.artist }) { favorites.remove(at: index); return }
        var copy = track
        copy.id = UUID()
        copy.added = Date()
        favorites.insert(copy, at: 0)
    }

    func removeFavorite(_ track: FavoriteTrack) { favorites.removeAll { $0.id == track.id } }

    var visibleModules: [IslandModule] { moduleOrder.filter(enabledModules.contains) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let d = defaults
        accent = Color(hex: d.string(forKey: "accent") ?? "") ?? Self.defaultAccent
        appearance = Self.option(d, "appearance", .dark)
        // Tabs added by an update appear once; after that the person's own choice stands.
        var enabled = d.stringArray(forKey: "modules").map { Set($0.compactMap(IslandModule.init(stored:))) } ?? Self.defaultModules
        let known = d.stringArray(forKey: "knownModules").map { Set($0.compactMap(IslandModule.init(stored:))) }
            ?? Set(IslandModule.allCases).subtracting([.shelf, .subtitles, .prompter, .agents])
        enabled.formUnion(Self.defaultModules.subtracting(known))
        enabledModules = enabled
        d.set(enabled.map(\.rawValue), forKey: "modules")
        d.set(IslandModule.allCases.map(\.rawValue), forKey: "knownModules")
        let saved = (d.stringArray(forKey: "moduleOrder") ?? []).compactMap(IslandModule.init(stored:))
        moduleOrder = saved + IslandModule.allCases.filter { !saved.contains($0) }
        hoverEnabled = Self.flag(d, "hover", true)
        reduceMotion = Self.flag(d, "reduceMotion", false)
        islandScale = Self.number(d, "islandScale", 1, 0.9...1.2)
        animationDuration = Self.number(d, "animationDuration", 0.5, 0.3...0.8)
        openDelay = Self.number(d, "openDelay", 0.12, 0...0.6)
        closeDelay = Self.number(d, "closeDelay", 0.35, 0.1...1.2)
        motionStyle = Self.option(d, "motionStyle", .mac)
        glassStyle = Self.option(d, "glassStyle", .liquid)
        glassTint = Self.number(d, "glassTint", 0.1, 0...0.8)
        cornerRadius = Self.number(d, "cornerRadius", 30, 16...36)
        showShadow = Self.flag(d, "shadow", true)
        artworkGlow = Self.flag(d, "artworkGlow", true)
        haptics = Self.flag(d, "haptics", true)
        leftWing = Self.option(d, "leftWing", .auto)
        rightWing = Self.option(d, "rightWing", .auto)
        rememberTab = Self.flag(d, "rememberTab", true)
        showInFullScreen = Self.flag(d, "fullScreen", true)
        character = d.string(forKey: "character") ?? "Eyes"
        aiProvider = Self.option(d, "aiProvider", .chatGPT)
        notes = d.string(forKey: "notes") ?? ""
        announceTracks = Self.flag(d, "announceTracks", true)
        lyricsEnabled = Self.flag(d, "lyrics", true)
        lyricsUnderNotch = Self.flag(d, "lyricsUnderNotch", true)
        historyEnabled = Self.flag(d, "history", true)
        reactToSound = Self.flag(d, "reactToSound", false)
        gesturesEnabled = Self.flag(d, "gestures", true)
        agentAlerts = Self.flag(d, "agentAlerts", true)
        pauseOnSleep = Self.flag(d, "pauseOnSleep", true)
        siteControls = Self.flag(d, "siteControls", true)
        shelf = (d.stringArray(forKey: "shelf") ?? []).filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
        favorites = d.data(forKey: "favorites").flatMap { try? JSONDecoder().decode([FavoriteTrack].self, from: $0) } ?? []
        let remembered = Self.flag(d, "rememberTab", true) ? d.string(forKey: "activeModule").flatMap(IslandModule.init(stored:)) : nil
        activeModule = remembered ?? .music
        if !enabledModules.contains(activeModule), let first = visibleModules.first { activeModule = first }
    }

    private static func flag(_ d: UserDefaults, _ key: String, _ fallback: Bool) -> Bool { d.object(forKey: key) as? Bool ?? fallback }
    private static func number(_ d: UserDefaults, _ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
        min(range.upperBound, max(range.lowerBound, d.object(forKey: key) as? Double ?? fallback))
    }
    private static func option<T: RawRepresentable>(_ d: UserDefaults, _ key: String, _ fallback: T) -> T where T.RawValue == String {
        d.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
    }

    /// Restores every setting except notes.
    func resetSettings() {
        accent = Self.defaultAccent; appearance = .dark; moduleOrder = IslandModule.allCases; enabledModules = Self.defaultModules
        hoverEnabled = true; reduceMotion = false; islandScale = 1; animationDuration = 0.5; openDelay = 0.12; closeDelay = 0.35
        motionStyle = .mac; glassStyle = .liquid; glassTint = 0.1; cornerRadius = 30; showShadow = true; artworkGlow = true
        haptics = true; leftWing = .auto; rightWing = .auto; rememberTab = true; announceTracks = true; lyricsEnabled = true; lyricsUnderNotch = true; historyEnabled = true; reactToSound = false; gesturesEnabled = true; agentAlerts = true; siteControls = true; pauseOnSleep = true; showInFullScreen = true; character = "Eyes"; aiProvider = .chatGPT
    }

    func move(_ module: IslandModule, by offset: Int) {
        guard let index = moduleOrder.firstIndex(of: module) else { return }
        let target = index + offset
        guard moduleOrder.indices.contains(target) else { return }
        moduleOrder.swapAt(index, target)
    }

    /// Opens the island for a moment so a settings change can be seen.
    func preview() {
        openedManually = true
        isExpanded = true
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if openedManually { openedManually = false; isExpanded = false }
        }
    }

    /// Starts polling. Separate from init so tests and snapshots have no side effects.
    func startMonitoring() {
        guard pollers.isEmpty else { return }
        applyAppearance()
        watchSleep()
        pasteboardChange = NSPasteboard.general.changeCount
        refreshStatus(); refreshVolume(); loadWeather(); startMusic()
        schedule(every: 10) { $0.refreshStatus(); $0.refreshVolume() }
        schedule(every: 3) { if $0.adapter == nil { $0.refreshMusicWithAppleScript() } }
        schedule(every: 1.2) { $0.captureClipboard() }
        schedule(every: 900) { $0.loadWeather() }
        AgentMonitor.shared.start()
        Task { await Subtitles.shared.refreshPack() }
    }

    private func watchSleep() {
        let center = NSWorkspace.shared.notificationCenter
        // Delivered on the main thread; the Mac waits for this to return before it goes to sleep.
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pauseForSleep() }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stayQuietAfterWake() }
        }
        // The screen can be back a moment before the wake is announced.
        center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensWoke() }
        }
    }

    /// A playing player is paused on the way to sleep.
    func pauseForSleep() {
        guard pauseOnSleep else { return }
        slept = true
        let playing = nowPlaying?.playing == true
        Self.sleepLog.notice("Going to sleep, playing: \(playing)")
        if playing { pausePlayer(waiting: true) }
    }

    /// Screens also come back without the Mac having slept, and then music must go on.
    func screensWoke(now: Date = Date()) {
        if slept { stayQuietAfterWake(now: now) }
    }

    /// Pausing before sleep is not enough: some pages in Safari call play() themselves once the Mac wakes,
    /// even if they were paused. So for a few seconds any start is answered with a pause.
    func stayQuietAfterWake(now: Date = Date()) {
        guard pauseOnSleep else { return }
        slept = false
        quietUntil = now.addingTimeInterval(Self.quietAfterWake)
        Self.sleepLog.notice("Woke up, keeping the player quiet")
        pausePlayer()
    }

    /// Pause never starts anything, so it is safe to send when the player is already paused.
    private func pausePlayer(waiting: Bool = false) {
        guard var item = nowPlaying else { return }
        if let adapter {
            if waiting { adapter.pauseAndWait() } else { adapter.send(MediaCommand.pause) }
        } else if !pollers.isEmpty {
            _ = appleScript("tell application \"\(item.bundleID == "com.spotify.client" ? "Spotify" : "Music")\" to pause")
        }
        guard item.playing else { return }
        item.elapsed = item.position(at: Date())
        item.measuredAt = Date()
        item.playing = false
        nowPlaying = item
    }

    private func schedule(every interval: TimeInterval, _ action: @escaping @MainActor (AppModel) -> Void) {
        pollers.append(Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in if let self { action(self) } }
        })
    }

    private func applyAppearance() {
        switch appearance {
        case .system: NSApp?.appearance = nil
        case .dark: NSApp?.appearance = NSAppearance(named: .darkAqua)
        case .light: NSApp?.appearance = NSAppearance(named: .aqua)
        }
    }

    func toggle(_ module: IslandModule) {
        if enabledModules.contains(module) { enabledModules.remove(module) } else { enabledModules.insert(module) }
    }

    func refreshStatus() { refreshBattery(); refreshWiFi() }

    func refreshBattery() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for source in list {
            if let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] {
                batteryPercent = d[kIOPSCurrentCapacityKey] as? Int ?? batteryPercent
                isCharging = (d[kIOPSPowerSourceStateKey] as? String) == (kIOPSACPowerValue as String)
            }
        }
    }

    /// macOS only reveals the network name to apps with location access, which is not requested here.
    func refreshWiFi() {
        guard let interface = CWWiFiClient.shared().interface() else { wifiName = "Wi-Fi недоступен"; return }
        if !interface.powerOn() { wifiName = "Wi-Fi выключен" }
        else { wifiName = interface.ssid() ?? "Wi-Fi включён" }
    }

    func loadWeather() {
        let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=47.0105&longitude=28.8638&current=temperature_2m,relative_humidity_2m,pressure_msl,wind_speed_10m,wind_direction_10m&daily=sunrise,sunset,uv_index_max&timezone=auto")!
        weatherFailed = false
        Task {
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                weather = try WeatherSnapshot(data: data)
            } catch {
                weatherFailed = true
            }
        }
    }

    func captureClipboard(from pasteboard: NSPasteboard = .general) {
        guard pasteboard.changeCount != pasteboardChange else { return }
        pasteboardChange = pasteboard.changeCount
        // Password managers mark secrets with these types; never keep them.
        let secret = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]
        if pasteboard.types?.contains(where: { secret.contains($0.rawValue) }) == true { return }
        guard let text = pasteboard.string(forType: .string), !text.isEmpty else { return }
        clipboardItems.removeAll { $0 == text }
        clipboardItems.insert(text, at: 0)
        clipboardItems = Array(clipboardItems.prefix(30))
    }

    func copyClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Query only already-running players; prefer the one that is actually playing.
    private var runningPlayers: [String] {
        let candidates = [("com.spotify.client", "Spotify"), ("com.apple.Music", "Music")]
        return candidates.compactMap { bundleID, name in
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty ? nil : name
        }
    }

    @discardableResult
    private func appleScript(_ source: String) -> String? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil ? result?.stringValue : nil
    }

    private func musicSnapshot(for app: String) -> (title: String, artist: String, state: String)? {
        let script = """
        tell application "\(app)"
            if it is not running then return ""
            try
                return (name of current track as text) & "¦" & (artist of current track as text) & "¦" & (player state as text)
            on error
                return ""
            end try
        end tell
        """
        guard let value = appleScript(script), !value.isEmpty else { return nil }
        let fields = value.components(separatedBy: "¦")
        guard fields.count == 3, !fields[0].isEmpty else { return nil }
        return (fields[0], fields[1], fields[2].lowercased())
    }

    private func startMusic() {
        adapter = MediaAdapter()
        guard let adapter else { refreshMusicWithAppleScript(); return }
        adapter.start(onUpdate: { [weak self] item in
            MainActor.assumeIsolated { self?.show(item) }
        }, onFailure: { [weak self] in
            // Fall back to Apple Music / Spotify scripting if a macOS update blocks the adapter.
            MainActor.assumeIsolated { self?.adapter = nil; self?.refreshMusicWithAppleScript() }
        })
    }

    func stopMusic() { adapter?.stop(); MusicHistory.shared.save() }

    /// Lyrics, history and sound measuring follow the player. Skipped before monitoring starts, so tests stay offline.
    private func syncMusicExtras() {
        guard !pollers.isEmpty else { return }
        Lyrics.shared.update(for: nowPlaying, enabled: lyricsEnabled)
        if reactToSound, nowPlaying?.playing == true { SoundPulse.shared.start() } else { SoundPulse.shared.stop() }
        historyTask?.cancel()
        guard historyEnabled, let track = nowPlaying, track.playing else { return }
        historyTask = Task {
            // Tracks skipped within a few seconds are not worth remembering.
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled { MusicHistory.shared.add(FavoriteTrack(track, source: musicSource, artwork: artwork)) }
        }
    }

    func flash(_ hud: IslandHUD, for seconds: Double = 1.4) {
        self.hud = hud
        hudTask?.cancel()
        hudTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { self.hud = nil }
        }
    }

    /// Moves to the neighbouring tab, stopping at the ends.
    func switchModule(by offset: Int) {
        let modules = visibleModules
        guard let index = modules.firstIndex(of: activeModule) else { return }
        let target = min(modules.count - 1, max(0, index + offset))
        guard target != index else { return }
        activeModule = modules[target]
        if haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    }

    func perform(_ action: SwipeTracker.Action) {
        switch action {
        case .next, .previous:
            guard nowPlaying != nil else { return }
            media(action == .next ? .next : .previous)
            flash(.message(icon: action == .next ? "forward.fill" : "backward.fill", text: action == .next ? "Следующий" : "Предыдущий"), for: 0.9)
            if haptics { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        case .volume(let change):
            guard let level = SystemVolume.value else { return }
            let next = max(0, min(1, Double(level) + change))
            SystemVolume.value = Float(next)
            systemVolume = next * 100
            flash(.volume(next))
        }
    }

    var companionMood: CompanionMood {
        CompanionMood.current(playing: nowPlaying?.playing == true, waiting: AgentMonitor.shared.waiting, working: AgentMonitor.shared.working,
                              battery: batteryPercent, charging: isCharging, hour: Calendar.current.component(.hour, from: Date()))
    }

    func show(_ item: NowPlaying?, at now: Date = Date()) {
        if item?.artwork != nowPlaying?.artwork { artwork = item?.artwork.flatMap(NSImage.init(data:)) }
        if item?.bundleID != nowPlaying?.bundleID { musicSource = item.map { Self.appName($0.bundleID) } ?? "" }
        if let item, item.playing, item.title != nowPlaying?.title, announceTracks, !isExpanded { announce() }
        if item != nowPlaying { nowPlaying = item }
        if item?.playing == true, now < quietUntil {
            Self.sleepLog.notice("Player started by itself after waking, pausing it")
            pausePlayer()
        }
    }

    private static func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return "" }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private func refreshMusicWithAppleScript() {
        let snapshots = runningPlayers.compactMap { app in musicSnapshot(for: app).map { (app, $0) } }
        guard let (app, item) = snapshots.first(where: { $0.1.state == "playing" }) ?? snapshots.first else { show(nil); return }
        show(NowPlaying(state: ["title": item.title, "artist": item.artist, "playing": item.state == "playing",
                                "bundleIdentifier": app == "Spotify" ? "com.spotify.client" : "com.apple.Music"]))
    }

    /// A press in the island is the user asking to listen, so the quiet time after waking ends.
    func allowPlaying() { quietUntil = .distantPast }

    func media(_ action: MediaAction) {
        allowPlaying()
        if let adapter, let item = nowPlaying {
            switch action {
            case .toggle:
                adapter.send(MediaCommand.toggle(for: item))
                // Show the new state at once; the player confirms it a moment later.
                var updated = item
                updated.elapsed = item.position(at: Date())
                updated.measuredAt = Date()
                updated.playing.toggle()
                nowPlaying = updated
            case .next: adapter.send(MediaCommand.nextTrack)
            case .previous: adapter.send(MediaCommand.previousTrack)
            }
            return
        }
        guard let id = nowPlaying?.bundleID else { return }
        appleScript("tell application \"\(id == "com.spotify.client" ? "Spotify" : "Music")\" to \(action.appleScript)")
        Task { try? await Task.sleep(nanoseconds: 350_000_000); refreshMusicWithAppleScript() }
    }

    func seek(to seconds: Double) { adapter?.seek(to: seconds) }

    func refreshVolume() {
        if let level = SystemVolume.value { systemVolume = Double(level) * 100 }
    }

    func setSystemVolume(_ value: Double) {
        systemVolume = max(0, min(100, value))
        SystemVolume.value = Float(systemVolume / 100)
    }

    func startTimer(seconds: Int = 300) {
        countdown?.invalidate()
        timerSeconds = seconds
        timerRunning = true
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
        }
        let end = Date().addingTimeInterval(TimeInterval(seconds))
        countdown = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick(end: end) }
        }
    }

    private func tick(end: Date) {
        guard timerRunning else { return }
        timerSeconds = max(0, Int(end.timeIntervalSinceNow.rounded(.up)))
        guard timerSeconds == 0 else { return }
        stopTimer()
        NSSound(named: "Glass")?.play()
        let content = UNMutableNotificationContent()
        content.title = "Notch Studio"
        content.body = "Таймер завершён"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func stopTimer() { countdown?.invalidate(); timerRunning = false }
    func saveNotes() { defaults.set(notes, forKey: "notes") }
    func openSystemSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:\(pane)") { NSWorkspace.shared.open(url) }
    }
}

enum LibraryTab: String, CaseIterable, Identifiable { case favorites = "Избранное", history = "История"; var id: Self { self } }

enum MusicPage { case player, cover, lyrics, library }

enum IslandHUD: Equatable { case volume(Double), message(icon: String, text: String) }

struct FavoriteTrack: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var artist: String
    var source: String
    var added = Date()
    var thumbnail: Data?

    init(_ item: NowPlaying, source: String, artwork: NSImage?) {
        title = item.title
        artist = item.artist
        self.source = source
        thumbnail = artwork.flatMap(Self.thumbnail)
    }

    func matches(_ item: NowPlaying) -> Bool { item.title == title && item.artist == artist }

    var query: String { [artist, title].filter { !$0.isEmpty }.joined(separator: " ") }

    func searchURL(_ site: String) -> URL? {
        var parts = URLComponents(string: site)
        parts?.queryItems = [URLQueryItem(name: site.contains("youtube") ? "search_query" : "q", value: query)]
        return parts?.url
    }

    private static func thumbnail(_ image: NSImage) -> Data? {
        let size = NSSize(width: 96, height: 96)
        let small = NSImage(size: size, flipped: false) { rect in image.draw(in: rect); return true }
        guard let tiff = small.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }
}

enum MotionStyle: String, CaseIterable, Identifiable {
    case mac, gentle, bouncy, snappy
    var id: Self { self }
    var title: String {
        switch self { case .mac: "Как в macOS"; case .gentle: "Мягкая"; case .bouncy: "Упругая"; case .snappy: "Быстрая" }
    }
    func animation(opening: Bool, duration: Double) -> Animation {
        switch self {
        case .mac: opening ? .spring(response: duration, dampingFraction: 0.86) : .spring(response: duration * 0.8, dampingFraction: 1)
        case .gentle: opening ? .spring(response: duration * 1.3, dampingFraction: 1) : .spring(response: duration * 1.1, dampingFraction: 1)
        case .bouncy: opening ? .spring(response: duration, dampingFraction: 0.66) : .spring(response: duration * 0.85, dampingFraction: 0.82)
        case .snappy: opening ? .spring(response: duration * 0.6, dampingFraction: 0.9) : .spring(response: duration * 0.5, dampingFraction: 1)
        }
    }
}

enum GlassStyle: String, CaseIterable, Identifiable {
    case liquid, frosted, solid
    var id: Self { self }
    var title: String { switch self { case .liquid: "Liquid Glass"; case .frosted: "Матовое"; case .solid: "Чёрное" } }
}

enum LeftWing: String, CaseIterable, Identifiable {
    case auto, character, none
    var id: Self { self }
    var title: String { switch self { case .auto: "Обложка, иначе персонаж"; case .character: "Персонаж"; case .none: "Ничего" } }
}

enum RightWing: String, CaseIterable, Identifiable {
    case auto, battery, clock, character, none
    var id: Self { self }
    var title: String { switch self { case .auto: "Главное сейчас: таймер, ИИ, музыка, батарея"; case .battery: "Батарея"; case .clock: "Часы"; case .character: "Персонаж"; case .none: "Ничего" } }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system = "Системная", dark = "Тёмная", light = "Светлая"
    var id: String { rawValue }
}

enum IslandModule: String, CaseIterable, Identifiable {
    case music = "Музыка", weather = "Погода", calendar = "Календарь", shelf = "Файловая полка", mirror = "Камера-зеркало", battery = "Батарея", hud = "Громкость", clipboard = "Буфер обмена", ai = "ChatGPT и Claude", screenshots = "Снимок экрана", screenRecording = "Запись экрана", connectivity = "Wi-Fi / Bluetooth / VPN", developer = "Терминал", notes = "Заметки и таймер", characters = "Персонажи", menuBar = "Универсальный доступ", subtitles = "Живой перевод", prompter = "Суфлёр", agents = "Статус ИИ"
    var id: String { rawValue }
    /// Reads saved names, including ones used by earlier versions.
    init?(stored: String) {
        if stored == "AI: Gemini / DeepSeek" { self = .ai } else { self.init(rawValue: stored) }
    }

    var shortTitle: String {
        switch self {
        case .shelf: "Полка"; case .mirror: "Зеркало"; case .clipboard: "Буфер"; case .ai: "ИИ-чат"; case .screenshots: "Снимок"; case .screenRecording: "Запись"
        case .connectivity: "Сеть"; case .notes: "Заметки"; case .menuBar: "Доступ"; case .subtitles: "Перевод"
        default: rawValue
        }
    }

    /// Height of the open island below the notch; each module takes only what it needs.
    var bodyHeight: CGFloat {
        switch self {
        case .music: 190; case .weather: 228; case .ai: 330; case .characters: 280
        case .shelf: 220; case .subtitles, .prompter: 272; case .agents: 204; case .mirror: 260
        case .notes, .clipboard, .connectivity: 236
        default: 134
        }
    }
    var icon: String {
        switch self {
        case .music: "waveform"; case .weather: "cloud.sun"; case .calendar: "calendar"; case .shelf: "tray.and.arrow.down"
        case .mirror: "camera"; case .battery: "battery.100"; case .hud: "speaker.wave.2"; case .clipboard: "doc.on.clipboard"
        case .ai: "sparkles"; case .screenshots: "viewfinder"; case .screenRecording: "record.circle"; case .connectivity: "wifi"
        case .developer: "terminal"; case .notes: "note.text"; case .characters: "eyes"; case .menuBar: "menubar.rectangle"
        case .subtitles: "captions.bubble"; case .prompter: "text.viewfinder"; case .agents: "cpu"
        }
    }
}

enum Companion {
    static let all = ["Eyes","Cat","Ghost","Robot","Blob","Panda","Alien","Duck","Fox","Owl","Dino","Bear","Bunny","Slime","Star","Moon","Cloud","Skull","Heart","Fish","Frog","Penguin","Toast","Mochi","Octopus"]
    private static let symbols = ["👀","🐈","👻","🤖","🫧","🐼","👽","🦆","🦊","🦉","🦖","🐻","🐰","🟢","⭐","🌙","☁️","💀","❤️","🐟","🐸","🐧","🍞","🍡","🐙"]
    static func emoji(_ name: String) -> String { all.firstIndex(of: name).map { symbols[$0] } ?? "👀" }
}

extension Color {
    init?(hex: String) {
        guard hex.count == 6, let value = Int(hex, radix: 16) else { return nil }
        self.init(.sRGB, red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }
    var hexString: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .white
        let byte = { (v: CGFloat) in Int((max(0, min(1, v)) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }
}

struct WeatherResponse: Decodable {
    let current: Current
    let daily: Daily
    struct Current: Decodable { let temperature_2m: Double; let relative_humidity_2m: Int; let pressure_msl: Double; let wind_speed_10m: Double; let wind_direction_10m: Int }
    struct Daily: Decodable { let sunrise: [String]; let sunset: [String]; let uv_index_max: [Double] }
}

struct WeatherSnapshot {
    let temp: Double; let humidity: Int; let pressure: Double; let wind: Double; let direction: Int; let sunrise: String; let sunset: String; let uv: Double

    init(data: Data) throws {
        let r = try JSONDecoder().decode(WeatherResponse.self, from: data)
        temp = r.current.temperature_2m; humidity = r.current.relative_humidity_2m; pressure = r.current.pressure_msl
        wind = r.current.wind_speed_10m; direction = r.current.wind_direction_10m
        sunrise = r.daily.sunrise.first ?? "—"; sunset = r.daily.sunset.first ?? "—"; uv = r.daily.uv_index_max.first ?? 0
    }
}
