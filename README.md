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

                CameraView(
                    session: tracker.session,
                    joints: tracker.joints
                )
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .background(Color.gray.opacity(0.3))
                .cornerRadius(16)

                Text(tracker.gesture)
                    .font(.title2.bold())
                    .foregroundColor(.green)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.white.opacity(0.1))
                    .cornerRadius(12)

                Text("Raise your hands or perform a squat")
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

// MARK: - Motion Tracking

final class MotionTracker: NSObject,
                           ObservableObject,
                           AVCaptureVideoDataOutputSampleBufferDelegate {

    @Published var status = "Starting camera..."
    @Published var gesture = "Waiting for movement..."
    @Published var joints: BodyJoints = [:]

    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(
        label: "com.motionx.camera"
    )

    private let processingQueue = DispatchQueue(
        label: "com.motionx.vision"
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

    // MARK: - Camera Setup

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

                    if let connection = output.connection(with: .video) {

                        if connection.isVideoOrientationSupported {
                            connection.videoOrientation = .portrait
                        }

                        if connection.isVideoMirroringSupported {
                            connection.automaticallyAdjustsVideoMirroring = false
                            connection.isVideoMirrored = true
                        }
                    }

                    self.session.commitConfiguration()
                    self.isConfigured = true

                } catch {
                    self.session.commitConfiguration()
                    self.updateStatus("Camera setup failed: \(error.localizedDescription)")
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

        let handler = VNImageRequestHandler(
            cvPixelBuffer: pixelBuffer,
            orientation: .up,
            options: [:]
        )

        do {

            try handler.perform([bodyRequest])

            guard let observation = bodyRequest.results?.first else {

                DispatchQueue.main.async {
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

                    // Use the Vision joint name directly.
                    detectedJoints[name] = point.location
                }
            }

            let detectedGesture = recognizeGesture(detectedJoints)

            DispatchQueue.main.async {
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
            return "SPECIAL POWER ACTIVATED!"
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

    // MARK: - Knee Angle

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
            min(1.0, dot / (magnitudeA * magnitudeB))
        )

        return acos(cosine) * 180 / .pi
    }
}

// MARK: - Camera View

struct CameraView: UIViewRepresentable {

    let session: AVCaptureSession
    let joints: BodyJoints

    func makeUIView(context: Context) -> CameraPreview {

        let view = CameraPreview()
        view.previewLayer.session = session

        return view
    }

    func updateUIView(
        _ uiView: CameraPreview,
        context: Context
    ) {
        uiView.updateSkeleton(joints)
    }
}

// MARK: - Camera Preview

final class CameraPreview: UIView {

    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }

    private let skeletonLayer = CAShapeLayer()

    override init(frame: CGRect) {

        super.init(frame: frame)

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
    }

    // MARK: - Skeleton Drawing

    func updateSkeleton(_ joints: BodyJoints) {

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

        func convertPoint(_ point: CGPoint) -> CGPoint {

            let capturePoint = CGPoint(
                x: point.x,
                y: 1 - point.y
            )

            return previewLayer.layerPointConverted(
                fromCaptureDevicePoint: capturePoint
            )
        }

        for (start, end) in connections {

            guard let first = joints[start],
                  let second = joints[end] else {
                continue
            }

            path.move(to: convertPoint(first))
            path.addLine(to: convertPoint(second))
        }

        // Draw Joint Circles

        for point in joints.values {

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

// MARK: - SwiftUI Preview

#Preview {
    ContentView()
}
