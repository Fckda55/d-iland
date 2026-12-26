import Foundation

/// Puts the like on a track where it is playing: a SoundCloud or Spotify tab in Safari.
/// It presses the site's own like button, so no account keys are needed.
enum TrackLiker {
    enum Site: String, CaseIterable {
        case soundCloud = "//soundcloud.com/"
        case spotify = "//open.spotify.com/"
        var name: String { self == .soundCloud ? "SoundCloud" : "Spotify" }
    }

    enum Outcome: String {
        /// The like changed or was already as wanted.
        case done, same
        /// What a look without pressing found: the button is liked or not.
        case on, off
        /// The button was pressed, but a moment later the site still shows the old state.
        case rejected
        /// Spotify opens a playlist menu instead of removing a like, so it is left alone.
        case kept
        /// No such tab, no player bar in it, or it shows a different track.
        case notab, nobar, other
        case needsJavaScript, needsAutomation, failed

        var settled: Bool { [.done, .same, .on, .off, .kept].contains(self) }
    }

    /// `want` is the state to reach; nil only looks and presses nothing.
    static func javaScript(for site: Site, title: String, want: Bool?) -> String {
        let quoted = String(decoding: (try? JSONEncoder().encode(title)) ?? Data("\"\"".utf8), as: UTF8.self)
        let wanted = want.map { $0 ? "true" : "false" } ?? "null"
        let find: String
        switch site {
        case .soundCloud:
            find = """
            var a=document.querySelector('.playbackSoundBadge__titleLink'),b=document.querySelector('.playbackSoundBadge__like');
            if(b&&b.tagName!=='BUTTON')b=b.querySelector('button')||b;
            var shown=a&&a.getAttribute('title'),on=b&&b.classList.contains('sc-button-selected');
            """
        case .spotify:
            find = """
            var bar=document.querySelector('[data-testid="now-playing-widget"]');
            var a=bar&&bar.querySelector('[data-testid="context-item-info-title"]'),b=bar&&bar.querySelector('button[aria-checked]');
            var shown=a&&a.textContent,on=b&&b.getAttribute('aria-checked')==='true';
            """
        }
        let keep = site == .spotify ? "if(on&&!w)return 'kept';" : ""
        return """
        (function(t,w){var n=function(s){return (s||'').replace(/\\s+/g,' ').trim().toLowerCase()};
        \(find)
        if(!a||!b)return 'nobar';
        if(w===null)return on?'on':'off';
        var s=n(shown),q=n(t);
        if(!s||!q||(s!==q&&s.indexOf(q)<0&&q.indexOf(s)<0))return 'other';
        if(on===w)return 'same';
        \(keep)
        b.click();return 'done';})(\(quoted),\(wanted))
        """
    }

    static let appleScript = """
    on run argv
        set code to item 1 of argv
        set site to item 2 of argv
        set answer to "notab"
        if application "Safari" is not running then return answer
        tell application "Safari"
            repeat with w in windows
                repeat with t in tabs of w
                    set address to ""
                    try
                        set address to (URL of t) as text
                    end try
                    if address contains site then
                        set answer to do JavaScript code in t
                        if answer is in {"done", "same", "on", "off", "kept"} then return answer
                    end if
                end repeat
            end repeat
        end tell
        return answer
    end run
    """

    static func outcome(output: String, error: String) -> Outcome {
        if error.contains("JavaScript from Apple Events") { return .needsJavaScript }
        if error.contains("-1743") || error.localizedCaseInsensitiveContains("not authorized") { return .needsAutomation }
        return Outcome(rawValue: output.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .failed
    }

    /// Tries SoundCloud, then Spotify. `site` is where the answer came from.
    static func like(title: String, want: Bool?) async -> (outcome: Outcome, site: Site?) {
        var best: (outcome: Outcome, site: Site?) = (.notab, nil)
        for site in Site.allCases {
            var answer = await run([javaScript(for: site, title: title, want: want), site.rawValue])
            if answer == .done, let want {
                // Signed out, the site only asks to sign in: look again before claiming success.
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if await run([javaScript(for: site, title: title, want: nil), site.rawValue]) == (want ? .off : .on) { answer = .rejected }
            }
            if answer.settled || answer == .rejected || answer == .needsJavaScript || answer == .needsAutomation { return (answer, site) }
            if answer != .notab { best = (answer, site) }
        }
        return best
    }

    private static func run(_ arguments: [String]) async -> Outcome {
        await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", appleScript] + arguments
            let output = Pipe(), error = Pipe()
            process.standardOutput = output
            process.standardError = error
            do { try process.run() } catch { return Outcome.failed }
            let out = output.fileHandleForReading.readDataToEndOfFile()
            let err = error.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return outcome(output: String(decoding: out, as: UTF8.self), error: String(decoding: err, as: UTF8.self))
        }.value
    }

    /// One short line for the player. `want` is what was asked for.
    static func message(_ outcome: Outcome, site: Site?, want: Bool?) -> String {
        let name = site?.name ?? "SoundCloud"
        switch outcome {
        case .done: return want == false ? "Лайк убран из \(name)" : "♥ Лайк поставлен в \(name)"
        case .same: return want == false ? "Лайка в \(name) и не было" : "♥ Уже в лайках \(name)"
        case .on, .off: return "Всё готово: вижу кнопку лайка в \(name)"
        case .rejected: return "\(name) не принял лайк. Вы вошли?"
        case .kept: return "Убрать лайк можно только в самом Spotify"
        case .notab: return "Нет вкладки SoundCloud или Spotify в Safari"
        case .nobar, .other: return "Этот трек не найден на вкладке \(name)"
        case .needsJavaScript: return "Включите JavaScript из Apple Events в Safari"
        case .needsAutomation: return "Разрешите Notch Studio управлять Safari"
        case .failed: return "Не получилось связаться с Safari"
        }
    }
}
