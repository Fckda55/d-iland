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

struct TrackProgress: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let track = model.nowPlaying
            let duration = track?.duration ?? 0
            let position = track?.position(at: context.date) ?? 0
            HStack(spacing: 8) {
                Text(format(position)).frame(width: 34, alignment: .leading)
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(.white.opacity(0.9))
                            .frame(width: duration > 0 ? proxy.size.width * position / duration : 0)
                            .animation(.linear(duration: 0.5), value: position)
                    }
                    .frame(height: 4)
                    .frame(maxHeight: .infinity)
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
        .frame(height: 14)
    }

    private func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        return String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}
