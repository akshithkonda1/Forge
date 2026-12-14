import Foundation
import simd

// ============================================================
// MARK: - Muscle model data
// ============================================================
//
// Everything the 3D body needs, as plain data: which muscles an exercise
// lights, where each muscle sits on the rig, and how each movement pattern
// moves the joints. `MuscleModelView` turns it into SceneKit nodes. Keeping
// it here means it is testable without a renderer, and new exercises or
// animations are data changes, not drawing code.
//
// The body is built from primitives in code. No downloaded or licensed 3D
// asset, nothing fetched at runtime, and it scales to any size.

/// How strongly the model lights a muscle.
enum MuscleEmphasis: Int, Comparable, Sendable {
    case unlit = 0
    case secondary
    case primary

    static func < (lhs: MuscleEmphasis, rhs: MuscleEmphasis) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

enum MuscleMap {
    /// Primary beats secondary. Full body and cardio light the big movers.
    static func emphasis(primary: [TargetMuscle], secondary: [TargetMuscle]) -> [TargetMuscle: MuscleEmphasis] {
        var out: [TargetMuscle: MuscleEmphasis] = [:]
        func mark(_ muscle: TargetMuscle, _ level: MuscleEmphasis) {
            for target in drawn(muscle) {
                out[target] = max(out[target] ?? .unlit, level)
            }
        }
        secondary.forEach { mark($0, .secondary) }
        primary.forEach { mark($0, .primary) }
        return out
    }

    /// The drawn muscles behind a catalog muscle. Full body and cardio are not
    /// places on the body, so they expand to the muscles that do the work.
    static func drawn(_ muscle: TargetMuscle) -> [TargetMuscle] {
        switch muscle {
        case .fullBody:
            return [.chest, .upperBack, .lats, .frontDelts, .sideDelts, .quads, .hamstrings, .glutes, .abs, .calves]
        case .cardio:
            return [.quads, .hamstrings, .glutes, .calves]
        default:
            return [muscle]
        }
    }

    /// "Works Chest and Triceps. Also Front Delts." for VoiceOver.
    static func spokenSummary(primary: [TargetMuscle], secondary: [TargetMuscle]) -> String {
        let main = primary.map(\.label)
        let also = secondary.filter { !primary.contains($0) }.map(\.label)
        var parts: [String] = []
        if !main.isEmpty { parts.append("Works \(ListFormatter.localizedString(byJoining: main)).") }
        if !also.isEmpty { parts.append("Also \(ListFormatter.localizedString(byJoining: also)).") }
        return parts.joined(separator: " ")
    }
}

// MARK: - Rig

/// Bones of the mannequin. Limbs hang down their bone's −y; the spine points up.
/// The figure faces +z (toward the camera).
enum BodyBone: String, CaseIterable, Sendable {
    case pelvis, spine, chest, neck, head
    case upperArm, forearm, thigh, shin
}

enum BodySide: Int, CaseIterable, Sendable {
    case left = 1
    case right = -1

    /// +1 or −1 on x: the outward direction for this side.
    var sign: Float { Float(rawValue) }
}

/// One muscle shape: an ellipsoid on a bone. `offset.x` is outward for paired
/// muscles and mirrored for the other side.
struct MusclePiece {
    let muscle: TargetMuscle
    let bone: BodyBone
    let offset: SIMD3<Float>
    let radii: SIMD3<Float>
    /// True: one piece per side. False: one centred piece.
    let paired: Bool
}

enum BodyRig {
    static let pelvisHeight: Float = 0.95
    static let upperArmLength: Float = 0.30
    static let forearmLength: Float = 0.27
    static let thighLength: Float = 0.44
    static let shinLength: Float = 0.43
    static let shoulderOffset = SIMD3<Float>(0.20, 0.17, 0)
    static let hipOffset = SIMD3<Float>(0.10, -0.05, 0)

    /// Where each muscle sits. Front is +z.
    static let pieces: [MusclePiece] = [
        MusclePiece(muscle: .chest, bone: .chest, offset: [0.09, 0.12, 0.09], radii: [0.085, 0.07, 0.04], paired: true),
        MusclePiece(muscle: .abs, bone: .spine, offset: [0, 0.06, 0.09], radii: [0.07, 0.13, 0.035], paired: false),
        MusclePiece(muscle: .obliques, bone: .spine, offset: [0.11, 0.05, 0.05], radii: [0.04, 0.1, 0.055], paired: true),
        MusclePiece(muscle: .traps, bone: .chest, offset: [0.08, 0.21, -0.04], radii: [0.08, 0.05, 0.045], paired: true),
        MusclePiece(muscle: .upperBack, bone: .chest, offset: [0.07, 0.11, -0.09], radii: [0.075, 0.08, 0.035], paired: true),
        MusclePiece(muscle: .lats, bone: .chest, offset: [0.13, 0.0, -0.06], radii: [0.06, 0.13, 0.045], paired: true),
        MusclePiece(muscle: .lowerBack, bone: .spine, offset: [0.045, 0.04, -0.085], radii: [0.04, 0.09, 0.03], paired: true),
        MusclePiece(muscle: .frontDelts, bone: .upperArm, offset: [0, -0.03, 0.04], radii: [0.05, 0.06, 0.035], paired: true),
        MusclePiece(muscle: .sideDelts, bone: .upperArm, offset: [0.035, -0.04, 0], radii: [0.035, 0.065, 0.05], paired: true),
        MusclePiece(muscle: .rearDelts, bone: .upperArm, offset: [0, -0.03, -0.04], radii: [0.05, 0.06, 0.035], paired: true),
        MusclePiece(muscle: .biceps, bone: .upperArm, offset: [0, -0.16, 0.035], radii: [0.04, 0.1, 0.035], paired: true),
        MusclePiece(muscle: .triceps, bone: .upperArm, offset: [0, -0.15, -0.035], radii: [0.042, 0.11, 0.035], paired: true),
        MusclePiece(muscle: .forearms, bone: .forearm, offset: [0, -0.09, 0], radii: [0.047, 0.1, 0.044], paired: true),
        MusclePiece(muscle: .glutes, bone: .pelvis, offset: [0.08, -0.03, -0.09], radii: [0.085, 0.085, 0.05], paired: true),
        MusclePiece(muscle: .hipFlexors, bone: .pelvis, offset: [0.08, -0.03, 0.08], radii: [0.045, 0.06, 0.035], paired: true),
        MusclePiece(muscle: .abductors, bone: .thigh, offset: [0.05, -0.06, 0], radii: [0.035, 0.08, 0.045], paired: true),
        MusclePiece(muscle: .quads, bone: .thigh, offset: [0, -0.2, 0.04], radii: [0.07, 0.18, 0.05], paired: true),
        MusclePiece(muscle: .hamstrings, bone: .thigh, offset: [0, -0.22, -0.04], radii: [0.065, 0.17, 0.05], paired: true),
        MusclePiece(muscle: .adductors, bone: .thigh, offset: [-0.045, -0.15, 0], radii: [0.04, 0.13, 0.045], paired: true),
        MusclePiece(muscle: .calves, bone: .shin, offset: [0, -0.13, -0.035], radii: [0.05, 0.11, 0.045], paired: true),
    ]

    /// Every muscle with a place on the body (all but full body and cardio).
    static var drawnMuscles: Set<TargetMuscle> { Set(pieces.map(\.muscle)) }
}

// MARK: - Movement

/// Joints the animation turns.
enum BodyJoint: Hashable, Sendable {
    case spine
    case shoulder(BodySide)
    case elbow(BodySide)
    case hip(BodySide)
    case knee(BodySide)
}

/// Joint rotations (Euler, radians) plus a pelvis shift.
///
/// Signs, for a limb hanging down −y: negative x swings it forward, so
/// −x is shoulder or hip flexion and elbow flexion; +x bends the knee back.
/// The spine points up, so +x leans the trunk forward. z on a shoulder is
/// abduction, already outward for both sides.
struct BodyPose: Equatable, Sendable {
    var joints: [BodyJoint: SIMD3<Float>] = [:]
    var pelvisShift: SIMD3<Float> = .zero

    static let neutral = BodyPose()

    func angle(_ joint: BodyJoint) -> SIMD3<Float> {
        joints[joint] ?? .zero
    }

    /// The same rotation on both sides. z (abduction) is mirrored outward.
    mutating func both(_ make: (BodySide) -> BodyJoint, _ angles: SIMD3<Float>) {
        for side in BodySide.allCases {
            joints[make(side)] = SIMD3(angles.x, angles.y, angles.z * side.sign)
        }
    }
}

/// Two poses the figure moves between, and how long each half takes.
struct MovementLoop: Equatable, Sendable {
    var start: BodyPose
    var end: BodyPose
    var seconds: Double = 1.2

    /// Held still under Reduce Motion: the working position.
    var still: BodyPose { end }
}

enum MovementLibrary {
    static func loop(pattern: MovementPattern, primary: [TargetMuscle]) -> MovementLoop {
        switch pattern {
        case .squat:
            var end = BodyPose()
            end.both(BodyJoint.hip, [-1.5, 0, 0])
            end.both(BodyJoint.knee, [1.7, 0, 0])
            end.both(BodyJoint.shoulder, [-1.4, 0, 0])
            end.joints[.spine] = [0.35, 0, 0]
            end.pelvisShift = [0, -0.42, -0.28]
            return MovementLoop(start: .neutral, end: end, seconds: 1.4)

        case .hinge:
            var end = BodyPose()
            end.joints[.spine] = [1.05, 0, 0]
            end.both(BodyJoint.shoulder, [-1.0, 0, 0])
            end.both(BodyJoint.knee, [0.3, 0, 0])
            end.both(BodyJoint.hip, [-0.15, 0, 0])
            end.pelvisShift = [0, -0.05, -0.12]
            return MovementLoop(start: .neutral, end: end, seconds: 1.4)

        case .lunge:
            var end = BodyPose()
            end.joints[.hip(.left)] = [-1.4, 0, 0]
            end.joints[.knee(.left)] = [1.5, 0, 0]
            end.joints[.hip(.right)] = [0.45, 0, 0]
            end.joints[.knee(.right)] = [1.4, 0, 0]
            end.pelvisShift = [0, -0.3, 0]
            return MovementLoop(start: .neutral, end: end, seconds: 1.3)

        case .horizontalPush:
            var start = BodyPose()
            start.both(BodyJoint.shoulder, [-1.1, 0, 0.35])
            start.both(BodyJoint.elbow, [-1.6, 0, 0])
            var end = BodyPose()
            end.both(BodyJoint.shoulder, [-1.55, 0, 0])
            return MovementLoop(start: start, end: end, seconds: 1.0)

        case .verticalPush:
            var start = BodyPose()
            start.both(BodyJoint.shoulder, [-2.1, 0, 0.3])
            start.both(BodyJoint.elbow, [-1.9, 0, 0])
            var end = BodyPose()
            end.both(BodyJoint.shoulder, [-3.0, 0, 0.1])
            return MovementLoop(start: start, end: end, seconds: 1.1)

        case .verticalPull:
            var start = BodyPose()
            start.both(BodyJoint.shoulder, [-3.0, 0, 0.15])
            var end = BodyPose()
            end.both(BodyJoint.shoulder, [-2.0, 0, 0.45])
            end.both(BodyJoint.elbow, [-1.9, 0, 0])
            return MovementLoop(start: start, end: end, seconds: 1.2)

        case .horizontalPull:
            var start = BodyPose()
            start.joints[.spine] = [0.3, 0, 0]
            start.both(BodyJoint.shoulder, [-1.5, 0, 0])
            var end = BodyPose()
            end.joints[.spine] = [0.3, 0, 0]
            end.both(BodyJoint.shoulder, [0.35, 0, 0])
            end.both(BodyJoint.elbow, [-1.7, 0, 0])
            return MovementLoop(start: start, end: end, seconds: 1.1)

        case .carry, .gait:
            var start = BodyPose()
            start.joints[.hip(.left)] = [-0.45, 0, 0]
            start.joints[.hip(.right)] = [0.35, 0, 0]
            start.joints[.knee(.right)] = [0.5, 0, 0]
            start.joints[.shoulder(.left)] = [0.35, 0, 0]
            start.joints[.shoulder(.right)] = [-0.35, 0, 0]
            var end = BodyPose()
            end.joints[.hip(.right)] = [-0.45, 0, 0]
            end.joints[.hip(.left)] = [0.35, 0, 0]
            end.joints[.knee(.left)] = [0.5, 0, 0]
            end.joints[.shoulder(.right)] = [0.35, 0, 0]
            end.joints[.shoulder(.left)] = [-0.35, 0, 0]
            return MovementLoop(start: start, end: end, seconds: 0.55)

        case .rotation:
            var start = BodyPose()
            start.joints[.spine] = [0, 0.6, 0]
            start.both(BodyJoint.shoulder, [-1.4, 0, 0])
            var end = start
            end.joints[.spine] = [0, -0.6, 0]
            return MovementLoop(start: start, end: end, seconds: 1.0)

        case .antiRotation:
            var start = BodyPose()
            start.both(BodyJoint.shoulder, [-1.5, 0, 0])
            start.joints[.spine] = [0, 0.05, 0]
            var end = start
            end.joints[.spine] = [0, -0.05, 0]
            return MovementLoop(start: start, end: end, seconds: 1.6)

        case .coreFlexion:
            var end = BodyPose()
            end.joints[.spine] = [0.65, 0, 0]
            end.both(BodyJoint.hip, [-0.3, 0, 0])
            end.both(BodyJoint.shoulder, [-0.6, 0, 0])
            return MovementLoop(start: .neutral, end: end, seconds: 1.1)

        case .mobility:
            var end = BodyPose()
            end.both(BodyJoint.shoulder, [-2.9, 0, 0.25])
            end.joints[.spine] = [-0.1, 0, 0]
            return MovementLoop(start: .neutral, end: end, seconds: 2.0)

        case .isolation:
            return isolation(primary.first)
        }
    }

    /// Single-joint moves follow the muscle they isolate.
    private static func isolation(_ muscle: TargetMuscle?) -> MovementLoop {
        switch muscle {
        case .triceps:
            var start = BodyPose()
            start.both(BodyJoint.shoulder, [-3.0, 0, 0])
            start.both(BodyJoint.elbow, [-2.4, 0, 0])
            var end = BodyPose()
            end.both(BodyJoint.shoulder, [-3.0, 0, 0])
            end.both(BodyJoint.elbow, [-0.15, 0, 0])
            return MovementLoop(start: start, end: end, seconds: 1.0)
        case .sideDelts, .rearDelts, .traps:
            var end = BodyPose()
            end.both(BodyJoint.shoulder, [0, 0, 1.45])
            return MovementLoop(start: .neutral, end: end, seconds: 1.0)
        case .chest:
            var start = BodyPose()
            start.both(BodyJoint.shoulder, [-1.45, 0, 1.2])
            var end = BodyPose()
            end.both(BodyJoint.shoulder, [-1.5, 0, 0])
            return MovementLoop(start: start, end: end, seconds: 1.1)
        case .quads:
            var start = BodyPose()
            start.both(BodyJoint.hip, [-1.5, 0, 0])
            start.both(BodyJoint.knee, [1.5, 0, 0])
            var end = BodyPose()
            end.both(BodyJoint.hip, [-1.5, 0, 0])
            return MovementLoop(start: start, end: end, seconds: 1.0)
        case .hamstrings:
            var end = BodyPose()
            end.both(BodyJoint.knee, [1.6, 0, 0])
            return MovementLoop(start: .neutral, end: end, seconds: 1.0)
        case .calves:
            var end = BodyPose()
            end.pelvisShift = [0, 0.07, 0]
            return MovementLoop(start: .neutral, end: end, seconds: 0.8)
        case .glutes, .abductors, .adductors, .hipFlexors:
            var end = BodyPose()
            end.joints[.hip(.left)] = [0.5, 0, 0]
            return MovementLoop(start: .neutral, end: end, seconds: 1.0)
        case .abs, .obliques, .lowerBack:
            var end = BodyPose()
            end.joints[.spine] = [0.5, 0, 0]
            return MovementLoop(start: .neutral, end: end, seconds: 1.0)
        default:
            // Biceps, forearms, and anything else: a curl.
            var end = BodyPose()
            end.both(BodyJoint.elbow, [-2.3, 0, 0])
            return MovementLoop(start: .neutral, end: end, seconds: 1.0)
        }
    }
}
