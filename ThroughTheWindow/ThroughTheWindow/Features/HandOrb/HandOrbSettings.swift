import Foundation

enum HandOrbSettings {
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
    #if DEBUG
    static let debugOrbSmoothingTime: TimeInterval = 0.10
    #endif
    static let trackingLossGrace: Duration = .milliseconds(150)
}
