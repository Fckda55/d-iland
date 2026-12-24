import SwiftUI
import ServiceManagement

struct SettingsRootView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selected = "Общие"
    @State private var loginMessage = ""
    private let sections = ["Общие", "Остров", "Модули", "Внешний вид", "Разрешения"]
    var body: some View {
        NavigationSplitView {
            List(sections, id: \.self, selection: $selected) { s in Label(s, systemImage: icon(s)).tag(s) }
                .listStyle(.sidebar).navigationTitle("Notch Studio")
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    switch selected {
                    case "Общие": general
                    case "Остров": island
                    case "Модули": modules
                    case "Внешний вид": appearance
                    default: permissions
                    }
                }.padding(26).frame(maxWidth: 720, alignment: .leading)
            }.background(Color(nsColor: .windowBackgroundColor))
        }.frame(minWidth: 820, minHeight: 620)
    }
    private var general: some View {
        VStack(alignment: .leading, spacing: 18) {
            header("Общие", "Запуск и поведение приложения")
            Toggle("Раскрывать остров при наведении", isOn: $model.hoverEnabled)
            Toggle("Уменьшить анимации", isOn: $model.reduceMotion)
            VStack(alignment: .leading, spacing: 7) {
                HStack { Text("Размер панели"); Spacer(); Text("\(Int(model.islandScale * 100))%").monospacedDigit().foregroundStyle(.secondary) }
                Slider(value: $model.islandScale, in: 0.72...1.0, step: 0.02)
                HStack { Text("Компактнее"); Spacer(); Text("Крупнее") }.font(.caption2).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack { Text("Плавность анимации"); Spacer(); Text(String(format: "%.2f с", model.animationDuration)).monospacedDigit().foregroundStyle(.secondary) }
                Slider(value: $model.animationDuration, in: 0.22...0.65, step: 0.01)
            }
            Button("Добавить Notch Studio в автозагрузку") { registerLoginItem() }
            if !loginMessage.isEmpty { Text(loginMessage).font(.caption).foregroundStyle(.secondary) }
            Text("Приложение работает в фоне. Закрытие окна настроек не выключает остров.").font(.footnote).foregroundStyle(.secondary)
        }
    }
    private var island: some View {
        VStack(alignment: .leading, spacing: 18) {
            header("Остров", "Поведение интерактивной области у выреза")
            Text("Остров привязывается к верхней центральной зоне дисплея и раскрывается при наведении. Геометрия safe area зависит от конкретной модели и внешнего дисплея.").font(.callout).foregroundStyle(.secondary)
            Toggle("Автоматическое раскрытие", isOn: $model.hoverEnabled)
            Toggle("Уменьшить движение", isOn: $model.reduceMotion)
            VStack(alignment: .leading, spacing: 7) {
                HStack { Text("Размер раскрытого острова"); Spacer(); Text("\(Int(model.islandScale * 100))%").foregroundStyle(.secondary) }
                Slider(value: $model.islandScale, in: 0.72...1.0, step: 0.02)
            }
            Toggle("Показывать поверх полноэкранных приложений", isOn: $model.showInFullScreen)
            Text("Подсказка: в полноэкранных приложениях macOS может управлять видимостью системных окон. Полное подавление в играх требует отдельной проверки каждого режима отображения.").font(.footnote).foregroundStyle(.secondary)
        }
    }
    private var modules: some View {
        VStack(alignment: .leading, spacing: 16) {
            header("Модули", "Включай только то, чем пользуешься")
            ForEach(IslandModule.allCases) { module in
                HStack(spacing: 12) {
                    Image(systemName: module.icon).frame(width: 25).foregroundStyle(model.accent)
                    Text(module.rawValue)
                    Spacer()
                    Toggle("", isOn: Binding(get: { model.enabledModules.contains(module) }, set: { _ in model.toggle(module) })).labelsHidden()
                }.padding(.vertical, 5)
                Divider().opacity(0.4)
            }
        }
    }
    private var appearance: some View {
        VStack(alignment: .leading, spacing: 18) {
            header("Внешний вид", "Настрой стиль острова")
            Picker("Тема", selection: $model.appearance) { ForEach(AppearanceMode.allCases) { Text($0.rawValue).tag($0) } }
            ColorPicker("Акцентный цвет", selection: $model.accent)
            Picker("Персонаж", selection: $model.character) { ForEach(Companion.all, id: \.self) { Text("\(Companion.emoji($0)) \($0)").tag($0) } }
            Text("Доступно 25 персонажей. Выбранный персонаж виден слева от выреза. Анимации и реакции пока не реализованы.").font(.footnote).foregroundStyle(.secondary)
        }
    }
    private var permissions: some View {
        VStack(alignment: .leading, spacing: 16) {
            header("Разрешения", "macOS запрашивает доступ только для соответствующих функций")
            permission("Автоматизация", "Управление Apple Music и Spotify", "com.apple.preference.security?Privacy_Automation")
            permission("Запись экрана", "Снимок области экрана", "com.apple.preference.security?Privacy_ScreenCapture")
            Text("Системные ограничения macOS нельзя безопасно обходить. Для Wi-Fi, VPN, per-app volume и некоторых плееров могут понадобиться дополнительные API или драйверы.").font(.footnote).foregroundStyle(.secondary)
        }
    }
    private func permission(_ title: String, _ detail: String, _ pane: String) -> some View { HStack { VStack(alignment: .leading, spacing: 3) { Text(title).font(.headline); Text(detail).font(.caption).foregroundStyle(.secondary) }; Spacer(); Button("Открыть настройки") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:\(pane)")!) } }.padding(.vertical, 6) }
    private func header(_ title: String, _ subtitle: String) -> some View { VStack(alignment: .leading, spacing: 4) { Text(title).font(.system(size: 26, weight: .bold)); Text(subtitle).foregroundStyle(.secondary) } }
    private func icon(_ s: String) -> String { switch s { case "Общие": "gearshape"; case "Остров": "rectangle.topthird.inset.filled"; case "Модули": "square.grid.2x2"; case "Внешний вид": "paintpalette"; default: "hand.raised" } }
    private func registerLoginItem() {
        do { try SMAppService.mainApp.register(); loginMessage = "Автозапуск включён." }
        catch { loginMessage = "Не удалось включить автозапуск: \(error.localizedDescription)" }
    }
}
