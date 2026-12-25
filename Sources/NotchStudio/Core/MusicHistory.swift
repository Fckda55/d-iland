import AppKit

struct PlayedTrack: Codable, Identifiable, Equatable {
    var id = UUID()
    var track: FavoriteTrack
    var date: Date
}

/// Everything that played, newest first. Kept only on this Mac.
@MainActor
final class MusicHistory: ObservableObject {
    static let shared = MusicHistory()
    @Published private(set) var items: [PlayedTrack] = []
    private let file: URL
    private var saving: Task<Void, Never>?

    init(file: URL = MusicHistory.defaultFile) {
        self.file = file
        if let data = try? Data(contentsOf: file) { items = (try? JSONDecoder().decode([PlayedTrack].self, from: data)) ?? [] }
    }

    nonisolated static var defaultFile: URL {
        URL.applicationSupportDirectory.appending(path: "NotchStudio/history.json")
    }

    /// A track replayed right away stays one entry with a fresh time.
    func add(_ track: FavoriteTrack, at date: Date = Date()) {
        if let last = items.first, last.track.title == track.title, last.track.artist == track.artist {
            items[0].date = date
        } else {
            items.insert(PlayedTrack(track: track, date: date), at: 0)
            if items.count > 1000 { items.removeLast(items.count - 1000) }
        }
        saveSoon()
    }

    func search(_ query: String) -> [PlayedTrack] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return items }
        return items.filter { item in
            let text = "\(item.track.title) \(item.track.artist) \(item.track.source)".lowercased()
            return words.allSatisfy(text.contains)
        }
    }

    func remove(_ item: PlayedTrack) { items.removeAll { $0.id == item.id }; saveSoon() }
    func clear() { items = []; save() }

    private func saveSoon() {
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled { save() }
        }
    }

    func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(items).write(to: file, options: .atomic)
    }
}
