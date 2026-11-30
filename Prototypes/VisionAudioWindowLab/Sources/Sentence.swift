import Foundation
import AVFoundation

struct SentenceWindow {
    enum Phase: String { case closed, opening, listening, finalizing, playing, settling, ready }
    private(set) var phase: Phase = .closed
    private(set) var token: UUID?
    var acceptsInput: Bool { phase == .listening }
    mutating func open() -> UUID { let id = UUID(); token = id; phase = .opening; return id }
    func owns(_ id: UUID) -> Bool { token == id }
    @discardableResult mutating func listen(_ id: UUID) -> Bool {
        guard owns(id), [.opening, .settling, .ready].contains(phase) else { return false }; phase = .listening; return true
    }
    @discardableResult mutating func finish(_ id: UUID) -> Bool { guard owns(id), phase == .listening else { return false }; phase = .finalizing; return true }
    @discardableResult mutating func play(_ id: UUID) -> Bool { guard owns(id), phase == .finalizing else { return false }; phase = .playing; return true }
    @discardableResult mutating func settle(_ id: UUID) -> Bool { guard owns(id), phase == .playing else { return false }; phase = .settling; return true }
    mutating func pause(_ id: UUID) { if owns(id) { phase = .ready } }
    mutating func close() { token = nil; phase = .closed }
}
struct PhraseDetector {
    let silence: Double
    let maximum: Double
    let threshold: Float
    private(set) var voicedReports = 0
    private var lastVoice = 0.0
    var speechSeen: Bool { voicedReports >= 3 }
    mutating func reset() {
        voicedReports = 0
        lastVoice = 0
    }
    mutating func observe(seconds: Double, rms: Float) -> Bool {
        if rms >= threshold { voicedReports += 1; lastVoice = seconds }
        return seconds >= maximum || (speechSeen && seconds >= 0.6 && seconds-lastVoice >= silence)
    }
}
struct SentenceSegment: Codable {
    var windowID: UUID
    var index: Int
    var captureStart: Date
    var captureEnd: Date
    var playbackStart: Date?
    var playbackEnd: Date?
    var inputBlockedUntil: Date?
    var inputPolicy = "문장 청크만 저장. 에코 재생·잔향 대기 중 입력은 저장/다음 에코에서 제외. 연속 녹음 아님."
}
