import AVFoundation
import Speech

enum SpeechProblem: LocalizedError {
    case language, microphone, system
    var errorDescription: String? {
        switch self {
        case .language: "Этот язык пока не распознаётся на Mac"
        case .microphone: "Нет доступа к микрофону. Разрешите его в настройках."
        case .system: "Нужна macOS 26 или новее"
        }
    }
}

/// Turns live sound into text on the Mac itself; audio never leaves the computer.
@available(macOS 26.0, *)
final class SpeechFeed: @unchecked Sendable {
    enum Source { case system, microphone, file(URL) }
    typealias TextHandler = @MainActor (_ text: String, _ isFinal: Bool) -> Void

    private let id = "speech-" + UUID().uuidString
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var engine: AVAudioEngine?
    private var reader: Task<Void, Never>?

    /// The larger speech model covers fewer languages, so the dictation model fills in (Russian, Ukrainian, Romanian).
    private static func modules(for language: String) async -> (any SpeechModule, AsyncThrowingStream<(String, Bool), Error>)? {
        let wanted = Locale(identifier: language)
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) {
            let module = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
            return (module, AsyncThrowingStream { out in
                let task = Task {
                    do { for try await r in module.results { out.yield((String(r.text.characters), r.isFinal)) }; out.finish() } catch { out.finish(throwing: error) }
                }
                out.onTermination = { _ in task.cancel() }
            })
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted) {
            let module = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [])
            return (module, AsyncThrowingStream { out in
                let task = Task {
                    do { for try await r in module.results { out.yield((String(r.text.characters), r.isFinal)) }; out.finish() } catch { out.finish(throwing: error) }
                }
                out.onTermination = { _ in task.cancel() }
            })
        }
        return nil
    }

    func start(language: String, source: Source, hints: [String] = [],
               onDownload: @escaping @MainActor () -> Void,
               onText: @escaping TextHandler,
               onEnd: @escaping @MainActor (Error?) -> Void) async throws {
        if case .microphone = source {
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw SpeechProblem.microphone }
        }
        guard let (module, texts) = await Self.modules(for: language) else { throw SpeechProblem.language }
        try await Self.install(module, language: language, onDownload: onDownload)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { throw SpeechProblem.language }
        let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .userInitiated, modelRetention: .lingering))
        self.analyzer = analyzer
        if !hints.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = Array(hints.prefix(100))
            try? await analyzer.setContext(context)
        }
        try await analyzer.prepareToAnalyze(in: format)

        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(400))
        self.input = input
        reader = Task {
            do {
                for try await (text, isFinal) in texts { await onText(text, isFinal) }
                if !Task.isCancelled { await onEnd(nil) }
            } catch {
                if !Task.isCancelled { await onEnd(error) }
            }
        }
        try await analyzer.start(inputSequence: stream)

        let converter = BufferConverter(target: format)
        let push: (AVAudioPCMBuffer) -> Void = { if let ready = converter.convert($0) { input.yield(AnalyzerInput(buffer: ready)) } }
        switch source {
        case .system:
            try await SystemAudio.shared.add(id, handler: push)
        case .microphone:
            let engine = AVAudioEngine()
            engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: engine.inputNode.outputFormat(forBus: 0)) { buffer, _ in push(buffer) }
            engine.prepare()
            try engine.start()
            self.engine = engine
        case .file(let url):
            let file = try AVAudioFile(forReading: url)
            while file.framePosition < file.length, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4800) {
                try file.read(into: buffer)
                push(buffer)
                try await Task.sleep(nanoseconds: UInt64(Double(buffer.frameLength) / file.processingFormat.sampleRate * 250_000_000))
            }
            input.finish()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            await reader?.value
        }
    }

    /// A model downloads only after its language is reserved for this app, and the app may hold just a few.
    private static func install(_ module: any SpeechModule, language: String, onDownload: @escaping @MainActor () -> Void) async throws {
        if await AssetInventory.status(forModules: [module]) == .installed { return }
        await onDownload()
        let code = String(language.prefix(2))
        for held in await AssetInventory.reservedLocales where held.language.languageCode?.identifier != code {
            if await AssetInventory.reservedLocales.count >= AssetInventory.maximumReservedLocales { _ = await AssetInventory.release(reservedLocale: held) }
        }
        let wanted = Locale(identifier: language)
        var locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted)
        if module is DictationTranscriber { locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted) }
        _ = try? await AssetInventory.reserve(locale: locale ?? wanted)
        do {
            try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall()
        } catch {
            // The first request after reserving can fail while the system is still fetching its catalogue.
            try await Task.sleep(nanoseconds: 2_000_000_000)
            try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall()
        }
    }

    func stop() {
        reader?.cancel()
        SystemAudio.shared.remove(id)
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        input?.finish()
        let analyzer = analyzer
        self.analyzer = nil
        Task { await analyzer?.cancelAndFinishNow() }
    }
}
