import Foundation

/// What the system reports as currently playing, whichever app or browser plays it.
struct NowPlaying: Equatable {
    var title: String
    var artist: String
    var bundleID: String
    var playing: Bool
    var duration: Double
    var elapsed: Double
    var measuredAt: Date
    var rate: Double
    var artwork: Data?
    /// Command identifiers the player says it accepts right now.
    var commands: Set<Int>

    func position(at date: Date) -> Double {
        let value = playing ? elapsed + max(0, date.timeIntervalSince(measuredAt)) * rate : elapsed
        return duration > 0 ? min(duration, max(0, value)) : max(0, value)
    }

    init?(state: [String: Any]) {
        guard let title = state["title"] as? String, !title.isEmpty else { return nil }
        let number = { (key: String) in (state[key] as? NSNumber)?.doubleValue }
        self.title = title
        artist = state["artist"] as? String ?? ""
        bundleID = state["parentApplicationBundleIdentifier"] as? String ?? state["bundleIdentifier"] as? String ?? ""
        playing = state["playing"] as? Bool ?? false
        duration = (number("durationMicros") ?? 0) / 1_000_000
        elapsed = (number("elapsedTimeMicros") ?? 0) / 1_000_000
        measuredAt = number("timestampEpochMicros").map { Date(timeIntervalSince1970: $0 / 1_000_000) } ?? Date()
        let reported = number("playbackRate") ?? 1
        rate = reported > 0 ? reported : 1
        artwork = (state["artworkData"] as? String).flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
        let listed = state["supportedCommands"] as? [[String: Any]] ?? []
        commands = Set(listed.compactMap { entry in entry["enabled"] as? Bool == false ? nil : (entry["id"] as? NSNumber)?.intValue })
    }

    /// Applies one line of the adapter stream: full payloads replace the state, diffs patch it and null removes a key.
    static func apply(line: Data, to state: inout [String: Any]) -> Bool {
        guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let payload = message["payload"] as? [String: Any] else { return false }
        if message["diff"] as? Bool != true { state = [:] }
        for (key, value) in payload { state[key] = value is NSNull ? nil : value }
        return true
    }
}

enum MediaAction {
    case toggle, next, previous
    var appleScript: String {
        switch self { case .toggle: "playpause"; case .next: "next track"; case .previous: "previous track" }
    }
}

/// MediaRemote command identifiers.
enum MediaCommand {
    static let play = 0, pause = 1, togglePlayPause = 2, nextTrack = 4, previousTrack = 5, like = 0x6A

    /// Browsers often list only Play and Pause, so toggling is sent as whichever one applies.
    static func toggle(for item: NowPlaying) -> Int {
        item.commands.contains(togglePlayPause) ? togglePlayPause : (item.playing ? pause : play)
    }
}

/// Runs the bundled mediaremote-adapter through /usr/bin/perl; apps cannot read this data directly since macOS 15.4.
final class MediaAdapter {
    private let script: String
    private let framework: String
    private var process: Process?
    // Touched only from the pipe's serial readability handler.
    private var buffer = Data()
    private var state: [String: Any] = [:]

    init?(bundle: Bundle = .main) {
        guard let script = bundle.path(forResource: "mediaremote-adapter", ofType: "pl"),
              let framework = bundle.privateFrameworksPath.map({ $0 + "/MediaRemoteAdapter.framework" }),
              FileManager.default.fileExists(atPath: framework) else { return nil }
        self.script = script
        self.framework = framework
    }

    func start(onUpdate: @escaping (NowPlaying?) -> Void, onFailure: @escaping () -> Void) {
        let process = makeProcess(["stream", "--micros", "--debounce=80"])
        let pipe = Pipe()
        process.standardOutput = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self, !chunk.isEmpty else { handle.readabilityHandler = nil; return }
            self.buffer.append(chunk)
            var changed = false
            while let end = self.buffer.firstIndex(of: 10) {
                let line = Data(self.buffer[self.buffer.startIndex..<end])
                self.buffer = Data(self.buffer[self.buffer.index(after: end)...])
                if NowPlaying.apply(line: line, to: &self.state) { changed = true }
            }
            guard changed else { return }
            let current = NowPlaying(state: self.state)
            DispatchQueue.main.async { onUpdate(current) }
        }
        process.terminationHandler = { _ in DispatchQueue.main.async(execute: onFailure) }
        do { try process.run(); self.process = process } catch { onFailure() }
    }

    func stop() {
        process?.terminationHandler = nil
        process?.terminate()
        process = nil
    }

    /// Forced: players such as SoundCloud in Safari accept Next and Previous without listing them.
    func send(_ command: Int) { try? makeProcess(["send", "--force", String(command)]).run() }
    /// For the moment before sleep: returns once the command is out and the player had a moment to act on it.
    func pauseAndWait() {
        let process = makeProcess(["send", "--force", String(MediaCommand.pause)])
        guard (try? process.run()) != nil else { return }
        process.waitUntilExit()
        Thread.sleep(forTimeInterval: 0.4)
    }
    func seek(to seconds: Double) { try? makeProcess(["seek", String(Int(max(0, seconds) * 1_000_000))]).run() }
    /// MediaRemote modes: 1 is off; for shuffle 3 is by track; for repeat 2 is one track and 3 the whole list.
    func setShuffle(_ on: Bool) { try? makeProcess(["shuffle", on ? "3" : "1"]).run() }
    func setRepeat(_ mode: RepeatMode) { try? makeProcess(["repeat", mode == .off ? "1" : mode == .one ? "2" : "3"]).run() }

    private func makeProcess(_ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [script, framework] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return process
    }
}
