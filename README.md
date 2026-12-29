import SwiftUI
import AVFoundation
import Vision
import Combine

typealias JointName = VNHumanBodyPoseObservation.JointName
typealias BodyJoints = [JointName: CGPoint]

// MARK: - Main Screen

struct ContentView: View {

    @StateObject private var tracker = MotionTracker()

    var body: some View {

        ZStack {

            Color.black.ignoresSafeArea()

            VStack(spacing: 12) {

                Text("MOTION X")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundColor(.cyan)

                Text(tracker.status)
                    .font(.subheadline)
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)

                CameraView(
                    session: tracker.session,
                    joints: tracker.joints,
                    imageSize: tracker.imageSize
                )
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .background(Color.gray.opacity(0.3))
                .clipShape(RoundedRectangle(cornerRadius: 16))

                Text(tracker.gesture)
                    .font(.title2.bold())
                    .foregroundColor(.green)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.white.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                Text("Raise your left or right hand")
                    .font(.caption)
                    .foregroundColor(.gray)

                Text("Keep your full body visible")
                    .font(.caption)
                    .foregroundColor(.gray)
            }
            .padding()
        }
        .onAppear {
            tracker.startCamera()
        }
        .onDisappear {
            tracker.stopCamera()
        }
    }
}

// MARK: - Motion Tracking Engine

final class MotionTracker: NSObject,
                           ObservableObject,
                           AVCaptureVideoDataOutputSampleBufferDelegate {

    @Published var status = "Starting camera..."
    @Published var gesture = "Waiting for movement..."
    @Published var joints: BodyJoints = [:]
    @Published var imageSize: CGSize = .zero

    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(
        label: "com.motionx.camera.session"
    )

    private let processingQueue = DispatchQueue(
        label: "com.motionx.vision.processing"
    )

    private let bodyRequest = VNDetectHumanBodyPoseRequest()

    private var isConfigured = false

    // MARK: - Camera Permission

    func startCamera() {

        switch AVCaptureDevice.authorizationStatus(for: .video) {

        case .authorized:
            configureCamera()

        case .notDetermined:

            AVCaptureDevice.requestAccess(for: .video) { granted in

                if granted {
                    self.configureCamera()
                } else {
                    self.updateStatus("Camera permission denied")
                }
            }

        default:
            updateStatus("Enable camera access in Settings")
        }
    }

    // MARK: - Camera Configuration

    private func configureCamera() {

        sessionQueue.async {

            if !self.isConfigured {

                self.session.beginConfiguration()
                self.session.sessionPreset = .vga640x480

                guard let camera = AVCaptureDevice.default(
                    .builtInWideAngleCamera,
                    for: .video,
                    position: .front
                ) else {

                    self.session.commitConfiguration()
                    self.updateStatus("Front camera unavailable")
                    return
                }

                do {

                    let input = try AVCaptureDeviceInput(
                        device: camera
                    )

                    guard self.session.canAddInput(input) else {

                        self.session.commitConfiguration()
                        self.updateStatus("Cannot add camera input")
                        return
                    }

                    self.session.addInput(input)

                    let output = AVCaptureVideoDataOutput()

                    output.alwaysDiscardsLateVideoFrames = true

                    output.setSampleBufferDelegate(
                        self,
                        queue: self.processingQueue
                    )

                    guard self.session.canAddOutput(output) else {

                        self.session.commitConfiguration()
                        self.updateStatus("Cannot add camera output")
                        return
                    }

                    self.session.addOutput(output)

                    if let connection = output.connection(
                        with: .video
                    ) {

                        if connection.isVideoOrientationSupported {
                            connection.videoOrientation = .portrait
                        }

                        if connection.isVideoMirroringSupported {

                            connection.automaticallyAdjustsVideoMirroring = false
                            connection.isVideoMirrored = false
                        }
                    }

                    self.session.commitConfiguration()
                    self.isConfigured = true

                } catch {

                    self.session.commitConfiguration()

                    self.updateStatus(
                        "Camera setup failed: \(error.localizedDescription)"
                    )

                    return
                }
            }

            if !self.session.isRunning {
                self.session.startRunning()
            }

            self.updateStatus("Camera Active - Tracking Body")
        }
    }

    // MARK: - Stop Camera

    func stopCamera() {

        sessionQueue.async {

            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    private func updateStatus(_ message: String) {

        DispatchQueue.main.async {
            self.status = message
        }
    }

    // MARK: - Camera Frame Processing

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(
            sampleBuffer
        ) else {
            return
        }

        // Capture the actual frame dimensions.
        // These are used to align the skeleton with the preview.

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)

        let frameSize = CGSize(
            width: width,
            height: height
        )

        let handler = VNImageRequestHandler(
            cvPixelBuffer: pixelBuffer,
            orientation: .up,
            options: [:]
        )

        do {

            try handler.perform([bodyRequest])

            guard let observation = bodyRequest.results?.first else {

                DispatchQueue.main.async {

                    self.imageSize = frameSize
                    self.joints = [:]
                    self.gesture = "Stand in front of camera"
                }

                return
            }

            let jointNames: [JointName] = [

                .nose,
                .neck,

                .leftShoulder,
                .rightShoulder,

                .leftElbow,
                .rightElbow,

                .leftWrist,
                .rightWrist,

                .leftHip,
                .rightHip,

                .leftKnee,
                .rightKnee,

                .leftAnkle,
                .rightAnkle
            ]

            var detectedJoints: BodyJoints = [:]

            for name in jointNames {

                if let point = try? observation.recognizedPoint(name),
                   point.confidence > 0.35 {

                    detectedJoints[name] = point.location
                }
            }

            let detectedGesture = recognizeGesture(
                detectedJoints
            )

            DispatchQueue.main.async {

                self.imageSize = frameSize
                self.joints = detectedJoints
                self.gesture = detectedGesture
            }

        } catch {

            updateStatus("Body tracking error")
        }
    }

    // MARK: - Gesture Recognition

    private func recognizeGesture(
        _ points: BodyJoints
    ) -> String {

        let leftWrist = points[.leftWrist]
        let rightWrist = points[.rightWrist]

        let leftShoulder = points[.leftShoulder]
        let rightShoulder = points[.rightShoulder]

        var leftRaised = false
        var rightRaised = false

        if let wrist = leftWrist,
           let shoulder = leftShoulder {

            leftRaised = wrist.y > shoulder.y + 0.08
        }

        if let wrist = rightWrist,
           let shoulder = rightShoulder {

            rightRaised = wrist.y > shoulder.y + 0.08
        }

        if leftRaised && rightRaised {
            return "BOTH HANDS RAISED - SPECIAL POWER!"
        }

        if leftRaised {
            return "LEFT HAND RAISED"
        }

        if rightRaised {
            return "RIGHT HAND RAISED"
        }

        // Squat Detection

        if let hip = points[.leftHip],
           let knee = points[.leftKnee],
           let ankle = points[.leftAnkle] {

            let angle = calculateKneeAngle(
                hip: hip,
                knee: knee,
                ankle: ankle
            )

            if angle < 125 {
                return "SQUAT DETECTED"
            }
        }

        return "BODY TRACKED"
    }

    // MARK: - Knee Angle Calculation

    private func calculateKneeAngle(
        hip: CGPoint,
        knee: CGPoint,
        ankle: CGPoint
    ) -> Double {

        let ax = Double(hip.x - knee.x) * 0.75
        let ay = Double(hip.y - knee.y)

        let bx = Double(ankle.x - knee.x) * 0.75
        let by = Double(ankle.y - knee.y)

        let dot = ax * bx + ay * by

        let magnitudeA = sqrt(ax * ax + ay * ay)
        let magnitudeB = sqrt(bx * bx + by * by)

        guard magnitudeA > 0.001,
              magnitudeB > 0.001 else {
            return 180
        }

        let cosine = max(
            -1.0,
            min(
                1.0,
                dot / (magnitudeA * magnitudeB)
            )
        )

        return acos(cosine) * 180 / .pi
    }
}

// MARK: - Camera View

struct CameraView: UIViewRepresentable {

    let session: AVCaptureSession
    let joints: BodyJoints
    let imageSize: CGSize

    func makeUIView(
        context: Context
    ) -> CameraPreview {

        let view = CameraPreview()

        view.previewLayer.session = session

        return view
    }

    func updateUIView(
        _ uiView: CameraPreview,
        context: Context
    ) {

        uiView.updateSkeleton(
            joints,
            imageSize: imageSize
        )
    }
}

// MARK: - Camera Preview With Aligned Skeleton

final class CameraPreview: UIView {

    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }

    private let skeletonLayer = CAShapeLayer()

    private var currentJoints: BodyJoints = [:]
    private var currentImageSize: CGSize = .zero

    override init(frame: CGRect) {

        super.init(frame: frame)

        // The entire camera image is visible.
        // No cropping is applied.

        previewLayer.videoGravity = .resizeAspect

        skeletonLayer.strokeColor = UIColor.systemGreen.cgColor
        skeletonLayer.fillColor = UIColor.clear.cgColor
        skeletonLayer.lineWidth = 3

        layer.addSublayer(skeletonLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {

        super.layoutSubviews()

        skeletonLayer.frame = bounds

        if let connection = previewLayer.connection {

            if connection.isVideoOrientationSupported {
                connection.videoOrientation = .portrait
            }

            if connection.isVideoMirroringSupported {

                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
        }

        drawSkeleton()
    }

    // MARK: - Update Skeleton

    func updateSkeleton(
        _ joints: BodyJoints,
        imageSize: CGSize
    ) {

        currentJoints = joints
        currentImageSize = imageSize

        drawSkeleton()
    }

    // MARK: - Coordinate Conversion

    private func convertPoint(
        _ point: CGPoint
    ) -> CGPoint {

        let viewWidth = bounds.width
        let viewHeight = bounds.height

        let imageWidth = currentImageSize.width
        let imageHeight = currentImageSize.height

        guard viewWidth > 0,
              viewHeight > 0,
              imageWidth > 0,
              imageHeight > 0 else {

            return .zero
        }

        // Match AVCaptureVideoPreviewLayer.resizeAspect.
        // The camera image is scaled uniformly to fit.

        let scale = min(
            viewWidth / imageWidth,
            viewHeight / imageHeight
        )

        let displayedWidth = imageWidth * scale
        let displayedHeight = imageHeight * scale

        // Calculate horizontal and vertical margins.

        let offsetX = (viewWidth - displayedWidth) / 2
        let offsetY = (viewHeight - displayedHeight) / 2

        // Vision coordinates have a bottom-left origin.
        // Convert them into top-left screen coordinates.

        let x = offsetX + point.x * displayedWidth
        let y = offsetY + (1.0 - point.y) * displayedHeight

        return CGPoint(
            x: x,
            y: y
        )
    }

    // MARK: - Draw Skeleton

    private func drawSkeleton() {

        guard currentImageSize.width > 0,
              currentImageSize.height > 0 else {

            skeletonLayer.path = nil
            return
        }

        let connections: [(JointName, JointName)] = [

            (.leftShoulder, .rightShoulder),

            (.leftShoulder, .leftElbow),
            (.leftElbow, .leftWrist),

            (.rightShoulder, .rightElbow),
            (.rightElbow, .rightWrist),

            (.leftShoulder, .leftHip),
            (.rightShoulder, .rightHip),

            (.leftHip, .rightHip),

            (.leftHip, .leftKnee),
            (.leftKnee, .leftAnkle),

            (.rightHip, .rightKnee),
            (.rightKnee, .rightAnkle)
        ]

        let path = UIBezierPath()

        // Draw body connections.

        for (start, end) in connections {

            guard let first = currentJoints[start],
                  let second = currentJoints[end] else {
                continue
            }

            path.move(
                to: convertPoint(first)
            )

            path.addLine(
                to: convertPoint(second)
            )
        }

        // Draw circles around detected joints.

        for point in currentJoints.values {

            let position = convertPoint(point)

            path.move(
                to: CGPoint(
                    x: position.x + 5,
                    y: position.y
                )
            )

            path.addArc(
                withCenter: position,
                radius: 5,
                startAngle: 0,
                endAngle: .pi * 2,
                clockwise: true
            )
        }

        skeletonLayer.path = path.cgPath
    }
}

// MARK: - Preview

#Preview {
    ContentView()
}

//game

import SwiftUI
import Combine

// MARK: - Obstacle

struct GameObstacle: Identifiable {

    let id = UUID()

    var lane: Int
    var position: CGFloat
    var type: ObstacleType
    var checked = false
}

enum ObstacleType: CaseIterable {

    case block
    case jump
    case duck

    var color: Color {
        switch self {
        case .block: return .red
        case .jump: return .orange
        case .duck: return .purple
        }
    }

    var symbol: String {
        switch self {
        case .block: return "xmark"
        case .jump: return "arrow.up"
        case .duck: return "arrow.down"
        }
    }
}

// MARK: - Game Engine

final class MotionXGameEngine: ObservableObject {

    @Published var score = 0
    @Published var lives = 3
    @Published var playerLane = 1
    @Published var obstacles: [GameObstacle] = []

    @Published var isPlaying = false
    @Published var isGameOver = false

    @Published var playerAction = "RUNNING"

    private var spawnTimer: Double = 0
    private var elapsedTime: Double = 0
    private var actionTime: Double = 0

    private var currentAction = "RUNNING"

    func startGame() {

        score = 0
        lives = 3
        playerLane = 1

        obstacles = []

        spawnTimer = 0
        elapsedTime = 0
        actionTime = 0

        currentAction = "RUNNING"
        playerAction = "RUNNING"

        isGameOver = false
        isPlaying = true
    }

    func updateGesture(_ gesture: String) {

        guard isPlaying else {
            return
        }

        let previousAction = currentAction

        if gesture.contains("SQUAT") {

            currentAction = "DUCK"

        } else if gesture.contains("BOTH HANDS") ||
                    gesture.contains("SPECIAL POWER") {

            currentAction = "JUMP"

        } else if gesture.contains("LEFT HAND") {

            currentAction = "LEFT"

        } else if gesture.contains("RIGHT HAND") {

            currentAction = "RIGHT"

        } else {

            currentAction = "RUNNING"
        }

        playerAction = currentAction

        switch currentAction {

        case "LEFT":
            playerLane = 0

        case "RIGHT":
            playerLane = 2

        case "RUNNING":
            playerLane = 1

        default:
            break
        }

        if previousAction != currentAction {
            actionTime = 0
        }
    }

    // MARK: - Game Loop

    func update(deltaTime: Double) {

        guard isPlaying else {
            return
        }

        let dt = min(max(deltaTime, 0), 0.1)

        elapsedTime += dt
        spawnTimer += dt
        actionTime += dt

        // Difficulty increases gradually.

        let speed = min(
            0.22 + elapsedTime * 0.002,
            0.48
        )

        let spawnInterval = max(
            0.75,
            1.7 - elapsedTime * 0.006
        )

        if spawnTimer >= spawnInterval {

            spawnTimer = 0
            spawnObstacle()
        }

        for index in obstacles.indices {

            obstacles[index].position += CGFloat(speed * dt)
        }

        // Collision line is at 85% of game height.

        for index in obstacles.indices {

            if obstacles[index].checked {
                continue
            }

            if obstacles[index].position >= 0.85 {

                obstacles[index].checked = true

                let obstacle = obstacles[index]

                if obstacle.lane == playerLane {

                    var avoided = false

                    switch obstacle.type {

                    case .block:
                        avoided = false

                    case .jump:
                        avoided = currentAction == "JUMP"

                    case .duck:
                        avoided = currentAction == "DUCK"
                    }

                    if !avoided {

                        lives -= 1

                        if lives <= 0 {

                            lives = 0
                            isPlaying = false
                            isGameOver = true
                        }

                    } else {

                        score += 10
                    }

                } else {

                    score += 10
                }
            }
        }

        obstacles.removeAll {
            $0.position > 1.15
        }
    }

    // MARK: - Generate Obstacles

    private func spawnObstacle() {

        let lane = Int.random(in: 0...2)

        let type = ObstacleType.allCases.randomElement() ?? .block

        let obstacle = GameObstacle(
            lane: lane,
            position: -0.12,
            type: type
        )

        obstacles.append(obstacle)
    }
}

// MARK: - Game Screen

struct MotionXGameView: View {

    @ObservedObject var game: MotionXGameEngine

    var body: some View {

        GeometryReader { geometry in

            let width = geometry.size.width
            let height = geometry.size.height

            ZStack {

                LinearGradient(
                    colors: [
                        Color(red: 0.02, green: 0.05, blue: 0.13),
                        Color(red: 0.04, green: 0.13, blue: 0.25)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Road

                RoundedRectangle(cornerRadius: 18)
                    .fill(Color.white.opacity(0.07))
                    .padding(.horizontal, 12)

                // Lane Dividers

                ForEach(1..<3, id: \.self) { lane in

                    Rectangle()
                        .fill(Color.cyan.opacity(0.35))
                        .frame(width: 2)
                        .position(
                            x: width * CGFloat(lane) / 3,
                            y: height / 2
                        )
                }

                // Obstacles

                ForEach(game.obstacles) { obstacle in

                    obstacleView(obstacle)
                        .position(
                            x: laneX(obstacle.lane, width: width),
                            y: height * obstacle.position
                        )
                }

                // Player

                playerView
                    .position(
                        x: laneX(game.playerLane, width: width),
                        y: height * 0.85
                    )

                // Start Screen

                if !game.isPlaying && !game.isGameOver {

                    startOverlay
                }

                // Game Over

                if game.isGameOver {

                    gameOverOverlay
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
    }

    // MARK: - Lane Position

    private func laneX(
        _ lane: Int,
        width: CGFloat
    ) -> CGFloat {

        return width * (CGFloat(lane) + 0.5) / 3
    }

    // MARK: - Player

    private var playerView: some View {

        VStack(spacing: 2) {

            Image(
                systemName:
                    game.playerAction == "DUCK"
                    ? "figure.cooldown"
                    : game.playerAction == "JUMP"
                    ? "figure.jumprope"
                    : "figure.run"
            )
            .font(.system(size: 38, weight: .bold))
            .foregroundColor(.cyan)

            Text(game.playerAction)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.white)
        }
        .frame(width: 85, height: 70)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.cyan.opacity(0.18))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.cyan, lineWidth: 2)
        )
    }

    // MARK: - Obstacle

    private func obstacleView(
        _ obstacle: GameObstacle
    ) -> some View {

        VStack(spacing: 4) {

            Image(systemName: obstacle.type.symbol)
                .font(.system(size: 24, weight: .bold))

            Text(
                obstacle.type == .block
                ? "AVOID"
                : obstacle.type == .jump
                ? "JUMP"
                : "DUCK"
            )
            .font(.system(size: 10, weight: .bold))
        }
        .foregroundColor(.white)
        .frame(width: 75, height: 58)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(obstacle.type.color)
        )
    }

    // MARK: - Start Overlay

    private var startOverlay: some View {

        VStack(spacing: 18) {

            Image(systemName: "figure.run.circle.fill")
                .font(.system(size: 65))
                .foregroundColor(.cyan)

            Text("MOTION X RUNNER")
                .font(.title2.bold())
                .foregroundColor(.white)

            Text("Control the runner with your body")
                .font(.caption)
                .foregroundColor(.white.opacity(0.8))
                .multilineTextAlignment(.center)

            Button {
                game.startGame()
            } label: {

                Text("START GAME")
                    .font(.headline)
                    .foregroundColor(.black)
                    .padding(.horizontal, 30)
                    .padding(.vertical, 14)
                    .background(Color.cyan)
                    .clipShape(Capsule())
            }
        }
        .padding(25)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.85))
    }

    // MARK: - Game Over Overlay

    private var gameOverOverlay: some View {

        VStack(spacing: 18) {

            Text("GAME OVER")
                .font(.largeTitle.bold())
                .foregroundColor(.red)

            Text("FINAL SCORE")
                .font(.headline)
                .foregroundColor(.white)

            Text("\(game.score)")
                .font(.system(size: 50, weight: .bold))
                .foregroundColor(.cyan)

            Button {
                game.startGame()
            } label: {

                Text("PLAY AGAIN")
                    .font(.headline)
                    .foregroundColor(.black)
                    .padding(.horizontal, 30)
                    .padding(.vertical, 14)
                    .background(Color.green)
                    .clipShape(Capsule())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.9))
    }
}
// content view
struct ContentView: View {

    @StateObject private var tracker = MotionTracker()
    @StateObject private var game = MotionXGameEngine()

    private let timer = Timer.publish(
        every: 0.05,
        on: .main,
        in: .common
    ).autoconnect()

    var body: some View {

        ZStack {

            Color.black.ignoresSafeArea()

            VStack(spacing: 8) {

                HStack {

                    Text("MOTION X")
                        .font(.headline.bold())
                        .foregroundColor(.cyan)

                    Spacer()

                    Text("SCORE: \(game.score)")
                        .foregroundColor(.yellow)

                    Text("❤️ \(game.lives)")
                        .foregroundColor(.white)
                }

                MotionXGameView(game: game)
                    .frame(maxWidth: .infinity)
                    .frame(maxHeight: .infinity)

                HStack(spacing: 10) {

                    CameraView(
                        session: tracker.session,
                        joints: tracker.joints,
                        imageSize: tracker.imageSize
                    )
                    .frame(width: 115, height: 150)
                    .clipShape(
                        RoundedRectangle(cornerRadius: 12)
                    )

                    VStack(alignment: .leading, spacing: 10) {

                        Text("BODY CONTROLLER")
                            .font(.caption.bold())
                            .foregroundColor(.cyan)

                        Text(tracker.gesture)
                            .font(.subheadline.bold())
                            .foregroundColor(.green)

                        Text("Left hand: LEFT")
                        Text("Right hand: RIGHT")
                        Text("Both hands: JUMP")
                        Text("Squat: DUCK")
                    }
                    .font(.caption2)
                    .foregroundColor(.white)

                    Spacer()
                }
                .frame(height: 150)
            }
            .padding()
        }
        // All modifiers must remain attached to ZStack.
        .onAppear {
            tracker.startCamera()
        }
        .onDisappear {
            tracker.stopCamera()
        }
        .onReceive(timer) { _ in
            game.updateGesture(tracker.gesture)
            game.update(deltaTime: 0.05)
        }
    }
}

//game 2 
import SwiftUI
import Combine
import AudioToolbox

// MARK: - Game Models

enum BalloonType: CaseIterable {
    case red
    case blue
    case green
    case purple
    case gold
    case bomb

    var color: Color {
        switch self {
        case .red: return .red
        case .blue: return .cyan
        case .green: return .green
        case .purple: return .purple
        case .gold: return .yellow
        case .bomb: return .gray
        }
    }

    var points: Int {
        switch self {
        case .gold: return 50
        case .bomb: return -20
        default: return 10
        }
    }

    var symbol: String {
        switch self {
        case .gold: return "star.fill"
        case .bomb: return "xmark"
        default: return ""
        }
    }
}

struct Balloon: Identifiable {
    let id = UUID()
    var position: CGPoint
    var type: BalloonType
    var radius: CGFloat
    var age: Double = 0
}

struct PopEffect: Identifiable {
    let id = UUID()
    var position: CGPoint
    var color: Color
    var age: Double = 0
}

// MARK: - Game Engine

final class MotionXBalloonGame: ObservableObject {

    @Published var balloons: [Balloon] = []
    @Published var effects: [PopEffect] = []

    @Published var score = 0
    @Published var bestScore = 0
    @Published var timeRemaining = 60.0
    @Published var combo = 0

    @Published var isPlaying = false
    @Published var isGameOver = false

    @Published var leftHand: CGPoint?
    @Published var rightHand: CGPoint?

    private var spawnClock = 0.0
    private var lastPopTime = -10.0
    private var elapsed = 0.0

    init() {
        bestScore = UserDefaults.standard.integer(
            forKey: "MotionXBalloonBest"
        )
    }

    func startGame() {
        balloons.removeAll()
        effects.removeAll()

        score = 0
        combo = 0
        timeRemaining = 60
        elapsed = 0
        spawnClock = 0
        lastPopTime = -10

        isGameOver = false
        isPlaying = true

        for _ in 0..<3 {
            spawnBalloon()
        }
    }

    func updateHands(
        left: CGPoint?,
        right: CGPoint?
    ) {
        // Vision coordinates start at the bottom-left.
        // Game coordinates start at the top-left.
        //
        // The existing camera is unmirrored, so X stays
        // unchanged. This preserves the working alignment.

        leftHand = left.map {
            CGPoint(x: $0.x, y: 1 - $0.y)
        }

        rightHand = right.map {
            CGPoint(x: $0.x, y: 1 - $0.y)
        }
    }

    func update(deltaTime: Double) {
        guard isPlaying else { return }

        let dt = min(max(deltaTime, 0), 0.1)

        elapsed += dt
        timeRemaining = max(0, timeRemaining - dt)
        spawnClock += dt

        if timeRemaining <= 0 {
            finishGame()
            return
        }

        // Spawn more frequently as the round progresses.

        let spawnInterval = max(
            0.55,
            1.25 - elapsed * 0.008
        )

        if spawnClock >= spawnInterval {
            spawnClock = 0

            if balloons.count < 6 {
                spawnBalloon()
            }
        }

        // Balloons float upward slowly.

        for index in balloons.indices {
            balloons[index].age += dt
            balloons[index].position.y -= CGFloat(dt * 0.035)
        }

        balloons.removeAll {
            $0.position.y < -0.12 || $0.age > 8
        }

        // Check whether either hand touches a balloon.

        var poppedIDs = Set<UUID>()

        for balloon in balloons {
            let hands = [leftHand, rightHand].compactMap { $0 }

            for hand in hands {
                let dx = hand.x - balloon.position.x
                let dy = hand.y - balloon.position.y

                let distance = sqrt(dx * dx + dy * dy)

                if distance < balloon.radius + 0.035 {
                    poppedIDs.insert(balloon.id)
                    pop(balloon)
                    break
                }
            }
        }

        balloons.removeAll {
            poppedIDs.contains($0.id)
        }

        for index in effects.indices {
            effects[index].age += dt
        }

        effects.removeAll {
            $0.age > 0.45
        }
    }

    private func spawnBalloon() {

        let random = Int.random(in: 0..<100)

        let type: BalloonType

        if random < 8 {
            type = .gold
        } else if random < 18 {
            type = .bomb
        } else {
            type = [
                BalloonType.red,
                .blue,
                .green,
                .purple
            ].randomElement() ?? .red
        }

        // Keep targets in the central camera area.
        // This makes them easier to reach physically.

        let position = CGPoint(
            x: CGFloat.random(in: 0.18...0.82),
            y: CGFloat.random(in: 0.35...0.80)
        )

        let balloon = Balloon(
            position: position,
            type: type,
            radius: 0.055
        )

        balloons.append(balloon)
    }

    private func pop(_ balloon: Balloon) {

        effects.append(
            PopEffect(
                position: balloon.position,
                color: balloon.type.color
            )
        )

        if balloon.type == .bomb {
            score = max(0, score - 20)
            combo = 0

            AudioServicesPlaySystemSound(1053)
        } else {

            if elapsed - lastPopTime < 1.5 {
                combo += 1
            } else {
                combo = 1
            }

            lastPopTime = elapsed

            let multiplier = min(3, max(1, combo / 3 + 1))

            score += balloon.type.points * multiplier

            AudioServicesPlaySystemSound(1104)
        }

        if score > bestScore {
            bestScore = score

            UserDefaults.standard.set(
                bestScore,
                forKey: "MotionXBalloonBest"
            )
        }
    }

    private func finishGame() {
        isPlaying = false
        isGameOver = true
    }
}

// MARK: - Game View

struct MotionXGameView: View {

    @ObservedObject var game: MotionXBalloonGame

    var body: some View {

        GeometryReader { geometry in

            let size = geometry.size

            ZStack {

                // Background

                LinearGradient(
                    colors: [
                        Color(red: 0.03, green: 0.05, blue: 0.16),
                        Color(red: 0.06, green: 0.16, blue: 0.28),
                        Color(red: 0.02, green: 0.08, blue: 0.18)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Decorative stars

                ForEach(0..<25, id: \.self) { index in
                    Circle()
                        .fill(.white.opacity(0.15))
                        .frame(width: 3, height: 3)
                        .position(
                            x: size.width * CGFloat(
                                (index * 37 % 100)
                            ) / 100,
                            y: size.height * CGFloat(
                                (index * 61 % 100)
                            ) / 100
                        )
                }

                // Balloons

                ForEach(game.balloons) { balloon in

                    balloonView(balloon)
                        .position(
                            x: balloon.position.x * size.width,
                            y: balloon.position.y * size.height
                        )
                }

                // Pop effects

                ForEach(game.effects) { effect in

                    Circle()
                        .stroke(
                            effect.color.opacity(
                                max(0, 1 - effect.age / 0.45)
                            ),
                            lineWidth: 5
                        )
                        .frame(
                            width: 35 + effect.age * 180,
                            height: 35 + effect.age * 180
                        )
                        .position(
                            x: effect.position.x * size.width,
                            y: effect.position.y * size.height
                        )
                }

                // Hand cursors

                if let hand = game.leftHand {
                    handCursor(color: .cyan, label: "L")
                        .position(
                            x: hand.x * size.width,
                            y: hand.y * size.height
                        )
                }

                if let hand = game.rightHand {
                    handCursor(color: .pink, label: "R")
                        .position(
                            x: hand.x * size.width,
                            y: hand.y * size.height
                        )
                }

                // Combo notification

                if game.isPlaying && game.combo >= 3 {
                    VStack {
                        Text("🔥 \(game.combo)x COMBO!")
                            .font(.title2.bold())
                            .foregroundColor(.yellow)

                        Spacer()
                    }
                    .padding(.top, 15)
                }

                if !game.isPlaying {
                    gameOverlay
                }
            }
            .frame(
                width: size.width,
                height: size.height
            )
            .clipped()
        }
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func balloonView(_ balloon: Balloon) -> some View {

        VStack(spacing: 0) {

            ZStack {

                Ellipse()
                    .fill(
                        RadialGradient(
                            colors: [
                                .white.opacity(0.65),
                                balloon.type.color,
                                balloon.type.color.opacity(0.7)
                            ],
                            center: .topLeading,
                            startRadius: 0,
                            endRadius: 65
                        )
                    )
                    .frame(width: 65, height: 78)

                if balloon.type == .bomb ||
                   balloon.type == .gold {

                    Image(systemName: balloon.type.symbol)
                        .font(.title.bold())
                        .foregroundColor(
                            balloon.type == .bomb
                            ? .white
                            : .orange
                        )
                }
            }

            Triangle()
                .fill(balloon.type.color)
                .frame(width: 12, height: 10)

            Rectangle()
                .fill(.white.opacity(0.5))
                .frame(width: 1, height: 20)
        }
    }

    private func handCursor(
        color: Color,
        label: String
    ) -> some View {

        ZStack {

            Circle()
                .fill(color.opacity(0.15))
                .frame(width: 85, height: 85)

            Circle()
                .stroke(color.opacity(0.7), lineWidth: 3)
                .frame(width: 65, height: 65)

            Circle()
                .fill(color)
                .frame(width: 38, height: 38)
                .shadow(color: color, radius: 14)

            Text(label)
                .font(.headline.bold())
                .foregroundColor(.black)
        }
    }

    private var gameOverlay: some View {

        VStack(spacing: 18) {

            Text(game.isGameOver ? "TIME'S UP!" : "🎈 BALLOON POP")
                .font(.system(size: 30, weight: .black))
                .foregroundColor(.white)

            if game.isGameOver {

                Text("YOUR SCORE")
                    .font(.headline)
                    .foregroundColor(.white.opacity(0.8))

                Text("\(game.score)")
                    .font(.system(size: 64, weight: .black))
                    .foregroundColor(.yellow)

                Text("BEST: \(game.bestScore)")
                    .foregroundColor(.cyan)

            } else {

                Text("Move your hands to pop balloons!")
                    .foregroundColor(.white)

                Text("⭐ Gold = 50 points")
                    .foregroundColor(.yellow)

                Text("💣 Bomb = -20 points")
                    .foregroundColor(.white)

                Text("60 SECOND CHALLENGE")
                    .font(.headline.bold())
                    .foregroundColor(.cyan)
            }

            Button {
                game.startGame()
            } label: {

                Text(game.isGameOver ? "PLAY AGAIN" : "START GAME")
                    .font(.headline.bold())
                    .foregroundColor(.black)
                    .padding(.horizontal, 32)
                    .padding(.vertical, 15)
                    .background(Color.cyan)
                    .clipShape(Capsule())
            }
        }
        .padding(25)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.88))
    }
}

// MARK: - Balloon Knot Shape

struct Triangle: Shape {

    func path(in rect: CGRect) -> Path {

        Path { path in
            path.move(
                to: CGPoint(x: rect.midX, y: rect.minY)
            )

            path.addLine(
                to: CGPoint(x: rect.maxX, y: rect.maxY)
            )

            path.addLine(
                to: CGPoint(x: rect.minX, y: rect.maxY)
            )

            path.closeSubpath()
        }
    }
}
//game2 adj
struct ContentView: View {

    @StateObject private var tracker = MotionTracker()
    @StateObject private var game = MotionXBalloonGame()

    private let timer = Timer.publish(
        every: 0.05,
        on: .main,
        in: .common
    ).autoconnect()

    var body: some View {

        ZStack {

            Color.black.ignoresSafeArea()

            VStack(spacing: 8) {

                HStack {

                    Text("🎈 MOTION X")
                        .font(.headline.bold())
                        .foregroundColor(.cyan)

                    Spacer()

                    Text("⭐ \(game.score)")
                        .foregroundColor(.yellow)

                    Text("⏱ \(Int(game.timeRemaining))")
                        .foregroundColor(.white)
                }

                MotionXGameView(game: game)
                    .frame(maxWidth: .infinity)
                    .frame(maxHeight: .infinity)

                HStack(spacing: 10) {

                    CameraView(
                        session: tracker.session,
                        joints: tracker.joints,
                        imageSize: tracker.imageSize
                    )
                    .frame(width: 115, height: 150)
                    .clipShape(
                        RoundedRectangle(cornerRadius: 12)
                    )

                    VStack(alignment: .leading, spacing: 10) {

                        Text("LIVE BODY TRACKING")
                            .font(.caption.bold())
                            .foregroundColor(.cyan)

                        Text(tracker.gesture)
                            .font(.subheadline.bold())
                            .foregroundColor(.green)

                        Text("🔵 Left hand")
                        Text("🩷 Right hand")
                        Text("🎈 Touch balloons to pop")
                        Text("💣 Avoid bombs")
                    }
                    .font(.caption2)
                    .foregroundColor(.white)

                    Spacer()
                }
                .frame(height: 150)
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

            // Correct reversed hand identification.
            // Correct horizontally mirrored movement.
            //
            // Keep the original Y coordinate because
            // MotionXBalloonGame already converts it.

            let correctedLeftHand = tracker.joints[.rightWrist].map {
                CGPoint(
                    x: 1.0 - $0.x,
                    y: $0.y
                )
            }

            let correctedRightHand = tracker.joints[.leftWrist].map {
                CGPoint(
                    x: 1.0 - $0.x,
                    y: $0.y
                )
            }

            game.updateHands(
                left: correctedLeftHand,
                right: correctedRightHand
            )

            game.update(deltaTime: 0.05)
        }
    }
}
