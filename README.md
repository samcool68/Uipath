import SwiftUI
import RealityKit
import Combine
import UIKit
import AudioToolbox

// MARK: - Game Types

enum RushHand: String, CaseIterable, Identifiable {
    case left = "LEFT HAND"
    case right = "RIGHT HAND"

    var id: String { rawValue }

    var color: Color {
        self == .left ? .cyan : .pink
    }
}

enum RushPhase: String {
    case ready = "READY"
    case crystals = "CRYSTAL SMASH"
    case treasure = "TREASURE BURST"
    case boss = "MEGA BOSS"
    case frenzy = "FINAL FRENZY"
    case finished = "FINISHED"
}

enum RushTarget {
    case crystal
    case treasure
    case boss
}

// MARK: - 3D Game Engine

@MainActor
final class MagicRushEngine: ObservableObject {

    @Published var selectedHand: RushHand = .right

    @Published private(set) var phase: RushPhase = .ready
    @Published private(set) var score = 0
    @Published private(set) var combo = 0
    @Published private(set) var secondsLeft = 60
    @Published private(set) var bossHealth = 10
    @Published private(set) var message = "GET READY!"
    @Published private(set) var bestScore = 0

    @Published private(set) var isPlaying = false

    let arView: ARView

    private let world = AnchorEntity(world: .zero)

    private let targetRoot = Entity()
    private let effectsRoot = Entity()

    private let cursor: ModelEntity
    private let target: ModelEntity

    private var targetType: RushTarget = .crystal

    private var targetBase = SIMD3<Float>(0, 0, 0)
    private var elapsed: Float = 0
    private var spawnClock: Float = 0
    private var hitCooldown: Float = 0
    private var lastHitTime: Float = -10

    private var previousHand: CGPoint?
    private var previousHandTime: Float = 0

    private var bossDefeated = false

    private let gameDuration: Float = 60

    // Normalized screen-to-world mapping.
    // These values can be calibrated later.

    private let horizontalRange: Float = 3.5
    private let verticalRange: Float = 4.0

    init() {

        bestScore = UserDefaults.standard.integer(
            forKey: "MagicRushBestScore"
        )

        arView = ARView(
            frame: .zero,
            cameraMode: .nonAR,
            automaticallyConfigureSession: false
        )

        arView.environment.background = .color(
            UIColor(
                red: 0.045,
                green: 0.075,
                blue: 0.18,
                alpha: 1
            )
        )

        cursor = ModelEntity(
            mesh: .generateSphere(radius: 0.12),
            materials: [
                SimpleMaterial(
                    color: .systemCyan,
                    roughness: 0.08,
                    isMetallic: true
                )
            ]
        )

        target = ModelEntity(
            mesh: .generateBox(
                width: 0.55,
                height: 0.75,
                depth: 0.45
            ),
            materials: [
                SimpleMaterial(
                    color: .systemPurple,
                    roughness: 0.15,
                    isMetallic: true
                )
            ]
        )

        configureScene()
    }

    // MARK: - Scene Setup

    private func configureScene() {

        arView.scene.addAnchor(world)

        let camera = PerspectiveCamera()

        camera.position = [0, 0, 5.5]

        camera.look(
            at: [0, 0, 0],
            from: [0, 0, 5.5],
            relativeTo: nil
        )

        world.addChild(camera)

        let mainLight = DirectionalLight()

        mainLight.light.color = .white
        mainLight.light.intensity = 2500

        mainLight.position = [2, 4, 4]

        mainLight.look(
            at: [0, 0, 0],
            from: [2, 4, 4],
            relativeTo: nil
        )

        world.addChild(mainLight)

        let pinkLight = PointLight()

        pinkLight.light.color = .systemPink
        pinkLight.light.intensity = 2200
        pinkLight.light.attenuationRadius = 9
        pinkLight.position = [-2, 1.5, 2]

        world.addChild(pinkLight)

        let blueLight = PointLight()

        blueLight.light.color = .systemCyan
        blueLight.light.intensity = 1800
        blueLight.light.attenuationRadius = 8
        blueLight.position = [2, -1, 2]

        world.addChild(blueLight)

        // Floating arena platform

        let platform = ModelEntity(
            mesh: .generateBox(
                width: 6,
                height: 0.18,
                depth: 3
            ),
            materials: [
                SimpleMaterial(
                    color: UIColor(
                        red: 0.12,
                        green: 0.45,
                        blue: 0.55,
                        alpha: 1
                    ),
                    roughness: 0.22,
                    isMetallic: true
                )
            ]
        )

        platform.position = [0, -2.1, -0.7]

        world.addChild(platform)

        // Decorative floating orbs

        let colors: [UIColor] = [
            .systemPink,
            .systemYellow,
            .systemTeal,
            .systemPurple,
            .systemOrange
        ]

        for index in 0..<16 {

            let orb = ModelEntity(
                mesh: .generateSphere(radius: 0.075),
                materials: [
                    SimpleMaterial(
                        color: colors[index % colors.count],
                        roughness: 0.12,
                        isMetallic: true
                    )
                ]
            )

            let angle = Float(index) * .pi * 2 / 16

            orb.position = [
                cos(angle) * 2.5,
                sin(angle) * 1.8,
                -1.3
            ]

            world.addChild(orb)
        }

        world.addChild(targetRoot)
        world.addChild(effectsRoot)

        targetRoot.addChild(target)

        cursor.position = [0, -5, 0.5]
        world.addChild(cursor)

        target.isEnabled = false
    }

    // MARK: - Start / Restart

    func startGame() {

        score = 0
        combo = 0
        secondsLeft = 60
        bossHealth = 10

        elapsed = 0
        spawnClock = 0
        hitCooldown = 0
        lastHitTime = -10

        previousHand = nil
        previousHandTime = 0

        bossDefeated = false

        phase = .crystals
        message = "SMASH THE CRYSTALS!"

        isPlaying = true

        effectsRoot.children.forEach {
            $0.removeFromParent()
        }

        spawnCrystal()
    }

    // MARK: - Crystal Creation

    private func spawnCrystal() {

        targetType = .crystal

        target.model = ModelComponent(
            mesh: .generateBox(
                width: 0.5,
                height: 0.72,
                depth: 0.5
            ),
            materials: [
                SimpleMaterial(
                    color: [
                        UIColor.systemPurple,
                        .systemCyan,
                        .systemPink,
                        .systemGreen
                    ].randomElement() ?? .systemPurple,
                    roughness: 0.12,
                    isMetallic: true
                )
            ]
        )

        target.scale = [1, 1, 1]

        targetBase = [
            Float.random(in: -1.25...1.25),
            Float.random(in: -1.1...1.1),
            0
        ]

        target.position = targetBase
        target.isEnabled = true
    }

    // MARK: - Treasure Creation

    private func spawnTreasure() {

        targetType = .treasure

        target.model = ModelComponent(
            mesh: .generateBox(
                width: 0.8,
                height: 0.6,
                depth: 0.55
            ),
            materials: [
                SimpleMaterial(
                    color: .systemYellow,
                    roughness: 0.18,
                    isMetallic: true
                )
            ]
        )

        target.scale = [1, 1, 1]

        targetBase = [
            Float.random(in: -1.15...1.15),
            Float.random(in: -0.9...1.0),
            0
        ]

        target.position = targetBase
        target.isEnabled = true
    }

    // MARK: - Boss Creation

    private func spawnBoss() {

        targetType = .boss
        bossHealth = 10

        target.model = ModelComponent(
            mesh: .generateSphere(radius: 0.85),
            materials: [
                SimpleMaterial(
                    color: .systemRed,
                    roughness: 0.1,
                    isMetallic: true
                )
            ]
        )

        target.scale = [1, 1, 1]
        targetBase = [0, 0.1, 0]

        target.position = targetBase
        target.isEnabled = true

        message = "DEFEAT THE CRYSTAL GUARDIAN!"
    }

    // MARK: - Hand Tracking

    func updateHand(_ point: CGPoint?) {

        guard let point else {
            previousHand = nil
            cursor.position.y = -5
            return
        }

        let x = (Float(point.x) - 0.5) * horizontalRange
        let y = (Float(point.y) - 0.5) * verticalRange

        cursor.position = [x, y, 0.5]

        guard isPlaying else {
            previousHand = point
            return
        }

        guard let previous = previousHand else {
            previousHand = point
            previousHandTime = elapsed
            return
        }

        let movement = hypot(
            point.x - previous.x,
            point.y - previous.y
        )

        let dt = max(elapsed - previousHandTime, 0.02)

        previousHand = point
        previousHandTime = elapsed

        // Ignore tiny tracking jitter and unusually large
        // jumps caused by temporarily losing the hand.

        guard movement > 0.018,
              movement < 0.35,
              dt < 0.25 else {
            return
        }

        guard hitCooldown <= 0 else {
            return
        }

        let dx = cursor.position.x - target.position.x
        let dy = cursor.position.y - target.position.y

        let distance = sqrt(dx * dx + dy * dy)

        let hitRadius: Float =
            targetType == .boss ? 1.05 : 0.65

        if distance < hitRadius {
            registerHit()
        }
    }

    // MARK: - Hit Detection

    private func registerHit() {

        hitCooldown = 0.28

        if elapsed - lastHitTime < 2 {
            combo += 1
        } else {
            combo = 1
        }

        lastHitTime = elapsed

        let multiplier = min(
            5,
            1 + (combo - 1) / 3
        )

        let frenzyMultiplier = phase == .frenzy ? 2 : 1

        switch targetType {

        case .crystal:

            score += 10 * multiplier * frenzyMultiplier

            createExplosion(
                at: target.position,
                color: .systemPurple,
                count: 28
            )

            message = combo >= 5
                ? "SUPER COMBO x\(multiplier)!"
                : "CRYSTAL SMASH!"

            spawnCrystal()

        case .treasure:

            score += 35 * multiplier * frenzyMultiplier

            createExplosion(
                at: target.position,
                color: .systemYellow,
                count: 45
            )

            message = "TREASURE BURST!"

            spawnTreasure()

        case .boss:

            bossHealth = max(0, bossHealth - 1)

            score += 25 * multiplier * frenzyMultiplier

            createExplosion(
                at: target.position,
                color: .systemOrange,
                count: 18
            )

            message = "POWER HIT!"

            if bossHealth == 0 {

                bossDefeated = true

                score += 1000

                createExplosion(
                    at: target.position,
                    color: .systemYellow,
                    count: 90
                )

                message = "BOSS DEFEATED! +1000"

                target.isEnabled = false
            }
        }

        AudioServicesPlaySystemSound(1104)
    }

    // MARK: - 3D Explosion

    private func createExplosion(
        at position: SIMD3<Float>,
        color: UIColor,
        count: Int
    ) {

        let palette: [UIColor] = [
            color,
            .white,
            .systemYellow,
            .systemCyan,
            .systemPink
        ]

        for _ in 0..<count {

            let material = SimpleMaterial(
                color: palette.randomElement() ?? color,
                roughness: 0.15,
                isMetallic: true
            )

            let fragment = ModelEntity(
                mesh: .generateBox(
                    width: Float.random(in: 0.025...0.09),
                    height: Float.random(in: 0.025...0.12),
                    depth: 0.04
                ),
                materials: [material]
            )

            fragment.position = position

            effectsRoot.addChild(fragment)

            let direction = SIMD3<Float>(
                Float.random(in: -1...1),
                Float.random(in: -1...1),
                Float.random(in: -0.7...0.7)
            )

            let destination = position +
                direction * Float.random(in: 0.6...1.8)

            var transform = fragment.transform

            transform.translation = destination
            transform.scale = [0.01, 0.01, 0.01]

            fragment.move(
                to: transform,
                relativeTo: effectsRoot,
                duration: 0.65,
                timingFunction: .easeOut
            )

            DispatchQueue.main.asyncAfter(
                deadline: .now() + 0.7
            ) {
                fragment.removeFromParent()
            }
        }
    }

    // MARK: - Game Loop

    func update(deltaTime: Float) {

        guard isPlaying else {
            return
        }

        let dt = min(max(deltaTime, 0), 0.1)

        elapsed += dt
        spawnClock += dt

        hitCooldown = max(0, hitCooldown - dt)

        secondsLeft = max(
            0,
            Int(ceil(gameDuration - elapsed))
        )

        // Phase transitions

        if elapsed >= 55 && phase != .frenzy {

            phase = .frenzy

            message = "FINAL FRENZY! DOUBLE POINTS!"

            if bossDefeated {
                spawnTreasure()
            }

        } else if elapsed >= 40 &&
                    elapsed < 55 &&
                    phase != .boss {

            phase = .boss
            spawnBoss()

        } else if elapsed >= 20 &&
                    elapsed < 40 &&
                    phase == .crystals {

            phase = .treasure
            message = "TREASURE RUSH!"
            spawnTreasure()
        }

        if elapsed >= gameDuration {
            finishGame()
            return
        }

        // Target animation

        guard target.isEnabled else {
            return
        }

        target.position = [
            targetBase.x + sin(elapsed * 1.7) * 0.22,
            targetBase.y + sin(elapsed * 2.3) * 0.17,
            targetBase.z
        ]

        target.orientation = simd_quatf(
            angle: elapsed * 0.55,
            axis: [0, 1, 0]
        )

        // Boss grows slightly while attacking.

        if targetType == .boss {

            let pulse = 1 + sin(elapsed * 4) * 0.06

            target.scale = [pulse, pulse, pulse]
        }
    }

    // MARK: - Finish Game

    private func finishGame() {

        isPlaying = false
        phase = .finished

        target.isEnabled = false

        if score > bestScore {

            bestScore = score

            UserDefaults.standard.set(
                bestScore,
                forKey: "MagicRushBestScore"
            )
        }

        if bossDefeated {
            message = "LEGENDARY VICTORY!"
        } else if score >= 1500 {
            message = "AMAZING PERFORMANCE!"
        } else {
            message = "GREAT ADVENTURE!"
        }
    }
}

// MARK: - RealityKit View

struct MagicRush3DView: UIViewRepresentable {

    @ObservedObject var engine: MagicRushEngine

    func makeUIView(context: Context) -> ARView {
        engine.arView
    }

    func updateUIView(
        _ uiView: ARView,
        context: Context
    ) {
        // RealityKit handles 3D rendering.
    }
}

//2nd file

struct ContentView: View {

    @StateObject private var tracker = MotionTracker()
    @StateObject private var game = MagicRushEngine()

    private let timer = Timer.publish(
        every: 0.05,
        on: .main,
        in: .common
    ).autoconnect()

    var body: some View {

        ZStack {

            Color.black.ignoresSafeArea()

            VStack(spacing: 8) {

                // MARK: - Game Header

                HStack {

                    VStack(alignment: .leading) {

                        Text("MOTION X")
                            .font(.headline.bold())
                            .foregroundColor(.cyan)

                        Text(game.phase.rawValue)
                            .font(.caption.bold())
                            .foregroundColor(.yellow)
                    }

                    Spacer()

                    VStack(alignment: .trailing) {

                        Text("SCORE \(game.score)")
                            .font(.headline.bold())
                            .foregroundColor(.yellow)

                        Text("⏱ \(game.secondsLeft)s")
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                    }
                }

                // MARK: - 3D Game

                ZStack {

                    MagicRush3DView(engine: game)

                    VStack {

                        if game.isPlaying {

                            Text(game.message)
                                .font(.headline.bold())
                                .foregroundColor(.yellow)
                                .padding(12)
                                .background(.black.opacity(0.5))
                                .clipShape(Capsule())

                            if game.phase == .boss ||
                               game.phase == .frenzy {

                                VStack(spacing: 5) {

                                    Text("BOSS HEALTH")
                                        .font(.caption.bold())
                                        .foregroundColor(.white)

                                    ProgressView(
                                        value: Double(game.bossHealth),
                                        total: 10
                                    )
                                    .tint(.red)
                                    .padding(.horizontal, 30)
                                }
                                .padding(10)
                                .background(.black.opacity(0.4))
                                .clipShape(
                                    RoundedRectangle(cornerRadius: 12)
                                )
                            }

                            Spacer()

                            if game.combo >= 3 {

                                Text("🔥 \(game.combo) HIT COMBO!")
                                    .font(.title3.bold())
                                    .foregroundColor(.orange)
                                    .padding()
                            }
                        }
                    }
                    .padding()

                    if !game.isPlaying {

                        menuOverlay
                    }
                }
                .clipShape(
                    RoundedRectangle(cornerRadius: 18)
                )

                // MARK: - Camera Preview

                HStack(spacing: 12) {

                    CameraView(
                        session: tracker.session,
                        joints: tracker.joints,
                        imageSize: tracker.imageSize
                    )
                    .frame(width: 95, height: 125)
                    .clipShape(
                        RoundedRectangle(cornerRadius: 12)
                    )

                    VStack(alignment: .leading, spacing: 7) {

                        Text("MOTION CONTROLLER")
                            .font(.caption.bold())
                            .foregroundColor(.cyan)

                        Text(game.selectedHand.rawValue)
                            .font(.headline.bold())
                            .foregroundColor(
                                game.selectedHand.color
                            )

                        Text(tracker.gesture)
                            .font(.caption)
                            .foregroundColor(.green)

                        Text("SWIPE TO SMASH!")
                            .font(.caption.bold())
                            .foregroundColor(.yellow)
                    }

                    Spacer()
                }
                .frame(height: 125)
            }
            .padding()
        }
        .onAppear {
            tracker.startCamera()
        }
        .onDisappear {
            tracker.stopCamera()
        }
        .onReceive(timer) { _ in

            // Keep the hand correction from your
            // previous working MotionX version.

            let selectedWrist: CGPoint?

            switch game.selectedHand {

            case .left:

                selectedWrist = tracker.joints[.rightWrist].map {
                    CGPoint(
                        x: 1.0 - $0.x,
                        y: $0.y
                    )
                }

            case .right:

                selectedWrist = tracker.joints[.leftWrist].map {
                    CGPoint(
                        x: 1.0 - $0.x,
                        y: $0.y
                    )
                }
            }

            game.updateHand(selectedWrist)

            game.update(deltaTime: 0.05)
        }
    }

    // MARK: - Start / Results Menu

    private var menuOverlay: some View {

        VStack(spacing: 18) {

            Text("✨ MAGIC RUSH ✨")
                .font(.system(size: 30, weight: .black))
                .foregroundColor(.yellow)

            Text(game.phase == .finished
                 ? game.message
                 : "THE ULTIMATE MAGIC ADVENTURE")
                .font(.headline.bold())
                .foregroundColor(.white)
                .multilineTextAlignment(.center)

            if game.phase == .finished {

                Text("\(game.score)")
                    .font(.system(size: 60, weight: .black))
                    .foregroundColor(.yellow)

                Text("BEST: \(game.bestScore)")
                    .foregroundColor(.cyan)

            } else {

                Text("CRYSTALS • TREASURE • MEGA BOSS")
                    .font(.caption.bold())
                    .foregroundColor(.cyan)
                    .multilineTextAlignment(.center)
            }

            Text("CHOOSE YOUR HAND")
                .font(.caption.bold())
                .foregroundColor(.white)

            HStack(spacing: 12) {

                ForEach(RushHand.allCases) { hand in

                    Button {

                        game.selectedHand = hand

                    } label: {

                        VStack(spacing: 8) {

                            Image(systemName: "hand.raised.fill")
                                .font(.title)

                            Text(hand.rawValue)
                                .font(.caption.bold())
                        }
                        .foregroundColor(
                            game.selectedHand == hand
                            ? .black
                            : hand.color
                        )
                        .frame(maxWidth: .infinity)
                        .padding(12)
                        .background(
                            game.selectedHand == hand
                            ? hand.color
                            : hand.color.opacity(0.15)
                        )
                        .clipShape(
                            RoundedRectangle(cornerRadius: 12)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Button {

                game.startGame()

            } label: {

                Text(
                    game.phase == .finished
                    ? "🔄 PLAY AGAIN"
                    : "🚀 START ADVENTURE"
                )
                .font(.headline.bold())
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .padding(16)
                .background(
                    LinearGradient(
                        colors: [.yellow, .orange],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .clipShape(Capsule())
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(.black.opacity(0.88))
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .padding(15)
    }
}
