import AVFoundation
import Speech

enum SpeechProblem: LocalizedError {
    case language, microphone, permission, system
    var errorDescription: String? {
        switch self {
        case .language: "Этот язык пока не распознаётся на Mac"
        case .microphone: "Нет доступа к микрофону. Разрешите его в настройках."
        case .permission: "Нет доступа к распознаванию речи. Разрешите его в настройках."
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
    private var recognition: SFSpeechRecognitionTask?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?

    private typealias Texts = AsyncThrowingStream<(String, Bool), Error>

    /// The larger speech model covers fewer languages, so the dictation model fills in (Russian, Ukrainian, Romanian).
    /// Results are requested only after the model is installed.
    private static func model(for language: String) async -> (module: any SpeechModule, locale: Locale, texts: () -> Texts)? {
        let wanted = Locale(identifier: language)
        if SpeechTranscriber.isAvailable, let locale = match(wanted, in: await SpeechTranscriber.supportedLocales) {
            let module = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
            return (module, locale, { Texts { out in
                let task = Task {
                    do { for try await r in module.results { out.yield((String(r.text.characters), r.isFinal)) }; out.finish() } catch { out.finish(throwing: error) }
                }
                out.onTermination = { _ in task.cancel() }
            } })
        }
        if let locale = match(wanted, in: await DictationTranscriber.supportedLocales) {
            let module = DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
            return (module, locale, { Texts { out in
                let task = Task {
                    do { for try await r in module.results { out.yield((String(r.text.characters), r.isFinal)) }; out.finish() } catch { out.finish(throwing: error) }
                }
                out.onTermination = { _ in task.cancel() }
            } })
        }
        return nil
    }

    /// Looks in the real list: `supportedLocale(equivalentTo:)` also answers for languages a model does not cover.
    static func match(_ wanted: Locale, in supported: [Locale]) -> Locale? {
        supported.first { $0.identifier(.bcp47) == wanted.identifier(.bcp47) } ?? supported.first { $0.language.languageCode == wanted.language.languageCode }
    }

    func start(language: String, source: Source, hints: [String] = [],
               onDownload: @escaping @MainActor () -> Void,
               onText: @escaping TextHandler,
               onEnd: @escaping @MainActor (Error?) -> Void) async throws {
        if case .microphone = source {
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw SpeechProblem.microphone }
        }
        do {
            try await startAnalyzer(language: language, source: source, hints: hints, onDownload: onDownload, onText: onText, onEnd: onEnd)
        } catch let problem as AudioProblem {
            throw problem
        } catch {
            // The new models are not always obtainable; the older recognizer covers some languages on its own.
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)), recognizer.supportsOnDeviceRecognition else { throw error }
            print("Speech model unavailable, using the built-in recognizer:", error.localizedDescription)
            try await startRecognizer(recognizer, source: source, hints: hints, onText: onText, onEnd: onEnd)
        }
    }

    private func startAnalyzer(language: String, source: Source, hints: [String], onDownload: @escaping @MainActor () -> Void,
                               onText: @escaping TextHandler, onEnd: @escaping @MainActor (Error?) -> Void) async throws {
        guard let model = await Self.model(for: language) else { throw SpeechProblem.language }
        let module = model.module
        try await Self.install(module, locale: model.locale, onDownload: onDownload)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { throw SpeechProblem.language }
        let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .userInitiated, modelRetention: .lingering))
        if !hints.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = Array(hints.prefix(100))
            try? await analyzer.setContext(context)
        }
        try await analyzer.prepareToAnalyze(in: format)
        self.analyzer = analyzer

        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(400))
        self.input = input
        let texts = model.texts()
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
        try await connect(source) { if let ready = converter.convert($0) { input.yield(AnalyzerInput(buffer: ready)) } }
        if case .file = source {
            input.finish()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            await reader?.value
        }
    }

    private func startRecognizer(_ recognizer: SFSpeechRecognizer, source: Source, hints: [String], onText: @escaping TextHandler,
                                 onEnd: @escaping @MainActor (Error?) -> Void) async throws {
        let allowed = await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0 == .authorized) } }
        guard allowed else { throw SpeechProblem.permission }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = Array(hints.prefix(100))
        recognition = recognizer.recognitionTask(with: request) { result, error in
            if let result {
                // This text keeps growing, so only its recent part is passed on.
                let recent = result.bestTranscription.formattedString.split(separator: " ").suffix(30).joined(separator: " ")
                let isFinal = result.isFinal
                Task { @MainActor in onText(recent, isFinal) }
            }
            if let error { Task { @MainActor in onEnd(error) } }
        }
        recognitionRequest = request
        try await connect(source) { request.append($0) }
        if case .file = source {
            request.endAudio()
            for _ in 0..<60 where recognition?.state == .running || recognition?.state == .starting || recognition?.state == .finishing { try await Task.sleep(nanoseconds: 250_000_000) }
        }
    }

    private func connect(_ source: Source, push: @escaping (AVAudioPCMBuffer) -> Void) async throws {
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
        }
    }

    /// A model downloads only after its language is reserved for this app, and the app may hold just a few.
    private static func install(_ module: any SpeechModule, locale: Locale, onDownload: @escaping @MainActor () -> Void) async throws {
        if await AssetInventory.status(forModules: [module]) == .installed { return }
        await onDownload()
        let held = await AssetInventory.reservedLocales
        if held.count >= AssetInventory.maximumReservedLocales, let other = held.first(where: { $0.language.languageCode != locale.language.languageCode }) {
            _ = await AssetInventory.release(reservedLocale: other)
        }
        _ = try await AssetInventory.reserve(locale: locale)
        try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall()
    }

    func stop() {
        reader?.cancel()
        recognition?.cancel()
        recognitionRequest?.endAudio()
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
