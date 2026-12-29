import SwiftUI
import Combine
import AudioToolbox

// MARK: - Player Settings

enum MagicHand: String, CaseIterable {
    case left = "LEFT HAND"
    case right = "RIGHT HAND"

    var color: Color {
        self == .left ? .cyan : .pink
    }
}

enum MagicPlayer: String {
    case kid = "KID"
    case parent = "PARENT"

    var color: Color {
        self == .kid ? .cyan : .orange
    }
}

enum MagicPhase {
    case ready
    case playing
    case roundComplete
    case finished
}

// MARK: - Targets

enum MagicTargetType {
    case normal
    case golden
    case surprise

    var color: Color {
        switch self {
        case .normal: return .pink
        case .golden: return .yellow
        case .surprise: return .purple
        }
    }

    var points: Int {
        switch self {
        case .normal: return 10
        case .golden: return 50
        case .surprise: return 25
        }
    }
}

struct MagicTarget: Identifiable {
    let id = UUID()
    var position: CGPoint
    var type: MagicTargetType
    var color: Color
    var age: Double = 0
    var phase: Double = Double.random(in: 0...6.28)
}

struct MagicParticle: Identifiable {
    let id = UUID()
    var position: CGPoint
    var velocity: CGVector
    var color: Color
    var age: Double = 0
    var lifetime: Double = 0.65
}

struct MagicBurst: Identifiable {
    let id = UUID()
    var position: CGPoint
    var color: Color
    var age: Double = 0
}

// MARK: - Game Engine

final class MotionXMagicGame: ObservableObject {

    @Published var selectedHand: MagicHand = .right
    @Published var currentPlayer: MagicPlayer = .kid
    @Published var phase: MagicPhase = .ready

    @Published var kidScore = 0
    @Published var parentScore = 0
    @Published var score = 0
    @Published var combo = 0
    @Published var timeRemaining = 30.0

    @Published var targets: [MagicTarget] = []
    @Published var particles: [MagicParticle] = []
    @Published var bursts: [MagicBurst] = []

    @Published var handPosition: CGPoint?

    private var elapsed = 0.0
    private var spawnClock = 0.0
    private var lastHit = -10.0
    private var previousHand: CGPoint?

    // MARK: - Start Family Battle

    func startRound() {

        score = 0
        combo = 0
        elapsed = 0
        spawnClock = 0
        lastHit = -10

        timeRemaining = 30

        targets.removeAll()
        particles.removeAll()
        bursts.removeAll()

        previousHand = nil

        phase = .playing

        for _ in 0..<5 {
            spawnTarget()
        }
    }

    // MARK: - Hand Tracking

    func updateHand(_ point: CGPoint?) {

        guard let point else {
            handPosition = nil
            previousHand = nil
            return
        }

        let corrected = CGPoint(
            x: min(max(point.x, 0), 1),
            y: min(max(1 - point.y, 0), 1)
        )

        previousHand = handPosition
        handPosition = corrected
    }

    // MARK: - Game Loop

    func update(deltaTime: Double) {

        let dt = min(max(deltaTime, 0), 0.1)

        updateParticles(dt)

        guard phase == .playing else {
            return
        }

        elapsed += dt
        spawnClock += dt

        timeRemaining = max(
            0,
            timeRemaining - dt
        )

        if timeRemaining <= 0 {
            finishRound()
            return
        }

        // Faster targets as the round progresses.

        let spawnInterval = max(
            0.35,
            0.85 - elapsed * 0.012
        )

        if spawnClock >= spawnInterval {
            spawnClock = 0

            if targets.count < 9 {
                spawnTarget()
            }
        }

        // Floating animation.

        for index in targets.indices {

            targets[index].age += dt

            targets[index].position.y -= CGFloat(dt * 0.025)

            targets[index].position.x += CGFloat(
                sin(
                    targets[index].age * 2 +
                    targets[index].phase
                ) * dt * 0.012
            )
        }

        targets.removeAll {
            $0.age > 9 ||
            $0.position.y < 0.08
        }

        guard let hand = handPosition else {
            return
        }

        var popped = Set<UUID>()

        for target in targets {

            let distance = distanceToTarget(
                target.position,
                hand: hand
            )

            // A small collision radius makes the game
            // forgiving for children.

            if distance < 0.085 {

                popped.insert(target.id)
                popTarget(target)
            }
        }

        targets.removeAll {
            popped.contains($0.id)
        }
    }

    // MARK: - Target Spawning

    private func spawnTarget() {

        let random = Int.random(in: 0..<100)

        let type: MagicTargetType

        if random < 12 {
            type = .golden
        } else if random < 25 {
            type = .surprise
        } else {
            type = .normal
        }

        let colors: [Color] = [
            .pink,
            .cyan,
            .green,
            .orange,
            .purple
        ]

        let target = MagicTarget(
            position: CGPoint(
                x: CGFloat.random(in: 0.16...0.84),
                y: CGFloat.random(in: 0.25...0.85)
            ),
            type: type,
            color: type == .normal
                ? colors.randomElement() ?? .pink
                : type.color
        )

        targets.append(target)
    }

    // MARK: - Collision

    private func distanceToTarget(
        _ target: CGPoint,
        hand: CGPoint
    ) -> CGFloat {

        let dx = target.x - hand.x
        let dy = target.y - hand.y

        return sqrt(dx * dx + dy * dy)
    }

    // MARK: - Pop Target

    private func popTarget(_ target: MagicTarget) {

        if elapsed - lastHit < 1.4 {
            combo += 1
        } else {
            combo = 1
        }

        lastHit = elapsed

        let multiplier = min(
            5,
            1 + (combo - 1) / 3
        )

        score += target.type.points * multiplier

        createExplosion(
            position: target.position,
            color: target.color
        )

        AudioServicesPlaySystemSound(1104)
    }

    // MARK: - Particle Explosion

    private func createExplosion(
        position: CGPoint,
        color: Color
    ) {

        bursts.append(
            MagicBurst(
                position: position,
                color: color
            )
        )

        for _ in 0..<24 {

            let angle = Double.random(
                in: 0...(Double.pi * 2)
            )

            let speed = Double.random(
                in: 0.15...0.55
            )

            particles.append(
                MagicParticle(
                    position: position,
                    velocity: CGVector(
                        dx: cos(angle) * speed,
                        dy: sin(angle) * speed
                    ),
                    color: color,
                    lifetime: Double.random(
                        in: 0.35...0.85
                    )
                )
            )
        }
    }

    // MARK: - Particle Updates

    private func updateParticles(_ dt: Double) {

        for index in particles.indices {

            particles[index].age += dt

            particles[index].position.x +=
                particles[index].velocity.dx * dt

            particles[index].position.y +=
                particles[index].velocity.dy * dt
        }

        particles.removeAll {
            $0.age >= $0.lifetime
        }

        for index in bursts.indices {
            bursts[index].age += dt
        }

        bursts.removeAll {
            $0.age > 0.5
        }
    }

    // MARK: - Family Battle

    private func finishRound() {

        if currentPlayer == .kid {

            kidScore = score
            phase = .roundComplete

        } else {

            parentScore = score
            phase = .finished
        }
    }

    func nextPlayer() {

        currentPlayer = .parent
        selectedHand = .right
        handPosition = nil
        previousHand = nil

        phase = .ready
    }

    func restartBattle() {

        currentPlayer = .kid

        kidScore = 0
        parentScore = 0

        score = 0
        combo = 0
        timeRemaining = 30

        selectedHand = .right

        handPosition = nil
        previousHand = nil

        targets.removeAll()
        particles.removeAll()
        bursts.removeAll()

        phase = .ready
    }

    var winnerText: String {

        if kidScore > parentScore {
            return "KID WINS!"
        }

        if parentScore > kidScore {
            return "PARENT WINS!"
        }

        return "IT'S A TIE!"
    }
}

// MARK: - Game View

struct MotionXGameView: View {

    @ObservedObject var game: MotionXMagicGame

    var body: some View {

        GeometryReader { geometry in

            let size = geometry.size

            ZStack {

                // Magical sky.

                LinearGradient(
                    colors: [
                        Color(red: 0.12, green: 0.28, blue: 0.75),
                        Color(red: 0.35, green: 0.16, blue: 0.72),
                        Color(red: 0.90, green: 0.36, blue: 0.65)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Magical atmosphere.

                Circle()
                    .fill(.cyan.opacity(0.35))
                    .frame(width: 260, height: 260)
                    .blur(radius: 65)
                    .position(
                        x: size.width * 0.2,
                        y: size.height * 0.25
                    )

                Circle()
                    .fill(.yellow.opacity(0.25))
                    .frame(width: 300, height: 300)
                    .blur(radius: 70)
                    .position(
                        x: size.width * 0.8,
                        y: size.height * 0.7
                    )

                // Decorative stars.

                ForEach(0..<35, id: \.self) { index in

                    Image(systemName: "sparkle")
                        .font(
                            .system(
                                size: CGFloat(7 + index % 9)
                            )
                        )
                        .foregroundColor(
                            .white.opacity(0.35)
                        )
                        .position(
                            x: size.width *
                                CGFloat((index * 37 % 100)) / 100,
                            y: size.height *
                                CGFloat((index * 61 % 100)) / 100
                        )
                }

                // Balloons.

                ForEach(game.targets) { target in

                    magicBalloon(target)
                        .position(
                            x: target.position.x * size.width,
                            y: target.position.y * size.height
                        )
                }

                // Shockwaves.

                ForEach(game.bursts) { burst in

                    Circle()
                        .stroke(
                            burst.color.opacity(
                                max(0, 1 - burst.age * 2)
                            ),
                            lineWidth: 5
                        )
                        .frame(
                            width: 20 + burst.age * 280,
                            height: 20 + burst.age * 280
                        )
                        .shadow(
                            color: burst.color,
                            radius: 15
                        )
                        .position(
                            x: burst.position.x * size.width,
                            y: burst.position.y * size.height
                        )
                }

                // Magical particles.

                ForEach(game.particles) { particle in

                    Image(systemName: "sparkle")
                        .font(.system(size: 12))
                        .foregroundColor(particle.color)
                        .shadow(
                            color: particle.color,
                            radius: 8
                        )
                        .opacity(
                            max(
                                0,
                                1 - particle.age / particle.lifetime
                            )
                        )
                        .position(
                            x: particle.position.x * size.width,
                            y: particle.position.y * size.height
                        )
                }

                // Selected hand cursor.

                if let hand = game.handPosition {

                    magicCursor
                        .position(
                            x: hand.x * size.width,
                            y: hand.y * size.height
                        )
                }

                // Combo notification.

                if game.phase == .playing &&
                   game.combo >= 3 {

                    VStack {

                        Text("✨ \(game.combo) HIT COMBO!")
                            .font(.title2.bold())
                            .foregroundColor(.yellow)
                            .shadow(
                                color: .orange,
                                radius: 12
                            )

                        Spacer()
                    }
                    .padding(.top, 20)
                }

                // Menus.

                if game.phase != .playing {
                    gameMenu
                }
            }
            .frame(
                width: size.width,
                height: size.height
            )
            .clipped()
        }
        .clipShape(
            RoundedRectangle(cornerRadius: 20)
        )
    }

    // MARK: - Balloon Graphics

    private func magicBalloon(
        _ target: MagicTarget
    ) -> some View {

        VStack(spacing: 0) {

            ZStack {

                Ellipse()
                    .fill(
                        RadialGradient(
                            colors: [
                                .white,
                                target.color.opacity(0.9),
                                target.color
                            ],
                            center: .topLeading,
                            startRadius: 0,
                            endRadius: 75
                        )
                    )
                    .frame(width: 76, height: 88)

                Ellipse()
                    .stroke(
                        .white.opacity(0.7),
                        lineWidth: 2
                    )
                    .frame(width: 76, height: 88)

                // Friendly face.

                if target.type == .normal {

                    HStack(spacing: 13) {

                        Circle()
                            .fill(.black.opacity(0.7))
                            .frame(width: 6, height: 8)

                        Circle()
                            .fill(.black.opacity(0.7))
                            .frame(width: 6, height: 8)
                    }
                    .offset(y: -3)

                    Image(systemName: "mouth")
                        .font(.system(size: 15))
                        .foregroundColor(.black.opacity(0.6))
                        .offset(y: 13)
                }

                if target.type == .golden {

                    Image(systemName: "star.fill")
                        .font(.system(size: 30))
                        .foregroundColor(.orange)
                        .shadow(color: .yellow, radius: 12)
                }

                if target.type == .surprise {

                    Image(systemName: "gift.fill")
                        .font(.system(size: 26))
                        .foregroundColor(.white)
                }
            }

            Image(systemName: "triangle.fill")
                .font(.system(size: 12))
                .foregroundColor(target.color)
                .rotationEffect(.degrees(180))

            Rectangle()
                .fill(.white.opacity(0.6))
                .frame(width: 1, height: 15)
        }
        .shadow(
            color: target.color.opacity(0.9),
            radius: 18
        )
    }

    // MARK: - Magic Hand Cursor

    private var magicCursor: some View {

        ZStack {

            Circle()
                .fill(
                    game.selectedHand.color.opacity(0.15)
                )
                .frame(width: 105, height: 105)

            Circle()
                .stroke(
                    game.selectedHand.color,
                    lineWidth: 3
                )
                .frame(width: 76, height: 76)
                .shadow(
                    color: game.selectedHand.color,
                    radius: 15
                )

            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            .white,
                            game.selectedHand.color,
                            .clear
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: 30
                    )
                )
                .frame(width: 52, height: 52)

            Image(systemName: "sparkles")
                .font(.system(size: 23))
                .foregroundColor(.white)
                .shadow(color: .white, radius: 10)
        }
    }

    // MARK: - Menus

    private var gameMenu: some View {

        VStack(spacing: 15) {

            Text("✨ MOTION X ✨")
                .font(.system(size: 28, weight: .black))
                .foregroundColor(.yellow)
                .shadow(color: .orange, radius: 10)

            Text("MAGIC MAYHEM")
                .font(.system(size: 29, weight: .black))
                .foregroundColor(.white)
                .shadow(color: .purple, radius: 12)

            if game.phase == .finished {

                Text("🏆 \(game.winnerText)")
                    .font(.title.bold())
                    .foregroundColor(.yellow)

                HStack(spacing: 20) {

                    scoreCard(
                        title: "KID",
                        score: game.kidScore,
                        color: .cyan
                    )

                    scoreCard(
                        title: "PARENT",
                        score: game.parentScore,
                        color: .orange
                    )
                }

                Button {
                    game.restartBattle()
                } label: {

                    menuButton("PLAY AGAIN")
                }

            } else if game.phase == .roundComplete {

                Text("🌟 AMAZING JOB!")
                    .font(.title2.bold())
                    .foregroundColor(.yellow)

                Text("KID SCORE: \(game.kidScore)")
                    .font(.title.bold())
                    .foregroundColor(.white)

                Text("NOW IT'S PARENT'S TURN!")
                    .font(.headline)
                    .foregroundColor(.cyan)

                Button {
                    game.nextPlayer()
                } label: {

                    menuButton("PARENT'S TURN")
                }

            } else {

                Text(
                    game.currentPlayer == .kid
                    ? "🌈 KID'S TURN"
                    : "⚡ PARENT'S TURN"
                )
                .font(.title2.bold())
                .foregroundColor(game.currentPlayer.color)

                Text("CHOOSE YOUR HAND")
                    .font(.caption.bold())
                    .foregroundColor(.white)

                HStack(spacing: 12) {

                    ForEach(
                        MagicHand.allCases,
                        id: \.self
                    ) { hand in

                        Button {

                            game.selectedHand = hand

                        } label: {

                            VStack(spacing: 8) {

                                Image(
                                    systemName: "hand.raised.fill"
                                )
                                .font(.system(size: 25))

                                Text(hand.rawValue)
                                    .font(.caption.bold())
                            }
                            .foregroundColor(
                                game.selectedHand == hand
                                ? .black
                                : hand.color
                            )
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(
                                game.selectedHand == hand
                                ? hand.color
                                : Color.black.opacity(0.35)
                            )
                            .clipShape(
                                RoundedRectangle(cornerRadius: 14)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .stroke(
                                        hand.color,
                                        lineWidth: 2
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Text("POP BALLOONS • COLLECT STARS")
                    .font(.caption2.bold())
                    .foregroundColor(.white)

                Text("30 SECOND CHALLENGE")
                    .font(.caption.bold())
                    .foregroundColor(.yellow)

                Button {
                    game.startRound()
                } label: {

                    menuButton("START GAME")
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            Color(red: 0.04, green: 0.04, blue: 0.15)
                .opacity(0.94)
        )
    }

    private func scoreCard(
        title: String,
        score: Int,
        color: Color
    ) -> some View {

        VStack(spacing: 8) {

            Text(title)
                .font(.caption.bold())

            Text("\(score)")
                .font(.system(size: 28, weight: .black))
        }
        .foregroundColor(color)
        .frame(maxWidth: .infinity)
        .padding()
        .background(color.opacity(0.12))
        .clipShape(
            RoundedRectangle(cornerRadius: 14)
        )
    }

    private func menuButton(
        _ title: String
    ) -> some View {

        Text(title)
            .font(.headline.bold())
            .foregroundColor(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(
                LinearGradient(
                    colors: [.yellow, .orange],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .clipShape(Capsule())
            .shadow(color: .orange, radius: 12)
    }
}

//content view 

struct ContentView: View {

    @StateObject private var tracker = MotionTracker()
    @StateObject private var game = MotionXMagicGame()

    private let timer = Timer.publish(
        every: 0.05,
        on: .main,
        in: .common
    ).autoconnect()

    var body: some View {

        ZStack {

            Color.black.ignoresSafeArea()

            VStack(spacing: 8) {

                // MARK: - Scoreboard

                HStack {

                    Text("✨ MOTION X")
                        .font(.headline.bold())
                        .foregroundColor(.yellow)

                    Spacer()

                    Text("⭐ \(game.score)")
                        .foregroundColor(.yellow)

                    Text("⏱ \(Int(ceil(game.timeRemaining)))")
                        .foregroundColor(.white)
                }

                // MARK: - Main Game

                MotionXGameView(game: game)
                    .frame(maxWidth: .infinity)
                    .frame(maxHeight: .infinity)

                // MARK: - Camera Controller

                HStack(spacing: 12) {

                    CameraView(
                        session: tracker.session,
                        joints: tracker.joints,
                        imageSize: tracker.imageSize
                    )
                    .frame(width: 110, height: 145)
                    .clipShape(
                        RoundedRectangle(cornerRadius: 12)
                    )

                    VStack(
                        alignment: .leading,
                        spacing: 8
                    ) {

                        Text("MAGIC CONTROLLER")
                            .font(.caption.bold())
                            .foregroundColor(.yellow)

                        Text(game.currentPlayer.rawValue)
                            .font(.headline.bold())
                            .foregroundColor(
                                game.currentPlayer.color
                            )

                        Text(game.selectedHand.rawValue)
                            .font(.subheadline.bold())
                            .foregroundColor(
                                game.selectedHand.color
                            )

                        Text(tracker.gesture)
                            .font(.caption)
                            .foregroundColor(.green)

                        Text("Move your hand to pop!")
                            .font(.caption2)
                            .foregroundColor(.white)
                    }

                    Spacer()
                }
                .frame(height: 145)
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
