import SwiftUI
import RealityKit
import Combine
import UIKit

// 3D playfield for MotionX Beat Rush. iOS 16+.
// This stage is rendered in non-AR mode so Vision can own the front camera.
@MainActor
final class BeatRushStage: ObservableObject {
    @Published var score = 0
    @Published var combo = 0
    @Published var status = "CHOOSE MODE"
    @Published var isPlaying = false
    @Published var selectedMode: MXControlMode = .solo
    @Published var selectedHand: MXHand = .right
    @Published var selectedDifficulty: MXDifficulty = .standard
    @Published var seconds = 0

    let view: ARView
    let core = MXBeatCore()
    private let root = AnchorEntity(world: .zero)
    private var blocks: [Int: ModelEntity] = [:]
    private var saberLeft: ModelEntity
    private var saberRight: ModelEntity
    private var effects: [(entity: Entity, expires: TimeInterval)] = []
    private var feedbackUntil: TimeInterval = 0
    private var finished = false
    private let chart = MXChart.starterChart()
    private let approach: TimeInterval = 1.7
    private let hitZ: Float = -1.5
    private let startZ: Float = -9.0
    private let laneX: [Float] = [-1.05, -0.35, 0.35, 1.05]

    init() {
        view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.environment.background = .color(UIColor(red: 0.015, green: 0.025, blue: 0.09, alpha: 1))
        saberLeft = ModelEntity(mesh: .generateBox(width: 0.055, height: 0.8, depth: 0.055),
                                materials: [SimpleMaterial(color: .cyan, isMetallic: true)])
        saberRight = ModelEntity(mesh: .generateBox(width: 0.055, height: 0.8, depth: 0.055),
                                 materials: [SimpleMaterial(color: .systemPink, isMetallic: true)])
        buildScene()
        core.onHit = { [weak self] event in self?.hit(event) }
        core.onClock = { [weak self] time in self?.seconds = Int(time) }
        core.onFinish = { [weak self] score, _, _ in
            self?.isPlaying = false
            self?.finished = true
            self?.status = "SONG COMPLETE  •  \(score) POINTS"
        }
    }

    private func buildScene() {
        view.scene.addAnchor(root)
        let camera = PerspectiveCamera()
        camera.position = [0, 0.25, 3.5]
        camera.look(at: [0, 0, -4], from: [0, 0.25, 3.5], relativeTo: nil)
        root.addChild(camera)

        let light = DirectionalLight()
        light.light.intensity = 2200
        light.position = [2, 5, 3]
        light.look(at: [0, 0, -3], from: [2, 5, 3], relativeTo: nil)
        root.addChild(light)
        let accent = PointLight()
        accent.light.color = .systemPurple
        accent.light.intensity = 2200
        accent.light.attenuationRadius = 14
        accent.position = [-2, 1.5, -3]
        root.addChild(accent)

        let floor = ModelEntity(mesh: .generateBox(width: 3.4, height: 0.08, depth: 13),
                                materials: [SimpleMaterial(color: UIColor(red: 0.09, green: 0.10, blue: 0.27, alpha: 1), isMetallic: true)])
        floor.position = [0, -1.35, -4.8]
        root.addChild(floor)
        for lane in 0...4 {
            let line = ModelEntity(mesh: .generateBox(width: 0.018, height: 0.014, depth: 13),
                                   materials: [SimpleMaterial(color: lane.isMultiple(of: 2) ? .systemCyan : .systemPink, isMetallic: true)])
            line.position = [Float(lane) * 0.7 - 1.4, -1.29, -4.8]
            root.addChild(line)
        }
        for index in 0..<16 {
            let ring = ModelEntity(mesh: .generateBox(width: 3.4, height: 0.035, depth: 0.035),
                                   materials: [SimpleMaterial(color: index.isMultiple(of: 2) ? .systemCyan : .systemPurple, isMetallic: true)])
            ring.position = [0, 1.5, -Float(index) * 0.7 - 1]
            root.addChild(ring)
        }
        saberLeft.position = [-0.7, -0.35, -0.9]
        saberRight.position = [0.7, -0.35, -0.9]
        root.addChild(saberLeft)
        root.addChild(saberRight)
        saberLeft.isEnabled = false
        saberRight.isEnabled = false
    }

    func start() {
        do {
            try core.load(chart: chart, mode: selectedMode, soloHand: selectedHand, difficulty: selectedDifficulty)
            blocks.values.forEach { $0.removeFromParent() }
            blocks.removeAll()
            effects.forEach { $0.entity.removeFromParent() }
            effects.removeAll()
            score = 0; combo = 0; seconds = 0; finished = false
            status = "SLICE TO THE BEAT"
            try core.play()
            isPlaying = true
            saberLeft.isEnabled = selectedMode == .dual || selectedHand == .left
            saberRight.isEnabled = selectedMode == .dual || selectedHand == .right
        } catch {
            status = error.localizedDescription
            isPlaying = false
        }
    }

    func stop() {
        core.stop()
        isPlaying = false
        status = "CHOOSE MODE"
        blocks.values.forEach { $0.removeFromParent() }
        blocks.removeAll()
    }

    func setHand(_ hand: MXHand, point: CGPoint?) {
        let saber = hand == .left ? saberLeft : saberRight
        if let point {
            let x = Float(point.x - 0.5) * 3.0
            let y = Float(point.y - 0.5) * 2.5
            saber.position = [x, y, -0.9]
        }
        core.input(hand: hand, point: point)
    }

    func tick() {
        guard isPlaying else { return }
        core.update()
        let now = core.songTime
        for note in chart.notes {
            let remaining = note.time - now
            if remaining > approach || remaining < -selectedDifficulty.goodWindow { continue }
            if blocks[note.id] == nil && remaining >= 0 {
                let color: UIColor = note.hand == .left ? .cyan : .systemPink
                let block = ModelEntity(mesh: .generateBox(width: 0.48, height: 0.48, depth: 0.42),
                                        materials: [SimpleMaterial(color: color, roughness: 0.1, isMetallic: true)])
                block.position = [laneX[note.lane], 0, startZ]
                root.addChild(block)
                blocks[note.id] = block
            }
            if let block = blocks[note.id] {
                let progress = Float(1 - remaining / approach)
                block.position = [laneX[note.lane], 0, startZ + (hitZ - startZ) * progress]
                block.orientation = simd_quatf(angle: Float(now * 0.7), axis: [0, 1, 0])
            }
        }
        // Clear expired misses and temporary shards.
        let expiredIDs = blocks.keys.filter { id in
            chart.notes.first(where: { $0.id == id }).map { now > $0.time + selectedDifficulty.goodWindow } ?? false
        }
        for id in expiredIDs {
            blocks.removeValue(forKey: id)?.removeFromParent()
        }
        effects.removeAll { item in
            if now >= item.expires { item.entity.removeFromParent(); return true }
            return false
        }
        if feedbackUntil > 0 && now > feedbackUntil { status = "SLICE TO THE BEAT"; feedbackUntil = 0 }
    }

    private func hit(_ event: MXHitEvent) {
        score = core.score
        combo = core.combo
        if let block = blocks.removeValue(forKey: event.note.id) {
            let position = block.position
            block.removeFromParent()
            if event.judgement != .miss {
                explode(at: position, color: event.note.hand == .left ? .cyan : .systemPink)
            }
        }
        if event.judgement != .miss {
            status = "\(event.judgement.rawValue) +\(event.points)  •  \(combo)x"
            feedbackUntil = core.songTime + 0.35
        }
    }

    private func explode(at position: SIMD3<Float>, color: UIColor) {
        let now = core.songTime
        for _ in 0..<18 {
            let shard = ModelEntity(mesh: .generateBox(width: 0.045, height: 0.12, depth: 0.04),
                                    materials: [SimpleMaterial(color: color, isMetallic: true)])
            shard.position = position
            root.addChild(shard)
            var destination = shard.transform
            destination.translation = position + SIMD3<Float>(Float.random(in: -1...1), Float.random(in: -1...1), Float.random(in: -0.5...0.5))
            destination.scale = [0.01, 0.01, 0.01]
            shard.move(to: destination, relativeTo: root, duration: 0.42, timingFunction: .easeOut)
            effects.append((shard, now + 0.48))
        }
    }
}

struct BeatRush3DView: UIViewRepresentable {
    @ObservedObject var stage: BeatRushStage
    func makeUIView(context: Context) -> ARView { stage.view }
    func updateUIView(_ uiView: ARView, context: Context) {}
}
