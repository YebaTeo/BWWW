import AVFoundation
import Observation
import SceneKit
import UIKit

/// SceneKit-powered spatial AR experience for Narawas, unifying HomeView's Narawas rendering
/// (full root-to-crown 3D relief trees that split at the trunk leaving the rooted stump,
/// arched grass blades, sun lighting, and 3-layer spatial Huma environment)
/// with forward 180° tree placement, look-around, and interactive tree-clearing & burning.
@MainActor
@Observable
final class NgahumaScene: NSObject, UIGestureRecognizerDelegate {

    @ObservationIgnored var onTreeTapped: ((Int) -> Void)?
    @ObservationIgnored var onIgnitionRequested: ((Int) -> Void)?
    private var ignited: Dictionary<Int, Double>.Keys { ignitionTimes.keys }
    @ObservationIgnored private var reportedFireSettled = false
    @ObservationIgnored var onReady: (() -> Void)?
    @ObservationIgnored var onFireSettled: (() -> Void)?
    @ObservationIgnored var activityStage: (() -> NarawasViewModel.Stage)?
    private var stage: NarawasViewModel.Stage { activityStage?() ?? .entering }
    @ObservationIgnored private var ignitionTimes: [Int: Double] = [:]

    private(set) var progress: Double = 0
    private(set) var emberTintLevel = 0
    @ObservationIgnored var muted = false {
        didSet { if muted { setFireVolume(0) } }
    }

    @ObservationIgnored private weak var view: SCNView?
    private let scnScene = SCNScene()
    private let worldRoot = SCNNode()
    private let skyLayerRoot = SCNNode()
    private let sunSystemRoot = SCNNode()
    private let mountainLayerRoot = SCNNode()
    private let horizonGrassLayerRoot = SCNNode()
    private let forestRoot = SCNNode()
    private let wildRoot = SCNNode()
    private let atmosphereMotesRoot = SCNNode()
    private let fireRoot = SCNNode()
    private let ashRoot = SCNNode()
    private let cameraNode = SCNNode()

    private let sunKeyLight = SCNLight()
    private let sunLightNode = SCNNode()
    private let sunCoronaLight = SCNLight()
    private let skyAmbientLight = SCNLight()
    private let warmFillLight = SCNLight()
    private let sunsetRimLight = SCNLight()
    private let fireLight = SCNLight()
    private let fireGlowNode = SCNNode()

    @ObservationIgnored private var groundMaterial: SCNMaterial?
    @ObservationIgnored private var skyDomeMaterial: SCNMaterial?
    @ObservationIgnored private var mountainLayerMaterial: SCNMaterial?
    @ObservationIgnored private var horizonLayerMaterial: SCNMaterial?
    @ObservationIgnored private var sunDiskMaterial: SCNMaterial?
    @ObservationIgnored private var sunHaloMaterial: SCNMaterial?
    @ObservationIgnored private var atmosphereMoteMaterial: SCNMaterial?

    private final class Blade {
        let pivot: SCNNode
        let phase: Float
        let response: Float
        let restYaw: Float
        let isWildGrass: Bool

        init(pivot: SCNNode, phase: Float, response: Float, restYaw: Float, isWildGrass: Bool) {
            self.pivot = pivot
            self.phase = phase
            self.response = response
            self.restYaw = restYaw
            self.isWildGrass = isWildGrass
        }
    }

    private struct TreeEntry {
        let holder: SCNNode
        let trunk: SCNNode
        let canopy: SCNNode
        let silhouetteMaterials: [SCNMaterial]
        let rootAnchor: SCNNode
        let shadow: SCNNode
        let directionalShadow: SCNNode
        let baseFracture: SCNNode
        let fallingFracture: SCNNode
        let pivotOrigin: SCNVector3
        let worldBasePosition: SCNVector3
        let fallDirection: Float
    }

    @ObservationIgnored private var golokSwingNode: SCNNode?
    @ObservationIgnored private var treeEntries: [TreeEntry] = []
    @ObservationIgnored private var ngoredWeedRoots: [SCNNode] = []
    @ObservationIgnored private var ngoredWeedRestPositions: [SCNVector3] = []
    @ObservationIgnored private var uprootedNgoredWeeds = Set<Int>()
    @ObservationIgnored private var ngoredRiceRoots: [SCNNode] = []
    @ObservationIgnored private var ngoredRainNodes: [SCNNode] = []
    @ObservationIgnored private var ngoredRainRequested = false
    @ObservationIgnored private var ngoredMoonRoot: SCNNode?
    @ObservationIgnored private var ngoredFieldPresented = false
    @ObservationIgnored private var treeChopStartTimes: [Int: Double] = [:]
    @ObservationIgnored private var treeChopProgress: [Int: Float] = [:]
    @ObservationIgnored private var treeChopRecoilSign: [Int: Float] = [:]
    @ObservationIgnored private var treeCutStartTimes: [Int: Double] = [:]
    @ObservationIgnored private var cameraImpactStartTime: Double?
    @ObservationIgnored private var cameraImpactSign: Float = 1
    @ObservationIgnored private var cameraImpactStrength: Float = 0
    @ObservationIgnored private var impactTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var crackedTrees = Set<Int>()
    @ObservationIgnored private var fallingSoundTrees = Set<Int>()
    @ObservationIgnored private var impactedTrees = Set<Int>()
    @ObservationIgnored private var charredPatches = Set<Int>()
    @ObservationIgnored private var blades: [Blade] = []
    @ObservationIgnored private var bladePatches: [Int?] = []
    @ObservationIgnored private var ashPatches: [Int?] = []
    @ObservationIgnored private var patchPositions: [SCNVector3] = []
    @ObservationIgnored private var flameSystems: [SCNParticleSystem] = []
    @ObservationIgnored private var sparkSystems: [SCNParticleSystem] = []
    @ObservationIgnored private var smokeSystems: [SCNParticleSystem] = []
    @ObservationIgnored private var groundGlowNodes: [SCNNode] = []
    @ObservationIgnored private var atmosphereMotes: [(node: SCNNode, baseX: Float, baseZ: Float, minY: Float, maxY: Float, speed: Float, phase: Float)] = []
    @ObservationIgnored private var ashNodes: [SCNNode] = []

    private(set) var assetError: String?
    private(set) var loadingAssets = false
    @ObservationIgnored private var materials: NgahumaMaterials?
    @ObservationIgnored var reduceMotion = false {
        didSet {
            updateWindState()
        }
    }
    @ObservationIgnored private(set) var suspended = false
    @ObservationIgnored private var windTime: Float = 0
    @ObservationIgnored private var elapsed: Double = 0
    private let fireAudio = FirePlayback()
    @ObservationIgnored private var fireVolumeLevel = 0

    @ObservationIgnored private var tap: UITapGestureRecognizer?
    @ObservationIgnored private var pan: UIPanGestureRecognizer?
    @ObservationIgnored private var swipeAnchorPoint: CGPoint = .zero
    @ObservationIgnored private var lastSwipePoint: CGPoint = .zero
    @ObservationIgnored private(set) var lastSlashDirection: CGVector = .zero
    @ObservationIgnored private var slashedInCurrentStroke = false
    @ObservationIgnored private(set) var motionOrientation = simd_quatf(angle: 0, axis: [0, 1, 0])
    @ObservationIgnored private var motionReference = simd_quatf(angle: 0, axis: [0, 1, 0])
    private let feedback = UIImpactFeedbackGenerator(style: .medium)
    private let heavyFeedback = UIImpactFeedbackGenerator(style: .heavy)

    private let soilY: Float = 0.038
    private static let arHalfTurn: Float = .pi / 2
    private static let ngoredWeedAngles: [Float] = [1.20, 0.40, -0.40, -1.20]
    private static let ngoredRiceAngles: [Float] = [0.80, 0, -0.80]
    private static let windActionKey = "vegetation.breeze"

    @MainActor
    private final class FrameTarget: NSObject {
        weak var owner: NgahumaScene?
        @objc func tick(_ link: CADisplayLink) {
            owner?.advanceFrame(link)
        }
    }
    private let frameTarget = FrameTarget()
    @ObservationIgnored var onBeforeRenderFrame: ((TimeInterval) -> Void)?
    @ObservationIgnored var onCameraUpdated: (() -> Void)?
    @ObservationIgnored private var displayLink: CADisplayLink?
    @ObservationIgnored private var lastFrameTimestamp: CFTimeInterval = 0
    @ObservationIgnored private var ngoredSkyCamera = matrix_identity_float4x4
    @ObservationIgnored private var ngoredCycleElapsed: TimeInterval = 0
    @ObservationIgnored private var ngoredCycleDuration: TimeInterval = 0
    @ObservationIgnored private var ngoredCycleFrame: ((TimeInterval) -> Void)?
    @ObservationIgnored private var ngoredCycleCompletion: (() -> Void)?

    // MARK: - View Attachment & Lifecycle

    @ObservationIgnored private var preparedFieldView: SCNView?
    var hasPreparedNgoredField: Bool { preparedFieldView != nil }

    func prepareNgoredField() async -> Bool {
        return await prepareField(forNgored: true)
    }

    func prepareField(forNgored: Bool) async -> Bool {
        if preparedFieldView != nil { return true }
        let field = SCNView(frame: UIScreen.main.bounds, options: [
            SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue
        ])
        configureRenderer(field)
        if cameraNode.camera == nil { configureCamera() }
        await prepareAssets()
        guard !Task.isCancelled, materials != nil, assetError == nil else { return false }
        if forNgored { showNgoredField() }
        field.pointOfView = cameraNode
        let ready = await field.prepare([scnScene])
        guard ready, !Task.isCancelled else { return false }
        // prepare(_:) compiles resources, while snapshot() forces the first
        // textured frame to render before this view is handed to SwiftUI.
        field.isPlaying = true
        let firstFrame = field.snapshot()
        field.isPlaying = false
        field.rendersContinuously = false
        guard firstFrame.size.width > 0, firstFrame.size.height > 0 else { return false }
        preparedFieldView = field
        return true
    }

    func takePreparedFieldView() -> SCNView? {
        defer { preparedFieldView = nil }
        return preparedFieldView
    }

    func attach(_ view: SCNView, prepared: Bool = false) {
        self.view = view
        if !prepared {
            configureRenderer(view)
            configureCamera()
        } else {
            view.preferredFramesPerSecond = 60
            view.isPlaying = !suspended
            view.rendersContinuously = !suspended
        }

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        view.addGestureRecognizer(tap)
        self.tap = tap

        let pan = UIPanGestureRecognizer(target: self, action: #selector(swipedToCut(_:)))
        pan.delegate = self
        view.addGestureRecognizer(pan)
        self.pan = pan
        feedback.prepare()
        heavyFeedback.prepare()
        visibleTargetFeedback.prepare()
        startDisplayLink()
        if materials != nil && !prepared {
            reset()
        }
    }

    private func configureRenderer(_ view: SCNView) {
        scnScene.background.contents = UIColor(red: 0.42, green: 0.30, blue: 0.20, alpha: 1)
        scnScene.physicsWorld.gravity = SCNVector3Zero

        view.scene = scnScene
        view.backgroundColor = UIColor(red: 0.42, green: 0.30, blue: 0.20, alpha: 1)
        view.isOpaque = true
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling2X
        view.isJitteringEnabled = false
        view.preferredFramesPerSecond = 60
        view.rendersContinuously = true
        view.isPlaying = !suspended
        view.allowsCameraControl = false
    }

    private func configureCamera() {
        let camera = SCNCamera()
        camera.fieldOfView = 54
        camera.zNear = 0.02
        camera.zFar = 40.0
        // Match HomeView's exact HDR exposure, whitePoint, SSAO, and bloom (SceneKitCropView lines 245-254)
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.exposureOffset = -1.05
        camera.whitePoint = 1.8
        camera.screenSpaceAmbientOcclusionIntensity = 0.42
        camera.screenSpaceAmbientOcclusionRadius = 0.035
        camera.screenSpaceAmbientOcclusionBias = 0.002
        camera.bloomThreshold = 1.2
        camera.bloomIntensity = 0.12
        camera.bloomBlurRadius = 3.0

        cameraNode.name = "narawasARCamera"
        cameraNode.camera = camera
        if cameraNode.parent == nil {
            scnScene.rootNode.addChildNode(cameraNode)
        }
        updatePreviewCamera()
    }

    private func startDisplayLink() {
        guard displayLink == nil, view != nil else { return }
        frameTarget.owner = self
        let link = CADisplayLink(target: frameTarget, selector: #selector(FrameTarget.tick(_:)))
        // Match the scene cadence directly so Low Power Mode or AirPlay never halves AR fps.
        link.preferredFramesPerSecond = 60
        link.add(to: .main, forMode: .common)
        link.isPaused = suspended
        displayLink = link
    }

    func prepareAssets() async {
        guard materials == nil else {
            if stage == .entering {
                buildScene()
            }
            return
        }
        loadingAssets = true
        assetError = nil
        defer { loadingAssets = false }
        do {
            let loaded = try await NgahumaMaterials.load()
            if let url = Bundle.main.url(forResource: "GOLOK", withExtension: "usdz") {
                await Task.detached(priority: .userInitiated) {
                    _ = ToolSceneSource.load(url)
                }.value
            }
            try Task.checkCancellation()
            materials = loaded
            buildScene()
        } catch is CancellationError {
            return
        } catch {
            assetError = "Tekstur belum dapat dimuat. Ketuk coba lagi."
        }
    }

    // MARK: - Scene Construction (3 Spatial Layers + SceneKit Sun + Forward 180° Grass & Trees)

    private func buildScene() {
        guard let materials else { return }

        // Scene rebuild detaches the previous emitters with worldRoot; discard
        // their references so the next rain creates live emitters again.
        ngoredRainNodes.removeAll()
        ngoredMoonRoot = nil
        worldRoot.childNodes.forEach { $0.removeFromParentNode() }
        if worldRoot.parent == nil {
            scnScene.rootNode.addChildNode(worldRoot)
        }

        skyLayerRoot.childNodes.forEach { $0.removeFromParentNode() }
        sunSystemRoot.childNodes.forEach { $0.removeFromParentNode() }
        mountainLayerRoot.childNodes.forEach { $0.removeFromParentNode() }
        horizonGrassLayerRoot.childNodes.forEach { $0.removeFromParentNode() }
        forestRoot.childNodes.forEach { $0.removeFromParentNode() }
        wildRoot.childNodes.forEach { $0.removeFromParentNode() }
        atmosphereMotesRoot.childNodes.forEach { $0.removeFromParentNode() }
        fireRoot.childNodes.forEach { $0.removeFromParentNode() }
        ashRoot.childNodes.forEach { $0.removeFromParentNode() }

        clearGolokSwing()
        cancelImpactTasks()
        treeEntries.removeAll()
        treeChopStartTimes.removeAll()
        treeChopProgress.removeAll()
        treeChopRecoilSign.removeAll()
        treeCutStartTimes.removeAll()
        cameraImpactStartTime = nil
        crackedTrees.removeAll()
        fallingSoundTrees.removeAll()
        impactedTrees.removeAll()
        charredPatches.removeAll()
        blades.removeAll()
        patchPositions.removeAll()
        flameSystems.removeAll()
        sparkSystems.removeAll()
        smokeSystems.removeAll()
        groundGlowNodes.removeAll()
        atmosphereMotes.removeAll()
        ashNodes.removeAll()

        // 1. Spatial 3-Layer Environment + 3D SceneKit Sun Light Source
        buildSpatialLayersAndSun(using: materials)

        // 2. Unified 3D Ground & Shadow Receiver (matching HomeView, no extra disks under trees)
        buildGround(using: materials)

        // 3. HomeView 3D trees in the forward half (loaded down to roots, splitting at cut line)
        buildForest(using: materials)

        // 4. HomeView 3D wild grass blades in the forward half of the huma clearing
        buildWildGrass(using: materials)
        buildNgoredWeeds(using: materials)
        buildNgoredRice(using: materials)

        // 5. 3D floating golden dust motes throughout the forward AR space
        buildAtmosphericMotes(using: materials)

        // 6. Fire, Embers & Ash Clods (for the burning phase)
        buildFireAndAsh(using: materials)
        bladePatches = blades.map { nearestPatch(to: $0.pivot) }
        ashPatches = ashNodes.map { nearestPatch(to: $0) }

        if ngoredRainRequested {
            setNgoredRain(true)
        }
        onReady?()
    }

    private func buildSpatialLayersAndSun(using materials: NgahumaMaterials) {
        // ── Layer 1 (Outermost Back): 360° Sky Layer ("layer langit") ─────────
        skyLayerRoot.name = "spatialSkyLayer"
        let skyGeometry = NgahumaMaterials.makeSkyDome(radius: 24.0, texture: materials.skyTexture)
        skyDomeMaterial = skyGeometry.firstMaterial
        let skyNode = SCNNode(geometry: skyGeometry)
        skyNode.position = SCNVector3(0, 0.52, 0)
        skyNode.renderingOrder = -30
        skyNode.castsShadow = false
        skyLayerRoot.addChildNode(skyNode)
        worldRoot.addChildNode(skyLayerRoot)

        // ── 3D Sun Rendered in SceneKit as the Primary Light Source ──────────
        sunSystemRoot.name = "spatialSunLightSource"
        // Positioned above the central mountain ridge matching HomeView's Stage 1 sun (orbitPhase = 0)
        let sunPosition = SCNVector3(-3.5, soilY + 7.0, -15.5)
        sunSystemRoot.position = sunPosition

        // HomeView-style sun: one camera-facing sprite reproducing Home's
        // celestialBody (27 pt disk inside a 90 pt glow frame).
        let sunPlane = SCNPlane(width: 1.12, height: 1.12)
        let sunMaterial = SCNMaterial()
        sunMaterial.lightingModel = .constant
        sunMaterial.diffuse.contents = materials.sunHaloSprite
        sunMaterial.multiply.contents = UIColor(red: 1.48, green: 1.45, blue: 1.38, alpha: 1)
        sunMaterial.blendMode = .alpha
        sunMaterial.writesToDepthBuffer = false
        sunMaterial.readsFromDepthBuffer = false
        sunMaterial.isDoubleSided = true
        sunPlane.materials = [sunMaterial]
        sunDiskMaterial = sunMaterial
        let sunDiskNode = SCNNode(geometry: sunPlane)
        sunDiskNode.name = "homeSunDisk"
        let sunBillboard = SCNBillboardConstraint()
        sunBillboard.freeAxes = .all
        sunDiskNode.constraints = [sunBillboard]
        sunDiskNode.renderingOrder = -25
        sunDiskNode.castsShadow = false
        sunSystemRoot.addChildNode(sunDiskNode)

        // Home's broad daylight glow (radial, endRadius ≈ 0.78 × screen width).
        let haloPlane = SCNPlane(width: 9.5, height: 9.5)
        let haloMaterial = SCNMaterial()
        haloMaterial.lightingModel = .constant
        haloMaterial.diffuse.contents = materials.sunSkyGlowSprite
        haloMaterial.multiply.contents = UIColor(red: 1.48, green: 1.45, blue: 1.38, alpha: 1)
        haloMaterial.blendMode = .screen
        haloMaterial.writesToDepthBuffer = false
        haloMaterial.readsFromDepthBuffer = false
        haloMaterial.isDoubleSided = true
        haloPlane.materials = [haloMaterial]
        sunHaloMaterial = haloMaterial
        let haloNode = SCNNode(geometry: haloPlane)
        haloNode.name = "homeSunSkyGlow"
        let billboard = SCNBillboardConstraint()
        billboard.freeAxes = .all
        haloNode.constraints = [billboard]
        haloNode.renderingOrder = -26
        haloNode.castsShadow = false
        sunSystemRoot.addChildNode(haloNode)

        // Directional Sun Key Light matching HomeView (SceneKitCropView lines 282-298 & 1726-1734)
        sunKeyLight.type = .directional
        sunKeyLight.color = UIColor(red: 1.0, green: 0.88, blue: 0.70, alpha: 1)
        sunKeyLight.intensity = 155
        sunKeyLight.castsShadow = true
        sunKeyLight.shadowMode = .deferred
        sunKeyLight.shadowColor = UIColor(white: 0.06, alpha: 0.40)
        sunKeyLight.automaticallyAdjustsShadowProjection = false
        sunKeyLight.orthographicScale = 5
        sunKeyLight.zNear = 8
        sunKeyLight.zFar = 26
        sunKeyLight.shadowSampleCount = 2
        sunKeyLight.shadowMapSize = CGSize(width: 512, height: 512)
        sunLightNode.light = sunKeyLight
        sunLightNode.position = .init(0, 0, 0)
        sunLightNode.look(at: SCNVector3(-sunPosition.x, soilY - sunPosition.y, -sunPosition.z))
        sunSystemRoot.addChildNode(sunLightNode)

        sunCoronaLight.type = .omni
        sunCoronaLight.color = UIColor(red: 1.0, green: 0.88, blue: 0.70, alpha: 1)
        sunCoronaLight.intensity = 0
        let sunOmniNode = SCNNode()
        sunOmniNode.light = sunCoronaLight
        sunSystemRoot.addChildNode(sunOmniNode)

        worldRoot.addChildNode(sunSystemRoot)

        let moonRoot = SCNNode()
        moonRoot.name = "ngoredMoon"
        moonRoot.position = SCNVector3(0, 2.2, -15.2)
        let moonPlane = SCNPlane(width: 1.12, height: 1.12)
        let moonMaterial = SCNMaterial()
        moonMaterial.lightingModel = .constant
        moonMaterial.diffuse.contents = materials.sunHaloSprite
        moonMaterial.multiply.contents = UIColor(red: 0.78, green: 0.84, blue: 1, alpha: 1)
        moonMaterial.blendMode = .alpha
        moonMaterial.writesToDepthBuffer = false
        moonMaterial.isDoubleSided = true
        moonMaterial.diffuse.contents = makeNgoredMoonSprite()
        moonPlane.firstMaterial = moonMaterial
        let moonDisk = SCNNode(geometry: moonPlane)
        moonDisk.renderingOrder = -25
        moonDisk.castsShadow = false
        let moonBillboard = SCNBillboardConstraint()
        moonBillboard.freeAxes = .all
        moonDisk.constraints = [moonBillboard]
        moonRoot.addChildNode(moonDisk)
        moonRoot.opacity = 0
        worldRoot.addChildNode(moonRoot)
        ngoredMoonRoot = moonRoot

        // Fill – Sky Ambient matching HomeView (SceneKitCropView lines 301-307 & 1735-1739)
        skyAmbientLight.type = .ambient
        skyAmbientLight.color = UIColor(red: 0.88, green: 0.82, blue: 0.70, alpha: 1)
        skyAmbientLight.intensity = 65
        let ambientNode = SCNNode()
        ambientNode.light = skyAmbientLight
        worldRoot.addChildNode(ambientNode)

        // Rim – Back-light matching HomeView (SceneKitCropView line 1740)
        sunsetRimLight.type = .directional
        sunsetRimLight.color = UIColor(red: 1.0, green: 0.87, blue: 0.68, alpha: 1)
        sunsetRimLight.intensity = 0
        sunsetRimLight.castsShadow = false
        let rimNode = SCNNode()
        rimNode.light = sunsetRimLight
        rimNode.position = SCNVector3(-4.0, 3.2, 5.0)
        rimNode.look(at: SCNVector3(0, soilY, 0))
        worldRoot.addChildNode(rimNode)

        // Warm Fill / bounce matching HomeView (SceneKitCropView lines 323-333 & 1745-1751)
        warmFillLight.type = .omni
        warmFillLight.color = UIColor(red: 1.0, green: 0.94, blue: 0.86, alpha: 1)
        warmFillLight.intensity = 38
        warmFillLight.castsShadow = false
        warmFillLight.attenuationStartDistance = 2.0
        warmFillLight.attenuationEndDistance = 12.0
        let fillNode = SCNNode()
        fillNode.light = warmFillLight
        fillNode.position = SCNVector3(0, 0.70, 0)
        worldRoot.addChildNode(fillNode)

        // ── Layer 2 (Middle): 360° Mountain Ridge Layer ("gunung-gunungan") ──
        mountainLayerRoot.name = "spatialMountainLayer"
        let mountainGeometry = NgahumaMaterials.makePanoramicCylinder(
            radius: 13.5,
            bottomY: -0.45,
            topY: 4.60,
            texture: materials.mountainTexture,
            transparent: true
        )
        mountainLayerMaterial = mountainGeometry.firstMaterial
        let mountainNode = SCNNode(geometry: mountainGeometry)
        mountainNode.renderingOrder = -20
        mountainNode.castsShadow = false
        mountainLayerRoot.addChildNode(mountainNode)
        worldRoot.addChildNode(mountainLayerRoot)

        // ── Layer 3a (Foreground Horizon): 360° Grass & Soil Rim Layer ───────
        horizonGrassLayerRoot.name = "spatialHorizonGrassLayer"
        let horizonGeometry = NgahumaMaterials.makePanoramicCylinder(
            radius: 12.2,
            bottomY: -0.50,
            topY: 1.50,
            texture: materials.horizonGrassTexture,
            transparent: true
        )
        horizonLayerMaterial = horizonGeometry.firstMaterial
        let horizonNode = SCNNode(geometry: horizonGeometry)
        horizonNode.renderingOrder = -10
        horizonNode.castsShadow = false
        horizonGrassLayerRoot.addChildNode(horizonNode)
        worldRoot.addChildNode(horizonGrassLayerRoot)
    }

    private func buildGround(using materials: NgahumaMaterials) {
        let (terrainGeometry, terrainMat) = NgahumaMaterials.makeTerrainMesh(
            span: 24.5,
            steps: 80,
            soilY: soilY,
            texture: materials.soilTexture
        )
        groundMaterial = terrainMat
        let terrainNode = SCNNode(geometry: terrainGeometry)
        terrainNode.name = "humaTerrain"
        terrainNode.castsShadow = false
        worldRoot.addChildNode(terrainNode)
    }

    // MARK: - HomeView 3D Forest in the Forward 180° (Full Root-to-Crown + Split Stump)

    private func buildForest(using materials: NgahumaMaterials) {
        forestRoot.name = "forest"
        worldRoot.addChildNode(forestRoot)

        // Keep all three interactive trees inside the camera's forward half-turn.
        let placements: [(angle: Float, distance: Float, yawOffset: Float, scale: Float)] = [
            (0, 1.78, -0.06, 2.25),
            (1.10, 1.80, -0.09, 2.15),
            (-1.10, 1.79, -0.08, 2.20)
        ]

        let sharedUpperTreeGeo = makeTreeSectionGeometry(from: materials.treeTexture, startRow: 6, endRow: 40, includeWind: true)
        let sharedRootBaseGeo = makeTreeSectionGeometry(from: materials.treeTexture, startRow: 0, endRow: 6, includeWind: false)
        let sharedCrownGeo = makeRadialCrownGeometry()

        for (index, placement) in placements.enumerated() {
            let worldX = sin(placement.angle) * placement.distance
            let worldZ = -cos(placement.angle) * placement.distance
            let worldPos = SCNVector3(worldX, soilY, worldZ)
            patchPositions.append(worldPos)

            addTexturedTree(
                index: index,
                worldPosition: worldPos,
                facingYaw: -placement.angle + placement.yawOffset,
                scale: placement.scale,
                materials: materials,
                upperTreeGeometry: sharedUpperTreeGeo,
                rootBaseGeometry: sharedRootBaseGeo,
                radialCrownGeometry: sharedCrownGeo
            )
        }
    }

    private func addTexturedTree(
        index: Int,
        worldPosition: SCNVector3,
        facingYaw: Float,
        scale: Float,
        materials: NgahumaMaterials,
        upperTreeGeometry: SCNGeometry,
        rootBaseGeometry: SCNGeometry,
        radialCrownGeometry: SCNGeometry
    ) {
        // 6 of 40 mesh rows (bottom 15% = root flare & lower stump, top 85% = falling trunk & crown).
        // At height = 0.56m, row 6 sits at 0.15 * 0.56 = 0.084m.
        // Bottom of row 0 sits flush at y = soilY (nothing extends below the ground).
        let cutHeight: Float = 0.084

        // Holder node at the tree's ground coordinate oriented toward the central viewer
        let holder = SCNNode()
        holder.name = "patch-\(index)"
        holder.position = worldPosition
        holder.eulerAngles.y = facingYaw
        forestRoot.addChildNode(holder)

        // 1. Lower 15% Root Flare & Stump Base (rows 0..<6): stays planted on the soil
        let rootAnchor = SCNNode()
        rootAnchor.name = "patch-\(index)"
        rootAnchor.position = SCNVector3(0, 0, 0)
        rootAnchor.scale = SCNVector3(scale, scale, scale)

        let rootMeshCopy = rootBaseGeometry.copy() as! SCNGeometry
        rootMeshCopy.materials = rootBaseGeometry.materials.map { $0.copy() as! SCNMaterial }
        let rootMeshNode = SCNNode(geometry: rootMeshCopy)
        rootMeshNode.name = "patch-\(index)"
        rootMeshNode.castsShadow = true
        rootAnchor.addChildNode(rootMeshNode)

        // Jagged wood fracture surface on top of the rooted stump (revealed when tree splits)
        let baseFracture = makeFractureSurface(seed: index)
        baseFracture.position = SCNVector3(-0.001, cutHeight, -0.006)
        baseFracture.opacity = 0
        rootAnchor.addChildNode(baseFracture)
        holder.addChildNode(rootAnchor)

        // 2. Upper 85% Trunk & Crown (rows 6..<40): pivots at the exact top of rootAnchor (cutHeight * scale)
        let pivot = SCNNode()
        pivot.name = "patch-\(index)"
        pivot.position = SCNVector3(0, cutHeight * scale, 0)
        pivot.scale = SCNVector3(scale, scale, scale)
        pivot.castsShadow = false

        let wood = stumpMaterial(using: materials)
        let upperMeshCopy = upperTreeGeometry.copy() as! SCNGeometry
        upperMeshCopy.materials = upperTreeGeometry.materials.map { $0.copy() as! SCNMaterial }

        let canopy = SCNNode()
        canopy.name = "treeSprite_\(index)"
        // Shift by -cutHeight so row 6 (y = 0.075 in mesh space) sits at y = 0 of pivot
        canopy.position.y = -cutHeight
        canopy.castsShadow = false

        let front = SCNNode(geometry: upperMeshCopy)
        front.name = "treeSilhouette"
        front.position.z = 0
        front.castsShadow = true
        canopy.addChildNode(front)

        let radial = SCNNode(geometry: radialCrownGeometry.copy() as? SCNGeometry)
        radial.name = "radialFoliage"
        let radialMaterial = SCNMaterial()
        radialMaterial.lightingModel = .constant
        radialMaterial.diffuse.contents = UIColor(red: 0.12, green: 0.17, blue: 0.045, alpha: 1)
        radialMaterial.multiply.contents = UIColor(white: 0.72, alpha: 1)
        radialMaterial.isDoubleSided = true
        radialMaterial.writesToDepthBuffer = true
        radial.geometry?.materials = [radialMaterial]
        radial.position = SCNVector3(0, -0.012, -0.018)
        radial.opacity = 0
        radial.isHidden = true
        canopy.addChildNode(radial)

        let supports = SCNNode()
        for i in 0..<12 {
            let a = Float(i) * 2.39996
            let direction = SIMD3<Float>(cos(a), 0, sin(a))
            let p0 = SIMD3<Float>(0, 0.255, -0.012)
            let p1 = direction * 0.045 + SIMD3<Float>(0, 0.305, -0.038)
            let p2 = direction * 0.092 + SIMD3<Float>(0, 0.355, -0.058)
            let p3 = direction * 0.135 + SIMD3<Float>(0, 0.382, -0.062)
            supports.addChildNode(branch(from: p0, to: p1, radius: 0.0034, material: wood))
            supports.addChildNode(branch(from: p1, to: p2, radius: 0.0025, material: wood))
            supports.addChildNode(branch(from: p2, to: p3, radius: 0.0017, material: wood))
            for twig in 0..<2 {
                let side: Float = twig == 0 ? 1.0 : -1.0
                let tangent = SIMD3<Float>(-sin(a) * side, 0, cos(a) * side)
                let twigStart = p2 + tangent * 0.004
                let twigEnd = p2 + direction * 0.036 + tangent * 0.026 + SIMD3<Float>(0, 0.018, 0)
                supports.addChildNode(branch(from: twigStart, to: twigEnd, radius: 0.00115, material: wood))
            }
        }
        let rearBranches = supports.flattenedClone()
        rearBranches.name = "radialBranches"
        rearBranches.opacity = 0
        rearBranches.isHidden = true
        canopy.addChildNode(rearBranches)

        // Hit-test proxy box for responsive direct tapping on the 3D tree
        let hitBox = SCNBox(width: 0.38, height: 0.58, length: 0.24, chamferRadius: 0)
        let hitMat = SCNMaterial()
        hitMat.lightingModel = .constant
        hitMat.diffuse.contents = UIColor.clear
        hitMat.writesToDepthBuffer = false
        hitBox.materials = [hitMat]
        let hitNode = SCNNode(geometry: hitBox)
        hitNode.name = "patch-\(index)"
        hitNode.position = SCNVector3(0, 0.27, 0)
        hitNode.opacity = 0.001
        hitNode.castsShadow = false
        canopy.addChildNode(hitNode)

        pivot.addChildNode(canopy)

        // Matching fracture surface on the bottom of the falling upper trunk
        let fallingFracture = makeFractureSurface(seed: index)
        fallingFracture.position = SCNVector3(-0.001, 0, -0.006)
        fallingFracture.eulerAngles.z = .pi
        fallingFracture.opacity = 0
        pivot.addChildNode(fallingFracture)

        holder.addChildNode(pivot)

        // A. 3D organic soil collar that rises 6.8 mm at the bark and feathers outward
        let soilCollar = buildRootSoilCollar(scale: scale, materials: materials)
        holder.addChildNode(soilCollar)

        // Shadows hidden in AR world to keep the tree and ground clean
        let shadow = SCNNode()
        shadow.opacity = 0
        shadow.isHidden = true
        holder.addChildNode(shadow)

        let directionalShadowRoot = SCNNode()
        directionalShadowRoot.name = "directionalShadow_\(index)"
        directionalShadowRoot.opacity = 0
        directionalShadowRoot.isHidden = true
        holder.addChildNode(directionalShadowRoot)

        // E. Lush HomeView-matched clusters of wild grass blades rooted around the trunk
        for grassIdx in 0..<18 {
            let grassAngle = Float(grassIdx) * 2.3999 + Float(index) * 0.35
            let grassDist = (0.048 + Float((grassIdx * 7) % 15) * 0.012) * scale
            let grassBase = SCNVector3(
                worldPosition.x + sin(grassAngle) * grassDist,
                soilY + 0.001,
                worldPosition.z + cos(grassAngle) * grassDist
            )
            let bladeHeight = (0.072 + Float(grassIdx % 7) * 0.012) * scale
            let bladeTint: UIColor = grassIdx.isMultiple(of: 3)
                ? UIColor(red: 0.55, green: 0.58, blue: 0.23, alpha: 1)
                : UIColor(red: 0.32, green: 0.48, blue: 0.16, alpha: 1)
            addBlade(
                to: wildRoot,
                base: grassBase,
                height: bladeHeight,
                width: 0.018 * scale,
                yaw: grassAngle + Float(grassIdx % 5) * 0.21,
                mass: 0.16,
                response: 1.0,
                tint: bladeTint,
                phase: Float(index * 9 + grassIdx) * 0.42,
                materials: materials
            )
        }

        let fallDir: Float = index.isMultiple(of: 2) ? 1.0 : -1.0
        treeEntries.append(
            TreeEntry(
                holder: holder,
                trunk: pivot,
                canopy: canopy,
                silhouetteMaterials: upperMeshCopy.materials,
                rootAnchor: rootAnchor,
                shadow: shadow,
                directionalShadow: directionalShadowRoot,
                baseFracture: baseFracture,
                fallingFracture: fallingFracture,
                pivotOrigin: pivot.position,
                worldBasePosition: worldPosition,
                fallDirection: fallDir
            )
        )
    }

    private func buildRootSoilCollar(scale: Float, materials: NgahumaMaterials) -> SCNNode {
        var positions: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var coords: [CGPoint] = []
        var triangles: [UInt32] = []
        let sides = 32
        let rings = 3
        let baseRadius: Float = 0.085 * scale
        for ring in 0...rings {
            let t = Float(ring) / Float(rings)
            for j in 0...sides {
                let a = Float(j) / Float(sides) * 2.0 * .pi
                let wobble = 1.0 + 0.14 * sin(a * 5.0) + 0.08 * cos(a * 8.0)
                let r = t * baseRadius * wobble
                let y = (0.0068 * scale) * (1.0 - t * t)
                positions.append(SCNVector3(cos(a) * r, y, sin(a) * r))
                normals.append(SCNVector3(0, 1, 0))
                coords.append(CGPoint(x: CGFloat(cos(a) * t * 0.5 + 0.5), y: CGFloat(sin(a) * t * 0.5 + 0.5)))
                if ring < rings && j < sides {
                    let b = UInt32(ring * (sides + 1) + j)
                    let n = b + UInt32(sides + 1)
                    triangles += [b, b + 1, n, b + 1, n + 1, n]
                }
            }
        }
        let soil = SCNMaterial()
        soil.lightingModel = .constant
        soil.diffuse.contents = materials.soilTexture
        soil.diffuse.wrapS = .repeat
        soil.diffuse.wrapT = .repeat
        soil.multiply.contents = UIColor(red: 0.68, green: 0.56, blue: 0.46, alpha: 1)
        soil.isDoubleSided = true
        soil.transparencyMode = .default
        soil.writesToDepthBuffer = false
        soil.shaderModifiers = [.fragment: """
        #pragma transparent
        #pragma body
        float r = length(_surface.diffuseTexcoord - float2(0.5));
        _output.color.a *= 1.0 - smoothstep(0.28, 0.50, r);
        if (_output.color.a < 0.02) { discard_fragment(); }
        """]
        let mesh = SCNGeometry(
            sources: [
                SCNGeometrySource(vertices: positions),
                SCNGeometrySource(normals: normals),
                SCNGeometrySource(textureCoordinates: coords)
            ],
            elements: [SCNGeometryElement(indices: triangles, primitiveType: .triangles)]
        )
        mesh.materials = [soil]
        let lipNode = SCNNode(geometry: mesh)
        lipNode.name = "rootSoilLip"
        lipNode.position = SCNVector3(0, 0.0006, 0)
        lipNode.castsShadow = false
        return lipNode
    }

    // MARK: - HomeView 3D Wild Grass Blades in the Forward 180°

    private func buildWildGrass(using materials: NgahumaMaterials) {
        wildRoot.name = "wildGrass"
        // This root is reused after burning; restore it when rebuilding the field.
        wildRoot.isHidden = false
        wildRoot.opacity = 1
        worldRoot.addChildNode(wildRoot)

        // Keep the same grass density while placing every blade within the reachable view.
        for index in 0..<120 {
            let fraction = (Float(index) * 0.6180339).truncatingRemainder(dividingBy: 1)
            let angle = (fraction * 2 - 1) * (Self.arHalfTurn - 0.05)
            let distance = 0.62 + Float((index * 13) % 73) * 0.034
            let base = SCNVector3(
                sin(angle) * distance,
                soilY,
                -cos(angle) * distance
            )
            let height = 0.13 + Float(index % 7) * 0.018
            let tint: UIColor = index.isMultiple(of: 3)
                ? UIColor(red: 0.55, green: 0.58, blue: 0.23, alpha: 1)
                : UIColor(red: 0.32, green: 0.48, blue: 0.16, alpha: 1)
            addBlade(
                to: wildRoot,
                base: base,
                height: height,
                width: 0.030,
                yaw: angle + Float(index % 5) * 0.21,
                mass: 0.16,
                response: 1.0,
                tint: tint,
                phase: Float(index % 9) * 0.42,
                materials: materials
            )
        }

        // 2. Outer meadow grass blades extending toward the horizon grass rim
        for index in 0..<60 {
            let fraction = (Float(index) * 0.6180339).truncatingRemainder(dividingBy: 1)
            let angle = (fraction * 2 - 1) * (Self.arHalfTurn - 0.05)
            let radius = 2.15 + Float((index * 11) % 31) * 0.14
            let base = SCNVector3(sin(angle) * radius, soilY, -cos(angle) * radius)
            let height = 0.16 + Float(index % 6) * 0.024
            let tint: UIColor = index.isMultiple(of: 3)
                ? UIColor(red: 0.55, green: 0.58, blue: 0.23, alpha: 1)
                : UIColor(red: 0.34, green: 0.50, blue: 0.17, alpha: 1)
            addBlade(
                to: wildRoot,
                base: base,
                height: height,
                width: 0.034,
                yaw: angle + Float(index % 7) * 0.19,
                mass: 0.18,
                response: 0.95,
                tint: tint,
                phase: Float(index % 11) * 0.37,
                materials: materials
            )
        }

        // 3. Perimeter blades blend the terrain floor into the panorama in the visible half.
        for index in 0..<28 {
            let angle = (-Self.arHalfTurn + 0.05) + (Float(index) + 0.5) * (2 * Self.arHalfTurn - 0.10) / 28
            let radius = 8.8 + Float((index * 17) % 29) * 0.095
            let py = soilY + min(1.0, max(0.0, (radius - 7.5) / 4.5)) * 0.22
            let base = SCNVector3(sin(angle) * radius, py, -cos(angle) * radius)
            let height = 0.22 + Float(index % 7) * 0.028
            let tint: UIColor = index.isMultiple(of: 2)
                ? UIColor(red: 0.58, green: 0.60, blue: 0.24, alpha: 1)
                : UIColor(red: 0.36, green: 0.52, blue: 0.18, alpha: 1)
            addBlade(
                to: wildRoot,
                base: base,
                height: height,
                width: 0.038,
                yaw: angle + Float(index % 7) * 0.22,
                mass: 0.22,
                response: 0.88,
                tint: tint,
                phase: Float(index % 13) * 0.31,
                materials: materials
            )
        }
    }

    @ObservationIgnored private var standingWeedMaterial: SCNMaterial?

    private func buildNgoredWeeds(using materials: NgahumaMaterials) {
        ngoredWeedRoots.removeAll()
        ngoredWeedRestPositions.removeAll()
        let source = materials.grassBladeTexture
        let rect = CGRect(origin: .zero, size: source.size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = source.scale
        let texture = rect.isEmpty ? source : UIGraphicsImageRenderer(size: source.size, format: format).image { _ in
            let mask = source.withTintColor(.systemRed, renderingMode: .alwaysOriginal)
            let radius = min(rect.width, rect.height) * 0.015
            for i in 0..<12 {
                let angle = CGFloat(i) * .pi / 6
                mask.draw(in: rect.offsetBy(dx: radius * cos(angle), dy: radius * sin(angle)))
            }
            source.draw(in: rect)
        }
        let highlighted = bladeMaterial(using: materials).copy() as! SCNMaterial
        highlighted.diffuse.contents = texture
        standingWeedMaterial = highlighted
        let firstRound = Self.ngoredWeedAngles.map { angle in
            SCNVector3(sin(angle) * 1.12, soilY, -cos(angle) * 1.12)
        }
        let regrowth = [firstRound[0], firstRound[1], firstRound[3]]
        for (index, center) in (firstRound + regrowth).enumerated() {
            let clump = SCNNode()
            clump.name = "ngoredWeed_\(index)"
            clump.isHidden = true
            clump.position = center
            worldRoot.addChildNode(clump)
            for bladeIndex in 0..<7 {
                let bladeAngle = Float(bladeIndex) * 2.3999
                let radius: Float = bladeIndex == 0 ? 0 : 0.035
                let base = SCNVector3(sin(bladeAngle) * radius, 0, cos(bladeAngle) * radius)
                addBlade(to: clump, base: base, height: 0.20 + Float(bladeIndex % 3) * 0.035,
                         width: 0.035, yaw: bladeAngle, mass: 0.18, response: 0.9,
                         tint: UIColor(red: 0.34, green: 0.50, blue: 0.17, alpha: 1),
                         phase: Float(index * 7 + bladeIndex) * 0.31, materials: materials, castsShadow: true)
            }
            ngoredWeedRoots.append(clump)
            // Each clump changes color independently when struck.
            var outlinedBladeShapes: [ObjectIdentifier: SCNGeometry] = [:]
            for blade in clump.childNodes {
                guard let shape = blade.geometry else { continue }
                let key = ObjectIdentifier(shape)
                if let cached = outlinedBladeShapes[key] {
                    blade.geometry = cached
                } else {
                    let outlined = shape.copy() as! SCNGeometry
                    outlined.materials = [highlighted]
                    outlinedBladeShapes[key] = outlined
                    blade.geometry = outlined
                }
            }
            ngoredWeedRestPositions.append(center)
        }
    }

    func revealNgoredRegrowth(duration: TimeInterval = 3.2) {
        for index in ngoredWeedRoots.indices.dropFirst(4).prefix(3) {
            animateNgoredWeedGrowth(index, duration: duration, key: "weedRegrowth")
        }
    }

    func animateNgoredInitialWeedGrowth(duration: TimeInterval) {
        for index in 0..<min(4, ngoredWeedRoots.count) {
            animateNgoredWeedGrowth(index, duration: duration, key: "weedInitialGrowth")
        }
    }

    func prepareNgoredInitialGrowth() {
        for weed in ngoredWeedRoots.prefix(4) {
            weed.removeAction(forKey: "weedInitialGrowth")
            weed.isHidden = false
            weed.opacity = 0
            weed.scale = SCNVector3(0.18, 0.18, 0.18)
        }
    }

    private func animateNgoredWeedGrowth(_ index: Int, duration: TimeInterval, key: String) {
        let weed = ngoredWeedRoots[index]
        weed.removeAction(forKey: key)
        weed.isHidden = false
        weed.opacity = 0
        weed.scale = SCNVector3(0.18, 0.18, 0.18)
        let appear = SCNAction.group([
            .fadeIn(duration: reduceMotion ? 0.05 : duration),
            .scale(to: 1, duration: reduceMotion ? 0.05 : duration)
        ])
        appear.timingMode = .easeInEaseOut
        weed.runAction(appear, forKey: key)
    }

    func setNgoredGrowth(_ amount: Float, duration: TimeInterval = 0) {
        let target = HomeSceneRenderer.riceGrowthAmount(amount)
        for plant in ngoredRiceRoots {
            plant.removeAction(forKey: "ngoredGrowth")
            if duration > 0 {
                let current = Float(plant.childNode(withName: "homeRiceLeaves", recursively: false)?
                    .childNodes.first?.morpher?.weight(forTargetAt: 0) ?? 0)
                let action = SCNAction.customAction(duration: duration) { node, elapsed in
                    let t = min(1, max(0, Float(elapsed / CGFloat(duration))))
                    let value = current + (target - current) * HomeSceneRenderer.riceGrowthAmount(t)
                    Self.applyNgoredRiceGrowth(node, growth: value)
                }
                plant.runAction(action, forKey: "ngoredGrowth")
                continue
            }
            Self.applyNgoredRiceGrowth(plant, growth: target)
        }
    }

    var ngoredFastForward = false

    func animateNgoredDayNight(cycles: Int, duration: TimeInterval, growthFrom: Float, growthTo: Float, completion: @escaping () -> Void) {
        ngoredCycleFrame = nil
        ngoredCycleCompletion = nil
        guard cycles > 0, duration > 0 else { completion(); return }
        ngoredMoonRoot?.removeAction(forKey: "ngoredMoonSet")
        ngoredSkyCamera = cameraNode.simdWorldTransform
        ngoredFastForward = false
        ngoredCycleElapsed = 0
        ngoredCycleDuration = duration
        ngoredCycleCompletion = completion
        let cycleDuration = duration / Double(cycles)
        let moon = ngoredMoonRoot
        // SceneKit action callbacks run during rendering. Keep scene mutations and
        // the observable gameplay completion on our main-actor display link.
        ngoredCycleFrame = { [weak self] elapsed in
            guard let self else { return }
            let cycle = min(cycles - 1, Int(elapsed / cycleDuration))
            let localProgress = Float(min(1, (elapsed - Double(cycle) * cycleDuration) / cycleDuration))
            let isDay = localProgress < 0.5
            if self.sunKeyLight.castsShadow != isDay { self.sunKeyLight.castsShadow = isDay }
            let objectProgress = isDay ? localProgress * 2 : (localProgress - 0.5) * 2
            let position = self.positionNgoredSun(at: objectProgress)
            let daylight = isDay ? 1 - abs(objectProgress - 0.5) * 0.32 : 0
            let nightfall = isDay ? 0 : 1 - abs(objectProgress - 0.5) * 0.32
            self.sunKeyLight.intensity = CGFloat(4 + 145 * daylight)
            self.sunKeyLight.color = self.ngoredBlend(
                UIColor(red: 0.38, green: 0.47, blue: 0.68, alpha: 1),
                UIColor(red: 1.0, green: 0.91, blue: 0.72, alpha: 1),
                daylight
            )
            moon?.position = position
            moon?.look(at: SCNVector3(0, self.soilY, 0))
            moon?.opacity = CGFloat(isDay ? 0 : 1)
            self.skyAmbientLight.intensity = CGFloat(8 + 57 * daylight + 5 * nightfall)
            self.skyAmbientLight.color = self.ngoredBlend(
                UIColor(red: 0.30, green: 0.37, blue: 0.56, alpha: 1),
                UIColor(red: 0.82, green: 0.84, blue: 0.88, alpha: 1),
                daylight
            )
            self.sunDiskMaterial?.transparency = CGFloat(daylight)
            self.sunHaloMaterial?.transparency = CGFloat(daylight)
            let daySky = SIMD3<Float>(0.84, 0.88, 0.92)
            let nightSky = SIMD3<Float>(0.10, 0.13, 0.24)
            let skyColor = simd_mix(nightSky, daySky, SIMD3<Float>(repeating: daylight))
            self.skyDomeMaterial?.multiply.contents = UIColor(
                red: CGFloat(skyColor.x), green: CGFloat(skyColor.y),
                blue: CGFloat(skyColor.z), alpha: 1)
            let soilTint = CGFloat(0.22 + daylight * 0.78)
            let soilColor = UIColor(red: soilTint, green: soilTint * 0.94,
                                    blue: soilTint * 0.88, alpha: 1)
            self.groundMaterial?.multiply.contents = soilColor
            self.mountainLayerMaterial?.multiply.contents = self.ngoredBlend(
                UIColor(red: 0.12, green: 0.15, blue: 0.26, alpha: 1),
                .white, daylight)
            self.horizonLayerMaterial?.multiply.contents = self.ngoredBlend(
                UIColor(red: 0.16, green: 0.19, blue: 0.25, alpha: 1),
                .white, daylight)
            let overall = (Float(cycle) + localProgress) / Float(cycles)
            let rawGrowth = growthFrom + (growthTo - growthFrom) * overall
            for plant in self.ngoredRiceRoots {
                Self.applyNgoredRiceGrowth(plant, growth: HomeSceneRenderer.riceGrowthAmount(rawGrowth))
            }
        }
        ngoredCycleFrame?(0)
    }

    func advanceNgoredDayNight(by delta: TimeInterval) {
        guard !suspended, delta.isFinite, delta > 0, let frame = ngoredCycleFrame else { return }
        ngoredCycleElapsed = min(ngoredCycleDuration, ngoredCycleElapsed + delta * (ngoredFastForward ? 3 : 1))
        frame(ngoredCycleElapsed)
        if ngoredCycleElapsed >= ngoredCycleDuration {
            let completion = ngoredCycleCompletion
            ngoredCycleFrame = nil
            ngoredCycleCompletion = nil
            completion?()
        }
    }

    // Anchor the arc to the starting view so the gyro can still look around it.
    @discardableResult
    private func positionNgoredSun(at progress: Float) -> SCNVector3 {
        let angle = min(1, max(0, progress)) * Float.pi
        let depth: Float = 15.5
        let size = view?.bounds.size ?? UIScreen.main.bounds.size
        let aspect = Float(size.width / max(1, size.height))
        let verticalFOV = Float(cameraNode.camera?.fieldOfView ?? 60) * .pi / 180
        let halfHeight = depth * tan(verticalFOV / 2)
        let halfWidth = halfHeight * aspect
        // Disk centers travel from 2% to 98% of the viewport width.
        let local = SIMD4<Float>(-cos(angle) * halfWidth * 0.96,
                                 halfHeight * (0.64 + 0.14 * sin(angle)), -depth, 1)
        let world = ngoredSkyCamera * local
        let position = SCNVector3(world.x, world.y, world.z)
        sunSystemRoot.position = position
        sunSystemRoot.look(at: SCNVector3(0, soilY, 0))
        return position
    }

    func presentNgoredDaytime() {
        ngoredCycleFrame = nil
        ngoredCycleCompletion = nil
        positionNgoredSun(at: 0)
        ngoredMoonRoot?.runAction(.fadeOut(duration: reduceMotion ? 0.05 : 0.8), forKey: "ngoredMoonSet")
        sunDiskMaterial?.transparency = 1
        sunHaloMaterial?.transparency = 1
        sunKeyLight.castsShadow = true
        sunKeyLight.intensity = 149
        skyAmbientLight.intensity = 65
        groundMaterial?.multiply.contents = UIColor.white
        mountainLayerMaterial?.multiply.contents = UIColor.white
        horizonLayerMaterial?.multiply.contents = UIColor.white
        skyDomeMaterial?.multiply.contents = UIColor.white
    }

    private func ngoredBlend(_ night: UIColor, _ day: UIColor, _ daylight: Float) -> UIColor {
        let amount = CGFloat(min(1, max(0, daylight)))
        var nr: CGFloat = 0, ng: CGFloat = 0, nb: CGFloat = 0, na: CGFloat = 0
        var dr: CGFloat = 0, dg: CGFloat = 0, db: CGFloat = 0, da: CGFloat = 0
        night.getRed(&nr, green: &ng, blue: &nb, alpha: &na)
        day.getRed(&dr, green: &dg, blue: &db, alpha: &da)
        return UIColor(red: nr + (dr - nr) * amount, green: ng + (dg - ng) * amount,
                       blue: nb + (db - nb) * amount, alpha: 1)
    }

    private func makeNgoredMoonSprite() -> UIImage {
        let size = CGSize(width: 128, height: 128)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cg = context.cgContext
            let center = CGPoint(x: 64, y: 64)
            let colors = [UIColor.white.withAlphaComponent(0.12).cgColor,
                          UIColor.clear.cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: colors, locations: [0, 1])!
            cg.drawRadialGradient(gradient, startCenter: center, startRadius: 14,
                                  endCenter: center, endRadius: 63, options: [])
            let disk = CGRect(x: 48, y: 48, width: 32, height: 32)
            cg.saveGState(); cg.addEllipse(in: disk); cg.clip()
            cg.drawLinearGradient(CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [UIColor(red: 0.95, green: 0.94, blue: 0.89, alpha: 1).cgColor,
                         UIColor(red: 0.60, green: 0.65, blue: 0.72, alpha: 1).cgColor] as CFArray,
                locations: [0, 1])!, start: CGPoint(x: 48, y: 48), end: CGPoint(x: 80, y: 80), options: [])
            for i in 0..<18 {
                let x = CGFloat((i * 37 + 11) % 29) + 49
                let y = CGFloat((i * 19 + 7) % 29) + 49
                let r: CGFloat = i.isMultiple(of: 4) ? 2.0 : 0.7
                cg.setFillColor(UIColor(red: 0.25, green: 0.29, blue: 0.34, alpha: 0.13).cgColor)
                cg.fillEllipse(in: CGRect(x: x, y: y, width: r * 2, height: r * 1.4))
            }
            cg.restoreGState()
        }
    }

    func projectedTreeChopPoint(at index: Int) -> CGPoint? {
        guard let view, treeEntries.indices.contains(index) else { return nil }
        let entry = treeEntries[index]
        let localCut = SCNVector3(entry.worldBasePosition.x, soilY + entry.pivotOrigin.y + 0.08, entry.worldBasePosition.z)
        let world = worldRoot.convertPosition(localCut, to: nil)
        return projectVisiblePoint(world, viewportSize: view.bounds.size, bounds: view.bounds)
    }

    func projectedNgoredWeedPoint(at index: Int, in viewportBounds: CGRect? = nil) -> CGPoint? {
        guard ngoredWeedRoots.indices.contains(index),
              let targetBounds = resolveProjectionBounds(viewportBounds) else { return nil }
        let pos = ngoredWeedRoots[index].simdWorldPosition
        let world = SCNVector3(pos.x, pos.y + 0.08, pos.z)
        let bounds = targetBounds.inset(by: UIEdgeInsets(top: 75, left: 24, bottom: 45, right: 24))
        return projectVisiblePoint(world, viewportSize: targetBounds.size, bounds: bounds)
    }

    /// Cover the visible blades from soil to tip, with room for a fingertip.
    func ngoredWeedHitArea(at index: Int) -> CGRect? {
        guard let view, ngoredWeedRoots.indices.contains(index) else { return nil }
        let basePos = ngoredWeedRoots[index].simdWorldPosition
        let size = view.bounds.size
        guard let base = projectScreenPoint(SCNVector3(basePos.x, basePos.y, basePos.z), viewportSize: size),
              let tip = projectScreenPoint(SCNVector3(basePos.x, basePos.y + 0.27, basePos.z), viewportSize: size) else {
            return nil
        }
        let area = CGRect(x: min(tip.x, base.x), y: min(tip.y, base.y),
                          width: abs(tip.x - base.x), height: abs(tip.y - base.y))
            .insetBy(dx: -42, dy: -20)
        return view.bounds.intersects(area) ? area : nil
    }

    private func resolveProjectionBounds(_ viewportBounds: CGRect?) -> CGRect? {
        if let viewportBounds, viewportBounds.width > 1, viewportBounds.height > 1 {
            return viewportBounds
        }
        guard let view, view.bounds.width > 1, view.bounds.height > 1 else { return nil }
        return view.bounds
    }

    private func projectVisiblePoint(_ world: SCNVector3, viewportSize: CGSize, bounds: CGRect) -> CGPoint? {
        guard let point = projectScreenPoint(world, viewportSize: viewportSize) else { return nil }
        return bounds.contains(point) ? point : nil
    }

    /// Projects directly from `cameraNode`'s live model transform so overlays stay locked to the current frame.
    private func projectScreenPoint(_ world: SCNVector3, viewportSize: CGSize) -> CGPoint? {
        guard let camera = cameraNode.camera,
              viewportSize.width > 1, viewportSize.height > 1 else { return nil }
        let worldPos = SIMD3<Float>(Float(world.x), Float(world.y), Float(world.z))
        let cameraTransform = cameraNode.simdTransform
        let camPos = simd_make_float3(cameraTransform.columns.3)
        let camForward = -simd_normalize(simd_make_float3(cameraTransform.columns.2))
        let toNode = worldPos - camPos
        let distance = simd_length(toNode)
        guard distance > 0.001, simd_dot(camForward, toNode / distance) > 0.25 else { return nil }

        let viewMatrix = simd_inverse(cameraTransform)
        let projection = simd_float4x4(camera.projectionTransform(withViewportSize: viewportSize))
        let clip = projection * (viewMatrix * SIMD4<Float>(worldPos, 1))
        guard clip.w > 0.0001 else { return nil }
        let ndcX = clip.x / clip.w
        let ndcY = clip.y / clip.w
        guard ndcX.isFinite, ndcY.isFinite else { return nil }
        return CGPoint(
            x: CGFloat(ndcX * 0.5 + 0.5) * viewportSize.width,
            y: CGFloat(0.5 - ndcY * 0.5) * viewportSize.height
        )
    }

    private func buildNgoredRice(using materials: NgahumaMaterials) {
        ngoredRiceRoots.removeAll()
        let glowMaterial = SCNMaterial()
        glowMaterial.lightingModel = .constant
        glowMaterial.diffuse.contents = materials.sunSkyGlowSprite
        glowMaterial.multiply.contents = UIColor(red: 1, green: 0.84, blue: 0.42, alpha: 1)
        glowMaterial.blendMode = .add
        glowMaterial.writesToDepthBuffer = false
        let glowPlane = SCNPlane(width: 0.30, height: 0.24)
        glowPlane.materials = [glowMaterial]

        for (index, angle) in Self.ngoredRiceAngles.enumerated() {
            // Place each padi plant between adjacent cuttable weeds.
            // Keep rice between the first four weeds in the forward half of the field.
            let radius: Float = 1.12
            let base = SCNVector3(sin(angle) * radius, soilY, -cos(angle) * radius)
            let plant = HomeSceneRenderer.makeNgoredTransitionRicePlant()
            plant.name = "ngoredRice_\(index)"
            plant.position = base
            let glow = SCNNode(geometry: glowPlane)
            glow.name = "ngoredRiceGlow"
            glow.position.y = 0.10
            glow.castsShadow = false
            glow.constraints = [SCNBillboardConstraint()]
            // Inherit the leaves' fade as the rice emerges.
            plant.childNode(withName: "homeRiceLeaves", recursively: false)?.addChildNode(glow)
            let plantingPoint = SCNNode()
            plantingPoint.name = "ngoredPlantingPoint"
            plantingPoint.addChildNode(HomeSceneRenderer.makePlantingHoleNode(homePreview: true))
            let seedOffsets: [(Float, Float)] = [
                (-0.004, 0.001), (0.004, -0.001),
                (0.001, 0.004), (0.001, -0.004)
            ]
            for (x, z) in seedOffsets {
                let seed = HomeSceneRenderer.makePlantingSeedNode()
                seed.position = SCNVector3(x, 0.008, z)
                seed.scale = SCNVector3(0.72, 0.72, 0.72)
                plantingPoint.addChildNode(seed)
            }
            plant.addChildNode(plantingPoint)
            worldRoot.addChildNode(plant)
            plant.scale = SCNVector3(1, 1, 1)
            plant.isHidden = true
            ngoredRiceRoots.append(plant)
        }
    }

    private nonisolated static func applyNgoredRiceGrowth(_ plant: SCNNode, growth: Float) {
        let leaves = plant.childNode(withName: "homeRiceLeaves", recursively: false)
        leaves?.opacity = CGFloat(min(1, growth * 9))
        for blade in leaves?.childNodes ?? [] {
            blade.morpher?.setWeight(CGFloat(growth), forTargetAt: 0)
        }
        for panicle in plant.childNode(withName: "homeRicePanicles", recursively: false)?.childNodes ?? [] {
            panicle.opacity = CGFloat(growth)
            panicle.scale = SCNVector3(growth, growth, growth)
        }
        plant.childNode(withName: "ngoredPlantingPoint", recursively: false)?.opacity = CGFloat(max(0, 1 - growth * 8))
    }

    func growNgoredRice() {
        for plant in ngoredRiceRoots {
            plant.removeAction(forKey: "riceGrowth")
            plant.removeAction(forKey: "ngoredGrowth")
            plant.isHidden = false
            let duration: TimeInterval = reduceMotion ? 0.05 : 8.0
            let growth = SCNAction.customAction(duration: duration) { node, elapsed in
                let progress = min(1, max(0, Float(elapsed) / Float(duration)))
                Self.applyNgoredRiceGrowth(node, growth: HomeSceneRenderer.riceGrowthAmount(progress))
            }
            plant.runAction(growth, forKey: "riceGrowth")
        }
    }

    func resetNgoredRice() {
        for plant in ngoredRiceRoots {
            plant.removeAction(forKey: "riceGrowth")
            plant.removeAction(forKey: "ngoredGrowth")
            plant.scale = SCNVector3(1, 1, 1)
            Self.applyNgoredRiceGrowth(plant, growth: 0)
            plant.isHidden = false
        }
    }

    func setNgoredRain(_ active: Bool) {
        ngoredRainRequested = active
        SCNTransaction.begin()
        SCNTransaction.animationDuration = reduceMotion ? 0 : 1.2
        groundMaterial?.multiply.contents = active
            ? UIColor(red: 0.70, green: 0.66, blue: 0.61, alpha: 1) : UIColor.white
        // Distance haze affects the mountains and sky more than nearby crops.
        scnScene.fogColor = UIColor(red: 0.48, green: 0.52, blue: 0.55, alpha: 1)
        scnScene.fogStartDistance = active ? 5 : 100
        scnScene.fogEndDistance = active ? 32 : 150
        sunKeyLight.intensity = active ? 100 : 155
        sunDiskMaterial?.transparency = active ? 0.28 : 1
        sunHaloMaterial?.transparency = active ? 0.16 : 1
        skyDomeMaterial?.multiply.contents = active
            ? UIColor(red: 0.78, green: 0.82, blue: 0.86, alpha: 1) : UIColor.white
        SCNTransaction.commit()
        guard active else {
            ngoredRainNodes.forEach { node in
                node.particleSystems?.forEach { $0.birthRate = 0 }
            }
            return
        }
        guard ngoredRainNodes.isEmpty else {
            ngoredRainNodes.forEach { $0.particleSystems?.forEach { $0.birthRate = 620 } }
            return
        }

        let rainImage = makeRainStreakImage()
        for layer in 0..<2 {
            let system = SCNParticleSystem()
            system.birthRate = layer == 0 ? 760 : 380
            system.particleLifeSpan = layer == 0 ? 1.35 : 2.0
            system.particleLifeSpanVariation = 0.25
            system.particleVelocity = layer == 0 ? 2.8 : 2.0
            system.particleVelocityVariation = 0.55
            system.emittingDirection = SCNVector3(0, -1, 0)
            system.spreadingAngle = 5
            system.acceleration = SCNVector3(0, -0.18, 0)
            system.emitterShape = SCNBox(width: 5.8, height: 0.015, length: 3.0, chamferRadius: 0)
            system.birthLocation = .surface
            system.birthDirection = .constant
            system.particleImage = rainImage
            system.particleColor = layer == 0
                ? UIColor(red: 0.78, green: 0.86, blue: 0.91, alpha: 0.46)
                : UIColor(red: 0.86, green: 0.90, blue: 0.92, alpha: 0.30)
            system.particleSize = layer == 0 ? 0.075 : 0.045
            system.particleSizeVariation = 0.010
            system.orientationMode = .billboardYAligned
            system.blendMode = .alpha
            system.isLightingEnabled = false
            system.writesToDepthBuffer = false

            let emitter = SCNNode()
            emitter.name = "ngoredRain3D_\(layer)"
            emitter.position = SCNVector3(0, layer == 0 ? 2.5 : 4.1, -1.5)
            emitter.addParticleSystem(system)
            worldRoot.addChildNode(emitter)
            ngoredRainNodes.append(emitter)
        }
    }

    private func makeRainStreakImage() -> UIImage {
        // Square transparent sprite keeps a narrow droplet narrow when SceneKit
        // maps it to a square particle; clip the gradient to the water silhouette.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: 96, height: 96), format: format).image { context in
            let drop = UIBezierPath()
            drop.move(to: CGPoint(x: 48, y: 6))
            drop.addCurve(to: CGPoint(x: 51, y: 76), controlPoint1: CGPoint(x: 49, y: 30), controlPoint2: CGPoint(x: 51, y: 63))
            drop.addQuadCurve(to: CGPoint(x: 45, y: 76), controlPoint: CGPoint(x: 48, y: 90))
            drop.addCurve(to: CGPoint(x: 48, y: 6), controlPoint1: CGPoint(x: 45, y: 63), controlPoint2: CGPoint(x: 47, y: 30))
            drop.close()
            drop.addClip()
            let colors = [UIColor.white.withAlphaComponent(0.02).cgColor,
                          UIColor.white.withAlphaComponent(0.65).cgColor,
                          UIColor.white.withAlphaComponent(0.90).cgColor] as CFArray
            let locations: [CGFloat] = [0, 0.7, 1]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) {
                context.cgContext.drawLinearGradient(gradient,
                    start: CGPoint(x: 48, y: 6), end: CGPoint(x: 48, y: 84), options: [])
            }
        }
    }

    func uprootNgoredWeed(_ index: Int) {
        guard ngoredWeedRoots.indices.contains(index) else { return }
        let clump = ngoredWeedRoots[index]
        for blade in clump.childNodes { blade.geometry?.firstMaterial = sharedBladeMaterial }
        uprootedNgoredWeeds.insert(index)
        let rest = ngoredWeedRestPositions[index]
        let right = cameraNode.simdWorldTransform.columns.0
        let pushed = SCNVector3(rest.x + right.x * 0.07, rest.y + 0.012, rest.z + right.z * 0.07)

        if reduceMotion {
            clump.position = pushed
            clump.eulerAngles = SCNVector3(0.8, 0.3, index.isMultiple(of: 2) ? 1.1 : -1.1)
            return
        }

        let lift = SCNAction.move(to: SCNVector3(pushed.x, rest.y + 0.18, pushed.z), duration: 0.22)
        lift.timingMode = .easeOut
        let tip = SCNAction.rotateTo(x: 0.35, y: 0.12, z: 0.5, duration: 0.22)
        let land = SCNAction.move(to: SCNVector3(rest.x + right.x * 0.19, rest.y + 0.02, rest.z + right.z * 0.19), duration: 0.28)
        land.timingMode = .easeIn
        let topple = SCNAction.rotateTo(x: 0.8, y: 0.3, z: 1.1, duration: 0.28)
        clump.runAction(.sequence([
            .group([lift, tip]), .group([land, topple]),
        ]), forKey: "ngoredStrike")
    }

    func restoreNgoredWeeds() {
        uprootedNgoredWeeds.removeAll()
        for (index, clump) in ngoredWeedRoots.enumerated() {
            clump.removeAction(forKey: "ngoredStrike")
            clump.removeAction(forKey: "rainDissolve")
            clump.removeAction(forKey: "weedRegrowth")
            clump.removeAction(forKey: "weedInitialGrowth")
            clump.isHidden = index >= 4
            clump.opacity = 1
            clump.scale = SCNVector3(1, 1, 1)
            clump.eulerAngles = SCNVector3Zero
            clump.position = ngoredWeedRestPositions[index]
            for blade in clump.childNodes {
                blade.geometry?.firstMaterial = standingWeedMaterial
                blade.isHidden = false
            }
        }
    }

    func dissolveUprootedWeedsWithRain() {
        for index in uprootedNgoredWeeds.sorted() where ngoredWeedRoots.indices.contains(index) {
            let clump = ngoredWeedRoots[index]
            let fade = SCNAction.fadeOut(duration: reduceMotion ? 0.08 : 1.4)
            let hide = SCNAction.run { node in node.isHidden = true }
            clump.runAction(.sequence([.wait(duration: Double(index) * 0.28), fade, hide]), forKey: "rainDissolve")
        }
        uprootedNgoredWeeds.removeAll()
    }

    @ObservationIgnored private var bladeShapes: [SIMD3<Float>: SCNGeometry] = [:]
    @ObservationIgnored private var sharedBladeMaterial: SCNMaterial?

    private func bladeMaterial(using materials: NgahumaMaterials) -> SCNMaterial {
        if let sharedBladeMaterial { return sharedBladeMaterial }
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.normal.contents = materials.leafNormal
        material.normal.intensity = 0.08
        material.diffuse.contents = materials.grassBladeTexture
        // Match HomeView (SceneKitCropView lines 1783-1801)
        material.multiply.contents = UIColor(white: 0.96, alpha: 1)
        material.emission.intensity = 0
        material.roughness.contents = 0.92
        material.metalness.contents = 0.0
        material.isDoubleSided = true
        material.transparencyMode = .aOne
        material.writesToDepthBuffer = true
        material.diffuse.wrapS = .repeat
        material.diffuse.wrapT = .clamp
        NgahumaMaterials.smoothTextureSampling(material.diffuse)
        sharedBladeMaterial = material
        return material
    }

    @discardableResult
    private func addBlade(
        to root: SCNNode,
        base: SCNVector3,
        height: Float,
        width: Float,
        yaw: Float,
        mass: CGFloat,
        response: Float,
        tint: UIColor,
        phase: Float,
        materials: NgahumaMaterials,
        castsShadow: Bool = false
    ) -> SCNMaterial {
        let material = bladeMaterial(using: materials)
        let arch = height * (0.20 + response * 0.05)
        let shape = SIMD3(height, width, arch)
        let geometry: SCNGeometry
        if let cached = bladeShapes[shape] {
            geometry = cached
        } else {
            geometry = SceneGeometry.makeBladeGeometry(height: height, width: width, arch: arch, material: material)
            bladeShapes[shape] = geometry
        }
        let pivot = SCNNode(geometry: geometry)
        pivot.name = "blade"
        pivot.position = base
        pivot.eulerAngles.y = yaw
        pivot.castsShadow = castsShadow
        root.addChildNode(pivot)

        let isWild = root === wildRoot
        let blade = Blade(
            pivot: pivot,
            phase: phase,
            response: response / Float(max(mass, 0.08)),
            restYaw: yaw,
            isWildGrass: isWild
        )
        blades.append(blade)
        if !isWild || !ngoredFieldPresented {
            startBreeze(on: blade)
        }
        return material
    }

    private func startBreeze(on blade: Blade) {
        let active = !reduceMotion && !suspended && (!blade.isWildGrass || !ngoredFieldPresented)
        guard active,
              blade.pivot.action(forKey: Self.windActionKey) == nil else { return }
        let amplitude = CGFloat(min(0.065, 0.035 + blade.response * 0.004))
        let halfPeriod = 2.8 + Double(blade.phase.truncatingRemainder(dividingBy: 1.4))
        let direction: CGFloat = sin(blade.phase) >= 0 ? 1 : -1

        func lean(_ amount: CGFloat, duration: TimeInterval) -> SCNAction {
            let a = SCNAction.rotateTo(
                x: amount * 0.25,
                y: CGFloat(blade.restYaw),
                z: amount,
                duration: duration,
                usesShortestUnitArc: true
            )
            a.timingMode = .easeInEaseOut
            return a
        }
        let loop = SCNAction.sequence([
            lean(-amplitude * direction, duration: halfPeriod),
            lean(amplitude * direction, duration: halfPeriod)
        ])
        blade.pivot.runAction(.sequence([
            lean(amplitude * direction, duration: halfPeriod / 2),
            .repeatForever(loop)
        ]), forKey: Self.windActionKey)
    }

    private func updateWindState() {
        for blade in blades {
            let active = !reduceMotion && !suspended && (!blade.isWildGrass || !ngoredFieldPresented)
            if active {
                startBreeze(on: blade)
            } else {
                blade.pivot.removeAction(forKey: Self.windActionKey)
                blade.pivot.eulerAngles = SCNVector3(0, blade.restYaw, 0)
            }
        }
    }

    // MARK: - 3D Atmospheric Golden Dust Motes (Integrated in Forward World Space)

    private func buildAtmosphericMotes(using materials: NgahumaMaterials) {
        atmosphereMotesRoot.name = "atmosphereMotes"
        worldRoot.addChildNode(atmosphereMotesRoot)

        let moteMaterial = SCNMaterial()
        moteMaterial.lightingModel = .constant
        moteMaterial.diffuse.contents = materials.particleSprite
        // Warm golden sunlight speck matching HomeView's Color(red: 1, green: 0.90, blue: 0.65)
        // with HDR camera exposure compensation
        moteMaterial.multiply.contents = UIColor(red: 1.48, green: 1.33, blue: 0.96, alpha: 1)
        moteMaterial.blendMode = .alpha
        moteMaterial.writesToDepthBuffer = false
        moteMaterial.readsFromDepthBuffer = true
        moteMaterial.isDoubleSided = true
        atmosphereMoteMaterial = moteMaterial

        let billboard = SCNBillboardConstraint()
        billboard.freeAxes = .all

        // Distribute 3D golden dust motes across the forward 180° at depths from 1.05m to 4.2m
        // so they float in front of, between, and behind the 3D trees and grass with real depth occlusion.
        for i in 0..<90 {
            let fi = Float(i)
            let fraction = (fi * 0.6180339).truncatingRemainder(dividingBy: 1)
            let angle = (fraction * 2 - 1) * (Self.arHalfTurn - 0.12)
            let distance = 1.05 + Float((i * 19) % 43) * 0.072
            let baseX = sin(angle) * distance
            let baseZ = -cos(angle) * distance
            let minY = soilY + 0.04 + Float(i % 5) * 0.05
            let maxY = minY + 1.05 + Float(i % 4) * 0.22
            let speed = 0.040 + Float(i % 5) * 0.012
            let phase = (fi * 0.17).truncatingRemainder(dividingBy: 1.0)

            let diameter = CGFloat(0.012 + Float(i % 3) * 0.005)
            let plane = SCNPlane(width: diameter, height: diameter)
            plane.materials = [moteMaterial]

            let moteNode = SCNNode(geometry: plane)
            moteNode.name = "atmosphereMote_\(i)"
            moteNode.constraints = [billboard]
            moteNode.castsShadow = false
            let initialY = minY + (maxY - minY) * phase
            moteNode.position = SCNVector3(baseX, initialY, baseZ)
            moteNode.opacity = CGFloat(sin(phase * .pi) * 0.72)
            atmosphereMotesRoot.addChildNode(moteNode)

            atmosphereMotes.append((
                node: moteNode,
                baseX: baseX,
                baseZ: baseZ,
                minY: minY,
                maxY: maxY,
                speed: speed,
                phase: phase
            ))
        }
    }

    // MARK: - HomeView Fire & Ash Particle Systems (Scaled for 180° Narawas AR)

    private func buildFireAndAsh(using materials: NgahumaMaterials) {
        fireRoot.name = "fire"
        ashRoot.name = "ash"
        worldRoot.addChildNode(fireRoot)
        worldRoot.addChildNode(ashRoot)

        fireLight.type = .omni
        fireLight.color = UIColor(red: 1.0, green: 0.48, blue: 0.12, alpha: 1)
        fireLight.intensity = 0
        fireLight.attenuationStartDistance = 0.2
        fireLight.attenuationEndDistance = 4.5
        fireGlowNode.light = fireLight
        fireGlowNode.position = SCNVector3(0, soilY + 0.25, -1.7)
        fireRoot.addChildNode(fireGlowNode)

        for (patchIndex, patchPos) in patchPositions.enumerated() {
            let patchAngle = atan2(patchPos.x, -patchPos.z)

            // 0. Soft incandescent ground ember glow disk on the soil beneath the fire
            let emberPlane = SCNPlane(width: 0.82, height: 0.82)
            let emberMat = SCNMaterial()
            emberMat.lightingModel = .constant
            emberMat.diffuse.contents = materials.emberGlowSprite
            emberMat.blendMode = .add
            emberMat.writesToDepthBuffer = false
            emberMat.isDoubleSided = true
            emberPlane.materials = [emberMat]

            let emberNode = SCNNode(geometry: emberPlane)
            emberNode.name = "groundEmberGlow_\(patchIndex)"
            emberNode.eulerAngles.x = -.pi / 2
            emberNode.position = SCNVector3(patchPos.x, soilY + 0.003, patchPos.z)
            emberNode.opacity = 0
            emberNode.isHidden = true
            emberNode.renderingOrder = 22
            emberNode.castsShadow = false
            fireRoot.addChildNode(emberNode)
            groundGlowNodes.append(emberNode)

            // 1. Four 3D perimeter flame emitters encircling the OUTSIDE of the trunk bark (radius 0.18m)
            let perimeterOffsets: [(x: Float, z: Float)] = [
                ( 0.18,  0.00), // East
                (-0.18,  0.00), // West
                ( 0.00,  0.18), // North
                ( 0.00, -0.18)  // South
            ]
            for (pIdx, offset) in perimeterOffsets.enumerated() {
                let pNode = SCNNode()
                pNode.name = "flamePerimeter_\(patchIndex)_\(pIdx)"
                pNode.position = SCNVector3(patchPos.x + offset.x, soilY + 0.03, patchPos.z + offset.z)
                pNode.renderingOrder = 25
                let flames = makeFlames(sprite: materials.flameTongueSprite)
                pNode.addParticleSystem(flames)
                fireRoot.addChildNode(pNode)
                flameSystems.append(flames)
            }

            // 2. Stump top fracture flame emitter (bursting up from the cut wood cross-section)
            let fractureNode = SCNNode()
            fractureNode.name = "flameFracture_\(patchIndex)"
            fractureNode.position = SCNVector3(patchPos.x, soilY + 0.195, patchPos.z)
            fractureNode.renderingOrder = 26
            let fractureFlames = makeFlames(sprite: materials.flameTongueSprite)
            fractureFlames.emitterShape = SCNBox(width: 0.10, height: 0.01, length: 0.10, chamferRadius: 0)
            fractureNode.addParticleSystem(fractureFlames)
            fireRoot.addChildNode(fractureNode)
            flameSystems.append(fractureFlames)

            // 3. Surrounding ground brushfire emitters (radiating in the grass around the tree)
            let groundOffsets: [(x: Float, z: Float)] = [
                ( sin(patchAngle + 0.75) * 0.36, -cos(patchAngle + 0.75) * 0.36),
                ( sin(patchAngle - 0.85) * 0.48, -cos(patchAngle - 0.85) * 0.48)
            ]
            for (gIdx, gOffset) in groundOffsets.enumerated() {
                let gNode = SCNNode()
                gNode.name = "flameGround_\(patchIndex)_\(gIdx)"
                gNode.position = SCNVector3(patchPos.x + gOffset.x, soilY + 0.02, patchPos.z + gOffset.z)
                gNode.renderingOrder = 24
                let gFlames = makeFlames(sprite: materials.flameTongueSprite)
                gFlames.emitterShape = SCNBox(width: 0.20, height: 0.01, length: 0.20, chamferRadius: 0)
                gNode.addParticleSystem(gFlames)
                fireRoot.addChildNode(gNode)
                flameSystems.append(gFlames)
            }

            // 4. Upward swirling sparks and thermal smoke plume
            let atmosphereNode = SCNNode()
            atmosphereNode.position = SCNVector3(patchPos.x, soilY + 0.08, patchPos.z)
            let sparks = NgahumaMaterials.makeFireSparks(sprite: materials.particleSprite, scale: 1.15)
            sparks.emitterShape = SCNBox(width: 0.36, height: 0.02, length: 0.36, chamferRadius: 0)
            let smoke = makeSmoke(sprite: materials.particleSprite)
            atmosphereNode.addParticleSystem(sparks)
            atmosphereNode.addParticleSystem(smoke)
            fireRoot.addChildNode(atmosphereNode)
            sparkSystems.append(sparks)
            smokeSystems.append(smoke)

            // 5. HomeView dark ash clods left behind across burned stumps & grass
            for c in 0..<5 {
                let cAngle = Float(patchIndex * 5 + c) * 1.047
                let dist: Float = 0.08 + Float(c % 3) * 0.16
                let sphere = SCNSphere(radius: 0.026)
                sphere.segmentCount = 8
                let mat = SCNMaterial()
                mat.lightingModel = .lambert
                mat.diffuse.contents = UIColor(red: 0.14, green: 0.10, blue: 0.08, alpha: 1)
                mat.roughness.contents = 0.98
                sphere.materials = [mat]

                let clod = SCNNode(geometry: sphere)
                clod.position = SCNVector3(
                    patchPos.x + cos(cAngle) * dist,
                    soilY,
                    patchPos.z + sin(cAngle) * dist
                )
                clod.opacity = 0
                clod.isHidden = true
                ashRoot.addChildNode(clod)
                ashNodes.append(clod)
            }
        }
    }

    // MARK: - User Interactions (Swipe to Cut Tree, Motion to Look Left/Right, Tap to Ignite & Burn)

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        guard let view, !suspended else { return }
        guard stage == .prepared || stage == .burning else { return }
        let point = gesture.location(in: view)
        let near = view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 0))
        let far = view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 1))
        let direction = SIMD3<Float>(far.x - near.x, far.y - near.y, far.z - near.z)
        guard direction.y < -0.0001 else { return }
        let t = (soilY - near.y) / direction.y
        guard t >= 0 else { return }
        let ground = SIMD2<Float>(near.x + direction.x * t, near.z + direction.z * t)
        if let index = patchPositions.indices.min(by: {
            simd_distance(ground, SIMD2(patchPositions[$0].x, patchPositions[$0].z)) < simd_distance(ground, SIMD2(patchPositions[$1].x, patchPositions[$1].z))
        }), simd_distance(ground, SIMD2(patchPositions[index].x, patchPositions[index].z)) < 0.85 {
            onIgnitionRequested?(index)
        }
    }

    private func clearGolokSwing() {
        golokSwingNode?.removeAllActions()
        golokSwingNode?.removeFromParentNode()
        golokSwingNode = nil
    }

    private func playGolokSwing(at index: Int) {
        guard !reduceMotion, !suspended, treeEntries.indices.contains(index) else { return }
        let swing: SCNNode
        if let existing = golokSwingNode {
            swing = existing
        } else {
            guard let url = Bundle.main.url(forResource: "GOLOK", withExtension: "usdz")
                ?? Bundle.main.url(forResource: "GOLOK", withExtension: "usdz", subdirectory: "Features/Chapters/Narawas/Resources"),
                  let source = ToolSceneSource.load(url) else { return }
            let model = source.rootNode.clone()
            let golokLightingMask = 1 << 5
            model.enumerateChildNodes { node, _ in
                if node.camera != nil || node.light != nil {
                    node.removeFromParentNode()
                } else if node.geometry != nil {
                    node.categoryBitMask |= golokLightingMask
                }
            }
            let (minBounds, maxBounds) = model.boundingBox
            let dimensions = SCNVector3(maxBounds.x - minBounds.x, maxBounds.y - minBounds.y, maxBounds.z - minBounds.z)
            let longest = max(dimensions.x, dimensions.y, dimensions.z)
            guard longest.isFinite, longest > 0.0001 else { return }
            let scale = 0.10 / longest
            // Add a little width and depth while preserving the longest axis.
            let crossScale = scale * 1.15
            let toolScale = SCNVector3(
                dimensions.x == longest ? scale : crossScale,
                dimensions.y == longest ? scale : crossScale,
                dimensions.z == longest ? scale : crossScale
            )
            model.scale = toolScale
            model.position = SCNVector3(
                -(minBounds.x + maxBounds.x) * toolScale.x / 2,
                -(minBounds.y + maxBounds.y) * toolScale.y / 2,
                -(minBounds.z + maxBounds.z) * toolScale.z / 2
            )
            swing = SCNNode()
            swing.addChildNode(model)
            let fill = SCNLight()
            // A soft fill keeps the tool readable without a hotspot on the blade.
            fill.type = .ambient
            fill.intensity = 100
            fill.categoryBitMask = golokLightingMask
            let fillNode = SCNNode()
            fillNode.light = fill
            swing.addChildNode(fillNode)
            worldRoot.addChildNode(swing)
            golokSwingNode = swing
        }

        let tree = treeEntries[index]
        let contact = SIMD3<Float>(tree.worldBasePosition.x, soilY + tree.pivotOrigin.y, tree.worldBasePosition.z)
        let side = motionOrientation.act(SIMD3<Float>(1, 0, 0))
        let towardCamera = motionOrientation.act(SIMD3<Float>(0, 0, 1))
        let hit = contact + towardCamera * 0.20 + SIMD3<Float>(0, 0.05, 0)
        let start = hit + side * 0.34 + SIMD3<Float>(0, 0.26, 0)
        swing.removeAllActions()
        swing.isHidden = false
        swing.opacity = 1
        swing.simdPosition = start
        swing.simdOrientation = motionOrientation * simd_quatf(angle: -0.85, axis: [0, 0, 1])

        let strike = SCNAction.group([
            .move(to: SCNVector3(hit.x, hit.y, hit.z), duration: 0.11),
            .rotateBy(x: 0, y: 0, z: 1.05, duration: 0.11)
        ])
        strike.timingMode = .easeIn
        let recovery = SCNAction.group([
            .move(to: SCNVector3(start.x, start.y, start.z), duration: 0.22),
            .fadeOut(duration: 0.22)
        ])
        recovery.timingMode = .easeOut
        swing.runAction(.sequence([strike, .wait(duration: 0.12), recovery, .hide()]), forKey: "golokSwing")
    }

    func animateChop(
        _ index: Int,
        tapCount: Int,
        requiredTaps: Int,
        slashDirection: CGVector = CGVector(dx: -1, dy: 0)
    ) {
        let chopFraction = Float(tapCount) / Float(max(1, requiredTaps))
        treeChopProgress[index] = chopFraction
        // Swipe right-to-left (dx <= 0) pushes the trunk top left (+Z); left-to-right pushes it right (-Z).
        let recoilSign: Float = slashDirection.dx > 0 ? -1 : 1
        treeChopRecoilSign[index] = recoilSign

        // Stage 1 haptic: crisp initial swipe-release snap; Stage 2 fires heavy impact thud right when blade bites bark.
        feedback.impactOccurred(intensity: 0.36)
        heavyFeedback.prepare()

        if reduceMotion {
            treeChopStartTimes[index] = CACurrentMediaTime()
            return
        }

        scheduleImpact(after: 0.145) { [weak self] in
            guard let self, !self.suspended else { return }
            self.treeChopStartTimes[index] = CACurrentMediaTime()
            self.heavyFeedback.impactOccurred(intensity: min(1.0, 0.68 + 0.10 * CGFloat(tapCount)))
            self.triggerCameraImpact(sign: recoilSign, strength: 0.0042 + 0.0008 * Float(tapCount))
            if self.treeEntries.indices.contains(index) {
                let entry = self.treeEntries[index]
                let cutWorldPos = SCNVector3(
                    entry.worldBasePosition.x,
                    self.soilY + entry.pivotOrigin.y,
                    entry.worldBasePosition.z
                )
                self.emitCutSplinters(at: cutWorldPos)
            }
        }
    }

    func animateCut(_ index: Int, slashDirection: CGVector = CGVector(dx: -1, dy: 0)) {
        treeChopProgress[index] = 1.0
        let recoilSign: Float = slashDirection.dx > 0 ? -1 : 1
        treeChopRecoilSign[index] = recoilSign
        feedback.impactOccurred(intensity: 0.45)
        heavyFeedback.prepare()

        if reduceMotion {
            treeCutStartTimes[index] = CACurrentMediaTime()
            if treeEntries.indices.contains(index) {
                applyTreeFallState(index: index, fallT: 1.0)
            }
            return
        }

        // Start tree split cleanly as the finishing blow strikes the trunk.
        treeCutStartTimes[index] = CACurrentMediaTime() + 0.135
        scheduleImpact(after: 0.145) { [weak self] in
            guard let self, !self.suspended else { return }
            self.heavyFeedback.impactOccurred(intensity: 1.0)
            self.triggerCameraImpact(sign: recoilSign, strength: 0.0068)
        }
    }

    private func scheduleImpact(after delay: TimeInterval, action: @escaping @MainActor () -> Void) {
        let task = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(Int(delay * 1000))) } catch { return }
            guard !Task.isCancelled else { return }
            action()
            self?.impactTasks.removeAll { $0.isCancelled }
        }
        impactTasks.append(task)
    }

    private func cancelImpactTasks() {
        for task in impactTasks { task.cancel() }
        impactTasks.removeAll()
    }

    private func triggerCameraImpact(sign: Float, strength: Float) {
        guard !reduceMotion else { return }
        cameraImpactStartTime = CACurrentMediaTime()
        cameraImpactSign = sign
        cameraImpactStrength = strength
    }

    private func currentCameraImpactQuat() -> simd_quatf {
        guard !reduceMotion, let start = cameraImpactStartTime else {
            return simd_quatf(angle: 0, axis: [0, 1, 0])
        }
        let dt = Float(max(0, CACurrentMediaTime() - start))
        guard dt < 0.16 else {
            cameraImpactStartTime = nil
            return simd_quatf(angle: 0, axis: [0, 1, 0])
        }
        let wave = sin(dt * 48) * exp(-dt * 24) * cameraImpactStrength
        let yawPunch = simd_quatf(angle: wave * cameraImpactSign, axis: [0, 1, 0])
        let rollPunch = simd_quatf(angle: wave * 0.65 * cameraImpactSign, axis: [0, 0, 1])
        return yawPunch * rollPunch
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer is UIPanGestureRecognizer else { return true }
        return stage == .clearing
    }

    @objc private func swipedToCut(_ gesture: UIPanGestureRecognizer) {
        guard let view, !suspended, stage == .clearing else { return }
        let currentPoint = gesture.location(in: view)

        switch gesture.state {
        case .began:
            swipeAnchorPoint = currentPoint
            lastSwipePoint = currentPoint
            lastSlashDirection = .zero
            slashedInCurrentStroke = false

        case .changed:
            var dx = currentPoint.x - swipeAnchorPoint.x
            var dy = currentPoint.y - swipeAnchorPoint.y
            var distFromAnchor = hypot(dx, dy)

            if slashedInCurrentStroke {
                let stepDx = currentPoint.x - lastSwipePoint.x
                let stepDy = currentPoint.y - lastSwipePoint.y
                let dot = stepDx * lastSlashDirection.dx + stepDy * lastSlashDirection.dy
                if dot < -2.0 && distFromAnchor >= 22 {
                    slashedInCurrentStroke = false
                    swipeAnchorPoint = lastSwipePoint
                    dx = currentPoint.x - swipeAnchorPoint.x
                    dy = currentPoint.y - swipeAnchorPoint.y
                    distFromAnchor = hypot(dx, dy)
                }
            }

            if !slashedInCurrentStroke && distFromAnchor >= 16 {
                if let index = hitTreeIndex(from: swipeAnchorPoint, to: currentPoint, in: view) {
                    slashedInCurrentStroke = true
                    let invLen = 1.0 / max(1.0, distFromAnchor)
                    lastSlashDirection = CGVector(dx: dx * invLen, dy: dy * invLen)
                    swipeAnchorPoint = currentPoint
                    onTreeTapped?(index)
                }
            }
            lastSwipePoint = currentPoint

        default:
            slashedInCurrentStroke = false
            lastSlashDirection = .zero
        }
    }

    private func hitTreeIndex(from start: CGPoint, to end: CGPoint, in view: SCNView) -> Int? {
        let samples = 5
        for step in 0...samples {
            let t = CGFloat(step) / CGFloat(samples)
            let point = CGPoint(
                x: start.x + (end.x - start.x) * t,
                y: start.y + (end.y - start.y) * t
            )
            let hits = view.hitTest(point, options: [
                SCNHitTestOption.boundingBoxOnly: true,
                SCNHitTestOption.searchMode: SCNHitTestSearchMode.all.rawValue
            ])
            for hit in hits {
                var current: SCNNode? = hit.node
                while let node = current {
                    if let name = node.name, name.hasPrefix("patch-"),
                       let index = Int(name.dropFirst(6)),
                       treeCutStartTimes[index] == nil {
                        return index
                    }
                    current = node.parent
                }
            }
        }

        // Fallback screen-space proximity check so fast slashes across a visible trunk always register
        let mid = CGPoint(x: (start.x + end.x) * 0.5, y: (start.y + end.y) * 0.5)
        for (index, entry) in treeEntries.enumerated() where treeCutStartTimes[index] == nil {
            let trunkWorld = SCNVector3(
                entry.worldBasePosition.x,
                soilY + 0.42,
                entry.worldBasePosition.z
            )
            let projected = view.projectPoint(trunkWorld)
            guard projected.z > 0 && projected.z < 1.0 else { continue }
            let screenX = CGFloat(projected.x)
            let screenY = CGFloat(projected.y)
            let minX = min(start.x, end.x) - 70
            let maxX = max(start.x, end.x) + 70
            if screenX >= minX && screenX <= maxX && abs(mid.y - screenY) <= 170 {
                return index
            }
        }
        return nil
    }

    enum LookEdge { case left, right }
    private(set) var lookEdge: LookEdge?
    private(set) var edgeReturnDegrees = 0

    @ObservationIgnored private var edgeImpact: UIImpactFeedbackGenerator?
    @ObservationIgnored private var nextEdgeImpactTime: CFTimeInterval = 0
    private enum AimTarget: Hashable { case tree(Int), soil(Int), weed(Int) }
    @ObservationIgnored private var visibleInteractionTargets = Set<AimTarget>()
    @ObservationIgnored private var nextTargetFeedbackCheck: CFTimeInterval = 0
    private let visibleTargetFeedback = UINotificationFeedbackGenerator()
    @ObservationIgnored var activeWeedTargets: (() -> Range<Int>)?

    func clearLookEdge() {
        guard lookEdge != nil || edgeReturnDegrees != 0 else { return }
        lookEdge = nil
        edgeReturnDegrees = 0
    }

    private func updateLookEdge(yaw: Float) {
        if abs(yaw) < Self.arHalfTurn - .pi / 60 {
            clearLookEdge()
            return
        }
        guard abs(yaw) >= Self.arHalfTurn - 0.001 || lookEdge != nil else { return }
        let remaining = abs(yaw) - (Self.arHalfTurn - .pi / 60)
        let nextDegrees = max(1, Int(ceil(remaining * 180 / .pi)))
        if edgeReturnDegrees != nextDegrees { edgeReturnDegrees = nextDegrees }
        let side: LookEdge = yaw > 0 ? .left : .right
        guard lookEdge != side else { return }
        lookEdge = side
        if let view {
            if edgeImpact == nil {
                edgeImpact = UIImpactFeedbackGenerator(style: .rigid, view: view)
            }
            edgeImpact?.prepare()
            nextEdgeImpactTime = 0
            pulseLookEdge(at: CACurrentMediaTime())
        }
    }

    private func pulseLookEdge(at time: CFTimeInterval) {
        guard let side = lookEdge, let edgeImpact, let view, view.window != nil,
              time >= nextEdgeImpactTime else { return }
        let x = side == .left ? view.bounds.minX : view.bounds.maxX - 1
        edgeImpact.impactOccurred(intensity: 1, at: CGPoint(x: x, y: view.bounds.midY))
        edgeImpact.prepare()
        nextEdgeImpactTime = time + 0.35
    }

    @ObservationIgnored private var previousHeading: Float = 0
    @ObservationIgnored private var headingOffset: Float = 0

    private func resetHeading() {
        visibleInteractionTargets.removeAll()
        motionReference = motionOrientation
        previousHeading = 2 * atan2(motionOrientation.imag.y, motionOrientation.real)
        headingOffset = 0
        clearLookEdge()
    }

    func beginMotionLook() {
        resetHeading()
        visibleTargetFeedback.prepare()
        updatePreviewCamera(fixedPosition: true)
        updateVisibleTargetFeedback()
    }

    func focusNgoredRice() {
        // The first rice clump is on the right side of the forward field.
        focusNgored(at: Self.ngoredRiceAngles[0])
    }

    func frameNgoredWeedingWithoutMotion() {
        // Show both the rice and its neighboring weed on a stationary phone.
        focusNgored(at: (Self.ngoredRiceAngles[0] + Self.ngoredWeedAngles[1]) / 2)
    }

    private func focusNgored(at angle: Float) {
        motionOrientation = simd_quatf(angle: -angle, axis: [0, 1, 0])
        resetHeading()
        updatePreviewCamera(fixedPosition: true)
        updateVisibleTargetFeedback()
    }

    func applyMotionLook(_ relative: simd_quatf, fixedPosition: Bool = false) {
        guard !suspended else { return }
        let combined = simd_normalize(motionReference * relative)
        let yawVector = SIMD4<Float>(0, combined.imag.y, 0, combined.real)
        let rawYaw = 2 * atan2(yawVector.y, yawVector.w)
        let signedYaw = atan2(sin(rawYaw), cos(rawYaw))
        // Clamp the absolute heading. Integrating sample deltas loses motion
        // beyond the limit, so returning to the starting pose leaves an offset.
        // Keep the same edge when the signed heading wraps behind the user.
        let change = signedYaw - previousHeading
        if change < -.pi { headingOffset += 2 * .pi }
        if change > .pi { headingOffset -= 2 * .pi }
        previousHeading = signedYaw
        let heading = signedYaw + headingOffset
        updateLookEdge(yaw: heading)
        let limitedYaw = max(-Self.arHalfTurn, min(Self.arHalfTurn, heading))
        motionOrientation = simd_quatf(angle: limitedYaw, axis: [0, 1, 0])
        updatePreviewCamera(fixedPosition: fixedPosition)
        // Target projection only drives haptics; camera motion follows every frame.
        let now = CACurrentMediaTime()
        if now >= nextTargetFeedbackCheck {
            nextTargetFeedbackCheck = now + 1.0 / 20
            updateVisibleTargetFeedback()
        }
    }

    private func updateVisibleTargetFeedback() {
        guard let view, view.window != nil else {
            visibleInteractionTargets.removeAll()
            return
        }
        let camTransform = cameraNode.simdWorldTransform
        let camPos = simd_make_float3(camTransform.columns.3)
        let camForward = -simd_normalize(simd_make_float3(camTransform.columns.2))
        var visible = Set<AimTarget>()
        func consider(_ target: AimTarget, at position: SCNVector3) {
            let toTarget = SIMD3<Float>(position.x, position.y, position.z) - camPos
            let dist = simd_length(toTarget)
            guard dist > 0.001, simd_dot(camForward, toTarget / dist) > 0.2 else { return }
            let point = view.projectPoint(position)
            guard point.z > 0, point.z < 1 else { return }
            let margin: CGFloat = visibleInteractionTargets.contains(target) ? -0.04 : 0.06
            let bounds = view.bounds.insetBy(dx: view.bounds.width * margin, dy: view.bounds.height * margin)
            if bounds.contains(CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))) { visible.insert(target) }
        }
        if ngoredFieldPresented {
            for i in activeWeedTargets?() ?? 0..<0 where ngoredWeedRestPositions.indices.contains(i) && !uprootedNgoredWeeds.contains(i) {
                let rest = ngoredWeedRestPositions[i]
                consider(.weed(i), at: SCNVector3(rest.x, rest.y + 0.08, rest.z))
            }
        } else if stage == .clearing {
            for (i, tree) in treeEntries.enumerated() where treeCutStartTimes[i] == nil {
                var point = tree.worldBasePosition
                point.y = soilY + 0.42
                consider(.tree(i), at: point)
            }
        } else if stage == .prepared || stage == .burning {
            for i in patchPositions.indices where ignitionTimes[i] == nil {
                consider(.soil(i), at: patchPositions[i])
            }
        }
        if !visible.subtracting(visibleInteractionTargets).isEmpty {
            visibleTargetFeedback.notificationOccurred(.success)
            visibleTargetFeedback.prepare()
        }
        visibleInteractionTargets = visible
    }

    func recenterLook() {
        motionOrientation = simd_quatf(angle: 0, axis: [0, 1, 0])
        resetHeading()
        updatePreviewCamera(fixedPosition: true)
        feedback.impactOccurred(intensity: 0.45)
        feedback.prepare()
    }

    private func updatePreviewCamera(fixedPosition: Bool = false) {
        let downwardPitch: Float = ngoredFieldPresented ? -0.18 : -0.14
        let impactQuat = currentCameraImpactQuat()
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        cameraNode.simdOrientation = motionOrientation * simd_quatf(angle: downwardPitch, axis: [1, 0, 0]) * impactQuat

        let forward = motionOrientation.act(SIMD3<Float>(0, 0, -1))
        let parallaxOffset = SIMD3<Float>(-forward.x * 0.14, 0, -forward.z * 0.10)
        cameraNode.simdPosition = SIMD3<Float>(0, 0.54, 0) + (fixedPosition ? .zero : parallaxOffset)
        SCNTransaction.commit()
        onCameraUpdated?()
    }

    // MARK: - Burning & Frame Update Loop

    private static let burnDuration: Double = 8.0

    func animateIgnition(at index: Int) {
        reportedFireSettled = false
        ignitionTimes[index] = elapsed - (reduceMotion ? Self.burnDuration : 0)
        ActivityAudio.shared.play(.ignite)
        if reduceMotion {
            if treeEntries.indices.contains(index) {
                treeEntries[index].trunk.isHidden = true
                treeEntries[index].rootAnchor.isHidden = true
            }
            reportFireSettled()
            return
        }
        feedback.impactOccurred()
    }

    private func patchBurnTime(_ index: Int) -> Double {
        ignitionTimes[index].map { elapsed - $0 } ?? -1
    }

    private func nearestPatch(to node: SCNNode) -> Int? {
        let position = node.worldPosition
        return patchPositions.indices.min {
            hypot(position.x - patchPositions[$0].x, position.z - patchPositions[$0].z) < hypot(position.x - patchPositions[$1].x, position.z - patchPositions[$1].z)
        }
    }

    private func setFireVolume(_ volume: Float) {
        let level = Int((volume * 100).rounded())
        guard level != fireVolumeLevel else { return }
        fireVolumeLevel = level
        fireAudio.setVolume(Float(level) / 100)
    }

    private func advanceFrame(_ link: CADisplayLink) {
        let dt = lastFrameTimestamp == 0 ? 1.0 / 60.0 : min(max(link.timestamp - lastFrameTimestamp, 0), 0.1)
        lastFrameTimestamp = link.timestamp
        pulseLookEdge(at: link.timestamp)
        stepDisplayFrame(delta: dt)
    }

    /// Runs one vsync-aligned camera and scene update inside a single disabled SceneKit transaction.
    func stepDisplayFrame(delta: TimeInterval) {
        guard !suspended else { return }
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        onBeforeRenderFrame?(delta)
        update(delta)
        SCNTransaction.commit()
    }

    private func update(_ delta: Double) {
        guard !suspended else { return }
        advanceNgoredDayNight(by: delta)
        windTime += Float(min(delta, 0.1))
        let now = CACurrentMediaTime()

        // 1. Update HomeView tree wind shader & individual falling animations (Narawas only)
        if cameraImpactStartTime != nil {
            updatePreviewCamera()
        }
        if !ngoredFieldPresented && stage != .complete {
            for index in treeEntries.indices where !charredPatches.contains(index) {
                let fallT: Float
                if let cutStart = treeCutStartTimes[index] {
                    let duration: Double = reduceMotion ? 0.01 : 0.95
                    fallT = Float(min(1.0, max(0.0, (now - cutStart) / duration)))
                } else {
                    fallT = 0
                }
                applyTreeFallState(index: index, fallT: fallT)
            }
        }

        // 1b. Update 3D floating golden dust motes in world space
        //     (During burning, motes transform into fast-rising fiery cinders)
        if !reduceMotion {
            let moteTime = windTime
            let burnCinderBoost: Float = stage == .burning ? ignited.map {
                let time = Float(patchBurnTime($0))
                return smoothstep(0.0, 1.2, time) * (1.0 - smoothstep(5.5, 7.8, time))
            }.max() ?? 0 : 0
            for mote in atmosphereMotes {
                let effectiveSpeed = mote.speed * (1.0 + burnCinderBoost * 2.5)
                let rawCycle = (moteTime * effectiveSpeed + mote.phase).truncatingRemainder(dividingBy: 1.0)
                let cycle = rawCycle < 0 ? rawCycle + 1.0 : rawCycle
                let y = mote.minY + (mote.maxY - mote.minY) * cycle
                let swayAmp: Float = 0.065 + burnCinderBoost * 0.085
                let swayX = sin(moteTime * (0.8 + burnCinderBoost * 1.6) + mote.phase * 6.283) * swayAmp
                let swayZ = cos(moteTime * (0.65 + burnCinderBoost * 1.3) + mote.phase * 6.283) * swayAmp
                mote.node.position = SCNVector3(mote.baseX + swayX, y, mote.baseZ + swayZ)
                mote.node.opacity = CGFloat(sin(cycle * .pi) * (0.72 + burnCinderBoost * 0.26))
            }
        }

        // 2. Update burning choreography
        guard stage == .burning else { return }

        elapsed += min(delta, 0.1)
        let nextProgress = ignited.reduce(0) { $0 + min(patchBurnTime($1) / Self.burnDuration, 1) } / Double(max(1, patchPositions.count))
        if abs(nextProgress - progress) >= 0.005 || nextProgress >= 1 || progress == 0 {
            progress = nextProgress
        }

        let flicker = 0.90 + 0.06 * sin(windTime * 4.1) + 0.04 * sin(windTime * 7.3)
        let activePatch = ignited.filter { patchBurnTime($0) < 7.5 }.sorted().first ?? 0
        if patchPositions.indices.contains(activePatch) {
            let pos = patchPositions[activePatch]
            fireGlowNode.position = SCNVector3(pos.x, soilY + 0.25, pos.z)
        }

        let fireEnvelope = ignited.map { index -> Float in
            let time = patchBurnTime(index)
            return Float(min(1.0, max(0.0, (time - 0.12) / 0.85)) * max(0.0, min(1.0, (7.5 - time) / 2.2)))
        }.max() ?? 0
        let tintLevel = Int((fireEnvelope * 24).rounded())
        if emberTintLevel != tintLevel { emberTintLevel = tintLevel }
        fireLight.intensity = CGFloat(fireEnvelope * flicker * 380)
        setFireVolume(muted ? 0 : fireEnvelope * 0.48)

        for index in patchPositions.indices {
            let localTime = patchBurnTime(index)
            let isBurningPatch = localTime > 0 && localTime < 5.5
            let isSmokingPatch = localTime > 0 && localTime < 7.5

            // Soft glowing ember bed disk on the soil beneath the fire
            if groundGlowNodes.indices.contains(index) {
                let emberGlow = isBurningPatch
                    ? CGFloat(min(1.0, Float(localTime) / 0.5) * max(0.0, (5.5 - Float(localTime)) / 1.5) * flicker)
                    : 0
                groundGlowNodes[index].opacity = emberGlow * 0.92
                groundGlowNodes[index].isHidden = emberGlow < 0.005
            }

            // Each patch owns 7 3D flame emitters (4 perimeter base + 1 fracture top + 2 ground brush)
            let baseEmitterIdx = index * 7
            for sub in 0..<7 {
                let sysIdx = baseEmitterIdx + sub
                let subDelay = Double(sub % 4) * 0.10
                let subBurn = (localTime - subDelay) > 0 && (localTime - subDelay) < 5.5
                if flameSystems.indices.contains(sysIdx) {
                    flameSystems[sysIdx].birthRate = (subBurn && !reduceMotion && isBurningPatch) ? 46 : 0
                }
            }
            if sparkSystems.indices.contains(index) {
                sparkSystems[index].birthRate = (!reduceMotion && isBurningPatch) ? 16 : 0
            }
            if smokeSystems.indices.contains(index) {
                smokeSystems[index].birthRate = (!reduceMotion && isSmokingPatch) ? 8 : 0
            }

            if localTime > 0 && localTime < 2.5 {
                let burnFraction = Float(min(1.0, localTime / 2.5))
                if treeEntries.indices.contains(index) {
                    let entry = treeEntries[index]
                    let rootAnchor = entry.rootAnchor
                    let rTint = CGFloat(1.0 - burnFraction * 0.55)
                    let gTint = CGFloat(1.0 - burnFraction * 0.78)
                    let bTint = CGFloat(1.0 - burnFraction * 0.90)

                    // Incandescent heat glow on the wood surface where fire touches it:
                    let heatIntensity = CGFloat(sin(burnFraction * .pi) * flicker)
                    let heatEmission = UIColor(
                        red: heatIntensity * 0.95,
                        green: heatIntensity * 0.42,
                        blue: heatIntensity * 0.06,
                        alpha: 1.0
                    )

                    rootAnchor.childNodes.forEach { child in
                        child.geometry?.materials.forEach { mat in
                            mat.multiply.contents = UIColor(red: rTint, green: gTint, blue: bTint, alpha: 1)
                            mat.emission.contents = heatEmission
                        }
                    }
                    entry.baseFracture.childNodes.forEach { child in
                        child.geometry?.materials.forEach { mat in
                            mat.emission.contents = heatEmission
                        }
                    }
                    rootAnchor.opacity = CGFloat(max(0.0, 1.0 - burnFraction * 0.90))
                }
            } else if localTime >= 2.5, charredPatches.insert(index).inserted {
                if treeEntries.indices.contains(index) {
                    let entry = treeEntries[index]
                    entry.rootAnchor.childNodes.forEach { child in
                        child.geometry?.materials.forEach { $0.emission.contents = UIColor.clear }
                    }
                    entry.baseFracture.childNodes.forEach { child in
                        child.geometry?.materials.forEach { $0.emission.contents = UIColor.clear }
                    }
                    entry.rootAnchor.opacity = 0
                    entry.rootAnchor.isHidden = true
                    entry.trunk.opacity = 0
                    entry.trunk.isHidden = true
                    entry.shadow.opacity = 0
                    entry.directionalShadow.opacity = 0
                    entry.directionalShadow.isHidden = true
                }
            }
        }

        let globalBurnT = Float(progress)

        // Char, shrivel, and burn away the wild grass blades across the clearing (matching HomeView)
        for (bladeIdx, blade) in blades.enumerated() {
            let localTime = bladePatches[bladeIdx].map { patchBurnTime($0) } ?? -1
            blade.pivot.opacity = CGFloat(1 - smoothstep(0.35, 0.88, Float(max(0, localTime) / 6.5)))
            let stagger = Float(bladeIdx % 6) * 0.08
            let bladeBurnT = min(1.0, max(0.0, (Float(localTime / 6.5) - stagger) / max(0.1, 0.72 - stagger)))
            if bladeBurnT > 0.001 {
                if let geometry = blade.pivot.geometry, let sharedBladeMaterial,
                   geometry.firstMaterial === sharedBladeMaterial {
                    let scorchedGeometry = geometry.copy() as? SCNGeometry
                    scorchedGeometry?.firstMaterial = sharedBladeMaterial.copy() as? SCNMaterial
                    blade.pivot.geometry = scorchedGeometry
                }
                if bladeBurnT < 0.45 {
                    // Scorching amber-brown phase as flames engulf the grass blade
                    let t = bladeBurnT / 0.45
                    blade.pivot.geometry?.firstMaterial?.multiply.contents = UIColor(
                        red: CGFloat(0.96 - t * 0.16),
                        green: CGFloat(0.96 - t * 0.56),
                        blue: CGFloat(0.96 - t * 0.84),
                        alpha: 1
                    )
                } else {
                    // Deep charcoal blackening & curling into ash
                    let t = (bladeBurnT - 0.45) / 0.55
                    blade.pivot.geometry?.firstMaterial?.multiply.contents = UIColor(
                        red: CGFloat(0.80 - t * 0.70),
                        green: CGFloat(0.40 - t * 0.33),
                        blue: CGFloat(0.12 - t * 0.07),
                        alpha: 1
                    )
                }
                let shrinkY = max(0.18, 1.0 - bladeBurnT * 0.82)
                blade.pivot.scale = SCNVector3(1.0, shrinkY, 1.0)
            }
        }

        if let groundMat = groundMaterial {
            let soilRGB = SIMD3<Float>(1.0, 1.0, 1.0)
            let charRGB = SIMD3<Float>(0.36, 0.28, 0.22)
            let mixed = simd_mix(soilRGB, charRGB, SIMD3<Float>(repeating: globalBurnT))
            groundMat.multiply.contents = UIColor(
                red: CGFloat(mixed.x),
                green: CGFloat(mixed.y),
                blue: CGFloat(mixed.z),
                alpha: 1
            )
        }
        for (index, clod) in ashNodes.enumerated() {
            let localTime = ashPatches[index].map { patchBurnTime($0) } ?? -1
            let ashAlpha = CGFloat(min(1.0, max(0.0, (localTime - 1.5) / 3.0)))
            clod.opacity = ashAlpha
            clod.isHidden = ashAlpha < 0.01
        }
        if ignited.count == patchPositions.count && ignited.allSatisfy({ patchBurnTime($0) >= Self.burnDuration }) {
            reportFireSettled()
        }
    }

    private func applyTreeFallState(index: Int, fallT: Float) {
        guard treeEntries.indices.contains(index) else { return }
        let entry = treeEntries[index]
        let trunk = entry.trunk

        let contactTime: Float = 0.84
        let groundAngle: Float = 1.49
        let chopProgress = treeChopProgress[index] ?? 0
        // Reveal both the standing stump's split wood cross-section (baseFracture)
        // and the falling trunk's cross-section (fallingFracture) as the tree is chopped & splits.
        let fractureReveal = max(chopProgress * 0.45, smoothstep(0.04, 0.22, fallT))
        entry.baseFracture.opacity = CGFloat(fractureReveal)
        entry.fallingFracture.opacity = CGFloat(fractureReveal)

        if fallT >= 0.12 && !crackedTrees.contains(index) {
            crackedTrees.insert(index)
            ActivityAudio.shared.play(.woodCrack)
            if !reduceMotion {
                let cutWorldPos = SCNVector3(
                    entry.worldBasePosition.x,
                    soilY + entry.pivotOrigin.y,
                    entry.worldBasePosition.z
                )
                emitCutSplinters(at: cutWorldPos)
            }
        }

        if fallT >= 0.54 && !fallingSoundTrees.contains(index) {
            fallingSoundTrees.insert(index)
            ActivityAudio.shared.play(.treeFall)
        }

        let angle: Float
        let descent: Float
        var directionalRecoilZ: Float = 0
        var recoilPitchX: Float = 0
        if fallT <= 0.0001 {
            descent = 0
            if !reduceMotion, let chopStart = treeChopStartTimes[index] {
                let dt = Float(max(0, CACurrentMediaTime() - chopStart))
                if dt < 0.42 {
                    let recoilSign = treeChopRecoilSign[index] ?? 1
                    let kickStrength = 0.088 + chopProgress * 0.036
                    // Sharp initial whip away from the chopped side followed by springy hardwood shudder.
                    let whip = exp(-dt * 9.0) * sin(min(.pi, dt * 28.0))
                    let shudder = sin(dt * 36.0) * exp(-dt * 10.5) * 0.52
                    directionalRecoilZ = recoilSign * (whip * 0.72 + shudder) * kickStrength
                    recoilPitchX = abs(whip) * 0.018
                }
            }
            angle = chopProgress * 0.042
        } else {
            let baseTilt: Float = 0.042
            let release = max(baseTilt, smoothstep(0, 0.10, fallT) * 0.052)
            descent = max(0, min(1, (fallT - 0.10) / (contactTime - 0.10)))
            angle = release + (groundAngle - release) * descent * descent
        }

        trunk.eulerAngles.x = angle * 0.34 + recoilPitchX
        trunk.eulerAngles.z = -angle * 0.94 * entry.fallDirection + directionalRecoilZ
        trunk.position = entry.pivotOrigin

        // Fade only the fallen upper trunk after ground impact while keeping
        // entry.rootAnchor + entry.baseFracture (the split stump) standing!
        let upperTreeFade = 1.0 - smoothstep(contactTime, 0.98, fallT)
        if !charredPatches.contains(index) {
            trunk.opacity = CGFloat(upperTreeFade)
            trunk.isHidden = upperTreeFade < 0.005
            entry.rootAnchor.opacity = 1.0
            entry.rootAnchor.isHidden = false
        }

        for material in entry.silhouetteMaterials {
            material.setValue(windTime + Float(index) * 1.37, forKey: "treeWindTime")
            material.setValue((!reduceMotion && !suspended) ? Float(0.0038) * (1 - descent) : Float(0), forKey: "treeWindAmplitude")
            material.setValue(Float(0), forKey: "treeCrownBlend")
            material.setValue(smoothstep(0.10, 0.45, fallT), forKey: "rootSeparation")
        }
        entry.silhouetteMaterials.last?.transparency = 0

        entry.shadow.opacity = 0
        entry.directionalShadow.opacity = 0
        entry.directionalShadow.isHidden = true

        if fallT >= contactTime && !impactedTrees.contains(index) {
            impactedTrees.insert(index)
            feedback.impactOccurred(intensity: 0.55)
            if !reduceMotion {
                let reachX = abs(sin(trunk.eulerAngles.z)) * 0.32 * trunk.scale.y
                let reachZ = abs(sin(trunk.eulerAngles.x)) * 0.32 * trunk.scale.y
                let signX: Float = trunk.eulerAngles.z >= 0 ? 1 : -1
                let signZ: Float = trunk.eulerAngles.x >= 0 ? 1 : -1
                let impactWorld = entry.holder.convertPosition(
                    SCNVector3(reachX * signX, 0.002, reachZ * signZ),
                    to: worldRoot
                )
                emitDust(at: impactWorld)
                emitTreeDebris(at: impactWorld, phase: Float(index) * 0.73)
            }
        }
    }

    private func reportFireSettled() {
        guard !reportedFireSettled else { return }
        reportedFireSettled = true
        onFireSettled?()
    }

    func showBurnedField() {
        emberTintLevel = 0
        fireLight.intensity = 0
        flameSystems.forEach { $0.birthRate = 0 }
        sparkSystems.forEach { $0.birthRate = 0 }
        smokeSystems.forEach { $0.birthRate = 0 }
        groundGlowNodes.forEach {
            $0.opacity = 0
            $0.isHidden = true
        }
        for entry in treeEntries {
            entry.trunk.opacity = 0
            entry.trunk.isHidden = true
            entry.rootAnchor.opacity = 0
            entry.rootAnchor.isHidden = true
            entry.shadow.opacity = 0
            entry.directionalShadow.opacity = 0
            entry.directionalShadow.isHidden = true
        }
        groundMaterial?.multiply.contents = UIColor(red: 0.36, green: 0.28, blue: 0.22, alpha: 1)
        for clod in ashNodes {
            clod.opacity = 1
            clod.isHidden = false
        }
        wildRoot.opacity = 0
        wildRoot.isHidden = true

        setFireVolume(0)
        progress = 1
    }

    /// Presents the pre-burn field as an open Ngored AR space.
    func showNgoredField() {
        emberTintLevel = 0
        if !ngoredFieldPresented { focusNgoredRice() }
        ngoredFieldPresented = true
        updateWindState()
        updatePreviewCamera(fixedPosition: true)
        fireRoot.isHidden = true
        fireRoot.opacity = 0
        ashRoot.isHidden = true
        ashRoot.opacity = 0
        forestRoot.isHidden = true
        forestRoot.opacity = 0
        // Keep the floating motes in the same forward half as the Ngored plants.
        for index in atmosphereMotes.indices {
            let mote = atmosphereMotes[index]
            let fraction = (Float(index) * 0.6180339).truncatingRemainder(dividingBy: 1)
            let angle = (fraction * 2 - 1) * (Self.arHalfTurn - 0.12)
            let distance = hypot(mote.baseX, mote.baseZ)
            atmosphereMotes[index].baseX = sin(angle) * distance
            atmosphereMotes[index].baseZ = -cos(angle) * distance
        }
        treeEntries.forEach { entry in
            entry.trunk.isHidden = true
            entry.rootAnchor.isHidden = true
            entry.shadow.isHidden = true
            entry.directionalShadow.isHidden = true
        }
        groundMaterial?.multiply.contents = UIColor.white
        // Begin in daylight with the sun already visible at the start of its
        // left-to-right overhead path, instead of rising from behind the ridge.
        cameraNode.camera?.projectionDirection = .vertical
        cameraNode.camera?.fieldOfView = 60
        ngoredSkyCamera = cameraNode.simdWorldTransform
        onCameraUpdated?()
        mountainLayerRoot.scale.y = 0.56
        sunLightNode.simdOrientation = simd_quatf(angle: 0, axis: [0, 1, 0])
        sunKeyLight.castsShadow = true
        sunKeyLight.shadowMode = .deferred
        sunKeyLight.shadowColor = UIColor(white: 0.05, alpha: 0.48)
        sunKeyLight.automaticallyAdjustsShadowProjection = false
        sunKeyLight.orthographicScale = 3
        sunKeyLight.zNear = 10
        sunKeyLight.zFar = 22
        sunKeyLight.shadowSampleCount = 2
        sunKeyLight.shadowMapSize = CGSize(width: 512, height: 512)
        positionNgoredSun(at: 0)
        sunDiskMaterial?.transparency = 1
        sunHaloMaterial?.transparency = 1
        ngoredMoonRoot?.opacity = 0
        // Hide the generic grass ring. Only four cuttable weeds and three padi plants remain.
        wildRoot.isHidden = true
        wildRoot.opacity = 0
        for (index, weed) in ngoredWeedRoots.enumerated() {
            weed.isHidden = index >= 4
            weed.opacity = 1
        }
        ngoredRiceRoots.forEach { $0.isHidden = false }
        progress = 0
    }

    func reset() {
        ngoredFieldPresented = false
        emberTintLevel = 0
        setFireVolume(0)
        progress = 0
        elapsed = 0
        ignitionTimes.removeAll()
        reportedFireSettled = false
        if materials != nil {
            buildScene()
        }
    }

    func setSuspended(_ value: Bool) {
        suspended = value
        if value { clearLookEdge() }
        lastFrameTimestamp = 0
        displayLink?.isPaused = value
        view?.isPlaying = !value
        view?.rendersContinuously = !value
        updateWindState()
        if value {
            cancelImpactTasks()
            cameraImpactStartTime = nil
            clearGolokSwing()
            setFireVolume(0)
        }
    }

    func stop() {
        onCameraUpdated = nil
        clearLookEdge()
        edgeImpact = nil
        cancelImpactTasks()
        cameraImpactStartTime = nil
        clearGolokSwing()
        ngoredCycleFrame = nil
        ngoredCycleCompletion = nil
        displayLink?.invalidate()
        displayLink = nil
        setFireVolume(0)
        if let pan { view?.removeGestureRecognizer(pan) }
        pan = nil
        if let tap { view?.removeGestureRecognizer(tap) }
        tap = nil
        view?.isPlaying = false
        view?.rendersContinuously = false
        view = nil
    }

    // MARK: - HomeView Geometry & Particle Builders (Full Root-to-Crown Split Mesh)

    /// Builds a 3D relief tree section covering `startRow..<endRow` (out of 40 vertical rows).
    /// - Rows `0..<6` form the rooted base/flare (`rootAnchor`) sitting flush at `y = 0` (`soilY`).
    /// - Rows `6..<40` form the upper trunk and crown (`pivot`) that splits off at `y = cutHeight`.
    private func makeTreeSectionGeometry(
        from image: UIImage,
        startRow: Int,
        endRow: Int,
        includeWind: Bool
    ) -> SCNGeometry {
        let size = 192
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
                data: bytes.baseAddress,
                width: size,
                height: size,
                bitsPerComponent: 8,
                bytesPerRow: size * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ), let cg = image.cgImage else { return }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
        }
        func opaque(_ x: Int, _ y: Int) -> Bool {
            guard x >= 0, y >= 0, x < size, y < size else { return false }
            return pixels[((size - 1 - y) * size + x) * 4 + 3] > 180
        }
        func occupied(_ x: Int, _ y: Int) -> Bool {
            guard x >= 0, y >= 0, x < size, y < size else { return false }
            for dy in -1...1 {
                for dx in -1...1 where !opaque(x + dx, y + dy) { return false }
            }
            return true
        }
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var uv: [CGPoint] = []
        var frontIndices: [UInt32] = []
        var bodyIndices: [UInt32] = []
        func quad(_ points: [SIMD3<Float>], _ coords: [CGPoint], body: Bool) {
            let base = UInt32(vertices.count)
            let n = simd_normalize(simd_cross(points[1] - points[0], points[2] - points[0]))
            vertices += points.map { SCNVector3($0) }
            normals += Array(repeating: SCNVector3(n), count: 4)
            uv += coords
            let indices: [UInt32] = [base, base + 1, base + 2, base, base + 2, base + 3]
            if body { bodyIndices += indices } else { frontIndices += indices }
        }

        let width: Float = 0.35, height: Float = 0.56
        // Map v=0.012 (the exact bottom-most opaque root pixel of HumaTreeNatural) to y=0.0
        // so the tree roots touch the ground directly without floating or sinking below soilY.
        let vBottomTrim: Float = 0.012
        func mapUVV(_ v: Float) -> Float {
            vBottomTrim + v * (1.0 - vBottomTrim)
        }

        for row in startRow..<endRow {
            for column in 0..<32 {
                let u0 = Float(column) / 32, u1 = Float(column + 1) / 32
                let v0 = Float(row) / 40, v1 = Float(row + 1) / 40
                let uvV0 = mapUVV(v0)
                let uvV1 = mapUVV(v1)
                quad(
                    [
                        SIMD3((u0 - 0.5) * width, v0 * height, 0),
                        SIMD3((u1 - 0.5) * width, v0 * height, 0),
                        SIMD3((u1 - 0.5) * width, v1 * height, 0),
                        SIMD3((u0 - 0.5) * width, v1 * height, 0)
                    ],
                    [
                        CGPoint(x: CGFloat(u0), y: CGFloat(1 - uvV0)),
                        CGPoint(x: CGFloat(u1), y: CGFloat(1 - uvV0)),
                        CGPoint(x: CGFloat(u1), y: CGFloat(1 - uvV1)),
                        CGPoint(x: CGFloat(u0), y: CGFloat(1 - uvV1))
                    ],
                    body: false
                )
            }
        }

        let startPixelY = Int(Float(startRow) / 40.0 * Float(size))
        let endPixelY = Int(Float(endRow) / 40.0 * Float(size))
        for y in startPixelY..<endPixelY {
            for x in 0..<size where occupied(x, y) {
                let u0 = Float(x) / Float(size), u1 = Float(x + 1) / Float(size)
                let v0 = Float(y) / Float(size), v1 = Float(y + 1) / Float(size)
                let uvV0 = mapUVV(v0)
                let uvV1 = mapUVV(v1)
                let d: Float = v0 > 0.60 ? 0.045 : 0.012
                let a = SIMD3<Float>((u0 - 0.5) * width, v0 * height, 0)
                let b = SIMD3<Float>((u1 - 0.5) * width, v0 * height, 0)
                let c = SIMD3<Float>((u1 - 0.5) * width, v1 * height, 0)
                let e = SIMD3<Float>((u0 - 0.5) * width, v1 * height, 0)
                let offset = SIMD3<Float>(0, includeWind ? (-0.24 * d) : 0, -d)
                let coords = [
                    CGPoint(x: CGFloat(u0), y: CGFloat(1 - uvV0)),
                    CGPoint(x: CGFloat(u1), y: CGFloat(1 - uvV0)),
                    CGPoint(x: CGFloat(u1), y: CGFloat(1 - uvV1)),
                    CGPoint(x: CGFloat(u0), y: CGFloat(1 - uvV1))
                ]
                let rear = coords.map {
                    CGPoint(x: $0.x * 0.92 + 0.04, y: max(0, $0.y - CGFloat(d / height)))
                }
                quad([e + offset, c + offset, b + offset, a + offset], coords.reversed(), body: true)
                if !occupied(x - 1, y) { quad([a, e, e + offset, a + offset], [coords[0], coords[3], rear[3], rear[0]], body: true) }
                if !occupied(x + 1, y) { quad([c, b, b + offset, c + offset], [coords[2], coords[1], rear[1], rear[2]], body: true) }
                if !occupied(x, y - 1) { quad([b, a, a + offset, b + offset], [coords[1], coords[0], rear[0], rear[1]], body: true) }
                if !occupied(x, y + 1) { quad([e, c, c + offset, e + offset], [coords[3], coords[2], rear[2], rear[3]], body: true) }
            }
        }

        let front = SCNMaterial()
        front.lightingModel = .constant
        front.diffuse.contents = image
        front.multiply.contents = UIColor(red: 1.48, green: 1.45, blue: 1.38, alpha: 1)
        front.isDoubleSided = true
        front.transparencyMode = .aOne
        front.writesToDepthBuffer = true
        if includeWind {
            front.shaderModifiers = [.geometry: """
            #pragma arguments
            float treeWindTime;
            float treeWindAmplitude;
            float treeCrownBlend;
            #pragma body
            float3 rest = _geometry.position.xyz;
            float crown = smoothstep(0.255, 0.355, rest.y);
            float2 left = (rest.xy - float2(-0.087, 0.385)) / float2(0.095, 0.090);
            float2 middle = (rest.xy - float2(0.0, 0.423)) / float2(0.105, 0.078);
            float2 right = (rest.xy - float2(0.087, 0.390)) / float2(0.095, 0.086);
            float lobeL = sqrt(max(0.0, 1.0 - dot(left, left)));
            float lobeM = sqrt(max(0.0, 1.0 - dot(middle, middle)));
            float lobeR = sqrt(max(0.0, 1.0 - dot(right, right)));
            float roundness = crown * (0.65 * max(lobeL, max(lobeM, lobeR))
                + 0.35 * (lobeL + lobeM + lobeR) / 3.0);
            float dome = roundness * 0.050;
            float wave = 0.70 * sin(treeWindTime * 0.72 + rest.x * 21.0)
                       + 0.30 * sin(treeWindTime * 1.13 + rest.y * 38.0 + rest.x * 11.0);
            float flutter = sin(treeWindTime * 1.35 + rest.x * 63.0 + rest.y * 29.0);
            float sway = crown * treeWindAmplitude;
            _geometry.position.x += sway * wave;
            _geometry.position.z += dome + sway * flutter * 0.55;
            _geometry.position.y += dome * 0.24 + sway * flutter * 0.08;
            """, .fragment: """
            #pragma arguments
            float treeCrownBlend;
            float rootSeparation;
            #pragma transparent
            #pragma body
            float crownMask = 1.0 - smoothstep(0.42, 0.55, _surface.diffuseTexcoord.y);
            _output.color.a *= 1.0 - treeCrownBlend * crownMask;
            if (_output.color.a < 0.08) { discard_fragment(); }
            """]
            front.setValue(Float(0), forKey: "treeWindTime")
            front.setValue(Float(0), forKey: "treeWindAmplitude")
            front.setValue(Float(0), forKey: "treeCrownBlend")
            front.setValue(Float(0), forKey: "rootSeparation")
        } else {
            front.shaderModifiers = [.fragment: """
            #pragma transparent
            #pragma body
            if (_output.color.a < 0.08) { discard_fragment(); }
            """]
        }
        NgahumaMaterials.smoothTextureSampling(front.diffuse)

        let body = front.copy() as! SCNMaterial
        body.lightingModel = .constant
        body.multiply.contents = UIColor(red: 1.15, green: 1.12, blue: 1.05, alpha: 1)
        body.isDoubleSided = true
        body.transparency = 0
        if includeWind {
            body.setValue(Float(0), forKey: "treeCrownBlend")
        }

        let geometry = SCNGeometry(
            sources: [
                .init(vertices: vertices),
                .init(normals: normals),
                .init(textureCoordinates: uv)
            ],
            elements: [
                .init(indices: frontIndices, primitiveType: .triangles),
                .init(indices: bodyIndices, primitiveType: .triangles)
            ]
        )
        geometry.materials = [front, body]
        return geometry
    }

    private func makeRadialCrownGeometry() -> SCNGeometry {
        var vertices: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []

        let rings = 6
        let sides = 12
        let clumpCount = 18
        for i in 0..<clumpCount {
            let fi = Float(i)
            let a = fi * 2.39996
            let radial = sqrt((fi + 1) / Float(clumpCount)) * 0.115
            let center = SIMD3<Float>(
                cos(a) * radial,
                0.355 + 0.085 * (1 - radial / 0.115) + sin(fi * 1.71) * 0.018,
                -0.050 + sin(a) * radial * 0.72 + cos(fi * 2.17) * 0.012
            )
            let rx = 0.050 + 0.012 * (0.5 + 0.5 * sin(fi * 1.53))
            let ry = 0.038 + 0.010 * (0.5 + 0.5 * cos(fi * 2.13))
            let rz = 0.048 + 0.014 * (0.5 + 0.5 * sin(fi * 2.77))
            let rotation = simd_quatf(angle: a + sin(fi * 2.01) * 0.30, axis: SIMD3<Float>(0, 1, 0))
                * simd_quatf(angle: sin(fi * 1.37) * 0.32, axis: SIMD3<Float>(1, 0, 0))
                * simd_quatf(angle: cos(fi * 2.41) * 0.28, axis: SIMD3<Float>(0, 0, 1))
            let base = UInt32(vertices.count)
            for ring in 0...rings {
                let theta = Float(ring) / Float(rings) * .pi
                for side in 0...sides {
                    let phi = Float(side) / Float(sides) * 2 * .pi
                    let unit = SIMD3<Float>(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi))
                    let local = SIMD3<Float>(unit.x * rx, unit.y * ry, unit.z * rz)
                    vertices.append(center + rotation.act(local))
                    normals.append(rotation.act(unit))
                    if ring < rings && side < sides {
                        let b = base + UInt32(ring * (sides + 1) + side)
                        let n = b + UInt32(sides + 1)
                        indices += [b, n, b + 1, b + 1, n, n + 1]
                    }
                }
            }
        }

        return SCNGeometry(
            sources: [
                .init(vertices: vertices.map(SCNVector3.init)),
                .init(normals: normals.map(SCNVector3.init))
            ],
            elements: [.init(indices: indices, primitiveType: .triangles)]
        )
    }


    private func stumpMaterial(using materials: NgahumaMaterials) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = materials.woodTexture
        material.multiply.contents = UIColor(red: 1.25, green: 1.10, blue: 0.95, alpha: 1)
        material.roughness.contents = 1.0
        NgahumaMaterials.smoothTextureSampling(material.diffuse)
        return material
    }

    private func branch(
        from start: SIMD3<Float>,
        to end: SIMD3<Float>,
        radius: Float,
        material: SCNMaterial
    ) -> SCNNode {
        let vector = end - start
        let geometry = SCNCone(
            topRadius: CGFloat(radius * 0.8),
            bottomRadius: CGFloat(radius),
            height: CGFloat(simd_length(vector))
        )
        geometry.radialSegmentCount = 16
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.simdPosition = (start + end) * 0.5
        node.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: simd_normalize(vector))
        return node
    }

    private func makeFractureSurface(seed: Int) -> SCNNode {
        let root = SCNNode()
        let heartwood = SCNMaterial()
        heartwood.lightingModel = .lambert
        heartwood.diffuse.contents = UIColor(red: 0.72, green: 0.51, blue: 0.30, alpha: 1)
        heartwood.ambient.contents = UIColor(red: 0.40, green: 0.28, blue: 0.16, alpha: 1)
        heartwood.isDoubleSided = true

        let barkRim = SCNMaterial()
        barkRim.lightingModel = .lambert
        barkRim.diffuse.contents = UIColor(red: 0.46, green: 0.29, blue: 0.15, alpha: 1)
        barkRim.ambient.contents = UIColor(red: 0.26, green: 0.16, blue: 0.08, alpha: 1)
        barkRim.isDoubleSided = true

        let count = 14
        var vertices = [SCNVector3(0, 0.0015, 0)]
        var indices: [Int32] = []
        for i in 0..<count {
            let angle = Float(i) / Float(count) * .pi * 2
            let irregularity = 0.85 + 0.16 * sin(Float(i * 7 + seed))
            vertices.append(SCNVector3(
                cos(angle) * 0.013 * irregularity,
                0.0015 + 0.002 * sin(Float(i * 3 + seed)),
                sin(angle) * 0.008 * irregularity
            ))
            indices += [0, Int32(i + 1), Int32((i + 1) % count + 1)]
        }
        let geometry = SCNGeometry(
            sources: [SCNGeometrySource(vertices: vertices)],
            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
        )
        geometry.materials = [heartwood]
        root.addChildNode(SCNNode(geometry: geometry))

        // Jagged splintered wood fibers around the split cut edge
        for i in 0..<8 {
            let angle = Float(i) * 2.39996 + Float(seed)
            let length = 0.0045 + Float(i % 3) * 0.0022
            let fiber = SCNCone(topRadius: 0, bottomRadius: 0.0012, height: CGFloat(length))
            fiber.materials = [i.isMultiple(of: 2) ? heartwood : barkRim]
            let node = SCNNode(geometry: fiber)
            node.position = SCNVector3(cos(angle) * 0.0085, length * 0.5, sin(angle) * 0.005)
            node.eulerAngles.z = sin(angle) * 0.28
            root.addChildNode(node)
        }
        return root
    }

    private func makeFlames(sprite: UIImage) -> SCNParticleSystem {
        let system = SCNParticleSystem()
        system.birthRate = 0
        system.particleLifeSpan = 0.78
        system.particleLifeSpanVariation = 0.20
        system.particleSize = 0.25
        system.particleSizeVariation = 0.07
        system.particleVelocity = 0.38
        system.particleVelocityVariation = 0.12
        system.emittingDirection = SCNVector3(0, 1, 0)
        system.spreadingAngle = 22
        system.particleAngleVariation = 25
        system.acceleration = SCNVector3(0.018, 0.22, 0)
        system.emitterShape = SCNBox(width: 0.14, height: 0.015, length: 0.14, chamferRadius: 0)
        system.particleImage = sprite
        system.blendMode = .additive
        system.orientationMode = .billboardYAligned
        system.isLightingEnabled = false
        system.writesToDepthBuffer = false

        SceneEffects.configureFlameAnimation(system, sizes: [0.08, 0.26, 0.36, 0.22, 0.04])
        return system
    }

    private func makeSmoke(sprite: UIImage) -> SCNParticleSystem {
        let system = SCNParticleSystem()
        system.birthRate = 0
        system.particleImage = sprite
        system.blendMode = .alpha
        system.isLightingEnabled = false
        system.writesToDepthBuffer = false
        system.particleLifeSpan = 2.4
        system.particleLifeSpanVariation = 0.5
        system.particleSize = 0.24
        system.particleSizeVariation = 0.08
        system.particleVelocity = 0.16
        system.particleVelocityVariation = 0.05
        system.emittingDirection = SCNVector3(0, 1, 0)
        system.acceleration = SCNVector3(0.025, 0.065, 0)
        system.spreadingAngle = 24
        system.particleColor = UIColor(red: 0.38, green: 0.35, blue: 0.30, alpha: 0.18)

        let smokeSize = CAKeyframeAnimation()
        smokeSize.values = [0.08, 0.28, 0.54]
        smokeSize.keyTimes = [0, 0.5, 1]

        let smokeFade = CAKeyframeAnimation()
        smokeFade.values = [0, 0.18, 0.09, 0]
        smokeFade.keyTimes = [0, 0.15, 0.6, 1]

        system.propertyControllers = [
            .size: SCNParticlePropertyController(animation: smokeSize),
            .opacity: SCNParticlePropertyController(animation: smokeFade)
        ]
        return system
    }

    private func emitCutSplinters(at position: SCNVector3) {
        guard let materials else { return }
        let node = SCNNode()
        node.position = position
        let particles = SCNParticleSystem()
        particles.loops = false
        particles.emissionDuration = 0.06
        particles.birthRate = 55
        particles.particleLifeSpan = 0.45
        particles.particleSize = 0.008
        particles.particleSizeVariation = 0.003
        particles.particleVelocity = 0.11
        particles.particleVelocityVariation = 0.04
        particles.emittingDirection = SCNVector3(1, 0.3, 0)
        particles.spreadingAngle = 65
        particles.acceleration = SCNVector3(0, -0.35, 0)
        particles.particleImage = materials.woodSplinterSprite
        particles.particleColor = .white
        particles.isLightingEnabled = false
        particles.blendMode = .alpha
        node.addParticleSystem(particles)
        worldRoot.addChildNode(node)
        node.runAction(.sequence([.wait(duration: 0.8), .removeFromParentNode()]))
    }

    private func emitDust(at position: SCNVector3) {
        guard let materials else { return }
        let node = SCNNode()
        node.position = position
        let dust = SCNParticleSystem()
        dust.loops = false
        dust.emissionDuration = 0.1
        dust.birthRate = 78
        dust.particleLifeSpan = 0.65
        dust.particleSize = 0.015
        dust.particleVelocity = 0.12
        dust.spreadingAngle = 80
        dust.emittingDirection = SCNVector3(0, 1, 0)
        dust.particleColor = UIColor(red: 0.45, green: 0.33, blue: 0.20, alpha: 0.35)
        dust.particleImage = materials.particleSprite
        dust.blendMode = .alpha
        let fade = CABasicAnimation()
        fade.fromValue = 0.35
        fade.toValue = 0
        dust.propertyControllers = [.opacity: SCNParticlePropertyController(animation: fade)]
        node.addParticleSystem(dust)
        worldRoot.addChildNode(node)
        node.runAction(.sequence([.wait(duration: 1.2), .removeFromParentNode()]))
    }

    private func emitTreeDebris(at position: SCNVector3, phase: Float) {
        guard let materials else { return }
        SceneEffects.emitTreeDebris(at: position, phase: phase, in: worldRoot,
                                  splinterSprite: materials.woodSplinterSprite, chipSprite: materials.woodChipSprite,
                                  splinterSize: 0.016, chipSize: 0.011)
    }

    private func smoothstep(_ edge0: Float, _ edge1: Float, _ value: Float) -> Float {
        let t = max(0, min(1, (value - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }
}

/// All access to the fire loop belongs to this serial queue.
private final class FirePlayback: @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.bebaduy.fire-audio", qos: .userInitiated)
    private var player: AVAudioPlayer?

    func setVolume(_ volume: Float) {
        queue.async { [self] in
            guard volume > 0 else {
                player?.stop()
                player = nil
                return
            }
            if player == nil {
                guard let url = Bundle.main.url(forResource: "ngahuma-fire", withExtension: "wav") else { return }
                do {
                    let session = AVAudioSession.sharedInstance()
                    if session.category != .ambient || session.mode != .default {
                        try session.setCategory(.ambient, mode: .default)
                    }
                    player = try AVAudioPlayer(contentsOf: url)
                    player?.numberOfLoops = -1
                } catch { return }
            }
            player?.volume = volume
            if player?.isPlaying == false { player?.play() }
        }
    }
}
