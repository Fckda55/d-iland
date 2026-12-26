import Foundation

enum RepeatMode: String { case off, all, one }

/// Presses a site's own player buttons (like, shuffle, repeat) on a SoundCloud or Spotify tab in Safari.
/// Safari only tells macOS about play, pause and skipping, and pressing the button needs no account keys.
enum SitePlayer {
    enum Site: String, CaseIterable {
        case soundCloud = "//soundcloud.com/"
        case spotify = "//open.spotify.com/"
        var name: String { self == .soundCloud ? "SoundCloud" : "Spotify" }
    }

    enum Control { case like, shuffle, repeatMode }

    enum Outcome: String {
        /// The button was pressed, or the like was already as wanted.
        case done, same
        /// What a look without pressing found.
        case on, off, all, one
        /// The like was pressed, but a moment later the site still shows the old state.
        case rejected
        /// Spotify opens a playlist menu instead of removing a like, so it is left alone.
        case kept
        /// No such tab, no player bar in it, or it shows a different track.
        case notab, nobar, other
        case needsJavaScript, needsAutomation, failed

        var settled: Bool { [.done, .same, .on, .off, .all, .one, .kept].contains(self) }
    }

    /// `want` nil only looks. For the like it is the state to reach; for shuffle and repeat any value presses once.
    static func javaScript(for site: Site, control: Control, title: String, want: Bool?) -> String {
        let quoted = String(decoding: (try? JSONEncoder().encode(title)) ?? Data("\"\"".utf8), as: UTF8.self)
        let wanted = want.map { $0 ? "true" : "false" } ?? "null"
        let find: String
        switch site {
        case .soundCloud:
            let button: String
            switch control {
            case .like: button = "b=document.querySelector('.playbackSoundBadge__like');if(b&&b.tagName!=='BUTTON')b=b.querySelector('button')||b;var state=b&&(b.classList.contains('sc-button-selected')?'on':'off');"
            case .shuffle: button = "b=document.querySelector('.playControls .shuffleControl');var state=b&&(b.classList.contains('m-shuffling')?'on':'off');"
            case .repeatMode: button = "b=document.querySelector('.playControls .repeatControl');var state=b&&(b.classList.contains('m-one')?'one':b.classList.contains('m-all')?'all':'off');"
            }
            find = """
            var a=document.querySelector('.playbackSoundBadge__titleLink'),b;
            \(button)
            var shown=a&&a.getAttribute('title');
            """
        case .spotify:
            let button: String
            switch control {
            case .like: button = "b=bar&&bar.querySelector('button[aria-checked]');var state=b&&(b.getAttribute('aria-checked')==='true'?'on':'off');"
            case .shuffle: button = "b=document.querySelector('[data-testid=\"control-button-shuffle\"]');var state=b&&(b.getAttribute('aria-checked')==='false'?'off':'on');"
            case .repeatMode: button = "b=document.querySelector('[data-testid=\"control-button-repeat\"]');var c=b&&b.getAttribute('aria-checked'),state=b&&(c==='mixed'?'one':c==='true'?'all':'off');"
            }
            find = """
            var bar=document.querySelector('[data-testid="now-playing-widget"]'),b;
            var a=bar&&bar.querySelector('[data-testid="context-item-info-title"]');
            \(button)
            var shown=a&&a.textContent;
            """
        }
        var press = ""
        if control == .like {
            press = "if((state==='on')===w)return 'same';"
            if site == .spotify { press += "if(state==='on')return 'kept';" }
        }
        return """
        (function(t,w){var n=function(s){return (s||'').replace(/\\s+/g,' ').trim().toLowerCase()};
        \(find)
        if(!a||!b)return 'nobar';
        var s=n(shown),q=n(t);
        if(q&&(!s||(s!==q&&s.indexOf(q)<0&&q.indexOf(s)<0)))return 'other';
        if(w===null)return state;
        \(press)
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
                        if answer is in {"done", "same", "on", "off", "all", "one", "kept"} then return answer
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
    /// After a press the site is looked at again: shuffle and repeat answer with their new state.
    static func run(_ control: Control, title: String, want: Bool?) async -> (outcome: Outcome, site: Site?) {
        var best: (outcome: Outcome, site: Site?) = (.notab, nil)
        for site in Site.allCases {
            var answer = await safari([javaScript(for: site, control: control, title: title, want: want), site.rawValue])
            if answer == .done, let want {
                try? await Task.sleep(nanoseconds: control == .like ? 1_500_000_000 : 500_000_000)
                let after = await safari([javaScript(for: site, control: control, title: title, want: nil), site.rawValue])
                if control != .like, after.settled { answer = after }
                // Signed out, the site only asks to sign in instead of liking.
                if control == .like, after == (want ? .off : .on) { answer = .rejected }
            }
            if answer.settled || [.rejected, .needsJavaScript, .needsAutomation].contains(answer) { return (answer, site) }
            if answer != .notab { best = (answer, site) }
        }
        return best
    }

    private static func safari(_ arguments: [String]) async -> Outcome {
        await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", appleScript] + arguments
            let output = Pipe(), errors = Pipe()
            process.standardOutput = output
            process.standardError = errors
            do { try process.run() } catch { return Outcome.failed }
            let out = output.fileHandleForReading.readDataToEndOfFile()
            let err = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return outcome(output: String(decoding: out, as: UTF8.self), error: String(decoding: err, as: UTF8.self))
        }.value
    }

    /// One short line for the player. `want` is what was asked for.
    static func message(_ outcome: Outcome, control: Control, site: Site?, want: Bool?) -> String {
        let name = site?.name ?? "SoundCloud"
        switch outcome {
        case .done:
            guard control == .like else { return "Готово в \(name)" }
            return want == false ? "Лайк убран из \(name)" : "♥ Лайк поставлен в \(name)"
        case .same: return want == false ? "Лайка в \(name) и не было" : "♥ Уже в лайках \(name)"
        case .on, .off, .all, .one:
            if want == nil { return "Всё готово: вижу кнопки в \(name)" }
            if control == .shuffle { return outcome == .on ? "Перемешивание включено" : "Перемешивание выключено" }
            return outcome == .one ? "Повтор одного трека" : outcome == .all ? "Повтор всей очереди" : "Повтор выключен"
        case .rejected: return "\(name) не принял лайк. Вы вошли?"
        case .kept: return "Убрать лайк можно только в самом Spotify"
        case .notab: return "Нет вкладки SoundCloud или Spotify в Safari"
        case .nobar, .other: return want == nil ? "Включите трек на вкладке \(name)" : "Этот трек не найден на вкладке \(name)"
        case .needsJavaScript: return "Включите JavaScript из Apple Events в Safari"
        case .needsAutomation: return "Разрешите Notch Studio управлять Safari"
        case .failed: return "Не получилось связаться с Safari"
        }
    }
}
