import SwiftUI
import AppKit

enum CompanionMood: Equatable {
    case calm, dancing, sleeping, tired, thinking, alert

    static func current(playing: Bool, waiting: Bool, working: Bool, battery: Int, charging: Bool, hour: Int) -> CompanionMood {
        if waiting { return .alert }
        if playing { return .dancing }
        if working { return .thinking }
        if battery > 0, battery <= 15, !charging { return .tired }
        if hour >= 23 || hour < 7 { return .sleeping }
        return .calm
    }

    /// Slow moods redraw rarely to save the battery.
    fileprivate var frameInterval: Double {
        switch self { case .dancing, .alert: 1 / 30; case .thinking: 1 / 15; case .sleeping, .tired: 1 / 10; case .calm: 5 }
    }
}

/// The island's character. It dances to music, sleeps at night, tires with the battery and waves when an AI needs you.
struct CompanionView: View {
    @EnvironmentObject private var model: AppModel
    let name: String
    let size: CGFloat
    let mood: CompanionMood

    private struct Pose { var y = 0.0; var angle = 0.0; var stretch = 1.0 }

    var body: some View {
        if model.reduceMotion {
            figure(at: 0, pose: Pose())
        } else if mood == .calm && name != "Eyes" {
            // A small tilt every few seconds is enough to feel alive.
            TimelineView(.periodic(from: .now, by: mood.frameInterval)) { context in
                let left = Int(context.date.timeIntervalSinceReferenceDate / mood.frameInterval) % 2 == 0
                figure(at: 0, pose: Pose(angle: left ? -5 : 5)).animation(.spring(response: 0.6, dampingFraction: 0.5), value: left)
            }
        } else {
            TimelineView(.animation(minimumInterval: mood == .calm ? 1 / 15 : mood.frameInterval)) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                figure(at: time, pose: pose(at: time))
            }
        }
    }

    private func pose(at time: Double) -> Pose {
        switch mood {
        case .calm: return Pose()
        case .dancing:
            if let bass = SoundPulse.shared.levels?[0] {
                return Pose(y: -bass * size * 0.32, angle: sin(time * .pi * 2) * (4 + 12 * bass), stretch: 1 + bass * 0.12)
            }
            let hop = abs(sin(time * .pi * 2))
            return Pose(y: -hop * size * 0.16, angle: sin(time * .pi * 2) * 11, stretch: 0.94 + hop * 0.1)
        case .sleeping: return Pose(y: size * 0.05, angle: -10, stretch: 0.94 + sin(time * 1.5) * 0.04)
        case .tired: return Pose(y: size * 0.06, angle: 7 + sin(time) * 2, stretch: 0.92)
        case .thinking: return Pose(angle: sin(time * 1.7) * 9)
        case .alert:
            let hop = max(0, sin(time * 7))
            return Pose(y: -hop * size * 0.28, angle: sin(time * 14) * 7, stretch: 0.95 + hop * 0.12)
        }
    }

    private func figure(at time: Double, pose: Pose) -> some View {
        Group {
            if name == "Eyes" { LivingEyes(size: size, mood: mood, time: time) } else { Text(Companion.emoji(name)).font(.system(size: size)) }
        }
        .scaleEffect(x: 2 - pose.stretch, y: pose.stretch, anchor: .bottom)
        .rotationEffect(.degrees(pose.angle), anchor: .bottom)
        .offset(y: pose.y)
        .overlay(alignment: .topTrailing) { extra(at: time) }
        .accessibilityLabel("Персонаж \(name)")
    }

    @ViewBuilder private func extra(at time: Double) -> some View {
        let cycle = time.truncatingRemainder(dividingBy: 2.4) / 2.4
        switch mood {
        case .sleeping:
            Text("z").font(.system(size: size * 0.55, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(1 - cycle))
                .offset(x: size * (0.3 + 0.25 * cycle), y: -size * (0.1 + 0.4 * cycle))
        case .tired:
            Image(systemName: "drop.fill").font(.system(size: size * 0.36)).foregroundStyle(.cyan.opacity(1 - cycle))
                .offset(x: size * 0.22, y: size * 0.6 * cycle)
        case .alert:
            Text("!").font(.system(size: size * 0.8, weight: .heavy, design: .rounded)).foregroundStyle(.orange).offset(x: size * 0.4, y: -size * 0.15)
        case .calm, .dancing, .thinking: EmptyView()
        }
    }
}

/// Drawn eyes that follow the pointer and blink.
private struct LivingEyes: View {
    let size: CGFloat
    let mood: CompanionMood
    let time: Double

    var body: some View {
        let blink = time.truncatingRemainder(dividingBy: 4.3) < 0.13
        let closed = mood == .sleeping || (blink && time > 0)
        HStack(spacing: size * 0.12) {
            ForEach(0..<2, id: \.self) { _ in
                ZStack {
                    if closed { Capsule().fill(.white).frame(width: size * 0.5, height: max(1.5, size * 0.09)) }
                    else {
                        Ellipse().fill(.white).frame(width: size * 0.55, height: size * (mood == .tired ? 0.5 : 0.85))
                        Circle().fill(.black).frame(width: size * 0.28).offset(look)
                    }
                }.frame(width: size * 0.55, height: size * 0.9)
            }
        }
    }

    private var look: CGSize {
        guard let screen = NSScreen.main?.frame else { return .zero }
        let pointer = NSEvent.mouseLocation
        let dx = pointer.x - screen.midX, dy = screen.maxY - pointer.y
        let length = max(1, hypot(dx, dy))
        let reach = min(1, length / 220)
        return CGSize(width: dx / length * size * 0.12 * reach, height: dy / length * size * 0.22 * reach)
    }
}

struct ThinkingDots: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 12)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { index in
                    Circle().fill(.white).frame(width: 4, height: 4).opacity(0.35 + 0.65 * max(0, sin(time * 4 - Double(index) * 0.8)))
                }
            }
        }
        .help("ИИ работает")
    }
}
