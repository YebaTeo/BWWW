import SceneKit
import SwiftUI

/// 3D Traditional Baduy "Golok" (Machete) overlay shown when swiping trees in Narawas.
struct Golok3DView: View {
    var isVisible = true
    var swingCount = 0
    var slashDirection = CGVector(dx: -1, dy: 0.15)
    var isFinishingBlow = false

    var body: some View {
        GolokSceneView(
            isVisible: isVisible,
            swingCount: swingCount,
            slashDirection: slashDirection,
            isFinishingBlow: isFinishingBlow
        )
        .accessibilityHidden(true)
    }
}

private struct GolokSceneView: UIViewRepresentable {
    let isVisible: Bool
    let swingCount: Int
    let slashDirection: CGVector
    let isFinishingBlow: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero, options: [
            SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue
        ])
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.isOpaque = false
        view.autoenablesDefaultLighting = false
        view.isPlaying = isVisible
        view.rendersContinuously = isVisible

        context.coordinator.setupScene(in: view)
        context.coordinator.update(
            swingCount: swingCount,
            slashDirection: slashDirection,
            isFinishingBlow: isFinishingBlow
        )
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        view.isPlaying = isVisible
        view.rendersContinuously = isVisible
        context.coordinator.update(
            swingCount: swingCount,
            slashDirection: slashDirection,
            isFinishingBlow: isFinishingBlow
        )
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) {
        coordinator.cleanup()
    }

    @MainActor
    final class Coordinator: NSObject {
        private weak var scnView: SCNView?
        private var tool: SCNNode?
        private var glintNode: SCNNode?
        private var lastSwingCount = 0

        func update(swingCount: Int, slashDirection: CGVector, isFinishingBlow: Bool) {
            guard let tool, swingCount != lastSwingCount else { return }
            lastSwingCount = swingCount

            let length = max(0.001, hypot(slashDirection.dx, slashDirection.dy))
            let screenDown = Float(slashDirection.dy / length)
            let dyBias = max(-0.07, min(0.07, screenDown * 0.08))
            let zBias = max(-0.14, min(0.14, screenDown * 0.15))
            // Subtle organic variation between consecutive chops so repeated slashes feel hand-swung.
            let microVar = Float(((swingCount % 3) - 1)) * 0.03
            let finishBoost: Float = isFinishingBlow ? 1.08 : 1.0

            // Realistic-scale 88-degree side-of-tree chopping arc (+X for right-to-left swipes;
            // mirrored horizontally by NarawasView for left-to-right swipes):
            // Starts clearly visible high beside the trunk, sweeps smoothly down over 0.15s to bite
            // right into the side of the bark, shudders on hardwood impact, then lifts and fades out.
            let startPos = SIMD3<Float>(0.46, 0.28 + dyBias, 0.04)
            let hitPos = SIMD3<Float>(0.31 - (isFinishingBlow ? 0.015 : 0), 0.04 - dyBias * 0.25, 0.00)
            let bitePos = SIMD3<Float>(0.295 - (isFinishingBlow ? 0.015 : 0), 0.03 - dyBias * 0.25, -0.01)
            let pullPos = SIMD3<Float>(0.44, 0.16 + dyBias * 0.3, 0.04)

            let startQuat = Self.quaternion(euler: SCNVector3(1.18, -0.18, -1.18 - zBias + microVar))
            let hitQuat = Self.quaternion(euler: SCNVector3(1.26, -0.28, 0.34 + zBias * 0.4 + microVar))
            let biteQuat = Self.quaternion(euler: SCNVector3(1.28, -0.30, 0.38 + zBias * 0.4 + microVar))
            let pullQuat = Self.quaternion(euler: SCNVector3(1.20, -0.22, -0.45))

            tool.removeAllActions()
            glintNode?.removeAllActions()
            SCNTransaction.begin()
            SCNTransaction.disableActions = true
            tool.opacity = 1
            tool.simdPosition = startPos
            tool.simdOrientation = startQuat
            tool.simdScale = SIMD3<Float>(repeating: finishBoost)
            glintNode?.light?.intensity = 350
            SCNTransaction.commit()

            // Phase 1: Readable, powerful downward chopping swing into the side of the bark (0.15s)
            let strikeDuration: TimeInterval = 0.15
            let strike = SCNAction.customAction(duration: strikeDuration) { node, elapsed in
                let raw = Float(min(1, max(0, Double(elapsed) / strikeDuration)))
                let eased = pow(raw, 1.65)
                node.simdPosition = simd_mix(startPos, hitPos, SIMD3<Float>(repeating: eased))
                node.simdOrientation = simd_slerp(startQuat, hitQuat, eased)
                node.simdScale = SIMD3<Float>(repeating: (1.0 + 0.03 * sin(raw * .pi)) * finishBoost)
                node.opacity = 1
            }

            // Phase 2: Weighted hardwood bite + damped steel shudder (0.09s)
            let biteDuration: TimeInterval = isFinishingBlow ? 0.11 : 0.085
            let bite = SCNAction.customAction(duration: biteDuration) { node, elapsed in
                let dt = Float(max(0, Double(elapsed)))
                let raw = Float(min(1, max(0, Double(elapsed) / biteDuration)))
                let settle = 1 - (1 - raw) * (1 - raw)
                let shudder = sin(dt * 70) * exp(-dt * 22) * (isFinishingBlow ? 0.055 : 0.040)
                let shudderQuat = simd_quatf(angle: shudder, axis: SIMD3<Float>(0, 0, 1))
                node.simdPosition = simd_mix(hitPos, bitePos, SIMD3<Float>(repeating: settle))
                    + SIMD3<Float>(shudder * 0.08, shudder * 0.10, 0)
                node.simdOrientation = simd_slerp(hitQuat, biteQuat, settle) * shudderQuat
                node.simdScale = SIMD3<Float>(repeating: finishBoost)
                node.opacity = 1
            }

            // Phase 3: Clean lift-back & fade out on the same side (0.22s)
            let pullDuration: TimeInterval = 0.22
            let pullOut = SCNAction.customAction(duration: pullDuration) { node, elapsed in
                let raw = Float(min(1, max(0, Double(elapsed) / pullDuration)))
                let eased = 1 - (1 - raw) * (1 - raw)
                node.simdPosition = simd_mix(bitePos, pullPos, SIMD3<Float>(repeating: eased))
                node.simdOrientation = simd_slerp(biteQuat, pullQuat, eased)
                node.simdScale = SIMD3<Float>(repeating: (1.0 - 0.05 * eased) * finishBoost)
                let fadeProgress = max(0, (raw - 0.35) / 0.65)
                node.opacity = CGFloat(1 - fadeProgress)
            }

            tool.runAction(.sequence([strike, bite, pullOut]), forKey: "golokSwing")

            // Pulse steel specular gleam during the chop without capturing non-Sendable types.
            let glintPeak: Float = isFinishingBlow ? 1650 : 1350
            let glintStrike = SCNAction.customAction(duration: strikeDuration) { node, elapsed in
                let raw = Float(min(1, max(0, Double(elapsed) / strikeDuration)))
                node.light?.intensity = CGFloat(350 + glintPeak * sin(raw * .pi))
            }
            let glintDecay = SCNAction.customAction(duration: biteDuration) { node, elapsed in
                let dt = Float(max(0, Double(elapsed)))
                node.light?.intensity = CGFloat(350 + 750 * exp(-dt * 20))
            }
            let glintReset = SCNAction.customAction(duration: 0.01) { node, _ in
                node.light?.intensity = 350
            }
            glintNode?.runAction(
                .sequence([glintStrike, glintDecay, glintReset]),
                forKey: "golokGlint"
            )
        }

        private static func quaternion(euler: SCNVector3) -> simd_quatf {
            let helper = SCNNode()
            helper.eulerAngles = euler
            return helper.simdOrientation
        }

        func setupScene(in view: SCNView) {
            self.scnView = view
            let scene = SCNScene()
            view.scene = scene
            scene.lightingEnvironment.contents = UIImage(named: "HumaEnvironment")
            scene.lightingEnvironment.intensity = 1.35

            let camera = SCNCamera()
            camera.fieldOfView = 50
            camera.projectionDirection = .vertical
            camera.zNear = 0.05
            camera.zFar = 10.0
            camera.wantsHDR = false
            camera.exposureOffset = 0.28

            let cameraNode = SCNNode()
            cameraNode.camera = camera
            cameraNode.position = SCNVector3(0, 0, 2.55)
            cameraNode.look(at: SCNVector3(0, 0, 0))
            scene.rootNode.addChildNode(cameraNode)

            let sun = SCNLight()
            sun.type = .directional
            sun.color = UIColor(red: 1.0, green: 0.96, blue: 0.88, alpha: 1)
            sun.intensity = 1450
            let sunNode = SCNNode()
            sunNode.light = sun
            sunNode.position = SCNVector3(1.5, 2.5, 1.8)
            sunNode.look(at: SCNVector3(0, 0, 0))
            scene.rootNode.addChildNode(sunNode)

            let ambient = SCNLight()
            ambient.type = .ambient
            ambient.color = UIColor(red: 0.86, green: 0.90, blue: 0.95, alpha: 1)
            ambient.intensity = 520
            let ambientNode = SCNNode()
            ambientNode.light = ambient
            scene.rootNode.addChildNode(ambientNode)

            let rim = SCNLight()
            rim.type = .directional
            rim.color = UIColor(red: 1.0, green: 0.92, blue: 0.78, alpha: 1)
            rim.intensity = 680
            let rimNode = SCNNode()
            rimNode.light = rim
            rimNode.position = SCNVector3(-1.8, 1.2, -1.0)
            rimNode.look(at: SCNVector3(0, 0, 0))
            scene.rootNode.addChildNode(rimNode)

            // Specular gleam light pulsed during the whip-strike so forged steel flashes cleanly in motion.
            let glint = SCNLight()
            glint.type = .directional
            glint.color = UIColor(red: 1.0, green: 0.98, blue: 0.90, alpha: 1)
            glint.intensity = 350
            let glintNode = SCNNode()
            glintNode.light = glint
            glintNode.position = SCNVector3(0.4, 0.9, 2.2)
            glintNode.look(at: SCNVector3(0, 0, 0))
            scene.rootNode.addChildNode(glintNode)
            self.glintNode = glintNode

            let modelURL = Bundle.main.url(forResource: "GOLOK", withExtension: "usdz")
                ?? Bundle.main.url(forResource: "GOLOK", withExtension: "usdz", subdirectory: "Features/Chapters/Narawas/Resources")
            guard let modelURL,
                  let sourceScene = ToolSceneSource.load(modelURL) else {
                assertionFailure("Could not load Features/Chapters/Narawas/Resources/GOLOK.usdz")
                return
            }

            let importedModel = sourceScene.rootNode.clone()
            importedModel.enumerateChildNodes { node, _ in
                if node.camera != nil || node.light != nil {
                    node.removeFromParentNode()
                }
            }

            let bounds = importedModel.boundingBox
            let width = bounds.max.x - bounds.min.x
            let height = bounds.max.y - bounds.min.y
            let depth = bounds.max.z - bounds.min.z
            let longestSide = max(width, max(height, depth))
            guard longestSide > 0.0001 else {
                assertionFailure("The supplied GOLOK USDZ has empty geometry")
                return
            }

            let fitScale: Float = 0.72 / longestSide
            let center = SCNVector3(
                (bounds.min.x + bounds.max.x) * 0.5,
                (bounds.min.y + bounds.max.y) * 0.5,
                (bounds.min.z + bounds.max.z) * 0.5
            )
            importedModel.scale = SCNVector3(fitScale, fitScale, fitScale)
            importedModel.position = SCNVector3(
                -center.x * fitScale,
                -center.y * fitScale,
                -center.z * fitScale
            )

            let golokRoot = SCNNode()
            golokRoot.name = "golokRoot"
            golokRoot.eulerAngles = SCNVector3(1.18, -0.18, -1.18)
            golokRoot.position = SCNVector3(0.46, 0.28, 0.04)
            golokRoot.opacity = 0
            golokRoot.addChildNode(importedModel)
            scene.rootNode.addChildNode(golokRoot)
            tool = golokRoot
        }

        func cleanup() {
            tool?.removeAllActions()
            tool = nil
            glintNode?.removeAllActions()
            glintNode = nil
            scnView?.isPlaying = false
            scnView?.rendersContinuously = false
            scnView?.scene = nil
            scnView = nil
        }
    }
}
