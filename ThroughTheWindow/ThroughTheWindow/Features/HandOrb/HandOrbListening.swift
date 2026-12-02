import Foundation

/// 발화와 발화 뒤 무음을 판정하는 상태 로직.
/// 마이크나 손 추적을 직접 알지 못하고, 자세 신호와 유효한 측정값만 받는다.
///
/// 전시장에서는 다른 사람의 말소리와 배경 소리가 계속 들어온다. 고정된 기준 하나로는
/// 조용해지는 순간이 오지 않을 수 있어서, 기준을 두 가지에 맞춰 움직인다.
/// - 주변 소리: 말하지 않을 때의 크기를 따라가고, 그보다 충분히 커야 발화로 본다.
/// - 착용자 목소리: 발화가 확인된 뒤에는 그 목소리 크기의 일정 비율보다 작은 소리를
///   무음으로 센다. 마이크가 입 가까이에 있어 다른 사람의 목소리는 훨씬 작게 들어온다.
nonisolated struct HandOrbListening {
    enum Phase: Equatable {
        /// 자세가 풀려 있어 듣지 않는다.
        case idle
        /// 듣는 중이지만 아직 발화가 없다. 아무리 조용해도 완료하지 않는다.
        case waitingForSpeech
        /// 발화가 있었다. 이후 연속 무음 시간을 잰다.
        case heardSpeech
        /// 완료됐다. 자세를 풀기 전에는 다시 시작하지 않는다.
        case completed
    }

    enum Event: Equatable {
        case started
        /// 완료 전에 자세가 풀렸다.
        case cancelled
        /// 발화 뒤 연속 무음이 확인됐다. 세션마다 한 번만 나온다.
        case completed
    }

    private(set) var phase: Phase = .idle
    /// 최근에 이어서 기준을 넘은 측정 횟수. 발화가 있었는지 판정할 때만 쓴다.
    private(set) var voicedReports = 0
    /// 마지막 발화 이후 유효한 측정으로 확인된 연속 무음 시간(초).
    private(set) var silence: TimeInterval = 0
    private(set) var lastRMS: Float?
    /// 말하지 않을 때의 주변 소리 크기.
    private(set) var noiseFloor: Float?
    /// 발화가 확인된 뒤 추적하는 착용자 목소리 크기.
    private(set) var voiceLevel: Float?
    /// 이번 세션에서 가장 컸던 착용자 목소리 크기. 기준이 무너지지 않게 붙잡는 데 쓴다.
    private var voiceLevelPeak: Float = 0
    private var lastMeasurementAt: TimeInterval?
    private var lastVoicedAt: TimeInterval?
    /// 발화로 확정되기 전 후보 측정의 합.
    private var candidateSum: Float = 0

    var isListening: Bool { phase == .waitingForSpeech || phase == .heardSpeech }

    /// 지금 이 값 이상이면 말소리로 본다.
    var threshold: Float {
        let aboveNoise = (noiseFloor ?? 0) * HandOrbSettings.speechAboveNoiseRatio
        let nearVoice = (voiceLevel ?? 0) * HandOrbSettings.ownVoiceRatio
        return max(HandOrbSettings.speechMinimumRMS, aboveNoise, nearVoice)
    }

    /// 손 자세 신호. 풀었다가 다시 모아야 새 세션이 시작된다.
    mutating func setPose(held: Bool) -> Event? {
        if held {
            guard phase == .idle else { return nil }
            self = HandOrbListening()
            phase = .waitingForSpeech
            return .started
        }
        let wasListening = isListening
        guard phase != .idle else { return nil }
        self = HandOrbListening()
        return wasListening ? .cancelled : nil
    }

    /// 마이크 버퍼에서 나온 유효한 측정값만 넘긴다.
    /// 입력 미수신이나 권한 거부일 때는 호출하지 않으므로 무음으로 계산되지 않는다.
    mutating func observe(rms: Float, now: TimeInterval) -> Event? {
        guard isListening, rms.isFinite, rms >= 0 else { return nil }
        // 측정이 오래 끊겼다가 돌아오면 그 사이는 무음으로 보지 않는다.
        let gap = lastMeasurementAt.map { now - $0 } ?? 0
        let measured = (0...HandOrbSettings.measurementMaximumGap).contains(gap) ? gap : 0
        lastMeasurementAt = now
        lastRMS = rms

        // 첫 측정은 주변 소리의 출발값으로만 쓴다. 시끄러운 곳에서 시작해도 그 소리를
        // 발화로 잡지 않기 위해서다. 실제보다 크게 잡혔다면 조용한 순간에 바로 내려간다.
        guard let floor = noiseFloor else {
            noiseFloor = rms
            return nil
        }

        if rms >= threshold {
            // 발화 전에는 띄엄띄엄 난 소리가 쌓여 발화로 잡히지 않게 한다.
            if phase == .waitingForSpeech, let lastVoicedAt,
               now - lastVoicedAt > HandOrbSettings.speechReportsWindow {
                voicedReports = 0
                candidateSum = 0
            }
            lastVoicedAt = now
            voicedReports += 1
            silence = 0
            if phase == .heardSpeech {
                // 착용자 목소리 크기를 천천히 따라간다. 다만 말을 멈춘 뒤 들어오는 작은 소리를
                // 따라 내려가면 기준도 같이 내려가 무음이 영영 오지 않으므로 하한을 둔다.
                let followed = voiceLevel.map { $0 + (rms - $0) * 0.15 } ?? rms
                voiceLevelPeak = max(voiceLevelPeak, followed)
                voiceLevel = max(followed, voiceLevelPeak * HandOrbSettings.ownVoiceFloorRatio)
            } else {
                // 발화로 확정될 때까지는 기준에 반영하지 않고 모아만 둔다.
                candidateSum += rms
                if voicedReports >= HandOrbSettings.speechReportsRequired {
                    phase = .heardSpeech
                    voiceLevel = candidateSum / Float(voicedReports)
                    voiceLevelPeak = voiceLevel ?? 0
                }
            }
            return nil
        }

        // 말소리가 아닌 측정으로 주변 소리 크기를 갱신한다. 내려갈 때는 빨리, 올라갈 때는 천천히.
        let rate = rms < floor ? 0.5 : Float(min(measured / HandOrbSettings.noiseRiseTime, 1))
        noiseFloor = floor + (rms - floor) * rate

        guard phase == .heardSpeech else { return nil }
        silence += measured
        // 15Hz 간격을 더할 때 생기는 부동소수점 오차만큼 여유를 둔다.
        guard silence >= HandOrbSettings.silenceDuration - 1e-6 else { return nil }
        phase = .completed
        return .completed
    }
}
