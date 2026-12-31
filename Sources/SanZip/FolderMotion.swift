import SwiftUI

private struct PlayfulKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var playful: Bool {
        get { self[PlayfulKey.self] }
        set { self[PlayfulKey.self] = newValue }
    }
}

enum Antic: Int, CaseIterable {
    case kitten, plane, saucer, fish, orbit, party, landing

    var duration: Double {
        switch self {
        case .landing: 0.95
        case .kitten: 3.3
        case .saucer, .orbit: 2.65
        case .fish, .plane, .party: 2.15
        }
    }
}

func smooth(_ low: Double, _ high: Double, _ value: Double) -> Double {
    let u = min(1, max(0, (value - low) / (high - low)))
    return u * u * (3 - 2 * u)
}

struct FolderFrame {
    var pose = FolderPose()
    var angle = 0.0
    var y = 0.0
    var squash = 0.0

    init(effect: Antic, t: Double) {
        let envelope = smooth(0, 0.18, t) * (1 - smooth(0.76, 1, t))
        let wave = sin(.pi * 2 * t)
        switch effect {
        case .kitten:
            pose.kitten = smooth(0.05, 0.24, t) * (1 - smooth(0.81, 0.97, t))
            pose.blink = max(0, 1 - abs(t - 0.36) * 46, 1 - abs(t - 0.71) * 49)
            pose.gaze = smooth(0.27, 0.32, t) - 2 * smooth(0.5, 0.57, t) + smooth(0.73, 0.78, t)
            pose.fan = 0.6 * pose.kitten
            angle = -3 * pose.gaze
            pose.zipper = 16 * pose.kitten
        case .plane:
            pose.lift = 27 * sin(.pi * min(1, t * 3))
            pose.fan = envelope * 0.65
            angle = -6 * wave * envelope
        case .saucer:
            let beam = smooth(0.15, 0.38, t) * (1 - smooth(0.62, 0.82, t))
            pose.lift = beam * (19 + sin(27 * t) * 4)
            pose.zipper = -23 * beam
            angle = beam * 3 * sin(t * 19)
            y = -7 * beam
        case .fish:
            angle = envelope * 5 * wave
            pose.zipper = envelope * wave * 14
            pose.fan = envelope * 0.35
        case .orbit:
            angle = 8 * wave * envelope
            pose.fan = 0.52 * envelope
            pose.zipper = sin(6 * .pi * t) * envelope * 19
            y = -6 * envelope
        case .party:
            pose.lift = 21 * envelope
            pose.fan = 0.8 * envelope
            squash = sin(16 * t) * exp(-5 * t) * 0.2
            angle = 7 * sin(20 * t) * exp(-4 * t)
        case .landing:
            y = -26 * (1 - smooth(0, 0.33, t)) - 5 * sin(.pi * min(1, max(0, (t - 0.33) * 3)))
            squash = 0.08 * cos(16 * (t - 0.33)) * exp(-8 * abs(t - 0.33))
            pose.zipper = 18 * exp(-4 * t) * sin(16 * t)
            pose.fan = envelope * 0.48
            pose.lift = 11 * envelope
        }
    }

    init(holdingAt time: Double) {
        pose.fan = 1.05
        pose.lift = 21 + 4 * sin(time * 4)
        pose.zipper = 17 + 3 * sin(time * 6)
        angle = sin(time * 3.2) * 2
    }
}

struct PlayfulFolder: View {
    let height: CGFloat
    let targeted: Bool
    @Environment(\.playful) private var enabled
    @Environment(\.controlActiveState) private var active
    @ViewState private var effect = Antic.landing
    @ViewState private var start = Date()
    @ViewState private var playing = true

    var body: some View {
        let live = enabled && active != .inactive
        let moving = live && (playing || targeted)
        TimelineView(.animation(minimumInterval: 1.0 / 45, paused: !moving)) { clock in
            let elapsed = max(0, clock.date.timeIntervalSince(start))
            let t = moving ? min(1, elapsed / effect.duration) : 1
            let frame = targeted && live ? FolderFrame(holdingAt: elapsed) : FolderFrame(effect: effect, t: t)
            FolderArtwork(pose: frame.pose)
                .frame(width: height * 1.2, height: height)
                .scaleEffect(x: 1 + frame.squash, y: 1 - frame.squash, anchor: .bottom)
                .rotationEffect(.degrees(frame.angle), anchor: .bottom)
                .offset(y: frame.y)
                .overlay {
                    if moving && !targeted {
                        PaperTheatre(effect: effect, t: t)
                            .frame(width: height * 4.2, height: height * 2.3)
                            .allowsHitTesting(false)
                    }
                }
        }
        .frame(width: height * 1.2, height: height)
        .contentShape(.rect)
        .onTapGesture { if live && !targeted { next() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("拉链文件夹")
        .accessibilityHint(enabled ? "点按播放小动画" : "")
        .accessibilityAction { if enabled { next() } }
        .task(id: effect) {
            guard enabled else { return }
            start = .now
            playing = true
            do {
                try await Task.sleep(for: .seconds(effect.duration))
                playing = false
            } catch { return }
        }
        // The drawing clock is stopped between short visits, including while
        // the window is in the background or a panel has taken focus.
        .task(id: live && !targeted) {
            guard live && !targeted else { return }
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(19))
                    if !playing { next() }
                }
            } catch { return }
        }
    }

    private func next() {
        effect = Antic(rawValue: (effect.rawValue + 1) % Antic.landing.rawValue) ?? .kitten
    }
}

struct WorkingFolder: View {
    let operation: Operation
    @Environment(\.playful) private var enabled
    @Environment(\.controlActiveState) private var active
    @ViewState private var start = Date()

    var body: some View {
        let moving = enabled && active != .inactive
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { clock in
            let time = clock.date.timeIntervalSince(start)
            let wave = sin(time * 4)
            let pose = FolderPose(fan: 0.3 + 0.2 * wave, lift: 6 + 5 * wave, zipper: 19 * sin(time * 5))
            FolderArtwork(pose: moving ? pose : FolderPose())
                .frame(height: 112)
                .overlay {
                    if moving {
                        Canvas { context, size in
                            switch operation {
                            case .compress, .extract, .extractHere, .edit:
                                let packing = if case .compress = operation { true } else { false }
                                for i in 0..<4 {
                                    let phase = (time * 0.84 + Double(i) / 4).truncatingRemainder(dividingBy: 1)
                                    let u = packing ? 1 - phase : phase
                                    let x = size.width / 2 + sin(2.5 * Double(i) + u * 2) * (18 + 53 * u)
                                    context.drawLayer { layer in
                                        layer.opacity = 0.92 * sin(.pi * u)
                                        layer.translateBy(x: x, y: size.height * 0.48 - 71 * u)
                                        layer.rotate(by: .degrees(85 * u - 35))
                                        PaperTheatre.sheet(&layer, i)
                                    }
                                }
                            case .verify, .inspect, .quickLook, .hash, .hashMember, .unlockDrag:
                                let y = size.height * 0.58 + 39 * wave
                                let beam = Path(roundedRect: CGRect(x: 52, y: y, width: size.width - 104, height: 2), cornerRadius: 1)
                                context.addFilter(.shadow(color: .cyan, radius: 4))
                                context.fill(beam, with: .color(.white))
                            }
                        }.frame(width: 245, height: 198).allowsHitTesting(false)
                    }
                }
        }
    }
}

struct PasswordNudge: GeometryEffect {
    var attempt: Double
    var animatableData: Double {
        get { attempt }
        set { attempt = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let u = attempt.truncatingRemainder(dividingBy: 1)
        let x = sin(u * .pi * 6) * 7 * (1 - u)
        return ProjectionTransform(CGAffineTransform(translationX: x, y: 0))
    }
}

struct DropHighlight: View {
    @Environment(\.playful) private var enabled

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !enabled)) { clock in
            let phase = enabled ? clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 39 : 0
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [8, 5], dashPhase: -phase))
                .background(.tint.opacity(0.06), in: .rect(cornerRadius: 22))
        }
    }
}

struct SuccessBadge: View {
    @Environment(\.playful) private var enabled
    @ViewState private var arrived = false
    @ViewState private var start = Date()
    @ViewState private var celebrating = false

    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 38, weight: .semibold, design: .rounded))
            .foregroundStyle(.green).frame(width: 90, height: 90)
            .glassEffect(.regular.tint(.green.opacity(0.15)), in: .circle)
            .rotationEffect(.degrees(arrived || !enabled ? 0 : -22))
            .scaleEffect(arrived || !enabled ? 1 : 0.58)
            .background {
                if enabled && celebrating {
                    TimelineView(.animation(minimumInterval: 1.0 / 45)) { time in
                        let t = min(1, max(0, time.date.timeIntervalSince(start) / 1.6))
                        PaperTheatre(effect: .party, t: t)
                    }
                    .frame(width: 720, height: 390).allowsHitTesting(false)
                }
            }
            .task {
                guard enabled else { return }
                start = Date()
                celebrating = true
                withAnimation(.spring(duration: 0.55, bounce: 0.42)) { arrived = true }
                try? await Task.sleep(for: .seconds(1.65))
                celebrating = false
            }
    }
}
