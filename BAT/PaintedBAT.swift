import SwiftUI

enum PetArtwork: String, CaseIterable {
    case painted = "Painted BAT"
    case original = "Original BAT"

    var stageSize: CGSize {
        switch self {
        case .painted: CGSize(width: 210, height: 250)
        case .original: CGSize(width: 180, height: 190)
        }
    }
}

struct PaintedBATPose {
    // Times are measured from the interaction, so every jump starts on the ground.
    static let takeoff = 0.24
    static let flightTime = 0.68
    static let jumpDuration = takeoff + flightTime + 0.26
    static let apex: CGFloat = 63

    var lift: CGFloat = 0
    var compression: CGFloat = 0
    var lean: Double = 0
    var leftWing: Double = 40
    var rightWing: Double = 40

    static func jump(at seconds: TimeInterval) -> Self {
        let t = max(0, seconds)
        var pose = Self()
        if t < takeoff {
            let dip = pow(sin(.pi * t / takeoff), 2)
            pose.compression = 0.085 * dip
            pose.leftWing += 12 * dip
        } else if t < takeoff + flightTime {
            let flight = (t - takeoff) / flightTime
            pose.lift = apex * 4 * flight * (1 - flight)
            // Wings open on ascent and sweep down as the feet return to earth.
            pose.leftWing -= 70 * pow(sin(.pi * flight), 2)
        } else if t < jumpDuration {
            let landing = (t - takeoff - flightTime) / (jumpDuration - takeoff - flightTime)
            let impact = sin(.pi * landing) * pow(1 - landing, 2)
            pose.compression = 0.24 * impact
            pose.leftWing += 32 * impact
        }
        pose.rightWing = pose.leftWing
        return pose
    }

    static func sample(_ state: PetAnimationState, seconds: TimeInterval) -> Self {
        var pose = Self()
        let breath = sin(seconds * 2.4)
        pose.compression = 0.009 * breath
        switch state {
        case .idle:
            pose.leftWing += 2.2 * breath
            pose.rightWing = pose.leftWing
        case .waving:
            let reach = min(max(seconds / 0.18, 0), 1)
            pose.rightWing -= reach * (57 + 18 * sin(seconds * 13))
            pose.lean = -3 * reach
        case .runningRight, .runningLeft:
            let stride = sin(seconds * 12)
            pose.lift = 5 * abs(stride)
            pose.lean = state == .runningRight ? 11 : -11
            pose.leftWing += 17 * stride
            pose.rightWing -= 17 * stride
        case .waiting:
            pose.lean = -6 + breath
            pose.rightWing = 25
        case .review:
            pose.lean = 5 + 1.5 * breath
            pose.leftWing = 27 + 3 * breath
        case .running:
            pose.compression = 0.018 * sin(seconds * 13)
            pose.leftWing = 30 + 9 * sin(seconds * 5)
            pose.rightWing = 33 - 8 * sin(seconds * 5)
        case .failed:
            pose.compression = 0.065
            pose.lean = -5
            pose.leftWing = 65
            pose.rightWing = 65
        case .jumping:
            return jump(at: seconds)
        }
        return pose
    }
}

struct PaintedBATView: View {
    let state: PetAnimationState
    let startedAt: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: state == .idle ? 1 / 15 : 1 / 60,
                                paused: reduceMotion && state != .jumping)) { tick in
            let elapsed = max(0, tick.date.timeIntervalSince(startedAt))
            let pose = PaintedBATPose.sample(state, seconds: reduceMotion && state != .jumping ? 0.3 : elapsed)

            Canvas { context, size in
                let floor = CGPoint(x: size.width / 2, y: size.height - 9)
                let lift = pose.lift * (reduceMotion ? 0.18 : 1)
                let altitude = lift / PaintedBATPose.apex
                let shadowWidth = 53 - 23 * altitude
                let shadow = CGRect(x: floor.x - shadowWidth / 2, y: floor.y - 2,
                                    width: shadowWidth, height: 5 - altitude)
                context.fill(Path(ellipseIn: shadow), with: .color(.black.opacity(0.22 - 0.12 * altitude)))

                // The feet are the local origin. Only the puppet leaves the floor.
                context.translateBy(x: floor.x, y: floor.y - lift)
                context.rotate(by: .degrees(pose.lean))
                context.scaleBy(x: 1 + pose.compression / 3, y: 1 - pose.compression)
                drawWing("PaintedBATLeftWing", left: true, angle: pose.leftWing, in: context)
                drawWing("PaintedBATRightWing", left: false, angle: pose.rightWing, in: context)
                context.draw(Image("PaintedBATBody"), in: CGRect(x: -66, y: -158, width: 132, height: 158))
            }
        }
        .frame(width: PetArtwork.painted.stageSize.width, height: PetArtwork.painted.stageSize.height)
    }

    private func drawWing(_ asset: String, left: Bool, angle: Double, in context: GraphicsContext) {
        var wing = context
        wing.translateBy(x: left ? -26 : 26, y: -72)
        let rotation = reduceMotion ? 40 + (angle - 40) * 0.25 : angle
        wing.rotate(by: .degrees(left ? -rotation : rotation))
        // Both images have the shoulder joint 46% of the way down the inner edge.
        wing.draw(Image(asset), in: CGRect(x: left ? -69 : -3, y: -18, width: 72, height: 39))
    }
}
