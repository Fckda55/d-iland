import SwiftUI

/// Something shown under the closed island without opening it.
enum IslandBanner: Equatable {
    case prompter, subtitles(String), lyrics(String), hud(IslandHUD)
    static let maxWidth: CGFloat = 500

    var size: CGSize {
        switch self {
        case .prompter: Prompter.size
        case .subtitles: CGSize(width: Self.maxWidth, height: 54)
        case .lyrics: CGSize(width: 420, height: 30)
        case .hud(.volume): CGSize(width: 0, height: 24)
        case .hud(.message): CGSize(width: 0, height: 28)
        }
    }

    /// Changing text keeps the same view; a different kind of banner cross-fades.
    var kind: String {
        switch self {
        case .prompter: "prompter"
        case .subtitles: "subtitles"
        case .lyrics: "lyrics"
        case .hud(.volume): "volume"
        case .hud(.message): "message"
        }
    }
}

struct BannerView: View {
    let banner: IslandBanner

    var body: some View {
        switch banner {
        case .prompter: PrompterBanner()
        case .subtitles(let text):
            Text(text).font(.system(size: 14, weight: .medium)).foregroundStyle(.white).multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.8)
                .padding(.horizontal, 22).padding(.bottom, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentTransition(.opacity).animation(.easeOut(duration: 0.18), value: text)
        case .lyrics(let text):
            Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.65)
                .padding(.horizontal, 22).padding(.bottom, 4)
                .id(text)
                .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .move(edge: .top).combined(with: .opacity)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: text)
        case .hud(.volume(let level)):
            HStack(spacing: 8) {
                Image(systemName: level <= 0 ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 10)).frame(width: 16)
                GeometryReader { proxy in
                    Capsule().fill(.white.opacity(0.2))
                        .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: proxy.size.width * level) }
                }.frame(height: 5)
                Text("\(Int((level * 100).rounded()))").font(.system(size: 10, weight: .medium, design: .rounded)).monospacedDigit().frame(width: 22, alignment: .trailing)
            }
            .foregroundStyle(.white).padding(.horizontal, 22).padding(.bottom, 6)
        case .hud(.message(let icon, let text)):
            Label(text, systemImage: icon).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                .padding(.horizontal, 20).padding(.bottom, 4)
        }
    }
}

/// The script, one line at a time under the camera, with controls on hover.
struct PrompterBanner: View {
    @ObservedObject private var prompter = Prompter.shared

    var body: some View {
        ZStack(alignment: .top) {
            TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
                let line = prompter.layout.line(atWord: prompter.word)
                let height = prompter.fontSize * Prompter.lineSpacing
                VStack(spacing: 0) {
                    ForEach(Array(prompter.layout.lines.enumerated()), id: \.offset) { index, item in
                        Text(item.text).font(.system(size: prompter.fontSize, weight: .semibold)).lineLimit(1).fixedSize()
                            .foregroundStyle(.white.opacity(Double(index) + 1 <= line ? 0.28 : 1))
                            .frame(height: height)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .top)
                // The current line stays near the top, closest to the lens.
                .offset(y: -max(0, line - 0.5) * height)
            }
            .frame(height: Prompter.size.height - 12, alignment: .top)
            .clipped()
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.6), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            .contentShape(Rectangle())
            .onTapGesture { prompter.togglePause() }

            if prompter.controlsVisible || !prompter.note.isEmpty {
                VStack {
                    Spacer()
                    HStack(spacing: 4) {
                        if !prompter.note.isEmpty { Text(prompter.note).font(.system(size: 10)).foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 6) }
                        if prompter.controlsVisible {
                            control("backward.end.fill", "Сначала") { prompter.restart() }
                            control("chevron.up", "Строка назад") { prompter.skip(lines: -1) }
                            control(prompter.isPaused ? "play.fill" : "pause.fill", "Пауза") { prompter.togglePause() }
                            control("chevron.down", "Строка вперёд") { prompter.skip(lines: 1) }
                            control("xmark", "Закрыть") { prompter.stop() }
                        }
                    }
                    .padding(4).background(.black.opacity(0.75), in: Capsule()).overlay(Capsule().strokeBorder(.white.opacity(0.15)))
                    .padding(.bottom, 10)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: prompter.controlsVisible)
    }

    private func control(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 11, weight: .semibold)).frame(width: 28, height: 22).contentShape(Rectangle()) }
            .buttonStyle(BounceButtonStyle()).foregroundStyle(.white).help(help)
    }
}
