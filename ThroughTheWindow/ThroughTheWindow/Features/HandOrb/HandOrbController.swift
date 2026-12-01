import Foundation
import Observation

@MainActor
@Observable
final class HandOrbController {
    private let tracking = HandTrackingService()
    private var detector = HandsTogetherDetector()
    private(set) var status: HandTrackingService.Status?
    private(set) var reading = HandsTogetherDetector.Reading()
    @ObservationIgnored private var trackingLossTask: Task<Void, Never>?
    private var lastDebugUpdate: TimeInterval = -.infinity


    var isHeld: Bool { reading.isHeld }


    func run() async {
        #if targetEnvironment(simulator)
        status = .unavailable
        #else
        await tracking.run(onStatus: { status in
            self.status = status
            if status != .tracking {
                self.cancelTrackingLoss()
                self.detector = HandsTogetherDetector()
                self.reading = .init()
            }
        }, onHands: { left, right in
            let now = ProcessInfo.processInfo.systemUptime
            let temporarilyMissing = left == nil || right == nil
            let weakestKnownScore = min(left?.upScore ?? 1, right?.upScore ?? 1)
            if self.reading.isHeld, temporarilyMissing, weakestKnownScore >= HandOrbSettings.exitUpScore {
                // 잠깐 가려진 관절은 마지막 위치를 유지하고, 새 프레임이 없어도 시간이 지나면 끈다.
                self.beginTrackingLoss()
                return
            }

            self.cancelTrackingLoss()
            let next = self.detector.update(left: left, right: right, now: now)
            let trackingChanged = (next.leftUp == nil) != (self.reading.leftUp == nil) ||
                (next.rightUp == nil) != (self.reading.rightUp == nil)
            let poseChanged = next.isHeld != self.reading.isHeld
            // 추적 주기로 판정하되 디버그 숫자만 초당 10회로 제한한다.
            if poseChanged || trackingChanged || now - self.lastDebugUpdate >= 0.1 {
                self.reading = next
                self.lastDebugUpdate = now
            }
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
            self.lastDebugUpdate = -.infinity
        }
    }

    private func cancelTrackingLoss() {
        trackingLossTask?.cancel()
        trackingLossTask = nil
    }

    func stop() {
        cancelTrackingLoss()
        tracking.stop()
        detector = HandsTogetherDetector()
        reading = .init()
        status = nil
        lastDebugUpdate = -.infinity
    }
}
