import SwiftUI
import AppKit

/// Favorites and everything that played, with one search field for both.
struct MusicLibraryView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var history = MusicHistory.shared
    @State private var query = ""

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button { model.musicPage = .player } label: { Image(systemName: "chevron.left").frame(width: 22, height: 22).contentShape(Rectangle()) }
                    .buttonStyle(BounceButtonStyle()).help("Плеер")
                Picker("Раздел", selection: $model.libraryTab) { ForEach(LibraryTab.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden()
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
                TextField("Название или исполнитель", text: $query).textFieldStyle(.plain).foregroundStyle(.white)
                if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.5)) }
            }
            .font(.system(size: 11)).padding(.horizontal, 9).frame(height: 26).background(.white.opacity(0.1), in: Capsule())
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if model.libraryTab == .favorites { favorites } else { played }
                }
            }.scrollIndicators(.never)
        }
    }

    @ViewBuilder private var favorites: some View {
        let found = model.favorites.filter { query.isEmpty || $0.query.localizedCaseInsensitiveContains(query) }
        if found.isEmpty { empty(query.isEmpty ? "Нажмите ♥ в плеере, чтобы сохранить трек сюда" : "Ничего не найдено") }
        ForEach(found) { track in TrackRow(track: track, detail: track.source, remove: { model.removeFavorite(track) }) }
    }

    @ViewBuilder private var played: some View {
        let found = history.search(query)
        if found.isEmpty { empty(query.isEmpty ? (model.historyEnabled ? "Здесь появится всё, что играло на этом Mac" : "История выключена в настройках") : "Ничего не найдено") }
        ForEach(Array(found.enumerated()), id: \.element.id) { index, item in
            if index == 0 || !Calendar.current.isDate(item.date, inSameDayAs: found[index - 1].date) {
                Text(day(item.date)).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.5)).padding(.top, index == 0 ? 0 : 6)
            }
            TrackRow(track: item.track, detail: [item.date.formatted(date: .omitted, time: .shortened), item.track.source].filter { !$0.isEmpty }.joined(separator: " · "), remove: { history.remove(item) })
        }
    }

    private func day(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Сегодня" }
        if Calendar.current.isDateInYesterday(date) { return "Вчера" }
        return date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "ru")))
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 110)
    }
}

private struct TrackRow: View {
    @EnvironmentObject private var model: AppModel
    let track: FavoriteTrack
    let detail: String
    let remove: () -> Void

    private var saved: Bool { model.favorites.contains { $0.title == track.title && $0.artist == track.artist } }

    var body: some View {
        HStack(spacing: 9) {
            ArtworkView(image: track.thumbnail.flatMap(NSImage.init(data:)), size: 32, radius: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                Text([track.artist, detail].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5))
            }.lineLimit(1)
            Spacer(minLength: 0)
            Button { model.toggleFavorite(track) } label: {
                Image(systemName: saved ? "heart.fill" : "heart").font(.system(size: 12)).foregroundStyle(saved ? Color.pink : Color.white.opacity(0.6)).frame(width: 24, height: 26).contentShape(Rectangle())
            }.buttonStyle(BounceButtonStyle()).help(saved ? "Убрать из избранного" : "В избранное")
            Menu { actions } label: {
                Image(systemName: "ellipsis").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).frame(width: 24, height: 26)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contextMenu { actions }
    }

    @ViewBuilder private var actions: some View {
        Button("Найти на SoundCloud") { browse("https://soundcloud.com/search") }
        Button("Найти на YouTube") { browse("https://www.youtube.com/results") }
        Button("Найти в Яндекс Музыке") { browse("https://music.yandex.ru/search") }
        Button("Скопировать название") { model.copyClipboard(track.query) }
        Divider()
        Button("Удалить из списка", role: .destructive, action: remove)
    }

    private func browse(_ site: String) { if let url = track.searchURL(site) { NSWorkspace.shared.open(url) } }
}

/// Full synced lyrics; clicking a line jumps the song there.
struct LyricsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var lyrics = Lyrics.shared

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button { model.musicPage = .player } label: { Label(model.nowPlaying?.title ?? "Плеер", systemImage: "chevron.left").lineLimit(1) }.buttonStyle(BounceButtonStyle())
                Spacer(minLength: 12)
                Toggle("Под вырезом", isOn: $model.lyricsUnderNotch).toggleStyle(.switch).controlSize(.mini).fixedSize()
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
            switch lyrics.state {
            case .ready: synced
            case .loading: message("Ищу текст…")
            case .missing: message("Для этого трека текст с таймингом не найден")
            case .none: message(model.lyricsEnabled ? "Включите песню, и здесь появится её текст" : "Поиск текстов выключен в настройках")
            }
        }
    }

    private var synced: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
                        let active = index == lyrics.current
                        Text(line.text.isEmpty ? "♪" : line.text)
                            .font(.system(size: 16, weight: .bold)).foregroundStyle(.white.opacity(active ? 1 : 0.32))
                            .scaleEffect(active ? 1 : 0.94, anchor: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { model.seek(to: line.time) }
                            .id(index)
                    }
                }
                .padding(.vertical, 90)
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: lyrics.current)
            }
            .scrollIndicators(.never)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12), .init(color: .black, location: 0.85), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            .onAppear { proxy.scrollTo(lyrics.current ?? 0, anchor: .center) }
            .onChange(of: lyrics.current) { _, index in if let index { withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(index, anchor: .center) } } }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
