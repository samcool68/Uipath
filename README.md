
import SwiftUI
import AVFoundation
import Vision
import Combine
import UIKit

// MARK: - Shared Body Tracking Types

typealias JointName = VNHumanBodyPoseObservation.JointName
typealias BodyJoints = [JointName: CGPoint]

// MARK: - Main Content View

struct ContentView: View {

    var body: some View {
        BeatRushScreen()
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

    // MARK: - Start Camera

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

    // MARK: - Configure Front Camera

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

                        self.updateStatus("Camera input unavailable")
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

                        self.updateStatus("Camera output unavailable")
                        return
                    }

                    self.session.addOutput(output)

                    // Portrait orientation and unmirrored frames.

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
                        "Camera configuration failed: \(error.localizedDescription)"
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

    // MARK: - Update Status

    private func updateStatus(_ message: String) {

        DispatchQueue.main.async {
            self.status = message
        }
    }

    // MARK: - Process Camera Frames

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
            return "BOTH HANDS RAISED"
        }

        if leftRaised {
            return "LEFT HAND RAISED"
        }

        if rightRaised {
            return "RIGHT HAND RAISED"
        }

        return "BODY TRACKED"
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

// MARK: - Camera Preview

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

        let scale = min(
            viewWidth / imageWidth,
            viewHeight / imageHeight
        )

        let displayedWidth = imageWidth * scale
        let displayedHeight = imageHeight * scale

        let offsetX = (viewWidth - displayedWidth) / 2
        let offsetY = (viewHeight - displayedHeight) / 2

        let x = offsetX + point.x * displayedWidth

        let y = offsetY + (1 - point.y) * displayedHeight

        return CGPoint(
            x: x,
            y: y
        )
    }

    // MARK: - Draw Body Skeleton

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
