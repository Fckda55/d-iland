import Foundation

struct LyricLine: Equatable { let time: Double; let text: String }

enum LRC {
    /// Parses "[mm:ss.xx] text", including several stamps on one line.
    static func parse(_ source: String) -> [LyricLine] {
        let stamp = #/\[(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)\]/#
        var lines: [LyricLine] = []
        for raw in source.split(whereSeparator: \.isNewline) {
            let matches = raw.matches(of: stamp)
            guard let last = matches.last else { continue }
            let text = raw[last.range.upperBound...].trimmingCharacters(in: .whitespaces)
            for match in matches {
                let seconds = Double(match.1)! * 60 + (Double(match.2.replacingOccurrences(of: ":", with: ".")) ?? 0)
                lines.append(LyricLine(time: seconds, text: text))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }

    static func index(at position: Double, in lines: [LyricLine]) -> Int? { lines.lastIndex { $0.time <= position + 0.15 } }
}

enum TrackGuess {
    /// Uploads are often titled "Artist - Song (prod. X)" under the uploader's name, so several readings are tried.
    static func candidates(title: String, artist: String) -> [(artist: String, title: String)] {
        let noise = #/(?i)\s*[\(\[][^\)\]]*(prod|official|video|audio|lyric|clip|клип|visuali|unreleased|remaster|hd|4k|feat|ft\.)[^\)\]]*[\)\]]/#
        let clean = title.replacing(noise, with: "").trimmingCharacters(in: .whitespaces)
        let owner = artist.replacing(#/(?i)( - topic|vevo)$/#, with: "").trimmingCharacters(in: .whitespaces)
        var result: [(String, String)] = []
        for dash in [" - ", " – ", " — "] {
            let parts = clean.components(separatedBy: dash)
            if parts.count >= 2 { result.append((parts[0].trimmingCharacters(in: .whitespaces), parts.dropFirst().joined(separator: dash).trimmingCharacters(in: .whitespaces))); break }
        }
        if !owner.isEmpty { result.append((owner, clean)) }
        return result.filter { !$0.0.isEmpty && !$0.1.isEmpty }
    }
}

/// Synced lyrics from LRCLIB, an open lyrics library. Only the track's title, artist and length are sent.
@MainActor
final class Lyrics: ObservableObject {
    static let shared = Lyrics()
    enum State: Equatable { case none, loading, missing, ready }

    @Published private(set) var state = State.none
    @Published private(set) var lines: [LyricLine] = []
    @Published private(set) var current: Int?
    private var key = ""
    private var request: Task<Void, Never>?
    private var ticker: Timer?

    var currentText: String { current.map { lines[$0].text } ?? "" }

    func update(for track: NowPlaying?, enabled: Bool) {
        let newKey = track.map { "\($0.artist)|\($0.title)" } ?? ""
        if newKey != key || !enabled {
            key = enabled ? newKey : ""
            request?.cancel()
            lines = []
            current = nil
            state = .none
            // Podcasts and long videos have no lyrics.
            if enabled, let track, track.duration < 900 {
                state = .loading
                let wanted = key
                request = Task {
                    let found = await Self.fetch(track)
                    guard !Task.isCancelled, wanted == key else { return }
                    lines = found
                    state = found.isEmpty ? .missing : .ready
                    tick()
                }
            }
        }
        ticker?.invalidate()
        ticker = nil
        if track?.playing == true, enabled {
            ticker = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        }
        tick()
    }

    private func tick() {
        guard !lines.isEmpty, let track = AppModel.shared.nowPlaying else { return }
        let index = LRC.index(at: track.position(at: Date()), in: lines)
        if index != current { current = index }
    }

    private struct Entry: Decodable { let duration: Double?; let syncedLyrics: String? }

    private nonisolated static func fetch(_ track: NowPlaying) async -> [LyricLine] {
        for guess in TrackGuess.candidates(title: track.title, artist: track.artist) {
            let query = [URLQueryItem(name: "artist_name", value: guess.artist), URLQueryItem(name: "track_name", value: guess.title)]
            guard let data = await get("search", query), let entries = try? JSONDecoder().decode([Entry].self, from: data) else { continue }
            // Lines only match when it is the same recording, so its length has to agree.
            let synced = entries.filter { $0.syncedLyrics?.isEmpty == false }
            let distance = { (e: Entry) in track.duration > 0 ? abs((e.duration ?? 0) - track.duration) : 0 }
            if let best = synced.min(by: { distance($0) < distance($1) }), distance(best) <= 4 { return LRC.parse(best.syncedLyrics!) }
        }
        return []
    }

    private nonisolated static func get(_ path: String, _ query: [URLQueryItem]) async -> Data? {
        var parts = URLComponents(string: "https://lrclib.net/api/\(path)")!
        parts.queryItems = query
        var request = URLRequest(url: parts.url!, timeoutInterval: 12)
        request.setValue("NotchStudio (https://github.com/Fckda55/d-iland)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    func loadSample() {
        lines = [LyricLine(time: 0, text: "Первая строка примера"), LyricLine(time: 80, text: "Строка песни бежит под вырезом"), LyricLine(time: 400, text: "А это следующая строка")]
        current = 1
        state = .ready
    }
}
