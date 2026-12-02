import Foundation

nonisolated enum HandOrbSettings {
    // 실기에서 물을 받는 자세로 맞출 초기값. 시간 단위는 초.
    // 1은 정면으로 위, 0은 옆. 시작 후에는 조금 더 기울어도 유지한다.
    static let enterUpScore: Float = 0.65
    static let exitUpScore: Float = 0.45
    static let holdDuration: TimeInterval = 0.3
    // 가까운 손끼리 관절을 가릴 때에만 추정 관절을 허용한다.
    static let nearbyHandDistance: Float = 0.18
    // 추정 손바닥 면을 검증하는 초기값. 거리 단위는 미터, 시간은 초.
    static let estimatedPalmWidth: ClosedRange<Float> = 0.025...0.12
    static let estimatedPalmLength: ClosedRange<Float> = 0.035...0.16
    static let estimatedPalmMinimumSine: Float = 0.2
    static let estimatedPalmSampleGap: TimeInterval = 0.08
    static let estimatedPalmNormalAgreement: Float = 0.94
    static let wristFallbackDuration: TimeInterval = 0.12
    static let candidateTrackingGap: TimeInterval = 0.12
    // 탁구공 지름 4cm를 표시 크기와 이후 발화 반응의 최대 크기로 사용한다.
    static let orbMaximumRadius: Float = 0.02
    // 실기에서 어두운 장면을 보며 맞출 발광 강도.
    static let orbEmissiveIntensity: Float = 2.0
    static let orbSmoothingTime: TimeInterval = 0.10
    static let trackingLossGrace: Duration = .milliseconds(150)
    // 발화 판정. 아래 값은 모두 실기에서 Debug 패널을 보며 맞출 초기값이다.
    // 프로토타입(VisionAudioWindowLab)은 고정 기준 0.02를 썼지만, 전시장에서는 다른 사람의
    // 말소리가 계속 들어와 무음이 오지 않을 수 있어 주변 소리와 착용자 목소리에 맞춰 움직인다.
    // 아주 조용한 곳에서도 이 값보다 작은 소리는 말소리로 보지 않는다.
    static let speechMinimumRMS: Float = 0.008
    // 주변 소리보다 이 배수 이상 커야 말소리로 본다(3배는 약 +10 dB).
    static let speechAboveNoiseRatio: Float = 3
    // 발화가 확인된 뒤에는 착용자 목소리 크기의 이 비율보다 작은 소리를 무음으로 센다.
    // 옆 사람 목소리 때문에 끝나지 않으면 올리고, 작게 말할 때 끊기면 내린다.
    // 실기 측정(2026-12-03): 조용할 때 0.002~0.004, 착용자 0.05~0.3, 주변 사람 0.02~0.04.
    static let ownVoiceRatio: Float = 0.5
    // 착용자 목소리 크기는 세션 중 가장 컸던 값의 이 비율 아래로 내려가지 않는다.
    static let ownVoiceFloorRatio: Float = 0.5
    // 발화 전에는 이 시간 안에 이어진 측정만 발화 횟수로 센다. 단위는 초.
    static let speechReportsWindow: TimeInterval = 1
    // 주변 소리가 커질 때 기준이 따라 올라가는 데 걸리는 시간. 단위는 초.
    static let noiseRiseTime: TimeInterval = 2
    // 기준 이상인 측정이 이만큼 쌓이면 발화가 있었다고 본다(15Hz 보고 기준 약 0.2초).
    static let speechReportsRequired = 3
    // 발화 뒤 이 시간만큼 연속으로 조용하면 듣기를 완료한다. 단위는 초.
    static let silenceDuration: TimeInterval = 2
    // 유효한 측정 사이가 이보다 벌어지면 입력이 끊긴 것으로 보고 무음 시간에 더하지 않는다.
    static let measurementMaximumGap: TimeInterval = 0.5
}
