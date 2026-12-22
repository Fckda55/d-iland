import AppKit
import SwiftUI
import CoreWLAN
import IOKit.ps
import UserNotifications

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    private let defaults: UserDefaults

    @Published var isExpanded = false
    @Published var accent: Color { didSet { defaults.set(accent.hexString, forKey: "accent") } }
    @Published var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: "appearance"); applyAppearance() } }
    @Published var enabledModules: Set<IslandModule> {
        didSet {
            defaults.set(enabledModules.map(\.rawValue), forKey: "modules")
            if !enabledModules.contains(activeModule), let first = visibleModules.first { activeModule = first }
        }
    }
    @Published var hoverEnabled: Bool { didSet { defaults.set(hoverEnabled, forKey: "hover") } }
    @Published var reduceMotion: Bool { didSet { defaults.set(reduceMotion, forKey: "reduceMotion") } }
    @Published var showInFullScreen: Bool { didSet { defaults.set(showInFullScreen, forKey: "fullScreen") } }
    @Published var character: String { didSet { defaults.set(character, forKey: "character") } }
    @Published var notes: String { didSet { saveNotes() } }
    @Published var activeModule: IslandModule = .music
    @Published var batteryPercent = 0
    @Published var isCharging = false
    @Published var clipboardItems: [String] = []
    @Published var weather: WeatherSnapshot?
    @Published var weatherFailed = false
    @Published var timerSeconds = 0
    @Published var timerRunning = false
    @Published var musicTitle = "Нет активного трека"
    @Published var musicArtist = "Откройте Apple Music или Spotify"
    @Published var musicPlaying = false
    @Published var systemVolume = 50.0
    @Published var wifiName = "Проверка…"

    private var countdown: Timer?
    private var pollers: [Timer] = []
    private var pasteboardChange = 0

    var visibleModules: [IslandModule] { IslandModule.allCases.filter(enabledModules.contains) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        accent = Color(hex: defaults.string(forKey: "accent") ?? "") ?? Color(red: 0.28, green: 0.72, blue: 1)
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .dark
        enabledModules = defaults.stringArray(forKey: "modules").map { Set($0.compactMap(IslandModule.init(rawValue:))) } ?? Set(IslandModule.allCases)
        hoverEnabled = defaults.object(forKey: "hover") as? Bool ?? true
        reduceMotion = defaults.bool(forKey: "reduceMotion")
        showInFullScreen = defaults.bool(forKey: "fullScreen")
        character = defaults.string(forKey: "character") ?? "Eyes"
        notes = defaults.string(forKey: "notes") ?? ""
        if let first = visibleModules.first, !enabledModules.contains(activeModule) { activeModule = first }
    }

    /// Starts polling. Separate from init so tests and snapshots have no side effects.
    func startMonitoring() {
        guard pollers.isEmpty else { return }
        applyAppearance()
        pasteboardChange = NSPasteboard.general.changeCount
        refreshStatus(); refreshMusic(); refreshVolume(); loadWeather()
        schedule(every: 10) { $0.refreshStatus(); $0.refreshMusic(); $0.refreshVolume() }
        schedule(every: 1.2) { $0.captureClipboard() }
        schedule(every: 900) { $0.loadWeather() }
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

    /// The running player, or nil. Scripting an app that is not running would launch or prompt for it.
    private var player: String? {
        let running = { (id: String) in !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty }
        if running("com.spotify.client") { return "Spotify" }
        if running("com.apple.Music") { return "Music" }
        return nil
    }

    @discardableResult
    private func appleScript(_ source: String) -> String? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil ? result?.stringValue : nil
    }

    func refreshMusic() {
        guard let player else {
            musicTitle = "Нет активного трека"; musicArtist = "Откройте Apple Music или Spotify"; musicPlaying = false
            return
        }
        let script = "tell application \"\(player)\" to return (name of current track) & \"\\n\" & (artist of current track) & \"\\n\" & (player state as string)"
        guard let parts = appleScript(script)?.components(separatedBy: "\n"), parts.count == 3 else { musicPlaying = false; return }
        musicTitle = parts[0]; musicArtist = parts[1]; musicPlaying = parts[2] == "playing"
    }

    func mediaCommand(_ command: String) {
        guard let player else { return }
        appleScript("tell application \"\(player)\" to \(command)")
        Task { try? await Task.sleep(nanoseconds: 400_000_000); refreshMusic() }
    }

    func refreshVolume() {
        var error: NSDictionary?
        let result = NSAppleScript(source: "output volume of (get volume settings)")?.executeAndReturnError(&error)
        if error == nil, let result { systemVolume = Double(result.int32Value) }
    }

    func setSystemVolume(_ value: Double) {
        let v = max(0, min(100, Int(value)))
        appleScript("set volume output volume \(v)")
        systemVolume = Double(v)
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

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system = "Системная", dark = "Тёмная", light = "Светлая"
    var id: String { rawValue }
}

enum IslandModule: String, CaseIterable, Identifiable {
    case music = "Музыка", weather = "Погода", calendar = "Календарь", shelf = "Файловая полка", mirror = "Камера-зеркало", battery = "Батарея", hud = "Громкость", clipboard = "Буфер обмена", ai = "AI: Gemini / DeepSeek", screenshots = "Снимок экрана", screenRecording = "Запись экрана", connectivity = "Wi-Fi / Bluetooth / VPN", developer = "Терминал", notes = "Заметки и таймер", characters = "Персонажи", menuBar = "Универсальный доступ"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .music: "waveform"; case .weather: "cloud.sun"; case .calendar: "calendar"; case .shelf: "tray.and.arrow.down"
        case .mirror: "camera"; case .battery: "battery.100"; case .hud: "speaker.wave.2"; case .clipboard: "doc.on.clipboard"
        case .ai: "sparkles"; case .screenshots: "viewfinder"; case .screenRecording: "record.circle"; case .connectivity: "wifi"
        case .developer: "terminal"; case .notes: "note.text"; case .characters: "eyes"; case .menuBar: "menubar.rectangle"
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
