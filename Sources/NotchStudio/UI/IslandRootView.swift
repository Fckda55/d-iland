import SwiftUI
import WebKit
import AppKit

struct IslandRootView: View {
    let geometry: NotchGeometry
    @EnvironmentObject private var model: AppModel
    @State private var aiProvider = AIProvider.gemini

    private var shape: UnevenRoundedRectangle {
        let radius: CGFloat = model.isExpanded ? 28 : 12
        return UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: radius, bottomTrailingRadius: radius, topTrailingRadius: 0, style: .continuous)
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.isExpanded {
                expandedContent
                    .padding(.horizontal, 18)
                    .padding(.top, geometry.notchHeight)
                    .padding(.bottom, 15)
                    .transition(.opacity)
            } else {
                compactContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(shape.fill(Color.black))
                .clipShape(shape)
        .animation(model.reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.88), value: model.isExpanded)
        .environment(\.colorScheme, .dark)
    }

    /// Content lives in the two wings; the middle is hidden by the camera housing.
    private var compactContent: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(Companion.emoji(model.character)).font(.system(size: 14))
                if model.musicPlaying { Image(systemName: "waveform").foregroundStyle(model.accent).symbolEffect(.variableColor.iterative, isActive: !model.reduceMotion) }
            }.frame(width: NotchGeometry.wingWidth)
            Color.clear.frame(width: geometry.notchWidth)
            Group {
                if model.timerRunning { Text(countdownText).foregroundStyle(model.accent) }
                else if model.batteryPercent > 0 { Text("\(model.batteryPercent)%").foregroundStyle(.white.opacity(0.7)) }
                else { Circle().fill(model.accent).frame(width: 6, height: 6) }
            }.font(.system(size: 10, weight: .medium, design: .rounded)).frame(width: NotchGeometry.wingWidth)
        }
        .frame(height: geometry.notchHeight)
        .contentShape(Rectangle())
        .onTapGesture { model.isExpanded = true }
    }

    private var countdownText: String { String(format: "%d:%02d", model.timerSeconds / 60, model.timerSeconds % 60) }

    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("NOTCH STUDIO").font(.system(size: 9, weight: .bold, design: .rounded)).tracking(2).foregroundStyle(model.accent)
                    Text("Центр управления").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                }
                Spacer()
                Button { SettingsWindow.show() } label: { Image(systemName: "gearshape").font(.system(size: 14)).foregroundStyle(.white.opacity(0.8)).padding(8).background(.white.opacity(0.08), in: Circle()) }.buttonStyle(.plain)
            }
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: 6) {
                ForEach(model.visibleModules) { item in
                    Button { model.activeModule = item } label: { Image(systemName: item.icon).font(.system(size: 13, weight: .medium)).foregroundStyle(model.activeModule == item ? .black : .white.opacity(0.78)).frame(width: 44).padding(.vertical, 9).background(model.activeModule == item ? model.accent : .white.opacity(0.07), in: RoundedRectangle(cornerRadius: 11)) }.buttonStyle(.plain).help(item.rawValue)
                }
              }
            }
            ScrollView {
                if model.visibleModules.isEmpty { Text("Все модули выключены. Включите их в настройках.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)) }
                else { moduleBody.frame(maxWidth: .infinity, alignment: .leading) }
            }.scrollIndicators(.hidden)
            HStack { Text("\(model.wifiName)").lineLimit(1); Spacer(); Label("\(model.batteryPercent)%", systemImage: model.isCharging ? "battery.100percent.bolt" : "battery.75percent") }.font(.system(size: 9)).foregroundStyle(.white.opacity(0.42))
        }
        .padding(.top, 8)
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
        case .calendar: systemTile("Календарь и встречи", detail: "События macOS Calendar", icon: "calendar", action: { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app")) })
        case .shelf: systemTile("Загрузки", detail: "Открыть папку «Загрузки» в Finder", icon: "tray.and.arrow.down", action: { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory()+"/Downloads")) })
        case .mirror: systemTile("Камера-зеркало", detail: "Откройте Photo Booth для просмотра камеры", icon: "camera", action: { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Photo Booth.app")) })
        case .hud: volumeView
        case .screenshots: systemTile("Снимок экрана", detail: "Выберите область системным инструментом macOS", icon: "viewfinder", action: { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-i", "-c"]; try? p.run() })
        case .screenRecording: systemTile("Запись экрана", detail: "Открыть настройки разрешения (сама запись ещё не реализована)", icon: "record.circle", action: { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) })
        case .developer: systemTile("Инструменты разработчика", detail: "Открыть Терминал (связь с Codex / OpenCode ещё не реализована)", icon: "terminal", action: { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")) })
        case .characters: charactersView
        case .menuBar: systemTile("Универсальный доступ", detail: "Открыть настройки разрешения (поиск по меню ещё не реализован)", icon: "menubar.rectangle", action: { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) })
        }
    }
    private var musicView: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(colors: [model.accent.opacity(0.8), .purple.opacity(0.55), .black], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 54, height: 54)
                    .overlay(Image(systemName: "music.note").font(.system(size: 23)).foregroundStyle(.white))
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.musicTitle).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                    Text(model.musicArtist).font(.system(size: 10)).foregroundStyle(.white.opacity(0.58)).lineLimit(1)
                    Text(model.musicSource.isEmpty ? "Apple Music / Spotify" : model.musicSource).font(.system(size: 8, weight: .medium)).foregroundStyle(model.accent)
                }
                Spacer(minLength: 0)
            }
            HStack {
                Button { model.mediaCommand("previous track") } label: { Image(systemName: "backward.fill").font(.system(size: 13)) }
                Spacer()
                Button { model.mediaCommand(model.musicPlaying ? "pause" : "play") } label: {
                    Image(systemName: model.musicPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(model.accent, in: Circle())
                        .foregroundStyle(.black)
                }
                Spacer()
                Button { model.mediaCommand("next track") } label: { Image(systemName: "forward.fill").font(.system(size: 13)) }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.9))
            HStack(spacing: 7) {
                Image(systemName: "speaker.fill").foregroundStyle(.white.opacity(0.48))
                Slider(value: $model.systemVolume, in: 0...100, onEditingChanged: { _ in model.setSystemVolume(model.systemVolume) })
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.white.opacity(0.48))
            }
            .font(.system(size: 9))
            Button("Обновить информацию о треке") { model.refreshMusic() }
                .font(.system(size: 9))
                .foregroundStyle(model.accent)
                .buttonStyle(.plain)
        }
        .padding(10)
        .frame(maxWidth: 306)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.07), lineWidth: 0.7))
        .frame(maxWidth: .infinity, alignment: .center)
    }
    private var weatherView: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let w = model.weather {
                HStack { VStack(alignment: .leading) { Text("Кишинёв · Open-Meteo").font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)); Text("\(Int(w.temp.rounded()))°").font(.system(size: 42, weight: .light)).foregroundStyle(.white) }; Spacer(); Image(systemName: "cloud.sun.fill").font(.system(size: 42)).foregroundStyle(model.accent) }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) { weatherCell("Ветер", "\(Int(w.wind)) км/ч", "location.north.fill"); weatherCell("Влажность", "\(w.humidity)%", "humidity.fill"); weatherCell("Давление", "\(Int(w.pressure))", "gauge"); weatherCell("Восход", String(w.sunrise.suffix(5)), "sunrise.fill"); weatherCell("Закат", String(w.sunset.suffix(5)), "sunset.fill"); weatherCell("UV", String(format: "%.1f", w.uv), "sun.max.fill") }
            } else if model.weatherFailed { Text("Не удалось загрузить погоду. Проверьте интернет.").foregroundStyle(.white.opacity(0.6)) }
            else { ProgressView().tint(model.accent); Text("Загружаем погоду…").foregroundStyle(.white.opacity(0.6)) }
            Button("Обновить") { model.loadWeather() }.buttonStyle(.plain).foregroundStyle(model.accent).font(.system(size: 10))
        }.padding(14).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 20))
    }
    private func weatherCell(_ title: String, _ value: String, _ icon: String) -> some View { VStack(alignment: .leading, spacing: 5) { Image(systemName: icon).foregroundStyle(model.accent); Text(value).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white); Text(title).font(.system(size: 9)).foregroundStyle(.white.opacity(0.48)) }.frame(maxWidth: .infinity, alignment: .leading).padding(9).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12)) }
    private var connectivityView: some View { VStack(spacing: 9) { systemTile("Wi-Fi", detail: model.wifiName, icon: "wifi") { model.openSystemSettings("com.apple.wifi") }; systemTile("Bluetooth", detail: "Устройства и наушники", icon: "dot.radiowaves.left.and.right") { model.openSystemSettings("com.apple.BluetoothSettings") }; systemTile("VPN", detail: "Сетевые подключения", icon: "network") { model.openSystemSettings("com.apple.Network-Settings.extension") } } }
    private var aiView: some View {
        VStack(spacing: 8) {
            HStack {
                Picker("Сервис", selection: $aiProvider) { ForEach(AIProvider.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                Button { NSWorkspace.shared.open(aiProvider.url) } label: { Image(systemName: "arrow.up.right.square") }.buttonStyle(.plain).foregroundStyle(model.accent)
            }
            AIWebView(provider: aiProvider).frame(height: 205).clipShape(RoundedRectangle(cornerRadius: 12))
            Text("Войдите в свой аккаунт в окне сервиса. Некоторые провайдеры могут запрещать авторизацию во встроенном браузере — тогда используйте кнопку открытия в браузере.").font(.system(size: 9)).foregroundStyle(.white.opacity(0.5))
        }.padding(10).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 18))
    }
    private var notesView: some View { VStack(alignment: .leading, spacing: 10) { TextEditor(text: $model.notes).font(.system(size: 12)).scrollContentBackground(.hidden).foregroundStyle(.white).frame(height: 110).padding(8).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12)); HStack { Text("Сохраняется автоматически").foregroundStyle(.white.opacity(0.5)); Spacer(); Button(model.timerRunning ? "Стоп" : "Таймер 5 мин") { model.timerRunning ? model.stopTimer() : model.startTimer() } }.font(.system(size: 10)).tint(model.accent); if model.timerRunning { Text("Осталось: \(model.timerSeconds / 60):\(String(format: "%02d", model.timerSeconds % 60))").foregroundStyle(.white) } }.padding(12).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 18)) }
    private var batteryView: some View { systemTile("Батарея MacBook", detail: "\(model.batteryPercent)% · \(model.isCharging ? "Питание подключено" : "Работа от аккумулятора")", icon: "battery.100percent") { model.refreshBattery() } }
    private var clipboardView: some View { VStack(alignment: .leading, spacing: 8) { Text("Последние скопированные тексты").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white); ForEach(Array(model.clipboardItems.prefix(6).enumerated()), id: \.offset) { _, item in Button { model.copyClipboard(item) } label: { Text(item).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).padding(8).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9)) }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.8)) } }.font(.system(size: 10)) }
    private var volumeView: some View { VStack { HStack { Image(systemName: "speaker.fill"); Slider(value: $model.systemVolume, in: 0...100, onEditingChanged: { _ in model.setSystemVolume(model.systemVolume) }); Text("\(Int(model.systemVolume))%") }; Text("Регулируется системная громкость macOS. Раздельная громкость каждого приложения требует виртуального аудиодрайвера.").font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)) }.padding(12).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14)) }
    private var charactersView: some View { VStack(alignment: .leading, spacing: 8) { Text("Персонажи острова").foregroundStyle(.white); LazyVGrid(columns: [GridItem(.adaptive(minimum: 70))]) { ForEach(Companion.all, id: \.self) { c in Button { model.character = c } label: { VStack { Text(Companion.emoji(c)).font(.system(size: 25)); Text(c).font(.system(size: 9)) }.frame(maxWidth: .infinity).padding(7).background(model.character == c ? model.accent.opacity(0.25) : .white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10)) }.buttonStyle(.plain).foregroundStyle(.white) } } }.font(.system(size: 10)) }
    private func systemTile(_ title: String, detail: String, icon: String, action: @escaping () -> Void = {}) -> some View { Button(action: action) { HStack(spacing: 12) { Image(systemName: icon).font(.system(size: 17)).foregroundStyle(model.accent).frame(width: 32); VStack(alignment: .leading, spacing: 3) { Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white); Text(detail).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)).lineLimit(2) }; Spacer(); Image(systemName: "arrow.up.right").foregroundStyle(.white.opacity(0.35)) }.padding(12).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14)) }.buttonStyle(.plain) }
}
