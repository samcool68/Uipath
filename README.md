import SwiftUI
import RealityKit
import UIKit
import Combine

// MARK: - Playing Hand

enum PlayingHand: String, CaseIterable, Identifiable {
    case left = "LEFT HAND"
    case right = "RIGHT HAND"

    var id: String { rawValue }
}

// MARK: - 3D Game Engine

@MainActor
final class MagicWorldEngine: ObservableObject {

    @Published var score = 0
    @Published var isPlaying = false
    @Published var selectedHand: PlayingHand = .right

    let arView: ARView

    private let world = AnchorEntity(world: .zero)

    private let balloon: ModelEntity
    private let cursor: ModelEntity

    private var balloonBasePosition = SIMD3<Float>(0, 0, 0)

    private var elapsed: Float = 0
    private var previousHand: CGPoint?

    private var hitCooldown: Float = 0

    init() {

        // Non-AR mode prevents RealityKit from
        // taking over the iPhone camera.

        arView = ARView(
            frame: .zero,
            cameraMode: .nonAR,
            automaticallyConfigureSession: false
        )

        arView.environment.background = .color(
            UIColor(
                red: 0.055,
                green: 0.09,
                blue: 0.19,
                alpha: 1
            )
        )

        // Create 3D balloon.

        let balloonMaterial = SimpleMaterial(
            color: UIColor.systemPink,
            roughness: 0.12,
            isMetallic: true
        )

        balloon = ModelEntity(
            mesh: .generateSphere(radius: 0.38),
            materials: [balloonMaterial]
        )

        // Create magical hand cursor.

        let cursorMaterial = SimpleMaterial(
            color: UIColor.systemCyan,
            roughness: 0.08,
            isMetallic: true
        )

        cursor = ModelEntity(
            mesh: .generateSphere(radius: 0.14),
            materials: [cursorMaterial]
        )

        configureWorld()
    }

    // MARK: - Build 3D Environment

    private func configureWorld() {

        arView.scene.addAnchor(world)

        // Virtual camera

        let camera = PerspectiveCamera()

        camera.position = SIMD3<Float>(0, 0, 4.5)

        camera.look(
            at: SIMD3<Float>(0, 0, 0),
            from: SIMD3<Float>(0, 0, 4.5),
            relativeTo: nil
        )

        world.addChild(camera)

        // Main light

        let mainLight = DirectionalLight()

        mainLight.light.color = .white
        mainLight.light.intensity = 2500

        mainLight.position = SIMD3<Float>(2, 4, 4)

        mainLight.look(
            at: SIMD3<Float>(0, 0, 0),
            from: SIMD3<Float>(2, 4, 4),
            relativeTo: nil
        )

        world.addChild(mainLight)

        // Coloured accent light

        let accentLight = PointLight()

        accentLight.light.color = .systemPink
        accentLight.light.intensity = 1800
        accentLight.light.attenuationRadius = 8

        accentLight.position = SIMD3<Float>(-2, 1, 2)

        world.addChild(accentLight)

        // Ground platform

        let groundMaterial = SimpleMaterial(
            color: UIColor(
                red: 0.12,
                green: 0.42,
                blue: 0.48,
                alpha: 1
            ),
            roughness: 0.25,
            isMetallic: true
        )

        let ground = ModelEntity(
            mesh: .generateBox(
                width: 6,
                height: 0.12,
                depth: 3
            ),
            materials: [groundMaterial]
        )

        ground.position = SIMD3<Float>(0, -1.9, -0.8)

        world.addChild(ground)

        // Decorative floating spheres

        let colours: [UIColor] = [
            .systemYellow,
            .systemPurple,
            .systemTeal,
            .systemOrange,
            .systemGreen
        ]

        for index in 0..<12 {

            let colour = colours[index % colours.count]

            let material = SimpleMaterial(
                color: colour,
                roughness: 0.2,
                isMetallic: true
            )

            let decoration = ModelEntity(
                mesh: .generateSphere(radius: 0.08),
                materials: [material]
            )

            let angle = Float(index) * .pi * 2 / 12

            decoration.position = SIMD3<Float>(
                cos(angle) * 2.5,
                sin(angle) * 1.7,
                -1.2
            )

            world.addChild(decoration)
        }

        // Balloon

        world.addChild(balloon)

        // Magical controller

        cursor.position = SIMD3<Float>(0, -3, 0.5)

        world.addChild(cursor)

        spawnBalloon()
    }

    // MARK: - Start Game

    func startGame() {

        score = 0
        elapsed = 0
        hitCooldown = 0
        previousHand = nil

        isPlaying = true

        spawnBalloon()
    }

    // MARK: - Spawn Balloon

    private func spawnBalloon() {

        let x = Float.random(in: -1.15...1.15)
        let y = Float.random(in: -1.0...1.0)

        balloonBasePosition = SIMD3<Float>(
            x,
            y,
            0
        )

        balloon.position = balloonBasePosition
        balloon.scale = SIMD3<Float>(repeating: 1)

        let colours: [UIColor] = [
            .systemPink,
            .systemYellow,
            .systemPurple,
            .systemGreen,
            .systemOrange,
            .systemCyan
        ]

        let colour = colours.randomElement() ?? .systemPink

        balloon.model?.materials = [
            SimpleMaterial(
                color: colour,
                roughness: 0.12,
                isMetallic: true
            )
        ]
    }

    // MARK: - Hand Tracking

    func updateHand(_ point: CGPoint?) {

        guard let point else {
            previousHand = nil
            cursor.position.y = -3
            return
        }

        // Input uses normalized coordinates.
        // Vision Y increases upward.

        let x = Float(point.x) * 3.2 - 1.6
        let y = Float(point.y) * 3.6 - 1.8

        cursor.position = SIMD3<Float>(
            x,
            y,
            0.5
        )

        guard isPlaying else {
            previousHand = point
            return
        }

        guard let previous = previousHand else {
            previousHand = point
            return
        }

        let movement = hypot(
            point.x - previous.x,
            point.y - previous.y
        )

        previousHand = point

        // Require actual movement to pop.

        guard movement > 0.012 else {
            return
        }

        guard hitCooldown <= 0 else {
            return
        }

        let dx = cursor.position.x - balloon.position.x
        let dy = cursor.position.y - balloon.position.y

        let distance = sqrt(dx * dx + dy * dy)

        if distance < 0.55 {
            popBalloon()
        }
    }

    // MARK: - Balloon Explosion

    private func popBalloon() {

        hitCooldown = 0.35

        score += 10

        let explosionPosition = balloon.position

        balloon.scale = SIMD3<Float>(repeating: 0.001)

        createExplosion(at: explosionPosition)

        spawnBalloon()
    }

    // MARK: - 3D Explosion

    private func createExplosion(
        at position: SIMD3<Float>
    ) {

        let colours: [UIColor] = [
            .systemYellow,
            .systemPink,
            .systemCyan,
            .systemGreen,
            .white
        ]

        for _ in 0..<28 {

            let colour = colours.randomElement() ?? .white

            let material = SimpleMaterial(
                color: colour,
                isMetallic: true
            )

            let particle = ModelEntity(
                mesh: .generateSphere(radius: 0.045),
                materials: [material]
            )

            particle.position = position

            world.addChild(particle)

            let direction = SIMD3<Float>(
                Float.random(in: -1...1),
                Float.random(in: -1...1),
                Float.random(in: -1...1)
            )

            let destination = position + direction * 1.2

            var transform = particle.transform

            transform.translation = destination
            transform.scale = SIMD3<Float>(repeating: 0.01)

            particle.move(
                to: transform,
                relativeTo: world,
                duration: 0.55,
                timingFunction: .easeOut
            )

            DispatchQueue.main.asyncAfter(
                deadline: .now() + 0.6
            ) {
                particle.removeFromParent()
            }
        }
    }

    // MARK: - Game Update

    func update(deltaTime: Float) {

        guard isPlaying else {
            return
        }

        let dt = min(max(deltaTime, 0), 0.1)

        elapsed += dt

        hitCooldown = max(
            0,
            hitCooldown - dt
        )

        // Floating balloon animation

        balloon.position = SIMD3<Float>(
            balloonBasePosition.x +
                sin(elapsed * 1.3) * 0.18,

            balloonBasePosition.y +
                sin(elapsed * 2.1) * 0.15,

            balloonBasePosition.z
        )

        // Balloon rotation

        balloon.orientation = simd_quatf(
            angle: elapsed * 0.35,
            axis: SIMD3<Float>(0, 1, 0)
        )
    }
}

// MARK: - RealityKit SwiftUI Wrapper

struct MagicWorld3DView: UIViewRepresentable {

    @ObservedObject var engine: MagicWorldEngine

    func makeUIView(context: Context) -> ARView {
        engine.arView
    }

    func updateUIView(
        _ uiView: ARView,
        context: Context
    ) {
        // RealityKit renders continuously.
    }
}

//file 2 

struct ContentView: View {

    @StateObject private var tracker = MotionTracker()
    @StateObject private var game = MagicWorldEngine()

    private let timer = Timer.publish(
        every: 0.05,
        on: .main,
        in: .common
    ).autoconnect()

    var body: some View {

        ZStack {

            Color.black.ignoresSafeArea()

            VStack(spacing: 10) {

                HStack {

                    Text("✨ MOTION X")
                        .font(.headline.bold())
                        .foregroundColor(.cyan)

                    Spacer()

                    Text("SCORE: \(game.score)")
                        .font(.headline.bold())
                        .foregroundColor(.yellow)
                }

                MagicWorld3DView(engine: game)
                    .frame(maxWidth: .infinity)
                    .frame(maxHeight: .infinity)
                    .clipShape(
                        RoundedRectangle(cornerRadius: 18)
                    )

                if !game.isPlaying {

                    VStack(spacing: 12) {

                        Text("CHOOSE YOUR HAND")
                            .font(.headline)
                            .foregroundColor(.white)

                        HStack(spacing: 12) {

                            ForEach(PlayingHand.allCases) { hand in

                                Button {

                                    game.selectedHand = hand

                                } label: {

                                    Text(hand.rawValue)
                                        .font(.caption.bold())
                                        .foregroundColor(
                                            game.selectedHand == hand
                                            ? .black
                                            : .white
                                        )
                                        .frame(maxWidth: .infinity)
                                        .padding(12)
                                        .background(
                                            game.selectedHand == hand
                                            ? Color.cyan
                                            : Color.gray.opacity(0.4)
                                        )
                                        .clipShape(
                                            RoundedRectangle(cornerRadius: 12)
                                        )
                                }
                            }
                        }

                        Button {

                            game.startGame()

                        } label: {

                            Text("START MAGIC WORLD")
                                .font(.headline.bold())
                                .foregroundColor(.black)
                                .frame(maxWidth: .infinity)
                                .padding(15)
                                .background(Color.yellow)
                                .clipShape(Capsule())
                        }
                    }
                    .padding()
                }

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

                    VStack(alignment: .leading, spacing: 8) {

                        Text("LIVE MOTION TRACKING")
                            .font(.caption.bold())
                            .foregroundColor(.cyan)

                        Text(game.selectedHand.rawValue)
                            .font(.headline)
                            .foregroundColor(.yellow)

                        Text(tracker.gesture)
                            .font(.caption)
                            .foregroundColor(.green)

                        Text("Move your hand to pop!")
                            .font(.caption2)
                            .foregroundColor(.white)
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

            // Preserve the hand mapping from
            // your previous working version.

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
}

