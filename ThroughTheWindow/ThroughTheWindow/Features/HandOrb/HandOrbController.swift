import Foundation
import Observation

@MainActor
@Observable
final class HandOrbController {
    private let tracking = HandTrackingService()
    private var detector = HandsTogetherDetector()
    private(set) var status: HandTrackingService.Status?
    private(set) var reading = HandsTogetherDetector.Reading()
    @ObservationIgnored private var orbMidpoint: SIMD3<Float>?
    @ObservationIgnored private var trackingLossTask: Task<Void, Never>?
    private var lastDebugUpdate: TimeInterval = -.infinity

    #if DEBUG
    private(set) var leftDiagnostic = "대기 중"
    private(set) var rightDiagnostic = "대기 중"
    private(set) var leftScoreAvailable = false
    private(set) var rightScoreAvailable = false

    private struct TrackingSummary {
        var startedAt: TimeInterval?
        var leftMissing = 0
        var rightMissing = 0
        var bothMissing = 0
        var belowStart = 0
        var meetsStart = 0
    }

    @ObservationIgnored private var lossStartedAt: TimeInterval?
    @ObservationIgnored private var lastMissingHands: String?

    private func logTrackingLoss(leftMissing: Bool, rightMissing: Bool, now: TimeInterval) {
        let missing = leftMissing ? (rightMissing ? "양손" : "왼손") : "오른손"
        let start = lossStartedAt ?? now
        lossStartedAt = start
        guard lastMissingHands != missing else { return }
        lastMissingHands = missing
        print("[HandOrb] 추적 유예 +\(Int((now - start) * 1000))ms · \(missing) 누락")
    }

    private func finishTrackingLoss(_ reason: String, now: TimeInterval) {
        guard let start = lossStartedAt else { return }
        print("[HandOrb] 추적 유예 \(reason) · \(Int((now - start) * 1000))ms · 마지막 누락: \(lastMissingHands ?? "없음")")
        lossStartedAt = nil
        lastMissingHands = nil
    }

    @ObservationIgnored private var trackingSummary = TrackingSummary()

    private func summarizeTracking(left: Float?, right: Float?, now: TimeInterval) {
        if trackingSummary.startedAt == nil { trackingSummary.startedAt = now }

        switch (left, right) {
        case (nil, nil): trackingSummary.bothMissing += 1
        case (nil, _): trackingSummary.leftMissing += 1
        case (_, nil): trackingSummary.rightMissing += 1
        case let (left?, right?):
            if min(left, right) >= HandOrbSettings.enterUpScore {
                trackingSummary.meetsStart += 1
            } else {
                trackingSummary.belowStart += 1
            }
        }

        guard let start = trackingSummary.startedAt, now - start >= 2 else { return }
        let summary = trackingSummary
        print("[HandOrb] 2초 검사 횟수 · 기준 충족 \(summary.meetsStart), 방향 부족 \(summary.belowStart), 왼손만 누락 \(summary.leftMissing), 오른손만 누락 \(summary.rightMissing), 양손 누락 \(summary.bothMissing)")
        trackingSummary = TrackingSummary()
    }
    #endif

    #if targetEnvironment(simulator) && DEBUG
    var simulatedHold = false
    #endif

    var isHeld: Bool {
        #if targetEnvironment(simulator) && DEBUG
        simulatedHold
        #else
        reading.isHeld
        #endif
    }

    var orbPosition: SIMD3<Float>? {
        guard isHeld else { return nil }
        #if targetEnvironment(simulator) && DEBUG
        return [0, 1.05, -0.8]
        #else
        // 두 손바닥의 중점보다 15cm 위에 흰 구를 띄운다.
        return orbMidpoint.map { $0 + SIMD3<Float>(0, 0.15, 0) }
        #endif
    }

    func run() async {
        #if targetEnvironment(simulator)
        status = .unavailable
        #else
        await tracking.run(onStatus: { status in
            self.status = status
            #if DEBUG
            print("[HandOrb] 추적 상태: \(status)")
            #endif
            if status != .tracking {
                self.cancelTrackingLoss()
                self.detector = HandsTogetherDetector()
                self.reading = .init()
                self.orbMidpoint = nil
            }
        }, onHands: { left, right, leftPresence, rightPresence in
            let now = ProcessInfo.processInfo.systemUptime
            #if DEBUG
            self.summarizeTracking(left: left?.upScore, right: right?.upScore, now: now)
            #endif
            let temporarilyMissing = left == nil || right == nil
            let weakestKnownScore = min(left?.upScore ?? 1, right?.upScore ?? 1)
            if self.reading.isHeld, temporarilyMissing, weakestKnownScore >= HandOrbSettings.exitUpScore,
               leftPresence != .removed, rightPresence != .removed {
                if leftPresence == .tracked, rightPresence == .tracked {
                    // 손은 그대로 있고 방향만 비면 마지막 구 위치를 유지한다.
                    #if DEBUG
                    self.finishTrackingLoss("양손 추적 복구", now: now)
                    #endif
                    self.cancelTrackingLoss()
                    return
                }

                // 잠깐 가려진 관절은 마지막 위치를 유지하고, 새 프레임이 없어도 시간이 지나면 끈다.
                #if DEBUG
                self.logTrackingLoss(leftMissing: left == nil, rightMissing: right == nil, now: now)
                #endif
                self.beginTrackingLoss()
                return
            }

            #if DEBUG
            let lossEndReason: String
            if leftPresence == .removed || rightPresence == .removed {
                lossEndReason = "손 제거"
            } else {
                lossEndReason = weakestKnownScore < HandOrbSettings.exitUpScore ? "방향 기준 이탈" : "양손 복구"
            }
            self.finishTrackingLoss(lossEndReason, now: now)
            #endif
            self.cancelTrackingLoss()
            let next = self.detector.update(left: left, right: right, now: now)
            // 구의 목표 위치는 디버그 숫자의 갱신 간격과 무관하게 받는다.
            self.orbMidpoint = next.midpoint
            let trackingChanged = (next.leftUp == nil) != (self.reading.leftUp == nil) ||
                (next.rightUp == nil) != (self.reading.rightUp == nil)
            let poseChanged = next.isHeld != self.reading.isHeld
            #if DEBUG
            if trackingChanged || poseChanged {
                print("[HandOrb] 왼손: \(next.leftUp as Any), 오른손: \(next.rightUp as Any), 자세: \(next.isHeld)")
            }
            #endif
            // 추적 주기로 판정하되 디버그 숫자만 초당 10회로 제한한다.
            if poseChanged || trackingChanged || now - self.lastDebugUpdate >= 0.1 {
                self.reading = next
                self.lastDebugUpdate = now
            }
        }, onDiagnostic: { isLeft, source, hasScore in
            #if DEBUG
            if isLeft {
                self.leftDiagnostic = source
                self.leftScoreAvailable = hasScore
            } else {
                self.rightDiagnostic = source
                self.rightScoreAvailable = hasScore
            }
            #endif
        })
        #endif
    }

    private func beginTrackingLoss() {
        guard trackingLossTask == nil else { return }
        trackingLossTask = Task { [weak self] in
            try? await Task.sleep(for: HandOrbSettings.trackingLossGrace)
            guard !Task.isCancelled, let self else { return }
            self.trackingLossTask = nil
            self.detector = HandsTogetherDetector()
            self.reading = .init()
            self.orbMidpoint = nil
            self.lastDebugUpdate = -.infinity
            #if DEBUG
            self.finishTrackingLoss("만료", now: ProcessInfo.processInfo.systemUptime)
            #endif
        }
    }

    private func cancelTrackingLoss() {
        #if DEBUG
        finishTrackingLoss("취소", now: ProcessInfo.processInfo.systemUptime)
        #endif
        trackingLossTask?.cancel()
        trackingLossTask = nil
    }

    func stop() {
        cancelTrackingLoss()
        tracking.stop()
        detector = HandsTogetherDetector()
        reading = .init()
        orbMidpoint = nil
        status = nil
        #if DEBUG
        trackingSummary = TrackingSummary()
        leftDiagnostic = "대기 중"
        rightDiagnostic = "대기 중"
        leftScoreAvailable = false
        rightScoreAvailable = false
        #endif
        lastDebugUpdate = -.infinity
        #if targetEnvironment(simulator) && DEBUG
        simulatedHold = false
        #endif
    }
}
