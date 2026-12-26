import SwiftUI

struct PillButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 11, weight: .medium)).foregroundStyle(prominent ? .black : .white).lineLimit(1)
            .padding(.horizontal, 12).frame(height: 28)
            .background(prominent ? .white : .white.opacity(0.14), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.94 : 1).animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct SubtitlesView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var subtitles = Subtitles.shared

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 6) {
                language($subtitles.source, SpokenLanguage.sources)
                Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                language($subtitles.target, SpokenLanguage.targets)
                Spacer(minLength: 0)
            }
            if subtitles.pack == .download {
                HStack {
                    Text("Перевод работает на самом Mac. Один раз скачайте языковой пакет.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
                    Spacer(minLength: 6)
                    Button("Скачать") { model.settingsSection = .subtitles; SettingsWindow.show() }.buttonStyle(PillButtonStyle())
                }
                .padding(10).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            transcript
            HStack(spacing: 8) {
                Text(status).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5)).lineLimit(2)
                Spacer(minLength: 0)
                if !subtitles.phrases.isEmpty {
                    icon("doc.on.doc", "Скопировать перевод") { subtitles.copyTranscript() }
                    icon("trash", "Очистить") { subtitles.clear() }
                }
                Button(subtitles.isActive ? "Стоп" : "Начать") { subtitles.toggle() }
                    .buttonStyle(PillButtonStyle(prominent: !subtitles.isActive)).fixedSize().disabled(subtitles.pack == .unsupported)
            }
        }
        .task { await subtitles.refreshPack() }
    }

    private func icon(_ name: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 12)).frame(width: 26, height: 26).contentShape(Rectangle()) }
            .buttonStyle(BounceButtonStyle()).foregroundStyle(.white.opacity(0.75)).help(help)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if subtitles.phrases.isEmpty {
                        Text("Включите видео или созвон и нажмите «Начать». Перевод появится под вырезом, а здесь останется весь текст.")
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).padding(.top, 4)
                    }
                    ForEach(subtitles.phrases) { phrase in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(phrase.translated).font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                            if phrase.original != phrase.translated { Text(phrase.original).font(.system(size: 10)).foregroundStyle(.white.opacity(0.45)) }
                        }.textSelection(.enabled).id(phrase.id)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            .onChange(of: subtitles.phrases.last?.id) { _, id in if let id { withAnimation { proxy.scrollTo(id, anchor: .bottom) } } }
        }
    }

    private var status: String {
        switch subtitles.state {
        case .off: subtitles.pack == .unsupported ? "Эта пара языков не поддерживается" : "Звук не записывается и не покидает Mac"
        case .starting(let text), .failed(let text): text
        case .listening: "Слушаю звук Mac"
        }
    }

    private func language(_ selection: Binding<String>, _ options: [SpokenLanguage]) -> some View {
        Picker("Язык", selection: selection) { ForEach(options) { Text($0.title).tag($0.id) } }.labelsHidden().controlSize(.small).fixedSize()
    }
}

struct PrompterView: View {
    @ObservedObject private var prompter = Prompter.shared

    var body: some View {
        VStack(spacing: 9) {
            TextEditor(text: $prompter.text)
                .font(.system(size: 12)).scrollContentBackground(.hidden).scrollIndicators(.never).foregroundStyle(.white)
                .padding(8).frame(maxHeight: .infinity)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if prompter.text.isEmpty { Text("Вставьте текст, который будете читать на камеру").font(.system(size: 12)).foregroundStyle(.white.opacity(0.4)).padding(.leading, 13).padding(.top, 8).allowsHitTesting(false) }
                }
            HStack(spacing: 14) {
                slider("textformat.size", $prompter.fontSize, 15...30, "\(Int(prompter.fontSize))")
                slider("speedometer", $prompter.wordsPerMinute, 60...260, "\(Int(prompter.wordsPerMinute))").opacity(prompter.followVoice ? 0.4 : 1).help("Слов в минуту")
            }
            HStack {
                Toggle("Следовать за голосом", isOn: $prompter.followVoice).toggleStyle(.switch).controlSize(.mini).font(.system(size: 11)).foregroundStyle(.white)
                Spacer()
                Button("Начать") { prompter.start() }.buttonStyle(PillButtonStyle(prominent: true))
                    .disabled(prompter.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func slider(_ icon: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ label: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11))
            Slider(value: value, in: range).controlSize(.mini)
            Text(label).font(.system(size: 10)).monospacedDigit().frame(width: 24, alignment: .trailing)
        }.foregroundStyle(.white.opacity(0.75))
    }
}

struct AgentsView: View {
    @ObservedObject private var monitor = AgentMonitor.shared

    var body: some View {
        if monitor.sessions.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "cpu").font(.system(size: 22, weight: .light))
                Text("Сейчас никто не работает").font(.system(size: 12, weight: .medium))
                Text("Видны Claude Code и Codex на этом Mac, чаты из вкладки «ИИ-чат» и команды Claude на этом Mac. Работу только на сервере увидеть нельзя.").font(.system(size: 10)).multilineTextAlignment(.center)
            }
            .foregroundStyle(.white.opacity(0.55)).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView { VStack(spacing: 6) { ForEach(monitor.sessions) { row($0) } } }.scrollIndicators(.never)
        }
    }

    private func row(_ session: AgentSession) -> some View {
        Button { monitor.open(session) } label: {
            HStack(spacing: 10) {
                Group {
                    switch session.state {
                    case .working: ThinkingDots()
                    case .waiting: Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
                    case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                }.frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.tool.rawValue).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    Text([session.project, title(session.state)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
                }.lineLimit(1)
                Spacer()
                Text(session.updated, style: .time).font(.system(size: 10)).monospacedDigit().foregroundStyle(.white.opacity(0.4))
            }
            .padding(.horizontal, 10).frame(height: 40).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Открыть")
    }

    private func title(_ state: AgentSession.State) -> String {
        switch state { case .working: "работает"; case .waiting: "похоже, ждёт вас"; case .done: "закончил" }
    }
}
