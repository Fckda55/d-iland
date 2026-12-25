import AppKit
import CoreText
import SwiftUI

/// Script broken into lines for a given width, so any word can be turned into a scroll position.
struct PrompterLayout: Equatable {
    struct Line: Equatable { let text: String; let firstWord: Int; let wordCount: Int }
    let lines: [Line]
    let words: [String]

    init(text: String, fontSize: CGFloat, width: CGFloat) {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        var lines: [Line] = []
        var words: [String] = []
        for paragraph in text.components(separatedBy: .newlines) where !paragraph.trimmingCharacters(in: .whitespaces).isEmpty {
            let string = NSAttributedString(string: paragraph, attributes: [.font: font])
            let setter = CTTypesetterCreateWithAttributedString(string)
            var start = 0
            while start < string.length {
                let count = max(1, CTTypesetterSuggestLineBreak(setter, start, Double(width)))
                let piece = string.attributedSubstring(from: NSRange(location: start, length: min(count, string.length - start))).string.trimmingCharacters(in: .whitespaces)
                let pieceWords = piece.split(whereSeparator: \.isWhitespace).map(String.init)
                if !pieceWords.isEmpty {
                    lines.append(Line(text: piece, firstWord: words.count, wordCount: pieceWords.count))
                    words += pieceWords
                }
                start += count
            }
        }
        self.lines = lines
        self.words = words
    }

    /// Fractional line number for a fractional word number.
    func line(atWord word: Double) -> Double {
        guard let index = lines.lastIndex(where: { Double($0.firstWord) <= word }) else { return 0 }
        let line = lines[index]
        return Double(index) + min(1, (word - Double(line.firstWord)) / Double(max(1, line.wordCount)))
    }
}

enum VoiceMatcher {
    static func normalize(_ word: String) -> String {
        word.lowercased().replacingOccurrences(of: "ё", with: "е").filter { $0.isLetter || $0.isNumber }
    }

    /// Finds how far the speaker has got: looks for the last few heard words a little ahead of the known position.
    /// Returns the index of the next word to say. Never jumps back, and ignores speech that is not in the script.
    static func advance(script: [String], from position: Int, heard: [String], window: Int = 24) -> Int {
        let tail = heard.map(normalize).filter { !$0.isEmpty }.suffix(5)
        guard !tail.isEmpty, position < script.count else { return position }
        var best = position
        var bestScore = 0.0
        for end in position..<min(script.count, position + window) {
            var score = 0.0
            var index = end
            for word in tail.reversed() where index >= 0 {
                if similar(script[index], word) { score += 1; index -= 1 } else { score -= 0.35 }
            }
            // A single short word appears everywhere, so far jumps need more evidence.
            let needed = end - position < 3 ? 0.9 : (end - position < 8 ? 1.6 : 2.6)
            if similar(script[end], tail.last!), score >= needed, score > bestScore { best = end + 1; bestScore = score }
        }
        return best
    }

    private static func similar(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let shared = a.commonPrefix(with: b).count
        return shared >= 4 && Double(shared) >= Double(max(a.count, b.count)) * 0.6
    }
}

/// Text that scrolls right under the camera, either at a steady pace or following the speaker's voice.
@MainActor
final class Prompter: ObservableObject {
    static let shared = Prompter()
    static let lineSpacing: CGFloat = 1.32
    static let size = CGSize(width: 430, height: 128)

    @Published var text: String { didSet { defaults.set(text, forKey: "prompterText") } }
    @Published var wordsPerMinute: Double { didSet { defaults.set(wordsPerMinute, forKey: "prompterSpeed") } }
    @Published var fontSize: Double { didSet { defaults.set(fontSize, forKey: "prompterFont") } }
    @Published var followVoice: Bool { didSet { defaults.set(followVoice, forKey: "prompterVoice") } }
    @Published private(set) var isRunning = false
    @Published private(set) var isPaused = false
    @Published var controlsVisible = false
    /// Read every frame by the banner, so it is deliberately not published.
    private(set) var word = 0.0
    @Published private(set) var note = ""
    private(set) var layout = PrompterLayout(text: "", fontSize: 20, width: 380)

    private let defaults: UserDefaults
    private var normalized: [String] = []
    private var target = 0
    private var ticker: Timer?
    private var lastTick = Date()
    private var feed: AnyObject?
    private var generation = 0
    private var listening = false
    private var finishedAt: Date?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        text = defaults.string(forKey: "prompterText") ?? ""
        wordsPerMinute = min(260, max(60, defaults.object(forKey: "prompterSpeed") as? Double ?? 130))
        fontSize = min(30, max(15, defaults.object(forKey: "prompterFont") as? Double ?? 20))
        followVoice = defaults.object(forKey: "prompterVoice") as? Bool ?? true
    }

    var language: String { Self.language(of: text) }

    nonisolated static func language(of text: String) -> String {
        let letters = text.unicodeScalars.filter(\.properties.isAlphabetic)
        let cyrillic = letters.filter { (0x400...0x4FF).contains($0.value) }.count
        if cyrillic * 2 > letters.count { return text.contains(where: { "іїєґІЇЄҐ".contains($0) }) ? "uk-UA" : "ru-RU" }
        return text.contains(where: { "ăâîșțşţĂÂÎȘȚŞŢ".contains($0) }) ? "ro-RO" : "en-US"
    }

    func start() {
        prepare()
        guard !layout.words.isEmpty else { return }
        isRunning = true
        isPaused = false
        AppModel.shared.isExpanded = false
        lastTick = Date()
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(now: Date()) }
        }
        if followVoice { listen() }
    }

    func prepare() {
        layout = PrompterLayout(text: text, fontSize: fontSize, width: Self.size.width - 56)
        normalized = layout.words.map(VoiceMatcher.normalize)
        word = 0; target = 0; finishedAt = nil; note = ""
    }

    func stop() {
        generation += 1
        ticker?.invalidate()
        ticker = nil
        if #available(macOS 26.0, *) { (feed as? SpeechFeed)?.stop() }
        feed = nil
        listening = false
        isRunning = false
        controlsVisible = false
    }

    func togglePause() { isPaused.toggle(); lastTick = Date() }
    func restart() { word = 0; target = 0; finishedAt = nil; isPaused = false }

    /// Moves by whole lines; also tells the voice tracker where to look next.
    func skip(lines: Int) {
        let current = Int(layout.line(atWord: word))
        let index = max(0, min(layout.lines.count - 1, current + lines))
        guard layout.lines.indices.contains(index) else { return }
        target = layout.lines[index].firstWord
        word = Double(target)
        finishedAt = nil
    }

    func tick(now: Date) {
        let elapsed = min(0.2, now.timeIntervalSince(lastTick))
        lastTick = now
        guard !isPaused else { return }
        let end = Double(layout.words.count)
        if listening {
            // Glide toward the spoken word instead of jumping.
            word += (Double(target) - word) * min(1, elapsed * 3.2)
        } else {
            word = min(end, word + wordsPerMinute / 60 * elapsed)
        }
        if word >= end - 0.6 {
            if finishedAt == nil { finishedAt = now }
            if now.timeIntervalSince(finishedAt!) > 3 { stop() }
        }
    }

    func hear(_ text: String) {
        guard !isPaused else { return }
        let heard = text.split(whereSeparator: \.isWhitespace).suffix(6).map(String.init)
        target = VoiceMatcher.advance(script: normalized, from: target, heard: heard)
    }

    private func listen() {
        guard #available(macOS 26.0, *) else { note = "Следование за голосом: macOS 26+"; return }
        generation += 1
        let run = generation
        let feed = SpeechFeed()
        self.feed = feed
        note = "Включаю микрофон…"
        Task {
            do {
                try await feed.start(language: language, source: .microphone, hints: Array(Set(layout.words)), onDownload: { [weak self] in
                    self?.note = "Скачиваю распознавание речи…"
                }, onText: { [weak self] text, _ in
                    if self?.generation == run { self?.hear(text) }
                }, onEnd: { [weak self] _ in
                    if self?.generation == run { self?.listening = false }
                })
                guard run == generation else { feed.stop(); return }
                target = Int(word)
                listening = true
                note = ""
            } catch {
                if run == generation { note = "Голос недоступен, прокручиваю ровно" }
            }
        }
    }

    func loadSample() {
        text = "Привет! Сегодня покажу, как я сделал собственный динамический остров для MacBook. Он понимает музыку, переводит видео на лету и подсказывает текст прямо под камерой."
        fontSize = 20
        prepare()
        word = 4
        isRunning = true
        isPaused = true
    }
}
