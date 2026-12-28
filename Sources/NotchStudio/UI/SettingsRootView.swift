import SwiftUI
import ServiceManagement
import Translation

enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "Общие", motion = "Анимация", look = "Внешний вид", notch = "У выреза", modules = "Модули", music = "Музыка", subtitles = "Живой перевод", ai = "ChatGPT и Claude", permissions = "Разрешения", about = "О программе"
    var id: Self { self }
    var icon: String {
        switch self {
        case .general: "gearshape"; case .motion: "wand.and.stars"; case .look: "paintpalette"; case .notch: "rectangle.topthird.inset.filled"
        case .modules: "square.grid.2x2"; case .music: "music.note"; case .subtitles: "captions.bubble"; case .ai: "sparkles"; case .permissions: "hand.raised"; case .about: "info.circle"
        }
    }
}

struct SettingsRootView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var subtitles = Subtitles.shared
    @State private var packRequest = 0
    @State private var confirmHistory = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError = ""
    @State private var signedOut = false
    @State private var confirmReset = false

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $model.settingsSection) { section in
                Label(section.rawValue, systemImage: section.icon).tag(section)
            }
            .navigationSplitViewColumnWidth(210)
        } detail: {
            let section = model.settingsSection ?? .general
            Form { content(section) }
                .formStyle(.grouped)
                .navigationTitle(section.rawValue)
        }
        .frame(minWidth: 780, minHeight: 580)
    }

    @ViewBuilder private func content(_ section: SettingsSection) -> some View {
        switch section {
        case .general: general
        case .motion: motion
        case .look: look
        case .notch: notch
        case .modules: modules
        case .music: music
        case .subtitles: translation
        case .ai: ai
        case .permissions: permissions
        case .about: about
        }
    }

    @ViewBuilder private var general: some View {
        Section {
            Toggle("Запускать при входе в систему", isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
            if !loginError.isEmpty { Text(loginError).font(.caption).foregroundStyle(.red) }
            Toggle("Показывать поверх полноэкранных приложений", isOn: $model.showInFullScreen)
            Toggle("Тактильный отклик трекпада", isOn: $model.haptics)
            Toggle("Жесты: свайп меняет трек, громкость и разделы", isOn: $model.gesturesEnabled)
            Picker("Тема окна настроек", selection: $model.appearance) { ForEach(AppearanceMode.allCases) { Text($0.rawValue).tag($0) } }
        } footer: {
            Text("Notch Studio работает в фоне. Закрытие этого окна не выключает остров; выйти можно через значок в строке меню.")
        }
        Section {
            Button("Сбросить все настройки…", role: .destructive) { confirmReset = true }
                .confirmationDialog("Вернуть все настройки по умолчанию? Заметки останутся.", isPresented: $confirmReset) {
                    Button("Сбросить", role: .destructive) { model.resetSettings() }
                }
        }
    }

    @ViewBuilder private var motion: some View {
        Section {
            Toggle("Раскрывать при наведении", isOn: $model.hoverEnabled)
            Picker("Стиль", selection: $model.motionStyle) { ForEach(MotionStyle.allCases) { Text($0.title).tag($0) } }
            slider("Длительность", $model.animationDuration, 0.3...0.8, 0.02, String(format: "%.2f с", model.animationDuration))
            slider("Задержка перед раскрытием", $model.openDelay, 0...0.6, 0.02, milliseconds(model.openDelay))
            slider("Задержка перед сворачиванием", $model.closeDelay, 0.1...1.2, 0.05, milliseconds(model.closeDelay))
            Toggle("Уменьшить движение", isOn: $model.reduceMotion)
        } header: {
            Text("Раскрытие")
        } footer: {
            Text("«Как в macOS» — пружина почти без отскока, как у системных панелей. Задержка перед раскрытием не даёт острову открываться, когда курсор просто проходит мимо.")
        }
        Section { Button("Показать раскрытие") { model.preview() } }
    }

    @ViewBuilder private var look: some View {
        Section {
            Picker("Фон панели", selection: $model.glassStyle) { ForEach(GlassStyle.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            slider("Затемнение", $model.glassTint, 0...0.8, 0.05, "\(Int(model.glassTint * 100))%").disabled(model.glassStyle == .solid)
            Toggle("Подсветка цветами обложки", isOn: $model.artworkGlow).disabled(model.glassStyle == .solid)
            Toggle("Тень под панелью", isOn: $model.showShadow)
        } header: {
            Text("Материал")
        } footer: {
            Text("Настоящий Liquid Glass доступен на macOS 26 и новее; на более старых версиях используется размытие.")
        }
        Section("Форма") {
            slider("Ширина", $model.islandScale, 0.9...1.2, 0.05, "\(Int((model.islandScale * 100).rounded()))%")
            slider("Скругление углов", $model.cornerRadius, 16...36, 1, "\(Int(model.cornerRadius)) pt")
        }
        Section("Цвет") { ColorPicker("Акцентный цвет", selection: $model.accent, supportsOpacity: false) }
        Section { Button("Показать раскрытие") { model.preview() } }
    }

    @ViewBuilder private var notch: some View {
        Section {
            Picker("Слева от выреза", selection: $model.leftWing) { ForEach(LeftWing.allCases) { Text($0.title).tag($0) } }
            Picker("Справа от выреза", selection: $model.rightWing) { ForEach(RightWing.allCases) { Text($0.title).tag($0) } }
            Toggle("Показывать название нового трека", isOn: $model.announceTracks)
        } header: { Text("Закрытый остров") }
        Section("Персонаж") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                ForEach(Companion.all, id: \.self) { name in
                    Button { model.character = name } label: {
                        Text(Companion.emoji(name)).font(.system(size: 22)).frame(maxWidth: .infinity, minHeight: 40)
                            .background(model.character == name ? model.accent.opacity(0.3) : .secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain).help(name)
                }
            }
        }
    }

    @ViewBuilder private var modules: some View {
        Section { Toggle("Открывать последнюю вкладку", isOn: $model.rememberTab) }
        Section {
            ForEach(Array(model.moduleOrder.enumerated()), id: \.element) { index, module in
                HStack(spacing: 10) {
                    Image(systemName: module.icon).frame(width: 22).foregroundStyle(model.accent)
                    Text(module.rawValue)
                    Spacer()
                    Button { model.move(module, by: -1) } label: { Image(systemName: "chevron.up") }.disabled(index == 0)
                    Button { model.move(module, by: 1) } label: { Image(systemName: "chevron.down") }.disabled(index == model.moduleOrder.count - 1)
                    Toggle("", isOn: Binding(get: { model.enabledModules.contains(module) }, set: { _ in model.toggle(module) })).labelsHidden()
                }
                .buttonStyle(.borderless)
            }
        } header: { Text("Вкладки и их порядок") } footer: { Text("Включённые вкладки показываются в панели в этом порядке.") }
    }

    @ViewBuilder private var music: some View {
        Section {
            Toggle("Не включать музыку и видео после открытия крышки", isOn: $model.pauseOnSleep)
        } header: { Text("Крышка и сон") } footer: { Text("При закрытии крышки ставится пауза. Если после открытия сайт сам начнёт играть, он тоже будет остановлен.") }

        Section {
            Toggle("Лайк, повтор и перемешивание в SoundCloud и Spotify", isOn: $model.siteControls)
            LabeledContent("Связь с Safari") { Button("Проверить") { model.checkSiteConnection() }.disabled(!model.siteControls) }
            if let note = model.siteNote { Text(note).font(.callout) }
        } header: { Text("Кнопки на сайтах") } footer: {
            Text("Один раз включите в Safari: Настройки → Дополнения → «Показывать функции для веб-разработчиков», затем вкладка «Разработчик» → «Разрешить JavaScript из Apple Events». После этого приложения, которым вы разрешили управлять Safari, смогут выполнять скрипты на открытых страницах. Вкладка с музыкой должна быть открыта.")
        }
        Section {
            Toggle("Искать тексты песен", isOn: $model.lyricsEnabled)
            Toggle("Показывать строку песни под вырезом", isOn: $model.lyricsUnderNotch).disabled(!model.lyricsEnabled)
        } header: { Text("Текст песни") } footer: {
            Text("Тексты берутся из открытой библиотеки LRCLIB. Туда отправляются только название и исполнитель трека.")
        }
        Section {
            Toggle("Двигаться под настоящий звук", isOn: $model.reactToSound)
        } header: { Text("Персонаж и полоски") } footer: {
            Text("Нужно разрешение на запись системного звука. Звук только измеряется и нигде не сохраняется. Когда выключено, движение просто ритмичное.")
        }
        Section {
            Toggle("Запоминать, что играло", isOn: $model.historyEnabled)
            Button("Очистить историю…", role: .destructive) { confirmHistory = true }
                .confirmationDialog("Удалить всю историю музыки? Избранное останется.", isPresented: $confirmHistory) {
                    Button("Удалить", role: .destructive) { MusicHistory.shared.clear() }
                }
        } header: { Text("История") } footer: { Text("Хранится только на этом Mac, последние 1000 треков.") }
    }

    @ViewBuilder private var translation: some View {
        Section {
            Picker("Язык речи", selection: $subtitles.source) { ForEach(SpokenLanguage.sources) { Text($0.title).tag($0.id) } }
            Picker("Переводить на", selection: $subtitles.target) { ForEach(SpokenLanguage.targets) { Text($0.title).tag($0.id) } }
            LabeledContent("Языковой пакет") {
                switch subtitles.pack {
                case .ready: Label("Установлен", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .download: Button("Скачать") { packRequest += 1 }
                case .unsupported: Text("Эта пара не поддерживается").foregroundStyle(.secondary)
                case .unknown: ProgressView().controlSize(.small)
                }
            }
        } footer: {
            Text("Слушает любой звук Mac: видео, созвоны, подкасты. Речь распознаётся и переводится на самом Mac. Румынский macOS пока не переводит.")
        }
        .task { await subtitles.refreshPack() }
        .modifier(PackDownloader(request: packRequest, source: subtitles.source, target: subtitles.target))
        Section { Button(subtitles.isActive ? "Остановить перевод" : "Начать перевод") { subtitles.toggle() }.disabled(subtitles.pack != .ready) }
    }

    @ViewBuilder private var ai: some View {
        Section {
            Toggle("Сообщать, когда ИИ закончил или ждёт вас", isOn: $model.agentAlerts)
        } header: { Text("Статус ИИ") } footer: {
            Text("Видит Claude Code и Codex на этом Mac, а также чаты во вкладке острова. Читается только их состояние, не переписка. Чаты в отдельном приложении Claude или в браузере остров не видит.")
        }
        Section {
            Picker("Открывать сначала", selection: $model.aiProvider) { ForEach(AIProvider.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            HStack {
                Button("Выйти из ChatGPT и Claude") { AIWebStore.signOut { signedOut = true } }
                if signedOut { Text("Готово").foregroundStyle(.secondary) }
            }
        } footer: {
            Text("Вход выполняется на сайте самого сервиса; Notch Studio не видит и не хранит пароль. Если вход через Google или Apple не открывается внутри панели, войдите по почте или откройте сервис в браузере кнопкой со значком Safari.")
        }
    }

    @ViewBuilder private var permissions: some View {
        Section {
            permission("Автоматизация", "Запасной способ управления Apple Music и Spotify", "com.apple.preference.security?Privacy_Automation")
            permission("Запись системного звука", "Живой перевод и движение под музыку", "com.apple.preference.security?Privacy_AudioCapture")
            permission("Микрофон", "Суфлёр, который следует за голосом", "com.apple.preference.security?Privacy_Microphone")
            permission("Камера", "Зеркало; работает только пока открыта его вкладка", "com.apple.preference.security?Privacy_Camera")
            permission("Запись экрана", "Снимок области экрана", "com.apple.preference.security?Privacy_ScreenCapture")
        } footer: {
            Text("macOS спрашивает разрешение только когда функция впервые нужна.")
        }
    }

    @ViewBuilder private var about: some View {
        Section {
            LabeledContent("Версия", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
            Link("Исходный код на GitHub", destination: URL(string: "https://github.com/Fckda55/d-iland")!)
        } footer: {
            Text("Музыка определяется через mediaremote-adapter (BSD 3-Clause, Jonas van den Berg). Погода — Open-Meteo. Тексты песен — LRCLIB.")
        }
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(title); Spacer(); Text(label).monospacedDigit().foregroundStyle(.secondary) }
            Slider(value: value, in: range, step: step)
        }
    }

    private func milliseconds(_ seconds: Double) -> String { "\(Int((seconds * 1000).rounded())) мс" }

    private func permission(_ title: String, _ detail: String, _ pane: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) { Text(title); Text(detail).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Button("Открыть") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:\(pane)")!) }
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = ""
        } catch {
            loginError = "Не получилось: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

/// Asks macOS to download a translation pack; the system shows its own confirmation.
private struct PackDownloader: ViewModifier {
    let request: Int
    let source: String
    let target: String

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) { content.modifier(Task15(request: request, source: source, target: target)) } else { content }
    }

    @available(macOS 15.0, *)
    private struct Task15: ViewModifier {
        let request: Int
        let source: String
        let target: String
        @State private var configuration: TranslationSession.Configuration?

        func body(content: Content) -> some View {
            content
                .translationTask(configuration) { session in
                    try? await session.prepareTranslation()
                    await Subtitles.shared.refreshPack()
                }
                .onChange(of: request) {
                    if configuration == nil {
                        configuration = .init(source: .init(identifier: String(source.prefix(2))), target: .init(identifier: String(target.prefix(2))))
                    } else {
                        configuration?.source = .init(identifier: String(source.prefix(2)))
                        configuration?.target = .init(identifier: String(target.prefix(2)))
                        configuration?.invalidate()
                    }
                }
        }
    }
}
