import Foundation
import AVFoundation
import CoreGraphics

// MotionX Beat Rush: production-oriented rhythm and scoring core.
// iOS 16+. Add this file to the MotionX app target.
// All scoring uses the audio player's playback clock, never a UI timer.

public enum MXHand: String, Codable, CaseIterable {
    case left, right
}

public enum MXControlMode: String, Codable {
    case solo, dual
}

public enum MXDifficulty: String, Codable {
    case kids, standard, expert

    var perfectWindow: TimeInterval {
        switch self {
        case .kids: return 0.105
        case .standard: return 0.070
        case .expert: return 0.045
        }
    }
    var goodWindow: TimeInterval {
        switch self {
        case .kids: return 0.220
        case .standard: return 0.140
        case .expert: return 0.090
        }
    }
    var directionToleranceDegrees: CGFloat {
        switch self {
        case .kids: return 85
        case .standard: return 55
        case .expert: return 35
        }
    }
}

public enum MXSliceDirection: String, Codable, CaseIterable {
    case up, down, left, right

    var angle: CGFloat {
        switch self {
        case .right: return 0
        case .up: return .pi / 2
        case .left: return .pi
        case .down: return -.pi / 2
        }
    }
}

public struct MXNote: Codable, Identifiable {
    public let id: Int
    public let time: TimeInterval
    public let lane: Int // 0...3, left to right
    public let hand: MXHand
    public let direction: MXSliceDirection

    public init(id: Int, time: TimeInterval, lane: Int, hand: MXHand, direction: MXSliceDirection) {
        self.id = id
        self.time = time
        self.lane = lane
        self.hand = hand
        self.direction = direction
    }
}

public struct MXChart: Codable {
    public let title: String
    public let audioFilename: String // e.g. "first_song.wav" in app bundle
    public let bpm: Double
    public let notes: [MXNote]

    public init(title: String, audioFilename: String, bpm: Double, notes: [MXNote]) {
        self.title = title
        self.audioFilename = audioFilename
        self.bpm = bpm
        self.notes = notes
    }

    public func validate() throws {
        guard bpm >= 60 && bpm <= 240 else { throw MXBeatError.invalidChart("BPM must be 60...240") }
        guard !notes.isEmpty else { throw MXBeatError.invalidChart("Song chart is empty") }
        guard Set(notes.map(\.id)).count == notes.count else { throw MXBeatError.invalidChart("Duplicate note IDs") }
        guard notes.allSatisfy({ $0.time >= 0 && (0...3).contains($0.lane) }) else {
            throw MXBeatError.invalidChart("Negative time or lane outside 0...3")
        }
    }
}

public enum MXBeatError: LocalizedError {
    case invalidChart(String)
    case audioNotFound(String)
    case audioCouldNotStart

    public var errorDescription: String? {
        switch self {
        case .invalidChart(let message): return message
        case .audioNotFound(let file): return "Add \(file) to the MotionX app target (Copy Bundle Resources)."
        case .audioCouldNotStart: return "Audio playback could not start."
        }
    }
}

public enum MXJudgement: String {
    case perfect = "PERFECT"
    case good = "GOOD"
    case miss = "MISS"
    case wrongDirection = "WRONG DIRECTION"
    case wrongHand = "WRONG HAND"
}

public struct MXHitEvent {
    public let note: MXNote
    public let judgement: MXJudgement
    public let points: Int
    public let combo: Int
    public let timingErrorMs: Int
}

// The host view can display these events, animate notes and play hit effects.
// Calls must occur on the main thread.
@MainActor
public final class MXBeatCore {
    public var onHit: ((MXHitEvent) -> Void)?
    public var onFinish: ((Int, Int, Int) -> Void)? // score, maxCombo, misses
    public var onClock: ((TimeInterval) -> Void)?

    public private(set) var score = 0
    public private(set) var combo = 0
    public private(set) var maxCombo = 0
    public private(set) var misses = 0
    public private(set) var isPlaying = false
    public private(set) var mode: MXControlMode = .solo
    public private(set) var soloHand: MXHand = .right
    public private(set) var difficulty: MXDifficulty = .standard
    public private(set) var chart: MXChart?

    private var audio: AVAudioPlayer?
    private var resolved = Set<Int>()
    private var previousPoint: [MXHand: (point: CGPoint, time: TimeInterval)] = [:]
    private var lastClock: TimeInterval = 0

    public init() {}

    public func load(chart: MXChart, mode: MXControlMode, soloHand: MXHand, difficulty: MXDifficulty) throws {
        stop()
        try chart.validate()
        guard let url = Bundle.main.url(forResource: chart.audioFilename, withExtension: nil) else {
            throw MXBeatError.audioNotFound(chart.audioFilename)
        }
        let player = try AVAudioPlayer(contentsOf: url)
        player.prepareToPlay()
        self.audio = player
        self.chart = chart
        self.mode = mode
        self.soloHand = soloHand
        self.difficulty = difficulty
        score = 0; combo = 0; maxCombo = 0; misses = 0
        resolved.removeAll(); previousPoint.removeAll(); lastClock = 0
    }

    public func play() throws {
        guard let audio else { throw MXBeatError.audioCouldNotStart }
        try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try AVAudioSession.sharedInstance().setActive(true)
        audio.currentTime = 0
        guard audio.play() else { throw MXBeatError.audioCouldNotStart }
        isPlaying = true
    }

    public func stop() {
        audio?.stop()
        isPlaying = false
        previousPoint.removeAll()
    }

    public var songTime: TimeInterval { audio?.currentTime ?? 0 }

    // Call every display frame (e.g. SpriteKit update), not for timing but to expire missed notes.
    public func update() {
        guard isPlaying, let chart, let audio else { return }
        let now = audio.currentTime
        let priorClock = lastClock
        lastClock = now
        onClock?(now)
        for note in chart.notes where !resolved.contains(note.id) && note.time + difficulty.goodWindow < now {
            resolved.insert(note.id)
            combo = 0
            misses += 1
            onHit?(MXHitEvent(note: note, judgement: .miss, points: 0, combo: combo,
                              timingErrorMs: Int((now - note.time) * 1000)))
        }
        if !audio.isPlaying && (now >= audio.duration - 0.05 || priorClock >= audio.duration - 0.15 || (priorClock > 0 && now < priorClock)) {
            isPlaying = false
            onFinish?(score, maxCombo, misses)
        }
    }

    // Normalized screen coordinates, x=0 left, x=1 right, y=0 bottom, y=1 top.
    // Feed corrected Vision wrist positions from your existing MotionTracker.
    // nil resets the swipe history when tracking is lost.
    public func input(hand: MXHand, point: CGPoint?) {
        guard isPlaying else { return }
        guard mode == .dual || hand == soloHand else { return }
        guard let point, point.x.isFinite, point.y.isFinite,
              (0...1).contains(point.x), (0...1).contains(point.y) else {
            previousPoint.removeValue(forKey: hand)
            return
        }
        let now = songTime
        defer { previousPoint[hand] = (point, now) }
        guard let previous = previousPoint[hand] else { return }
        let dt = now - previous.time
        guard dt > 0.012 && dt < 0.18 else { return }
        let dx = point.x - previous.point.x
        let dy = point.y - previous.point.y
        let length = hypot(dx, dy)
        guard length >= 0.055 && length <= 0.45 else { return }
        let angle = atan2(dy, dx)
        evaluateSwipe(hand: hand, start: previous.point, end: point, angle: angle, at: now)
    }

    private func evaluateSwipe(hand: MXHand, start: CGPoint, end: CGPoint, angle: CGFloat, at now: TimeInterval) {
        guard let chart else { return }
        // Target crossing at the lower part of the screen (playfield hit plane).
        // UI should map the block's hit plane to y=0.28 in normalized coordinates.
        let hitY: CGFloat = 0.28
        guard min(start.y, end.y) <= hitY + 0.13 && max(start.y, end.y) >= hitY - 0.13 else { return }
        let midX = (start.x + end.x) * 0.5
        let lane = min(3, max(0, Int(midX * 4)))
        let candidates = chart.notes.filter {
            !resolved.contains($0.id) && $0.lane == lane && abs($0.time - now) <= difficulty.goodWindow
        }
        guard let note = candidates.min(by: { abs($0.time - now) < abs($1.time - now) }) else { return }
        let intendedHand: MXHand = mode == .solo ? soloHand : note.hand
        guard hand == intendedHand else { return }
        let delta = abs(atan2(sin(angle - note.direction.angle), cos(angle - note.direction.angle)))
        let tolerance = difficulty.directionToleranceDegrees * .pi / 180
        guard delta <= tolerance else { return }
        let error = abs(now - note.time)
        let judgement: MXJudgement = error <= difficulty.perfectWindow ? .perfect : .good
        let base = judgement == .perfect ? 100 : 50
        combo += 1
        maxCombo = max(maxCombo, combo)
        let multiplier = min(4, 1 + combo / 10)
        let points = base * multiplier
        score += points
        resolved.insert(note.id)
        onHit?(MXHitEvent(note: note, judgement: judgement, points: points, combo: combo,
                          timingErrorMs: Int((now - note.time) * 1000)))
    }
}

// Example original chart pattern. Replace audioFilename with your licensed/original track.
// Beats start at 2 seconds, 120 BPM; the first 32 notes span 16 seconds.
public extension MXChart {
    static func starterChart(audioFilename: String = "beat_rush_120bpm.wav") -> MXChart {
        let directions: [MXSliceDirection] = [.down, .left, .up, .right]
        let notes = (0..<32).map { i in
            MXNote(id: i, time: 2.0 + Double(i) * 0.5,
                   lane: i % 4, hand: i % 2 == 0 ? .left : .right,
                   direction: directions[i % 4])
        }
        return MXChart(title: "First Light", audioFilename: audioFilename, bpm: 120, notes: notes)
    }
}
