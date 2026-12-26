import SwiftUI
import AppKit

/// Island outline: concave "ears" that melt into the screen edge and round lower corners.
struct NotchShape: Shape {
    var ear: CGFloat
    var radius: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(ear, radius) }
        set { ear = newValue.first; radius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let ear = max(0, ear)
        let radius = max(0, min(radius, rect.height - ear, rect.width / 2 - ear))
        let left = rect.minX + ear, right = rect.maxX - ear
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: left, y: rect.minY + ear), control: CGPoint(x: left, y: rect.minY))
        path.addLine(to: CGPoint(x: left, y: rect.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: left + radius, y: rect.maxY), control: CGPoint(x: left, y: rect.maxY))
        path.addLine(to: CGPoint(x: right - radius, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: right, y: rect.maxY - radius), control: CGPoint(x: right, y: rect.maxY))
        path.addLine(to: CGPoint(x: right, y: rect.minY + ear))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: right, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// Solid black when closed, to match the camera housing; glass flowing out of it when open.
struct IslandBackground: View {
    let open: Bool
    let shape: NotchShape
    let notchHeight: CGFloat
    let artwork: NSImage?
    let style: GlassStyle
    let tint: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if style != .solid { glass }
                if open, style != .solid, let artwork {
                    Image(nsImage: artwork).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .blur(radius: 40).opacity(0.28)
                        .transition(.opacity)
                }
                let edge = min(1, notchHeight / max(1, proxy.size.height))
                LinearGradient(stops: [.init(color: .black, location: 0),
                                       .init(color: .black, location: edge * 0.9),
                                       .init(color: .black.opacity(tint), location: min(1, edge + 0.3)),
                                       .init(color: .black.opacity(tint * 0.4), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                Color.black.opacity(open && style != .solid ? 0 : 1)
            }
        }
    }

    @ViewBuilder private var glass: some View {
        if style == .liquid, #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular.tint(.black.opacity(tint)), in: shape)
        } else {
            BehindWindowBlur(material: style == .liquid ? .hudWindow : .fullScreenUI)
        }
    }
}

/// Plain blur: the frosted style, and Liquid Glass's stand-in on macOS 14 and 15.
private struct BehindWindowBlur: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) { view.material = material }
}

struct Reveal: ViewModifier {
    let progress: Double
    func body(content: Content) -> some View {
        content.opacity(progress).blur(radius: 10 * (1 - progress)).scaleEffect(0.9 + 0.1 * progress, anchor: .top).offset(y: -10 * (1 - progress))
    }
}

struct BounceButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.5), value: configuration.isPressed)
    }
}

struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat
    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Color.white.opacity(0.12)
                Image(systemName: "music.note").font(.system(size: size * 0.42)).foregroundStyle(.white.opacity(0.7))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// Moves to the real sound when that is allowed in settings, otherwise decoratively.
struct EqualizerBars: View {
    let active: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let measured = active ? SoundPulse.shared.levels : nil
            HStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { index in
                    let phase = Double(index)
                    let wave = measured?[index] ?? abs(sin(time * (3.1 + phase * 0.7) + phase * 1.9)) * 0.7 + abs(sin(time * 5.3 + phase)) * 0.3
                    Capsule().fill(.white.opacity(0.9)).frame(width: 2.5, height: active ? 3 + 11 * wave : 3)
                }
            }
            .frame(height: 14)
        }
    }
}

/// Heights of the bars that make up the track line. Purely decorative: it is not the track's real waveform.
enum WaveLine {
    /// 0...1. `time` is nil when nothing should move; `near` is 1 at the playhead and fades to 0 away from it.
    static func height(bar: Int, played: Bool, near: Double, time: Double?, level: Double?) -> Double {
        let i = Double(bar)
        let shape = 0.3 + 0.7 * abs(sin(i * 0.83) * 0.6 + sin(i * 0.29 + 1.7) * 0.4)
        guard let time else { return played ? shape * 0.55 : shape * 0.3 }
        guard played else { return min(1, shape * 0.3 + near * 0.25) }
        let travel = 0.5 + 0.5 * sin(time * 5.5 - i * 0.5)
        let beat = level ?? (0.5 + 0.5 * abs(sin(time * 7.3) * sin(time * 2.9)))
        return min(1, shape * (0.45 + 0.3 * travel) + near * beat * 0.65)
    }
}

struct TrackProgress: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        let playing = model.nowPlaying?.playing == true
        let moving = playing && !model.reduceMotion
        TimelineView(.animation(minimumInterval: moving ? 1 / 30 : 0.5, paused: !playing)) { context in
            let track = model.nowPlaying
            let duration = track?.duration ?? 0
            let position = track?.position(at: context.date) ?? 0
            HStack(spacing: 8) {
                Text(format(position)).frame(width: 34, alignment: .leading)
                GeometryReader { proxy in
                    wave(fraction: duration > 0 ? position / duration : 0,
                         time: moving ? context.date.timeIntervalSinceReferenceDate : nil,
                         level: moving ? SoundPulse.shared.levels.map { max($0[0], $0[1]) } : nil)
                        .contentShape(Rectangle())
                        .onTapGesture { point in
                            if duration > 0 { model.seek(to: duration * point.x / proxy.size.width) }
                        }
                }
                Text(format(duration)).frame(width: 34, alignment: .trailing)
            }
            .font(.system(size: 9, weight: .medium, design: .rounded)).monospacedDigit()
            .foregroundStyle(.white.opacity(0.5))
        }
        .frame(height: 20)
    }

    private func wave(fraction: Double, time: Double?, level: Double?) -> some View {
        let accent = model.accent
        return Canvas { context, size in
            let step = 4.0
            let count = max(1, Int(size.width / step))
            let head = size.width * min(1, max(0, fraction))
            var played = Path()
            var rest = Path()
            for bar in 0..<count {
                let x = Double(bar) * step + step / 2
                let isPlayed = x <= head
                let distance = (x - head) / 16
                let value = WaveLine.height(bar: bar, played: isPlayed, near: exp(-distance * distance), time: time, level: level)
                let height = 2.5 + (size.height - 2.5) * value
                let rect = CGRect(x: x - 1.1, y: (size.height - height) / 2, width: 2.2, height: height)
                if isPlayed { played.addRoundedRect(in: rect, cornerSize: CGSize(width: 1.1, height: 1.1)) }
                else { rest.addRoundedRect(in: rect, cornerSize: CGSize(width: 1.1, height: 1.1)) }
            }
            context.fill(rest, with: .color(.white.opacity(0.22)))
            context.fill(played, with: .linearGradient(Gradient(colors: [accent, .white]), startPoint: .zero, endPoint: CGPoint(x: max(1, head), y: 0)))
        }
    }

    private func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        return String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}
