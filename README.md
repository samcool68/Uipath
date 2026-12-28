import SwiftUI
import AVFoundation
import Vision

struct ContentView: View {
    @StateObject private var tracker = MotionTracker()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 12) {
                Text("MOTION X")
                    .font(.largeTitle.bold())
                    .foregroundStyle(.cyan)

                Text(tracker.status)
                    .font(.subheadline)
                    .foregroundStyle(.white)

                CameraView(
                    session: tracker.session,
                    joints: tracker.joints
                )
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16))

                Text(tracker.gesture)
                    .font(.title2.bold())
                    .foregroundStyle(.green)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.white.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                Text("Raise your hands or perform a squat")
                    .font(.caption)
                    .foregroundStyle(.gray)
            }
            .padding()
        }
        .onAppear {
            tracker.start()
        }
        .onDisappear {
            tracker.stop()
        }
    }
}

struct BodyJoint: Identifiable {
    let id: String
    let position: CGPoint
}

final class MotionTracker: NSObject,
    ObservableObject,
    AVCaptureVideoDataOutputSampleBufferDelegate {

    @Published var status = "Starting camera..."
    @Published var gesture = "Waiting for movement"
    @Published var joints: [String: CGPoint] = [:]

    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(
        label: "motionx.camera.session"
    )

    private let processingQueue = DispatchQueue(
        label: "motionx.vision.processing"
    )

    private let bodyRequest = VNDetectHumanBodyPoseRequest()

    private var configured = false

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndStart()

        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                if granted {
                    self.configureAndStart()
                } else {
                    DispatchQueue.main.async {
                        self.status = "Camera permission denied"
                    }
                }
            }

        default:
            status = "Enable camera access in iPhone Settings"
        }
    }

    private func configureAndStart() {
        sessionQueue.async {
            if !self.configured {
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
                            connection.isVideoMirrored = true
                        }
                    }

                    self.configured = true
                    self.session.commitConfiguration()

                } catch {
                    self.session.commitConfiguration()
                    self.updateStatus("Camera setup failed")
                    return
                }
            }

            if !self.session.isRunning {
                self.session.startRunning()
            }

            self.updateStatus("Tracking body movements")
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    private func updateStatus(_ text: String) {
        DispatchQueue.main.async {
            self.status = text
        }
    }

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
                    self.gesture = "Move into camera view"
                    self.joints = [:]
                }
                return
            }

            let names: [VNHumanBodyPoseObservation.JointName] = [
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

            var detected: [String: CGPoint] = [:]

            for name in names {
                if let point = try? observation.recognizedPoint(name),
                   point.confidence > 0.35 {
                    detected[name.rawValue] = point.location
                }
            }

            let movement = recognizeGesture(detected)

            DispatchQueue.main.async {
                self.joints = detected
                self.gesture = movement
            }

        } catch {
            updateStatus("Body tracking error")
        }
    }

    private func recognizeGesture(
        _ points: [String: CGPoint]
    ) -> String {

        func joint(
            _ name: VNHumanBodyPoseObservation.JointName
        ) -> CGPoint? {
            points[name.rawValue]
        }

        let leftWrist = joint(.leftWrist)
        let rightWrist = joint(.rightWrist)
        let leftShoulder = joint(.leftShoulder)
        let rightShoulder = joint(.rightShoulder)

        let leftRaised =
            leftWrist != nil &&
            leftShoulder != nil &&
            leftWrist!.y > leftShoulder!.y + 0.08

        let rightRaised =
            rightWrist != nil &&
            rightShoulder != nil &&
            rightWrist!.y > rightShoulder!.y + 0.08

        if leftRaised && rightRaised {
            return "SPECIAL POWER ACTIVATED!"
        }

        if leftRaised {
            return "LEFT HAND RAISED"
        }

        if rightRaised {
            return "RIGHT HAND RAISED"
        }

        if let hip = joint(.leftHip),
           let knee = joint(.leftKnee),
           let ankle = joint(.leftAnkle) {

            let angle = kneeAngle(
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

    private func kneeAngle(
        hip: CGPoint,
        knee: CGPoint,
        ankle: CGPoint
    ) -> Double {

        // Approximate correction for portrait camera proportions.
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

struct CameraView: UIViewRepresentable {

    let session: AVCaptureSession
    let joints: [String: CGPoint]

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

    func updateSkeleton(_ joints: [String: CGPoint]) {

        let connections: [(String, String)] = [
            ("leftShoulder", "rightShoulder"),
            ("leftShoulder", "leftElbow"),
            ("leftElbow", "leftWrist"),
            ("rightShoulder", "rightElbow"),
            ("rightElbow", "rightWrist"),
            ("leftShoulder", "leftHip"),
            ("rightShoulder", "rightHip"),
            ("leftHip", "rightHip"),
            ("leftHip", "leftKnee"),
            ("leftKnee", "leftAnkle"),
            ("rightHip", "rightKnee"),
            ("rightKnee", "rightAnkle")
        ]

        let path = UIBezierPath()

        func convert(_ point: CGPoint) -> CGPoint {
            // Vision uses a bottom-left origin.
            let capturePoint = CGPoint(
                x: point.x,
                y: 1 - point.y
            )

            return previewLayer.layerPointConverted(
                fromCaptureDevicePoint: capturePoint
            )
        }

        for (start, end) in connections {
            guard let p1 = joints[start],
                  let p2 = joints[end] else {
                continue
            }

            path.move(to: convert(p1))
            path.addLine(to: convert(p2))
        }

        for point in joints.values {
            let position = convert(point)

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

#Preview {
    ContentView()
}
