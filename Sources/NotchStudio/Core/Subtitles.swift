import AppKit
import SwiftUI
import Translation

struct SpokenLanguage: Identifiable, Hashable {
    let id: String
    let title: String
    /// Two-letter code used by the translator.
    var code: String { String(id.prefix(2)) }

    static let sources = [
        SpokenLanguage(id: "en-US", title: "Английский"), SpokenLanguage(id: "ru-RU", title: "Русский"), SpokenLanguage(id: "uk-UA", title: "Украинский"),
        SpokenLanguage(id: "de-DE", title: "Немецкий"), SpokenLanguage(id: "es-ES", title: "Испанский"), SpokenLanguage(id: "fr-FR", title: "Французский"),
        SpokenLanguage(id: "it-IT", title: "Итальянский"), SpokenLanguage(id: "pt-BR", title: "Португальский"), SpokenLanguage(id: "pl-PL", title: "Польский"),
        SpokenLanguage(id: "tr-TR", title: "Турецкий"), SpokenLanguage(id: "ja-JP", title: "Японский"), SpokenLanguage(id: "ko-KR", title: "Корейский"),
        SpokenLanguage(id: "zh-CN", title: "Китайский")
    ]
    static let targets = sources.filter { ["en", "ru", "uk", "de", "es", "fr"].contains($0.code) }
}

/// Live translation: listens to whatever the Mac plays and shows translated subtitles under the notch.
@MainActor
final class Subtitles: ObservableObject {
    static let shared = Subtitles()

    enum State: Equatable { case off, starting(String), listening, failed(String) }
    enum Pack: Equatable { case unknown, ready, download, unsupported }
    struct Phrase: Identifiable, Equatable { let id = UUID(); let original: String; let translated: String }

    @Published private(set) var state = State.off
    @Published private(set) var pack = Pack.unknown
    @Published private(set) var line = ""
    @Published private(set) var phrases: [Phrase] = []
    @Published var source: String { didSet { defaults.set(source, forKey: "subtitleSource"); languagesChanged() } }
    @Published var target: String { didSet { defaults.set(target, forKey: "subtitleTarget"); languagesChanged() } }

    private let defaults: UserDefaults
    private var feed: AnyObject?
    private var translate: ((String) async -> String?)?
    private var settled = ""
    private var live = ""
    private var liveOriginal = ""
    private var generation = 0
    private var worker: Task<Void, Never>?
    private var fade: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        source = defaults.string(forKey: "subtitleSource") ?? "en-US"
        target = defaults.string(forKey: "subtitleTarget") ?? "ru-RU"
    }

    var isActive: Bool { state != .off }
    private var sourceCode: String { String(source.prefix(2)) }
    private var targetCode: String { String(target.prefix(2)) }

    /// What the island shows below the notch; empty while nobody speaks.
    var banner: String {
        switch state {
        case .off: ""
        case .starting(let text), .failed(let text): text
        case .listening: line
        }
    }

    func toggle() { isActive ? stop() : start() }

    func refreshPack() async {
        guard #available(macOS 26.0, *) else { pack = .unsupported; return }
        guard sourceCode != targetCode else { pack = .ready; return }
        switch await LanguageAvailability().status(from: .init(identifier: sourceCode), to: .init(identifier: targetCode)) {
        case .installed: pack = .ready
        case .supported: pack = .download
        default: pack = .unsupported
        }
    }

    func start() {
        guard #available(macOS 26.0, *) else { state = .failed(SpeechProblem.system.localizedDescription); return }
        reset()
        state = .starting("Подключаюсь к звуку…")
        generation += 1
        let run = generation
        Task {
            await refreshPack()
            guard run == generation else { return }
            guard pack == .ready else {
                state = .failed(pack == .download ? "Скачайте языковой пакет: вкладка «Живой перевод»" : "Эта пара языков не поддерживается")
                return
            }
            prepareTranslator()
            let feed = SpeechFeed()
            self.feed = feed
            do {
                try await feed.start(language: source, source: .system, onDownload: { [weak self] in
                    self?.state = .starting("Скачиваю распознавание речи…")
                }, onText: { [weak self] text, isFinal in
                    if self?.generation == run { self?.receive(text, isFinal: isFinal) }
                }, onEnd: { [weak self] error in
                    if self?.generation == run { self?.fail(error) }
                })
                guard run == generation else { feed.stop(); return }
                state = .listening
                watchForSilence(run)
            } catch {
                if run == generation { fail(error) }
            }
        }
    }

    func stop() {
        generation += 1
        if #available(macOS 26.0, *) { (feed as? SpeechFeed)?.stop() }
        feed = nil
        watchdog?.cancel()
        fade?.cancel()
        state = .off
        line = ""
    }

    func copyTranscript() {
        AppModel.shared.copyClipboard(phrases.map(\.translated).joined(separator: "\n"))
    }

    func clear() { phrases = [] }

    @available(macOS 26.0, *)
    func prepareTranslator() {
        guard sourceCode != targetCode else { translate = { $0 }; return }
        let session = TranslationSession(installedSource: .init(identifier: sourceCode), target: .init(identifier: targetCode))
        translate = { text in try? await session.translate(text).targetText }
    }

    /// Partial text is translated as it grows; a finished phrase is translated once more and kept.
    func receive(_ text: String, isFinal: Bool) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        liveOriginal = isFinal ? "" : text
        if isFinal {
            let run = generation
            Task {
                let translated = await translate?(text) ?? text
                guard run == generation else { return }
                settled = translated
                if liveOriginal.isEmpty { live = "" }
                phrases.append(Phrase(original: text, translated: translated))
                if phrases.count > 400 { phrases.removeFirst(phrases.count - 400) }
                show()
            }
        } else if worker == nil {
            worker = Task {
                var done = ""
                while !liveOriginal.isEmpty, liveOriginal != done {
                    let current = liveOriginal
                    let translated = await translate?(current) ?? current
                    if !liveOriginal.isEmpty { live = translated; show() }
                    done = current
                    try? await Task.sleep(nanoseconds: 220_000_000)
                }
                worker = nil
            }
        }
    }

    private func show() {
        line = Self.tail([settled, live].filter { !$0.isEmpty }.joined(separator: " "), limit: 130)
        fade?.cancel()
        fade = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { line = ""; settled = ""; live = "" }
        }
    }

    /// The end of a long text, cut at a word so two lines of subtitles always read cleanly.
    nonisolated static func tail(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let end = text.suffix(limit)
        guard let space = end.firstIndex(of: " ") else { return String(end) }
        return String(end[end.index(after: space)...])
    }

    private func watchForSilence(_ run: Int) {
        let started = Date()
        watchdog = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard run == generation, state == .listening else { return }
                let quietSince = max(started, SystemAudio.shared.lastSound)
                if AppModel.shared.nowPlaying?.playing == true, SystemAudio.shared.lastSound < started, Date().timeIntervalSince(quietSince) > 9 {
                    line = "Не слышу звук. Разрешите Notch Studio запись системного звука."
                }
            }
        }
    }

    private func fail(_ error: Error?) {
        if #available(macOS 26.0, *) { (feed as? SpeechFeed)?.stop() }
        feed = nil
        if let error { state = .failed(error.localizedDescription) } else { state = .off }
        let run = generation
        Task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if run == generation, case .failed = state { state = .off }
        }
    }

    private func reset() { settled = ""; live = ""; liveOriginal = ""; line = "" }

    private func languagesChanged() {
        if isActive { stop() }
        Task { await refreshPack() }
    }

    func loadSample() {
        state = .listening
        phrases = [Phrase(original: "The best ideas usually start as a small experiment.", translated: "Лучшие идеи обычно начинаются с маленького эксперимента.")]
        line = "Лучшие идеи обычно начинаются с маленького эксперимента, который никто не воспринимает всерьёз."
        pack = .ready
    }
}
