import AppKit

/// Runs real features from the command line and prints the outcome, for checking a build: `NotchStudio --check <what> <file>`.
@MainActor
enum SelfCheck {
    static func run(_ arguments: [String]) {
        guard arguments.count >= 2 else { exit(2) }
        let file = URL(fileURLWithPath: arguments[1])
        Task {
            do {
                switch arguments[0] {
                case "cutout": print("made", try FileTools.cutout(file).path)
                case "text": print("text", try FileTools.text(in: file))
                case "compress": let made = try await FileTools.compress(file); print("made", made.path, FileTools.size(file), "->", FileTools.size(made))
                case "pdf": print("made", try FileTools.pdf(from: arguments.dropFirst().map { URL(fileURLWithPath: $0) }).path)
                case "agents": AgentLog.scan(window: 86_400 * 400).prefix(8).forEach { print($0.tool.rawValue, $0.project, $0.state, $0.origin) }
                case "speech":
                    guard #available(macOS 26.0, *), arguments.count > 2 else { exit(2) }
                    try await SpeechFeed().start(language: arguments[2], source: .file(file), onDownload: { print("downloading model") },
                                                 onText: { text, isFinal in if isFinal { print("final:", text) } }, onEnd: { print("end", $0.map(String.init(describing:)) ?? "ok") })
                case "prompter":
                    guard #available(macOS 26.0, *), arguments.count > 2 else { exit(2) }
                    let layout = PrompterLayout(text: arguments[2], fontSize: 20, width: 374)
                    let script = layout.words.map(VoiceMatcher.normalize)
                    var position = 0
                    try await SpeechFeed().start(language: Prompter.language(of: arguments[2]), source: .file(file), onDownload: { print("downloading model") }, onText: { text, _ in
                        let next = VoiceMatcher.advance(script: script, from: position, heard: text.split(separator: " ").suffix(6).map(String.init))
                        if next != position { position = next; print("word", position, "of", script.count) }
                    }, onEnd: { print("end", $0.map(String.init(describing:)) ?? "ok") })
                default: exit(2)
                }
                exit(0)
            } catch { print("failed:", error.localizedDescription); exit(1) }
        }
    }
}
