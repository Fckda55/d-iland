import SwiftUI
import WebKit
import AppKit

struct IslandRootView: View {
    let geometry: NotchGeometry
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var subtitles = Subtitles.shared
    @ObservedObject private var prompter = Prompter.shared
    @ObservedObject private var lyrics = Lyrics.shared
    @ObservedObject private var agents = AgentMonitor.shared
    @Namespace private var tabs
    @State private var hoveredTab: IslandModule?
    @State private var hoverSwitch: Task<Void, Never>?

    private var open: Bool { model.isExpanded }
    private var openSize: CGSize { geometry.expandedSize(bodyHeight: model.openBodyHeight, scale: model.islandScale) }
    private var shape: NotchShape { NotchShape(ear: open ? 10 : 6, radius: open ? CGFloat(model.cornerRadius) : (banner == nil ? 11 : 20)) }
    private var spring: Animation? {
        model.reduceMotion ? nil : model.motionStyle.animation(opening: open, duration: model.animationDuration)
    }
    /// The one thing worth showing under the closed island, most important first.
    private var banner: IslandBanner? {
        guard !open else { return nil }
        if prompter.isRunning { return .prompter }
        if let hud = model.hud { return .hud(hud) }
        if !subtitles.banner.isEmpty { return .subtitles(subtitles.banner) }
        guard let track = model.nowPlaying, track.playing else { return nil }
        if model.announcing { return .hud(.message(icon: "music.note", text: [track.title, track.artist].filter { !$0.isEmpty }.joined(separator: " — "))) }
        if model.lyricsUnderNotch, !lyrics.currentText.isEmpty { return .lyrics(lyrics.currentText) }
        return nil
    }
    private var closedSize: CGSize { geometry.closedSize(banner: banner?.size) }
    private var swell: Bool { model.isHovering && !open && !model.reduceMotion }

    var body: some View {
        let size = open ? openSize : closedSize
        ZStack(alignment: .top) {
            IslandBackground(open: open, shape: shape, notchHeight: geometry.notchHeight,
                             artwork: model.activeModule == .music && model.artworkGlow ? model.artwork : nil,
                             style: model.glassStyle, tint: model.glassTint)
            compactContent
                .frame(width: geometry.compactSize.width, height: geometry.notchHeight)
                .opacity(open ? 0 : 1)
                .blur(radius: open ? 8 : 0)
                .allowsHitTesting(!open)
            if let banner {
                BannerView(banner: banner)
                    .frame(width: closedSize.width, height: banner.size.height)
                    .padding(.top, geometry.notchHeight)
                    .id(banner.kind)
                    .transition(.modifier(active: Reveal(progress: 0), identity: Reveal(progress: 1)))
            }
            if open {
                expandedContent
                    .frame(width: openSize.width, height: openSize.height, alignment: .top)
                    .transition(.asymmetric(
                        insertion: .modifier(active: Reveal(progress: 0), identity: Reveal(progress: 1)).animation(model.reduceMotion ? nil : .spring(response: model.animationDuration * 0.9, dampingFraction: 1).delay(model.animationDuration * 0.15)),
                        removal: .modifier(active: Reveal(progress: 0), identity: Reveal(progress: 1)).animation(.easeIn(duration: 0.14))))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(shape)
        .scaleEffect(x: swell ? 1.05 : 1, y: swell ? 1.14 : 1, anchor: .top)
        .shadow(color: .black.opacity(open && model.showShadow ? 0.35 : 0), radius: 16, y: 8)
        .animation(.spring(response: 0.32, dampingFraction: 0.72), value: swell)
        .animation(spring, value: open)
        .animation(spring, value: model.activeModule)
        .animation(spring, value: model.musicPage)
        .animation(model.reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.84), value: banner?.size)
        .dropDestination(for: URL.self) { urls, _ in
            model.addToShelf(urls)
            return true
        } isTargeted: { if $0 { model.revealShelf() } }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .focusEffectDisabled()
        .environment(\.colorScheme, .dark)
    }

    /// Content lives in the two wings; the middle is hidden by the camera housing.
    private var compactContent: some View {
        HStack(spacing: 0) {
            Group {
                switch model.leftWing {
                case .auto:
                    if model.nowPlaying?.playing == true { ArtworkView(image: model.artwork, size: 20, radius: 6) }
                    else { CompanionView(name: model.character, size: 14, mood: model.companionMood) }
                case .character: CompanionView(name: model.character, size: 14, mood: model.companionMood)
                case .none: Color.clear
                }
            }.frame(width: NotchGeometry.wingWidth)
            Color.clear.frame(width: geometry.notchWidth)
            Group {
                switch model.rightWing {
                case .auto:
                    if model.timerRunning { Text(countdownText) }
                    else if subtitles.isActive { Image(systemName: "captions.bubble.fill").font(.system(size: 12)) }
                    else if agents.waiting { Image(systemName: "hand.raised.fill").font(.system(size: 12)).foregroundStyle(.orange) }
                    else if agents.working { ThinkingDots() }
                    else if model.nowPlaying?.playing == true { EqualizerBars(active: !model.reduceMotion && !open) }
                    else if model.batteryPercent > 0 { Text("\(model.batteryPercent)%").opacity(0.7) }
                case .battery: if model.batteryPercent > 0 { Text("\(model.batteryPercent)%").opacity(0.7) }
                case .clock: TimelineView(.everyMinute) { Text($0.date, format: .dateTime.hour().minute()) }
                case .character: CompanionView(name: model.character, size: 14, mood: model.companionMood)
                case .none: Color.clear
                }
            }.font(.system(size: 10, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.white).frame(width: NotchGeometry.wingWidth)
        }
        .contentShape(Rectangle())
        .onTapGesture { model.isExpanded = true }
    }

    private var countdownText: String { String(format: "%d:%02d", model.timerSeconds / 60, model.timerSeconds % 60) }

    private var headerText: String {
        if case .volume(let level) = model.hud { return "Громкость \(Int((level * 100).rounded()))%" }
        if case .message(_, let text) = model.hud { return text }
        return model.timerRunning ? countdownText : model.activeModule.shortTitle
    }

    private var expandedContent: some View {
        VStack(spacing: 10) {
            // This row sits beside the camera housing, so it costs no extra height.
            // Two equal wings, so the title and the gear get the same room on both sides of the camera.
            HStack(spacing: 0) {
                Text(headerText)
                    .font(.system(size: 11, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: geometry.notchWidth)
                HStack(spacing: 4) {
                    if model.batteryPercent > 0 {
                        Text("\(model.batteryPercent)%").font(.system(size: 11, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.white.opacity(0.4)).lineLimit(1).fixedSize()
                    }
                    Button { SettingsWindow.show() } label: {
                        Image(systemName: "gearshape.fill").font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).frame(width: 22, height: 26).contentShape(Rectangle())
                    }.buttonStyle(BounceButtonStyle()).help("Настройки")
                }.frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, -6)
            .frame(height: geometry.notchHeight)

            if !(model.activeModule == .music && (model.musicPage == .cover || model.musicPage == .lyrics)) { tabBar.transition(.opacity) }

            if model.activeModule == .music {
                switch model.musicPage {
                case .library: MusicLibraryView().transition(.opacity)
                case .lyrics: LyricsView().transition(.opacity)
                case .player, .cover: musicView.transition(.opacity)
                }
            } else if model.activeModule == .ai {
                aiView
            } else if model.activeModule == .shelf {
                ShelfView()
            } else if model.activeModule == .mirror {
                MirrorView()
            } else if model.activeModule == .subtitles {
                SubtitlesView()
            } else if model.activeModule == .prompter {
                PrompterView()
            } else if model.activeModule == .agents {
                AgentsView()
            } else {
                ScrollView { moduleBody.frame(maxWidth: .infinity, alignment: .leading) }.scrollIndicators(.never)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 14)
    }

    private var tabBar: some View {
        ViewThatFits(in: .horizontal) {
            tabRow(flexible: true)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) { tabRow(flexible: false) }
                    .onAppear { proxy.scrollTo(model.activeModule, anchor: .center) }
                    .onChange(of: model.activeModule) { _, item in withAnimation { proxy.scrollTo(item, anchor: .center) } }
            }
        }
        .frame(height: 30)
    }

    private func tabRow(flexible: Bool) -> some View {
        HStack(spacing: 1) {
            ForEach(model.visibleModules) { item in
                let selected = model.activeModule == item
                Button { model.activeModule = item } label: {
                    Image(systemName: item.icon)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(selected ? 1 : 0.5))
                        .frame(minWidth: flexible ? 25 : 38, maxWidth: flexible ? .infinity : nil, minHeight: 30)
                        .background { if selected { Capsule().fill(.white.opacity(0.17)).matchedGeometryEffect(id: "tab", in: tabs) } }
                        .contentShape(Rectangle())
                }.buttonStyle(BounceButtonStyle()).help(item.rawValue).id(item)
                    .onHover { inside in hover(item, inside) }
            }
        }
    }

    /// Resting the pointer on a tab opens it; passing over on the way down does not.
    private func hover(_ item: IslandModule, _ inside: Bool) {
        guard inside else { if hoveredTab == item { hoveredTab = nil; hoverSwitch?.cancel() }; return }
        hoveredTab = item
        hoverSwitch?.cancel()
        hoverSwitch = Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            if !Task.isCancelled, model.activeModule != item { model.activeModule = item }
        }
    }

    @ViewBuilder private var moduleBody: some View {
        switch model.activeModule {
        case .music: musicView
        case .weather: weatherView
        case .connectivity: connectivityView
        case .ai: aiView
        case .notes: notesView
        case .battery: batteryView
        case .clipboard: clipboardView
        case .calendar: systemTile("Календарь и встречи", detail: "Открыть Календарь", icon: "calendar", action: { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app")) })
        case .shelf, .mirror, .subtitles, .prompter, .agents: EmptyView()
        case .hud: volumeView
        case .screenshots: systemTile("Снимок экрана", detail: "Выберите область — снимок попадёт в буфер обмена", icon: "viewfinder", action: { model.isExpanded = false; let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-i", "-c"]; try? p.run() })
        case .screenRecording: systemTile("Запись экрана", detail: "Открыть панель записи экрана macOS", icon: "record.circle", action: { model.isExpanded = false; NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app")) })
        case .developer: systemTile("Инструменты разработчика", detail: "Открыть Терминал (статус Claude Code и Codex — на вкладке «Статус ИИ»)", icon: "terminal", action: { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")) })
        case .characters: charactersView
        case .menuBar: systemTile("Универсальный доступ", detail: "Открыть настройки разрешения (поиск по меню ещё не реализован)", icon: "menubar.rectangle", action: { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) })
        }
    }
    private func timerChip(_ text: String) -> some View {
        Text(text).monospacedDigit().foregroundStyle(.white).padding(.horizontal, 10).frame(height: 24).background(.white.opacity(0.14), in: Capsule())
    }

    /// The player and the full cover are one layout, so the artwork grows instead of being swapped.
    private var musicView: some View {
        let track = model.nowPlaying
        let playing = track?.playing == true
        let cover = model.musicPage == .cover
        let layout = cover ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        return VStack(spacing: 8) {
            layout {
                ArtworkView(image: model.artwork, size: cover ? 176 : 52, radius: cover ? 22 : 12)
                    .shadow(color: .black.opacity(cover ? 0.4 : 0), radius: 14, y: 6)
                    .scaleEffect(playing ? 1 : 0.92)
                    .animation(.spring(response: 0.4, dampingFraction: 0.6), value: playing)
                    .contentShape(Rectangle())
                    .onTapGesture { if track != nil { model.musicPage = cover ? .player : .cover } }
                    .help(cover ? "Свернуть обложку" : "Открыть обложку")
                VStack(alignment: cover ? .center : .leading, spacing: 2) {
                    Text(track?.title ?? "Ничего не играет").font(.system(size: cover ? 14 : 13, weight: .semibold)).foregroundStyle(.white)
                    Text(track?.artist ?? "Включите музыку в любом приложении").font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                    if let note = model.siteNote { Text(note).font(.system(size: 9, weight: .medium)).foregroundStyle(.pink).minimumScaleFactor(0.8) }
                    else if !cover && !model.musicSource.isEmpty { Text(model.musicSource).font(.system(size: 9)).foregroundStyle(.white.opacity(0.4)) }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: cover ? .center : .leading)
                .contentShape(Rectangle())
                .onTapGesture { model.openPlayer() }
                .help(model.musicSource.isEmpty ? "" : "Открыть \(model.musicSource)")
                if !cover {
                    CompanionView(name: model.character, size: 20, mood: playing ? .dancing : model.companionMood).frame(width: 30)
                    EqualizerBars(active: playing && !model.reduceMotion)
                }
            }
            TrackProgress()
            HStack(spacing: 0) {
                Button { model.toggleFavorite() } label: {
                    Image(systemName: model.isFavorite ? "heart.fill" : "heart")
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(model.isFavorite ? Color.pink : Color.white.opacity(0.7))
                        .font(.system(size: 14)).frame(width: 28, height: 30).contentShape(Rectangle())
                }.help(model.isFavorite ? "Убрать из избранного" : "В избранное").disabled(track == nil)
                Button { model.musicPage = .lyrics } label: {
                    Image(systemName: "quote.bubble").font(.system(size: 14)).foregroundStyle(.white.opacity(lyrics.state == .ready ? 0.9 : 0.4)).frame(width: 28, height: 30).contentShape(Rectangle())
                }.help("Текст песни").disabled(track == nil)
                Spacer()
                HStack(spacing: 6) {
                    modeButton("shuffle", on: model.shuffleOn, help: "Перемешать") { model.toggleShuffle() }
                    Button { model.media(.previous) } label: { Image(systemName: "backward.fill").font(.system(size: 15)).frame(width: 28, height: 30).contentShape(Rectangle()) }
                    Button { model.media(.toggle) } label: {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .contentTransition(.symbolEffect(.replace))
                            .font(.system(size: 21)).frame(width: 36, height: 30).contentShape(Rectangle())
                    }
                    Button { model.media(.next) } label: { Image(systemName: "forward.fill").font(.system(size: 15)).frame(width: 28, height: 30).contentShape(Rectangle()) }
                    modeButton(model.repeatMode == .one ? "repeat.1" : "repeat", on: model.repeatMode != .off, help: "Повтор") { model.cycleRepeat() }
                }.disabled(track == nil).opacity(track == nil ? 0.35 : 1)
                Spacer()
                Button { model.libraryTab = .history; model.musicPage = .library } label: {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)).frame(width: 28, height: 30).contentShape(Rectangle())
                }.help("Что играло")
                Button { model.libraryTab = .favorites; model.musicPage = .library } label: {
                    Image(systemName: "music.note.list").font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)).frame(width: 28, height: 30).contentShape(Rectangle())
                }.help("Избранное")
            }
            .buttonStyle(BounceButtonStyle())
            .foregroundStyle(.white)
        }
        .onAppear { model.refreshSiteControls() }
    }

    private func modeButton(_ icon: String, on: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(on ? model.accent : Color.white.opacity(0.45))
                .frame(width: 28, height: 30).contentShape(Rectangle())
        }.help(help)
    }

    private var weatherView: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let w = model.weather {
                HStack { VStack(alignment: .leading) { Text("Кишинёв · Open-Meteo").font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)); Text("\(Int(w.temp.rounded()))°").font(.system(size: 34, weight: .light)).foregroundStyle(.white) }; Spacer(); Image(systemName: "cloud.sun.fill").symbolRenderingMode(.multicolor).font(.system(size: 32)).foregroundStyle(model.accent) }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) { weatherCell("Ветер", "\(Int(w.wind)) км/ч", "location.north.fill"); weatherCell("Влажность", "\(w.humidity)%", "humidity.fill"); weatherCell("Давление", "\(Int(w.pressure))", "gauge"); weatherCell("Восход", String(w.sunrise.suffix(5)), "sunrise.fill"); weatherCell("Закат", String(w.sunset.suffix(5)), "sunset.fill"); weatherCell("UV", String(format: "%.1f", w.uv), "sun.max.fill") }
            } else if model.weatherFailed { Text("Не удалось загрузить погоду. Проверьте интернет.").foregroundStyle(.white.opacity(0.6)) }
            else { ProgressView().tint(model.accent); Text("Загружаем погоду…").foregroundStyle(.white.opacity(0.6)) }
            if model.weather == nil && model.weatherFailed { Button("Повторить") { model.loadWeather() }.buttonStyle(.plain).foregroundStyle(model.accent).font(.system(size: 11)) }
        }
    }
    private func weatherCell(_ title: String, _ value: String, _ icon: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(.white.opacity(0.8)).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(value).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                Text(title).font(.system(size: 9)).foregroundStyle(.white.opacity(0.55))
            }.lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).frame(height: 42).background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    private var connectivityView: some View { VStack(spacing: 9) { systemTile("Wi-Fi", detail: model.wifiName, icon: "wifi") { model.openSystemSettings("com.apple.wifi-settings-extension") }; systemTile("Bluetooth", detail: "Устройства и наушники", icon: "dot.radiowaves.left.and.right") { model.openSystemSettings("com.apple.BluetoothSettings") }; systemTile("VPN", detail: "Сетевые подключения", icon: "network") { model.openSystemSettings("com.apple.Network-Settings.extension") } } }
    private var aiView: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Picker("Сервис", selection: $model.aiProvider) { ForEach(AIProvider.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden()
                Button { AIWebStore.reload(model.aiProvider) } label: { Image(systemName: "arrow.clockwise") }.help("Начать заново")
                Button { NSWorkspace.shared.open(model.aiProvider.url) } label: { Image(systemName: "safari") }.help("Открыть в браузере")
            }
            .buttonStyle(BounceButtonStyle()).font(.system(size: 12)).foregroundStyle(.white.opacity(0.8))
            AIWebView(provider: model.aiProvider)
                .frame(height: 230)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
    private var notesView: some View {
        VStack(spacing: 10) {
            TextEditor(text: $model.notes)
                .font(.system(size: 12)).scrollContentBackground(.hidden).scrollIndicators(.never).foregroundStyle(.white)
                .frame(height: 112).padding(8)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            HStack {
                Label("Таймер, мин", systemImage: "timer").foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                Spacer()
                if model.timerRunning {
                    Button { model.stopTimer() } label: { timerChip("Стоп \(countdownText)") }.buttonStyle(BounceButtonStyle())
                } else {
                    ForEach([5, 15, 25, 60], id: \.self) { minutes in
                        Button { model.startTimer(seconds: minutes * 60) } label: { timerChip("\(minutes)") }
                            .buttonStyle(BounceButtonStyle()).help("Таймер на \(minutes) мин")
                    }
                }
            }.font(.system(size: 11))
        }
    }
    private var batteryView: some View { systemTile("Батарея MacBook", detail: "\(model.batteryPercent)% · \(model.isCharging ? "Питание подключено" : "Работа от аккумулятора")", icon: "battery.100percent") { model.refreshBattery() } }
    private var clipboardView: some View { VStack(alignment: .leading, spacing: 8) { if model.clipboardItems.isEmpty { Text("Скопированные тексты появятся здесь").foregroundStyle(.white.opacity(0.6)) }; ForEach(Array(model.clipboardItems.prefix(6).enumerated()), id: \.offset) { _, item in Button { model.copyClipboard(item); model.flash(.message(icon: "doc.on.doc", text: "Скопировано")) } label: { Text(item).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).padding(8).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9)) }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.8)) } }.font(.system(size: 10)) }
    private var volumeView: some View { VStack { HStack { Image(systemName: "speaker.fill"); Slider(value: $model.systemVolume, in: 0...100, onEditingChanged: { _ in model.setSystemVolume(model.systemVolume) }); Text("\(Int(model.systemVolume))%") }; Text("Регулируется системная громкость macOS. Раздельная громкость каждого приложения требует виртуального аудиодрайвера.").font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)) }.padding(12).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14)) }
    private var charactersView: some View { VStack(alignment: .leading, spacing: 8) { Text("Персонажи острова").foregroundStyle(.white); LazyVGrid(columns: [GridItem(.adaptive(minimum: 70))]) { ForEach(Companion.all, id: \.self) { c in Button { model.character = c } label: { VStack { CompanionView(name: c, size: 25, mood: model.character == c ? .dancing : .calm).frame(height: 32); Text(c).font(.system(size: 9)) }.frame(maxWidth: .infinity).padding(7).background(model.character == c ? model.accent.opacity(0.25) : .white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10)) }.buttonStyle(.plain).foregroundStyle(.white) } } }.font(.system(size: 10)) }
    private func systemTile(_ title: String, detail: String, icon: String, action: @escaping () -> Void = {}) -> some View { Button(action: action) { HStack(spacing: 12) { Image(systemName: icon).font(.system(size: 17)).foregroundStyle(model.accent).frame(width: 32); VStack(alignment: .leading, spacing: 3) { Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white); Text(detail).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)).lineLimit(2) }; Spacer(); Image(systemName: "arrow.up.right").foregroundStyle(.white.opacity(0.35)) }.padding(12).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14)) }.buttonStyle(.plain) }
}
