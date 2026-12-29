import SwiftUI

extension Tone {
    var color: Color {
        switch self {
        case .ink: .primary
        case .orange: Color(red: 1, green: 0.57, blue: 0)
        case .blue: Color(red: 0.06, green: 0.50, blue: 1)
        case .mint: Color(red: 0, green: 0.76, blue: 0.47)
        case .pink: Color(red: 0.97, green: 0.15, blue: 0.58)
        case .violet: Color(red: 0.52, green: 0.36, blue: 1)
        case .coral: Color(red: 1, green: 0.15, blue: 0.24)
        }
    }
}

private struct Silhouette: Shape {
    let kind: AvatarShape
    func path(in rect: CGRect) -> Path {
        let size = min(rect.width, rect.height)
        switch kind {
        case .orbit: return Circle().path(in: rect)
        case .tile: return RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).path(in: rect)
        case .pebble:
            var path = Path()
            path.move(to: CGPoint(x: size * 0.2, y: 0.1 * size))
            path.addCurve(
                to: CGPoint(x: 0.94 * size, y: size * 0.4),
                control1: CGPoint(x: size * 0.42, y: -0.08 * size),
                control2: CGPoint(x: size * 0.85, y: 0.09 * size))
            path.addCurve(
                to: CGPoint(x: size * 0.3, y: size * 0.94),
                control1: CGPoint(x: 1.13 * size, y: 0.87 * size),
                control2: CGPoint(x: 0.63 * size, y: 1.06 * size))
            path.addCurve(
                to: CGPoint(x: size * 0.2, y: 0.1 * size),
                control1: CGPoint(x: -0.01 * size, y: 0.86 * size),
                control2: CGPoint(x: -0.11 * size, y: 0.32 * size))
            return path
        case .bloom, .puff, .drop:
            let count: Double = kind == .bloom ? 4 : (kind == .drop ? 3 : 7)
            let amount = kind == .bloom ? 0.16 : (kind == .drop ? 0.125 : 0.075)
            var path = Path()
            for step in 0...100 {
                let angle = 2 * Double.pi * Double(step) / 100.0
                let radius = 0.5 * size * ((1 - amount) + amount * cos(count * angle))
                let point = CGPoint(x: rect.midX + sin(angle) * radius, y: rect.midY - cos(angle) * radius)
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
            return path
        }
    }
}

struct BotFace: View {
    var avatar: Avatar
    var size: CGFloat = 52
    var tilt: Double = -24

    var body: some View {
        ZStack {
            Silhouette(kind: avatar.shape).fill(avatar.tone.color)
            HStack(spacing: size * 0.1) {
                ForEach(0..<2, id: \.self) { _ in
                    Capsule().frame(width: size * 0.095, height: size * 0.216)
                }
            }
            .foregroundStyle(avatar.tone == .ink ? Color(uiColor: .systemBackground) : .white)
            .offset(y: size * 0.01)
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(tilt))
        .accessibilityHidden(true)
    }
}

struct Portrait: View {
    let room: Room
    var size: CGFloat = 50
    @Environment(Workshop.self) private var app

    var body: some View {
        if room.isGroup, !room.members.isEmpty {
            ZStack {
                ForEach(Array(room.members.prefix(3).enumerated()), id: \.element) { index, member in
                    let offsets =
                        room.members.count > 2
                        ? [CGPoint(x: -0.21, y: 0.17), CGPoint(x: 0.21, y: 0.17), CGPoint(x: 0, y: -0.23)]
                        : [CGPoint(x: -0.2, y: -0.17), CGPoint(x: 0.2, y: 0.17)]
                    BotFace(
                        avatar: app.room(member)?.avatar ?? Avatar(), size: size * 0.6,
                        tilt: index == 0 ? -20 : 16
                    )
                    .offset(x: offsets[index].x * size, y: offsets[index].y * size)
                }
            }
            .frame(width: size, height: size)
        } else {
            BotFace(avatar: room.avatar, size: size)
        }
    }
}

struct WelcomeView: View {
    let start: () -> Void
    let connect: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene

    // Drive only the five decorative faces on screen. A perpetual
    // Core Animation transaction must not outlive the welcome view.
    private func face(
        _ tone: Tone, _ shape: AvatarShape, at point: CGPoint, _ angle: Double, size: CGFloat, time: Double
    ) -> some View {
        let phase = (time - angle.magnitude / 32) * .pi / 3.8
        return BotFace(avatar: .init(tone: tone, shape: shape), size: size, tilt: angle)
            .position(point)
            .offset(y: reduceMotion ? 0 : -6 * cos(phase))
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            let scale = min(width, height) / 390
            ZStack {
                if height > 450 {
                    TimelineView(
                        .animation(minimumInterval: 1.0 / 24, paused: reduceMotion || scene != .active)
                    ) { clock in
                        let time = clock.date.timeIntervalSinceReferenceDate
                        ZStack {
                            face(
                                .mint, .orbit, at: CGPoint(x: width * 0.14, y: height * 0.11), 28,
                                size: 65 * scale, time: time)
                            face(
                                .orange, .bloom, at: CGPoint(x: width * 0.79, y: height * 0.2), -12,
                                size: 81 * scale, time: time)
                            face(
                                .coral, .pebble, at: CGPoint(x: width * 0.06, y: height * 0.77), -24,
                                size: 78 * scale, time: time)
                            face(
                                .blue, .puff, at: CGPoint(x: width * 0.97, y: height * 0.83), 22,
                                size: 94 * scale, time: time)
                            face(
                                .pink, .puff, at: CGPoint(x: width * 0.52, y: height * 1.01), 0,
                                size: 94 * scale, time: time)
                        }
                    }
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
                ViewThatFits(in: .vertical) {
                    introduction
                    ScrollView { introduction }
                }
                .padding(.horizontal, 32)
                .frame(maxWidth: 480)
                .frame(width: width, height: height)
            }
        }
        .background(Color(uiColor: .systemBackground))
    }

    private var introduction: some View {
        VStack(spacing: 10) {
            Text("Open Bot")
                .font(.largeTitle.weight(.semibold)).tracking(-1)
                .accessibilityAddTraits(.isHeader)
            Text("On-device AI. No server or account required.")
                .font(.title3).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).lineSpacing(2).frame(maxWidth: 280)
                .padding(.bottom, 38)
            Button(action: start) {
                Text("Use on device").fontWeight(.medium)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Color.primary, in: Capsule())
                    .foregroundStyle(Color(uiColor: .systemBackground))
            }
            .buttonStyle(.plain).accessibilityIdentifier("welcome.start")
            Button(action: connect) {
                Text("Connect a model")
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Color.primary.opacity(0.07), in: Capsule())
            }
            .buttonStyle(.plain).accessibilityIdentifier("welcome.models")
        }
    }
}
