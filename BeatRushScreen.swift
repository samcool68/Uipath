import SwiftUI
import Combine
import Vision

// Set BeatRushScreen() as your app's root view in MotionXApp.swift.
// Uses your EXISTING MotionTracker and CameraView classes, unchanged.
struct BeatRushScreen: View {
    @StateObject private var tracker = MotionTracker()
    @StateObject private var stage = BeatRushStage()
    private let displayTick = Timer.publish(every: 1.0 / 60.0, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color(red: 0.01, green: 0.02, blue: 0.08).ignoresSafeArea()
            VStack(spacing: 8) {
                HStack {
                    Text("MOTION X  /  BEAT RUSH").font(.headline.bold()).foregroundStyle(.cyan)
                    Spacer()
                    Text("\(stage.score)").font(.title2.bold()).foregroundStyle(.yellow)
                    Text("\(stage.combo)x").font(.headline.bold()).foregroundStyle(.pink)
                }
                ZStack {
                    BeatRush3DView(stage: stage)
                    VStack {
                        Text(stage.status)
                            .font(.headline.bold()).foregroundStyle(.white)
                            .padding(10).background(.black.opacity(0.55), in: Capsule())
                        Spacer()
                        if stage.isPlaying {
                            Text("\(stage.seconds)s  •  \(stage.selectedDifficulty.rawValue.uppercased())")
                                .font(.caption.bold()).foregroundStyle(.white)
                                .padding(8).background(.black.opacity(0.5), in: Capsule())
                        }
                    }.padding(10)
                    if !stage.isPlaying {
                        menu.padding(16).background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 22))
                            .padding(12)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16))
                HStack(spacing: 10) {
                    CameraView(session: tracker.session, joints: tracker.joints, imageSize: tracker.imageSize)
                        .frame(width: 85, height: 110).clipShape(RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 5) {
                        Text("LIVE BODY TRACKING").font(.caption.bold()).foregroundStyle(.cyan)
                        Text(tracker.gesture).font(.caption).foregroundStyle(.green)
                        Text("Swipe through the block at the hit line").font(.caption2).foregroundStyle(.white)
                        Text("Blue: left  •  Pink: right").font(.caption2).foregroundStyle(.white)
                    }
                    Spacer(minLength: 0)
                }.frame(height: 110)
            }.padding(10)
        }
        .onAppear { tracker.startCamera() }
        .onDisappear { tracker.stopCamera(); stage.stop() }
        .onReceive(displayTick) { _ in
            // Preserve the wrist identity and mirror correction from your working MotionX version.
            let left = tracker.joints[.rightWrist].map { CGPoint(x: 1 - $0.x, y: $0.y) }
            let right = tracker.joints[.leftWrist].map { CGPoint(x: 1 - $0.x, y: $0.y) }
            stage.setHand(.left, point: left)
            stage.setHand(.right, point: right)
            stage.tick()
        }
    }

    private var menu: some View {
        VStack(spacing: 12) {
            Text("BEAT RUSH").font(.system(size: 30, weight: .black)).foregroundStyle(.cyan)
            Text("ORIGINAL RHYTHM CHALLENGE").font(.caption.bold()).foregroundStyle(.white)
            HStack {
                modeButton(.solo, label: "SOLO SABER")
                modeButton(.dual, label: "DUAL SABER")
            }
            if stage.selectedMode == .solo {
                HStack {
                    handButton(.left)
                    handButton(.right)
                }
            }
            HStack {
                difficultyButton(.kids)
                difficultyButton(.standard)
                difficultyButton(.expert)
            }
            Button { stage.start() } label: {
                Text("PLAY FIRST LIGHT").font(.headline.bold())
                    .frame(maxWidth: .infinity).padding(14)
                    .background(.yellow, in: Capsule()).foregroundStyle(.black)
            }
            Text("Stand far enough back for your wrists to stay visible.")
                .font(.caption2).foregroundStyle(.white.opacity(0.8)).multilineTextAlignment(.center)
        }
    }
    private func modeButton(_ mode: MXControlMode, label: String) -> some View {
        Button { stage.selectedMode = mode } label: {
            Text(label).font(.caption.bold()).frame(maxWidth: .infinity).padding(10)
                .background(stage.selectedMode == mode ? Color.cyan : Color.gray.opacity(0.3), in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(stage.selectedMode == mode ? .black : .white)
        }
    }
    private func handButton(_ hand: MXHand) -> some View {
        Button { stage.selectedHand = hand } label: {
            Text(hand.rawValue.uppercased()).font(.caption.bold()).frame(maxWidth: .infinity).padding(10)
                .background(stage.selectedHand == hand ? Color.pink : Color.gray.opacity(0.3), in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(stage.selectedHand == hand ? .black : .white)
        }
    }
    private func difficultyButton(_ difficulty: MXDifficulty) -> some View {
        Button { stage.selectedDifficulty = difficulty } label: {
            Text(difficulty.rawValue.uppercased()).font(.system(size: 10, weight: .bold))
                .frame(maxWidth: .infinity).padding(9)
                .background(stage.selectedDifficulty == difficulty ? Color.yellow : Color.gray.opacity(0.3), in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(stage.selectedDifficulty == difficulty ? .black : .white)
        }
    }
}
