import SceneKit
import SwiftUI
import UIKit
import ForgeCore

// ============================================================
// MARK: - Muscles worked (card)
// ============================================================

/// A 3D body that lights the muscles an exercise works and shows the movement.
/// Drag to turn it, pinch to zoom. The movement plays a few reps and then
/// holds the working position (no always-on animation); Reduce Motion shows
/// the still pose only.
struct MuscleModelCard: View {
    let definition: ExerciseDefinition
    var modelHeight: CGFloat = 300
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.forgeMinimalAnimation) private var minimalAnimation
    @State private var replay = 0

    private var animates: Bool { !(reduceMotion || minimalAnimation) }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("MUSCLES WORKED")
            MuscleModelView(definition: definition, replay: replay, animate: animates)
                .frame(height: modelHeight)
            MuscleLegend(definition: definition)
            HStack(spacing: ForgeLayout.rowGap) {
                Text("Drag to turn · pinch to zoom")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
                Spacer(minLength: ForgeLayout.pairGap)
                if animates {
                    ForgeTextLink(title: "Play movement", accent: definition.accent) {
                        replay += 1
                    }
                    .accessibilityHint("Plays \(definition.pattern.label.lowercased()) on the model")
                }
            }
        }
        .forgeContentCard()
    }
}

/// Primary and secondary muscles, in the same colours as the model.
private struct MuscleLegend: View {
    let definition: ExerciseDefinition

    private var also: [TargetMuscle] {
        definition.secondary.filter { !definition.primary.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            row(title: "Main", muscles: definition.primary, opacity: 1)
            if !also.isEmpty {
                row(title: "Also", muscles: also, opacity: MuscleSceneStyle.secondaryMix)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(MuscleMap.spokenSummary(primary: definition.primary, secondary: definition.secondary))
    }

    private func row(title: String, muscles: [TargetMuscle], opacity: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: ForgeLayout.rowGap) {
            Circle()
                .fill(definition.accent.opacity(opacity))
                .frame(width: FDS.Spacing.sm, height: FDS.Spacing.sm)
            Text(title.uppercased())
                .forgeSectionLabel()
                .foregroundStyle(Color.textTertiary)
            Text(muscles.map(\.label).joined(separator: ", "))
                .font(HomeType.body)
                .foregroundStyle(Color.textPrimary)
                .forgeWrapping()
        }
    }
}

// ============================================================
// MARK: - 3D view
// ============================================================

struct MuscleModelView: View {
    let definition: ExerciseDefinition
    var replay: Int = 0
    var animate: Bool = true

    var body: some View {
        MuscleSceneView(spec: MuscleSceneSpec(definition: definition), replay: replay, animate: animate)
            .frame(maxWidth: .infinity)
            .accessibilityElement()
            .accessibilityLabel("3D body model")
            .accessibilityValue(MuscleMap.spokenSummary(primary: definition.primary, secondary: definition.secondary))
            .accessibilityHint("Drag to turn the model. Pinch to zoom.")
    }
}

/// Everything the scene needs, so the renderer never reads app state.
struct MuscleSceneSpec {
    let id: String
    let emphasis: [TargetMuscle: MuscleEmphasis]
    let accent: UIColor
    let loop: MovementLoop

    init(definition: ExerciseDefinition) {
        id = definition.id
        emphasis = MuscleMap.emphasis(primary: definition.primary, secondary: definition.secondary)
        accent = UIColor(definition.accent)
        loop = MovementLibrary.loop(pattern: definition.pattern, primary: definition.primary)
    }
}

enum MuscleSceneStyle {
    /// How much accent a secondary muscle carries.
    static let secondaryMix: Double = 0.45
    /// Reps the movement plays before it holds.
    static let reps = 3
    static let skin = UIColor(white: 0.8, alpha: 1)
    static let quietMuscle = UIColor(white: 0.68, alpha: 1)
}

private struct MuscleSceneView: UIViewRepresentable {
    let spec: MuscleSceneSpec
    let replay: Int
    let animate: Bool

    private var key: String { "\(spec.id)|\(replay)|\(animate)" }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero, options: nil)
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.autoenablesDefaultLighting = false
        view.allowsCameraControl = true
        let control = view.defaultCameraController
        control.interactionMode = .orbitTurntable
        control.inertiaEnabled = true
        control.minimumVerticalAngle = -15
        control.maximumVerticalAngle = 35
        load(into: view, coordinator: context.coordinator)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        guard context.coordinator.key != key else { return }
        load(into: view, coordinator: context.coordinator)
    }

    private func load(into view: SCNView, coordinator: Coordinator) {
        coordinator.key = key
        let scene = MuscleSceneBuilder.scene(spec, animate: animate)
        view.scene = scene
        view.pointOfView = scene.rootNode.childNode(withName: MuscleSceneBuilder.cameraName, recursively: false)
        view.defaultCameraController.target = SCNVector3(0, MuscleSceneBuilder.lookHeight, 0)
        view.isPlaying = animate
    }

    final class Coordinator {
        var key = ""
    }
}

// ============================================================
// MARK: - Scene
// ============================================================

enum MuscleSceneBuilder {
    static let cameraName = "camera"
    static let lookHeight: Float = 0.92

    static func scene(_ spec: MuscleSceneSpec, animate: Bool) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = UIColor.clear
        let root = scene.rootNode

        let camera = SCNNode()
        camera.name = cameraName
        let lens = SCNCamera()
        lens.fieldOfView = 32
        lens.zNear = 0.05
        camera.camera = lens
        camera.position = SCNVector3(0, 1.05, 3.7)
        camera.look(at: SCNVector3(0, lookHeight, 0))
        root.addChildNode(camera)

        addLights(to: root)
        addFloor(to: root, accent: spec.accent)

        let figure = MuscleFigure(spec: spec)
        root.addChildNode(figure.root)
        if animate {
            figure.play(spec.loop, reps: MuscleSceneStyle.reps)
        } else {
            figure.apply(spec.loop.still)
        }
        return scene
    }

    private static func addLights(to root: SCNNode) {
        func light(_ type: SCNLight.LightType, intensity: CGFloat, euler: SCNVector3 = SCNVector3(0, 0, 0)) {
            let light = SCNLight()
            light.type = type
            light.intensity = intensity
            let node = SCNNode()
            node.light = light
            node.eulerAngles = euler
            root.addChildNode(node)
        }
        // Key from the front left, fill from the right, rim from behind.
        light(.directional, intensity: 950, euler: SCNVector3(-0.6, -0.5, 0))
        light(.directional, intensity: 320, euler: SCNVector3(-0.2, 0.9, 0))
        light(.directional, intensity: 520, euler: SCNVector3(-0.3, Float.pi, 0))
        light(.ambient, intensity: 260)
    }

    /// A soft shadow disc and a thin accent ring under the feet.
    private static func addFloor(to root: SCNNode, accent: UIColor) {
        let disc = SCNCylinder(radius: 0.42, height: 0.001)
        disc.firstMaterial = flat(UIColor(white: 0, alpha: 0.35))
        root.addChildNode(SCNNode(geometry: disc))

        let ring = SCNTorus(ringRadius: 0.46, pipeRadius: 0.004)
        ring.firstMaterial = flat(accent.withAlphaComponent(0.85))
        let ringNode = SCNNode(geometry: ring)
        ringNode.position = SCNVector3(0, 0.002, 0)
        root.addChildNode(ringNode)
    }

    static func flat(_ color: UIColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = color
        return material
    }

    static func matte(_ color: UIColor, glow: UIColor? = nil) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = color
        material.roughness.contents = 0.55
        material.metalness.contents = 0.0
        if let glow { material.emission.contents = glow }
        return material
    }
}

/// The mannequin: bone nodes, grey body shapes, and coloured muscles on top.
private final class MuscleFigure {
    let root = SCNNode()
    private let pelvis = SCNNode()
    private var bones: [String: SCNNode] = [:]
    private var joints: [BodyJoint: SCNNode] = [:]
    private let basePelvis = SCNVector3(0, BodyRig.pelvisHeight, 0)

    init(spec: MuscleSceneSpec) {
        buildSkeleton()
        buildBody()
        buildMuscles(spec)
    }

    // MARK: Skeleton

    private func buildSkeleton() {
        pelvis.position = basePelvis
        root.addChildNode(pelvis)
        bones[key(.pelvis, nil)] = pelvis

        let spine = child(of: pelvis, at: SCNVector3(0, 0.10, 0))
        bones[key(.spine, nil)] = spine
        joints[.spine] = spine
        let chest = child(of: spine, at: SCNVector3(0, 0.22, 0))
        bones[key(.chest, nil)] = chest
        let neck = child(of: chest, at: SCNVector3(0, 0.24, 0))
        bones[key(.neck, nil)] = neck
        bones[key(.head, nil)] = child(of: neck, at: SCNVector3(0, 0.10, 0))

        for side in BodySide.allCases {
            let s = side.sign
            let upperArm = child(of: chest, at: SCNVector3(BodyRig.shoulderOffset.x * s, BodyRig.shoulderOffset.y, 0))
            let forearm = child(of: upperArm, at: SCNVector3(0, -BodyRig.upperArmLength, 0))
            let thigh = child(of: pelvis, at: SCNVector3(BodyRig.hipOffset.x * s, BodyRig.hipOffset.y, 0))
            let shin = child(of: thigh, at: SCNVector3(0, -BodyRig.thighLength, 0))
            bones[key(.upperArm, side)] = upperArm
            bones[key(.forearm, side)] = forearm
            bones[key(.thigh, side)] = thigh
            bones[key(.shin, side)] = shin
            joints[.shoulder(side)] = upperArm
            joints[.elbow(side)] = forearm
            joints[.hip(side)] = thigh
            joints[.knee(side)] = shin
        }
    }

    private func key(_ bone: BodyBone, _ side: BodySide?) -> String {
        "\(bone.rawValue)\(side.map { "-\($0.rawValue)" } ?? "")"
    }

    private func bone(_ bone: BodyBone, _ side: BodySide?) -> SCNNode? {
        switch bone {
        case .pelvis, .spine, .chest, .neck, .head:
            return bones[key(bone, nil)]
        case .upperArm, .forearm, .thigh, .shin:
            return bones[key(bone, side ?? .left)]
        }
    }

    private func child(of parent: SCNNode, at position: SCNVector3) -> SCNNode {
        let node = SCNNode()
        node.position = position
        parent.addChildNode(node)
        return node
    }

    // MARK: Body

    private func buildBody() {
        let skin = MuscleSceneBuilder.matte(MuscleSceneStyle.skin)
        func ellipsoid(_ bone: BodyBone, _ side: BodySide?, _ offset: SIMD3<Float>, _ radii: SIMD3<Float>) {
            guard let parent = self.bone(bone, side) else { return }
            parent.addChildNode(Self.ellipsoidNode(offset: offset, radii: radii, material: skin))
        }
        func capsule(_ bone: BodyBone, _ side: BodySide, radius: CGFloat, height: CGFloat, y: Float) {
            guard let parent = self.bone(bone, side) else { return }
            let shape = SCNCapsule(capRadius: radius, height: height)
            shape.firstMaterial = skin
            let node = SCNNode(geometry: shape)
            node.position = SCNVector3(0, y, 0)
            parent.addChildNode(node)
        }

        ellipsoid(.pelvis, nil, [0, -0.02, 0], [0.17, 0.1, 0.11])
        ellipsoid(.spine, nil, [0, 0.08, 0], [0.14, 0.13, 0.1])
        ellipsoid(.chest, nil, [0, 0.1, 0], [0.2, 0.2, 0.12])
        ellipsoid(.neck, nil, [0, 0.03, 0], [0.05, 0.07, 0.05])
        ellipsoid(.head, nil, [0, 0.06, 0.005], [0.095, 0.115, 0.1])

        for side in BodySide.allCases {
            capsule(.upperArm, side, radius: 0.048, height: 0.32, y: -0.15)
            capsule(.forearm, side, radius: 0.04, height: 0.29, y: -0.135)
            ellipsoid(.forearm, side, [0, -0.31, 0], [0.035, 0.06, 0.025])
            capsule(.thigh, side, radius: 0.07, height: 0.46, y: -0.22)
            capsule(.shin, side, radius: 0.052, height: 0.45, y: -0.215)
            ellipsoid(.shin, side, [0, -0.46, 0.05], [0.045, 0.035, 0.11])
        }
    }

    // MARK: Muscles

    private func buildMuscles(_ spec: MuscleSceneSpec) {
        for piece in BodyRig.pieces {
            let level = spec.emphasis[piece.muscle] ?? .unlit
            let material = Self.material(for: level, accent: spec.accent)
            let sides: [BodySide?] = piece.paired ? BodySide.allCases.map { Optional($0) } : [nil]
            for side in sides {
                guard let parent = bone(piece.bone, side) else { continue }
                var offset = piece.offset
                if let side { offset.x *= side.sign }
                let node = Self.ellipsoidNode(offset: offset, radii: piece.radii, material: material)
                node.name = piece.muscle.rawValue
                parent.addChildNode(node)
            }
        }
    }

    private static func material(for level: MuscleEmphasis, accent: UIColor) -> SCNMaterial {
        switch level {
        case .primary:
            return MuscleSceneBuilder.matte(accent, glow: accent.withAlphaComponent(0.25))
        case .secondary:
            return MuscleSceneBuilder.matte(blend(accent, MuscleSceneStyle.skin, MuscleSceneStyle.secondaryMix))
        case .unlit:
            return MuscleSceneBuilder.matte(MuscleSceneStyle.quietMuscle)
        }
    }

    private static func blend(_ a: UIColor, _ b: UIColor, _ amount: Double) -> UIColor {
        var (ar, ag, ab, aa): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (br, bg, bb, ba): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        a.getRed(&ar, green: &ag, blue: &ab, alpha: &aa)
        b.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        let t = CGFloat(amount)
        return UIColor(
            red: ar * t + br * (1 - t),
            green: ag * t + bg * (1 - t),
            blue: ab * t + bb * (1 - t),
            alpha: 1
        )
    }

    private static func ellipsoidNode(offset: SIMD3<Float>, radii: SIMD3<Float>, material: SCNMaterial) -> SCNNode {
        let sphere = SCNSphere(radius: 1)
        sphere.segmentCount = 28
        sphere.firstMaterial = material
        let node = SCNNode(geometry: sphere)
        node.position = SCNVector3(offset.x, offset.y, offset.z)
        node.scale = SCNVector3(radii.x, radii.y, radii.z)
        return node
    }

    // MARK: Movement

    func apply(_ pose: BodyPose) {
        for (joint, node) in joints {
            let a = pose.angle(joint)
            node.eulerAngles = SCNVector3(a.x, a.y, a.z)
        }
        pelvis.position = shifted(pose.pelvisShift)
    }

    /// Start pose, then `reps` there-and-back, then hold the working position.
    func play(_ loop: MovementLoop, reps: Int) {
        apply(loop.start)
        let half = loop.seconds
        for (joint, node) in joints {
            let start = loop.start.angle(joint)
            let end = loop.end.angle(joint)
            node.runAction(sequence(
                to: rotation(end, half),
                back: rotation(start, half),
                hold: rotation(loop.still.angle(joint), half),
                reps: reps
            ))
        }
        pelvis.runAction(sequence(
            to: move(loop.end.pelvisShift, half),
            back: move(loop.start.pelvisShift, half),
            hold: move(loop.still.pelvisShift, half),
            reps: reps
        ))
    }

    private func sequence(to: SCNAction, back: SCNAction, hold: SCNAction, reps: Int) -> SCNAction {
        let rep = SCNAction.sequence([to, .wait(duration: 0.25), back, .wait(duration: 0.2)])
        return .sequence([.wait(duration: 0.4), .repeat(rep, count: reps), hold])
    }

    private func rotation(_ angles: SIMD3<Float>, _ seconds: Double) -> SCNAction {
        let action = SCNAction.rotateTo(
            x: CGFloat(angles.x),
            y: CGFloat(angles.y),
            z: CGFloat(angles.z),
            duration: seconds
        )
        action.timingMode = .easeInEaseOut
        return action
    }

    private func move(_ shift: SIMD3<Float>, _ seconds: Double) -> SCNAction {
        let action = SCNAction.move(to: shifted(shift), duration: seconds)
        action.timingMode = .easeInEaseOut
        return action
    }

    private func shifted(_ shift: SIMD3<Float>) -> SCNVector3 {
        SCNVector3(basePelvis.x + shift.x, basePelvis.y + shift.y, basePelvis.z + shift.z)
    }
}
