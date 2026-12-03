import SwiftUI
import AVFoundation
import CryptoKit

struct Tuning: Codable, Equatable {
    var delay = 0.45
    var feedback = 25.0
    var wet = 40.0
    var volume = 0.6
    var fadeIn = 0.6
    var fadeOut = 1.0
    var speakerAEC = true
    var backgroundVolume = 0.2
    var karaokeMode = true
    var karaokeStage = 1
    var karaokeSampleRate = 48000.0
    var karaokeSoftTail = false
    var karaokeNatural = false
    var karaokeAGC = true
    var karaokeMonitor = 0.12
    var karaokeReverb = 12.0
    var karaokeDelay = 0.12
    var karaokeDelayMix = 10.0
    var sentenceMode = true
    var sentenceAutomatic = true
    var sentenceSilence = 1.0
    var sentenceMaximum = 15.0
    var sentenceThreshold = 0.02
    var sentenceSettle = 0.6
    init() {}
    enum CodingKeys: String, CodingKey { case karaokeSoftTail, karaokeNatural, karaokeAGC, delay, feedback, wet, volume, fadeIn, fadeOut, speakerAEC, backgroundVolume, karaokeMode, karaokeStage, karaokeSampleRate, karaokeMonitor, karaokeReverb, karaokeDelay, karaokeDelayMix, sentenceMode, sentenceAutomatic, sentenceSilence, sentenceMaximum, sentenceThreshold, sentenceSettle }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        karaokeSoftTail = try c.decodeIfPresent(Bool.self, forKey: .karaokeSoftTail) ?? false
        karaokeNatural = try c.decodeIfPresent(Bool.self, forKey: .karaokeNatural) ?? false
        karaokeAGC = try c.decodeIfPresent(Bool.self, forKey: .karaokeAGC) ?? true
        delay = try c.decodeIfPresent(Double.self, forKey: .delay) ?? 0.45
        feedback = try c.decodeIfPresent(Double.self, forKey: .feedback) ?? 25
        wet = try c.decodeIfPresent(Double.self, forKey: .wet) ?? 40
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 0.6
        fadeIn = try c.decodeIfPresent(Double.self, forKey: .fadeIn) ?? 0.6
        fadeOut = try c.decodeIfPresent(Double.self, forKey: .fadeOut) ?? 1
        karaokeMode = try c.decodeIfPresent(Bool.self, forKey: .karaokeMode) ?? true
        karaokeSampleRate = try c.decodeIfPresent(Double.self, forKey: .karaokeSampleRate) ?? 48000
        karaokeStage = try c.decodeIfPresent(Int.self, forKey: .karaokeStage) ?? 1
        karaokeMonitor = try c.decodeIfPresent(Double.self, forKey: .karaokeMonitor) ?? 0.12
        karaokeReverb = try c.decodeIfPresent(Double.self, forKey: .karaokeReverb) ?? 12
        karaokeDelay = try c.decodeIfPresent(Double.self, forKey: .karaokeDelay) ?? 0.12
        karaokeDelayMix = try c.decodeIfPresent(Double.self, forKey: .karaokeDelayMix) ?? 10
        sentenceMode = try c.decodeIfPresent(Bool.self, forKey: .sentenceMode) ?? true
        sentenceAutomatic = try c.decodeIfPresent(Bool.self, forKey: .sentenceAutomatic) ?? true
        sentenceSilence = try c.decodeIfPresent(Double.self, forKey: .sentenceSilence) ?? 1
        sentenceMaximum = try c.decodeIfPresent(Double.self, forKey: .sentenceMaximum) ?? 15
        sentenceThreshold = try c.decodeIfPresent(Double.self, forKey: .sentenceThreshold) ?? 0.02
        sentenceSettle = try c.decodeIfPresent(Double.self, forKey: .sentenceSettle) ?? 0.6
        backgroundVolume = try c.decodeIfPresent(Double.self, forKey: .backgroundVolume) ?? 0.2
        speakerAEC = try c.decodeIfPresent(Bool.self, forKey: .speakerAEC) ?? true
    }
}
struct Recording: Codable, Identifiable {
    var id: UUID
    var account: String
    var file: String
    var created: Date
    var expires: Date
    var duration: Double
    var bytes: Int64
    var tuning: Tuning
    var streamReport: StreamReport? = nil
    var sourceRecordingID: UUID? = nil
    var quality: Quality? = nil
    var note: String? = nil
    var tuningHistory: [TuningChange]? = nil
    var consentedAt: Date? = nil
    var recovered: Bool? = nil
    var sentenceSegment: SentenceSegment? = nil
    var backgroundPlayback: String? = nil
    var captureWarning: String? = nil
    var inputProcessing: String? = nil
}
struct Account: Codable {
    var nickname: String
    var salt: String
    var digest: String
}
struct Event: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var level: String
    var message: String
}

struct TuningChange: Codable { var elapsed: Double; var tuning: Tuning }
struct Quality: Codable {
    var peak: Double; var rms: Double; var clippedFraction: Double; var silentFraction: Double
    var warnings: [String] {
        var w: [String] = []
        if rms < 0.003 { w.append("전체 음량이 매우 작음") }
        if silentFraction > 0.95 { w.append("대부분 무음") }
        if clippedFraction > 0.001 { w.append("입력 포화 가능성") }
        return w
    }
}
struct Preset: Codable, Identifiable { var id = UUID(); var name: String; var updated = Date(); var tuning: Tuning }
struct PendingRecording: Codable { var id: UUID; var account: String; var file: String; var consentedAt: Date; var tuning: Tuning }
struct ExportCopy: Codable, Identifiable { var id = UUID(); var recording: UUID; var directory: String; var expires: Date }
struct ExportManifest: Codable {
    var schemaVersion = 1
    var recordingID: UUID
    var createdAt: Date
    var expiresAt: Date
    var consentedAt: Date?
    var consentVersion: String
    var sharingAllowed = false
    var usage = "비공개 실험·원본 관리용. 다른 관람자 재생·공개 동의 없음."
    var audioFile = "original.wav"
    var sha256: String
    var durationSeconds: Double
    var sampleRate: Double
    var channels: UInt32
    var quality: Quality
    var tuningAtStart: Tuning
    var tuningHistory: [TuningChange]
    var note: String
    var recovered: Bool
    var sentenceSegment: SentenceSegment? = nil
    var backgroundPlayback: String? = nil
    var captureWarning: String? = nil
    var inputProcessing: String? = nil
    var streamReport: StreamReport? = nil
}

extension Tuning {
    var voiceGain: Double {
        min(0.2, max(0, karaokeMonitor)) * (karaokeNatural ? min(1, max(0, karaokeDelayMix / 25)) : 1)
    }
}

/// Everything that shapes the live room tail. Each environment can pass its own values.
struct LiveEchoSettings: Equatable {
    enum Room: String, CaseIterable, Identifiable {
        case mediumRoom, largeRoom, mediumHall, largeHall, cathedral
        var id: Self { self }
        var title: String {
            switch self {
            case .mediumRoom: "중간 방"
            case .largeRoom: "큰 방"
            case .mediumHall: "중간 홀"
            case .largeHall: "큰 홀"
            case .cathedral: "성당"
            }
        }
        var preset: AVAudioUnitReverbPreset {
            switch self {
            case .mediumRoom: .mediumRoom
            case .largeRoom: .largeRoom
            case .mediumHall: .mediumHall
            case .largeHall: .largeHall
            case .cathedral: .cathedral
            }
        }
    }
    static let makeupRange = 1.0...12.0
    static let lowCutRange = 60.0...400.0
    static let highCutRange = 3_000.0...12_000.0
    #if os(visionOS) && !targetEnvironment(simulator)
    var room = Room.cathedral
    static let defaultMakeup = 10.0
    private static let defaultLowCutHz = 80.0
    private static let defaultHighCutHz = 11_500.0
    #else
    var room = Room.largeHall
    static let defaultMakeup = 2.0
    private static let defaultLowCutHz = 180.0
    private static let defaultHighCutHz = 6_000.0
    #endif
    var makeup = Self.defaultMakeup
    /// The speaker-to-microphone loop usually starts ringing at the extremes, so the tail
    /// sent to the speakers is band-limited to the range that carries the voice.
    var lowCutHz = Self.defaultLowCutHz
    var highCutHz = Self.defaultHighCutHz

    var clamped: LiveEchoSettings {
        func clamp(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : fallback
        }
        var copy = self
        copy.makeup = clamp(makeup, Self.makeupRange, Self.defaultMakeup)
        copy.lowCutHz = clamp(lowCutHz, Self.lowCutRange, Self.defaultLowCutHz)
        copy.highCutHz = clamp(highCutHz, Self.highCutRange, Self.defaultHighCutHz)
        return copy
    }
    var summary: String {
        String(format: "공간 %@ · 울림 ×%.1f · 필터 %.0f–%.0fHz", room.rawValue, makeup, lowCutHz, highCutHz)
    }
}
