import AppKit

struct AgentSession: Identifiable, Equatable {
    enum Tool: String { case claude = "Claude Code", codex = "Codex", webClaude = "Claude", webChatGPT = "ChatGPT", cloudClaude = "Claude на этом Mac" }
    enum State: Equatable { case working, waiting, done }
    let id: String
    let tool: Tool
    var project: String
    var state: State
    var updated: Date
    /// Where the session was started: "cli", "claude-vscode", "claude-desktop"…
    var origin = ""
}

/// Reads the state of a coding agent from the end of the log it keeps on this Mac. The conversation itself is not used.
enum AgentLog {
    /// Long enough for ordinary commands, short enough to notice a permission question.
    static let patience: TimeInterval = 25

    static func claude(_ lines: [String], idle: TimeInterval) -> (state: AgentSession.State, project: String, origin: String)? {
        for line in lines.reversed() {
            guard let entry = object(line), entry["isSidechain"] as? Bool != true, let type = entry["type"] as? String else { continue }
            let project = (entry["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
            let origin = entry["entrypoint"] as? String ?? ""
            let message = entry["message"] as? [String: Any]
            let blocks = message?["content"] as? [[String: Any]] ?? []
            switch type {
            case "assistant":
                if let call = blocks.last(where: { $0["type"] as? String == "tool_use" }) {
                    let asks = ["AskUserQuestion", "ExitPlanMode"].contains(call["name"] as? String ?? "")
                    return (asks || idle > patience ? .waiting : .working, project, origin)
                }
                let reason = message?["stop_reason"] as? String
                return (reason == "end_turn" || reason == "stop_sequence" || idle > 120 ? .done : .working, project, origin)
            case "user":
                if entry["isMeta"] as? Bool == true { continue }
                let text = (message?["content"] as? String) ?? blocks.compactMap { $0["text"] as? String }.joined()
                if text.hasPrefix("[Request interrupted") { return (.done, project, origin) }
                if text.hasPrefix("<") { continue }
                return (idle > 300 ? .done : .working, project, origin)
            default: continue
            }
        }
        return nil
    }

    static func codex(_ lines: [String], idle: TimeInterval) -> AgentSession.State? {
        for line in lines.reversed() {
            guard let entry = object(line), let payload = entry["payload"] as? [String: Any], let kind = payload["type"] as? String else { continue }
            switch kind {
            case "task_complete", "turn_complete", "turn_aborted", "task_aborted": return .done
            case "exec_approval_request", "apply_patch_approval_request", "request_user_input", "elicitation_request": return .waiting
            case "function_call", "custom_tool_call", "local_shell_call": return idle > patience ? .waiting : .working
            case "task_started", "turn_started", "function_call_output", "custom_tool_call_output", "reasoning": return idle > 300 ? .done : .working
            default: continue
            }
        }
        return nil
    }

    static func object(_ line: String) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] }

    static func tail(of url: URL, bytes: UInt64 = 400_000) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: url), let size = try? handle.seekToEnd() else { return [] }
        defer { try? handle.close() }
        try? handle.seek(toOffset: size > bytes ? size - bytes : 0)
        guard let data = try? handle.readToEnd() else { return [] }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    static func scan(home: URL = FileManager.default.homeDirectoryForCurrentUser, now: Date = Date(), window: TimeInterval = 900) -> [AgentSession] {
        var sessions: [AgentSession] = []
        for (url, changed) in recent(in: home.appending(path: ".claude/projects"), depth: 2, now: now, window: window) {
            guard let found = claude(tail(of: url), idle: now.timeIntervalSince(changed)) else { continue }
            sessions.append(AgentSession(id: url.path, tool: .claude, project: found.project, state: found.state, updated: changed, origin: found.origin))
        }
        for (url, changed) in recent(in: home.appending(path: ".codex/sessions"), depth: 4, now: now, window: window) {
            guard let state = codex(tail(of: url), idle: now.timeIntervalSince(changed)) else { continue }
            sessions.append(AgentSession(id: url.path, tool: .codex, project: codexProject(url), state: state, updated: changed, origin: "cli"))
        }
        if let used = cloudActivity(home: home), now.timeIntervalSince(used) < window {
            let state: AgentSession.State = now.timeIntervalSince(used) < 180 ? .working : .done
            sessions.append(AgentSession(id: "cloud", tool: .cloudClaude, project: "из облака", state: state, updated: used, origin: "claude-desktop"))
        }
        return sessions.sorted { $0.updated > $1.updated }
    }

    /// A Claude chat in the cloud leaves a trace here only while it runs something on this Mac.
    static func cloudActivity(home: URL) -> Date? {
        let commands = home.appending(path: ".claude-server-commander/tool-history.jsonl")
        let command = try? commands.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let served = lastServed(tail(of: home.appending(path: "Library/Logs/Claude/main.log")))
        return [command, served].compactMap { $0 }.max()
    }

    static func lastServed(_ lines: [String]) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        // Asking what the computer is happens on its own and is not work.
        guard let line = lines.last(where: { $0.contains("[remote-tools-device] served ") && !$0.hasSuffix("get_device_info") }) else { return nil }
        return format.date(from: String(line.prefix(19)))
    }

    private static func codexProject(_ url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url), let data = try? handle.read(upToCount: 200_000) else { return "" }
        try? handle.close()
        let first = String(decoding: data, as: UTF8.self).prefix { $0 != "\n" }
        let payload = object(String(first))?["payload"] as? [String: Any]
        return (payload?["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
    }

    private static func recent(in root: URL, depth: Int, now: Date, window: TimeInterval) -> [(URL, Date)] {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { return [] }
        var found: [(URL, Date)] = []
        for case let url as URL in walker {
            if walker.level > depth { walker.skipDescendants(); continue }
            guard url.pathExtension == "jsonl", let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  now.timeIntervalSince(date) < window else { continue }
            found.append((url, date))
        }
        return found
    }
}

@MainActor
final class AgentMonitor: ObservableObject {
    static let shared = AgentMonitor()
    @Published private(set) var sessions: [AgentSession] = []
    private var timer: Timer?
    private var scanning = false
    private var webBusy: [AIProvider: Bool] = [:]
    private var webSessions: [AIProvider: AgentSession] = [:]
    private var primed = false

    var working: Bool { sessions.contains { $0.state == .working } }
    var waiting: Bool { sessions.contains { $0.state == .waiting } }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func stop() { timer?.invalidate(); timer = nil; sessions = []; primed = false }

    private func refresh() {
        guard !scanning else { return }
        scanning = true
        Task {
            let files = await Task.detached(priority: .utility) { AgentLog.scan() }.value
            for provider in AIProvider.allCases {
                guard let busy = await AIWebStore.isAnswering(provider) else { continue }
                if busy != webBusy[provider] ?? false {
                    webBusy[provider] = busy
                    webSessions[provider] = AgentSession(id: provider.rawValue, tool: provider == .claude ? .webClaude : .webChatGPT, project: "в острове", state: busy ? .working : .done, updated: Date())
                }
            }
            apply(files + webSessions.values.filter { $0.state == .working || Date().timeIntervalSince($0.updated) < 900 })
            scanning = false
        }
    }

    func apply(_ next: [AgentSession]) {
        let before = Dictionary(sessions.map { ($0.id, $0.state) }, uniquingKeysWith: { a, _ in a })
        let next = next.sorted { $0.updated > $1.updated }
        if primed, AppModel.shared.agentAlerts {
            for session in next where before[session.id] != session.state {
                let name = [session.tool.rawValue, session.project].filter { !$0.isEmpty }.joined(separator: " · ")
                if session.state == .done, before[session.id] != nil, session.tool != .cloudClaude { AppModel.shared.flash(.message(icon: "checkmark.circle.fill", text: "\(name): готово"), for: 4) }
                if session.state == .waiting { AppModel.shared.flash(.message(icon: "hand.raised.fill", text: "\(name): ждёт вас"), for: 6) }
            }
        }
        primed = true
        if next != sessions { sessions = next }
    }

    /// Brings the place where the agent runs to the front.
    func open(_ session: AgentSession) {
        if session.tool == .webClaude || session.tool == .webChatGPT {
            AppModel.shared.aiProvider = session.tool == .webClaude ? .claude : .chatGPT
            AppModel.shared.activeModule = .ai
            return
        }
        let apps: [String]
        if session.origin.contains("desktop") { apps = ["com.anthropic.claudefordesktop"] }
        else if session.origin.contains("vscode") { apps = ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92"] }
        else { apps = ["com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "com.apple.Terminal"] }
        for id in apps { if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first { app.activate(); return } }
    }

    func loadSample() {
        sessions = [
            AgentSession(id: "a", tool: .claude, project: "d-iland", state: .working, updated: Date()),
            AgentSession(id: "b", tool: .codex, project: "site", state: .waiting, updated: Date().addingTimeInterval(-40)),
            AgentSession(id: "c", tool: .webChatGPT, project: "в острове", state: .done, updated: Date().addingTimeInterval(-200))
        ]
    }
}
