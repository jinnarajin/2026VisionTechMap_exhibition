import Foundation
import simd
import Observation
import simd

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
    @ObservationIgnored private var listening = HandOrbListening()
    @ObservationIgnored private var lastMeasurementCount = 0
    /// 듣기 시작·취소·완료를 받는 연결 지점. 정식 듣기(#39)가 여기에 붙는다.
    @ObservationIgnored var onListeningEvent: ((HandOrbListening.Event) -> Void)?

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
    var simulatedHandsApart = false
    var simulatedInsideRoom = false
    #endif

    /// 머리가 통창에서 충분히 떨어져 방 안쪽에 있는지. 별을 단 뒤 현실로 돌아오는 신호다 (#47).
    var isInsideRoom: Bool {
        #if targetEnvironment(simulator) && DEBUG
        simulatedInsideRoom
        #else
        guard let head = tracking.headPosition() else { return false }
        return head.z > HandOrbSettings.windowPlaneZ + HandOrbSettings.roomEnterDistance
        #endif
    }

    #if DEBUG
    // 패널에 보여 줄 듣기 상태. 초당 10회까지만 갱신한다.
    private(set) var listeningState = "듣기 대기"
    private(set) var listeningDetail = ""
    private(set) var listeningLevels = ""
    private(set) var audioDiagnostic = ""
    private(set) var listeningCompleted = false
    @ObservationIgnored private var lastListeningDebugUpdate: TimeInterval = -.infinity
    @ObservationIgnored private var lastListeningLog: TimeInterval = -.infinity
    // 1초 동안 들어온 측정의 최대·최소. 실기에서 기준값을 맞출 때 콘솔로 읽는다.
    @ObservationIgnored private var logPeak: Float = 0
    @ObservationIgnored private var logLow: Float = .infinity

    private func logListeningLevels(input: HandOrbInputStatus, now: TimeInterval) {
        guard listening.isListening else {
            lastListeningLog = -.infinity
            return
        }
        if lastListeningLog == -.infinity { lastListeningLog = now }
        guard now - lastListeningLog >= 1 else { return }
        lastListeningLog = now
        func text(_ value: Float?) -> String { value.map { String(format: "%.4f", $0) } ?? "—" }
        let phase = listening.phase == .heardSpeech ? "발화 후" : "발화 전"
        print("[HandOrb] 값 · \(phase) · 최대 \(text(logPeak)) 최소 \(text(logLow.isFinite ? logLow : nil)) · 기준 \(text(listening.threshold)) · 주변 \(text(listening.noiseFloor)) · 내 목소리 \(text(listening.voiceLevel)) · 무음 \(String(format: "%.1f", listening.silence))s · 입력 \(input)")
        logPeak = 0
        logLow = .infinity
    }

    private func updateListeningDebug(input: HandOrbInputStatus, audio: String, now: TimeInterval, force: Bool) {
        guard force || now - lastListeningDebugUpdate >= 0.1 else { return }
        lastListeningDebugUpdate = now
        let inputProblem: String? = switch input {
        case .denied: "마이크 권한 거부"
        case .failed: "마이크 시작 실패"
        case .noInput: "마이크 입력 없음"
        case .starting, .stopped: "마이크 준비 중"
        case .receiving: nil
        }
        let state: String
        switch listening.phase {
        case .idle:
            state = "듣기 대기"
        case .waitingForSpeech:
            state = inputProblem ?? "첫 발화 대기"
        case .heardSpeech:
            if let inputProblem {
                state = "\(inputProblem) · 무음 계산 멈춤"
            } else if listening.silence == 0 {
                state = "발화 중"
            } else {
                let seconds = listening.silence.formatted(.number.precision(.fractionLength(1)))
                state = "무음 \(seconds) / \(HandOrbSettings.silenceDuration.formatted(.number.precision(.fractionLength(1))))초"
            }
        case .completed:
            state = "완료 · 구 유지 · 손을 풀었다 모으면 다시 시작"
        }
        func text(_ value: Float?) -> String {
            value?.formatted(.number.precision(.fractionLength(3))) ?? "—"
        }
        let reports = min(listening.voicedReports, HandOrbSettings.speechReportsRequired)
        let detail = "RMS \(text(listening.lastRMS)) / 기준 \(text(listening.threshold)) · 발화 \(reports)/\(HandOrbSettings.speechReportsRequired)"
        let levels = "주변 \(text(listening.noiseFloor)) · 내 목소리 \(text(listening.voiceLevel))"
        if listeningLevels != levels { listeningLevels = levels }
        if audioDiagnostic != audio { audioDiagnostic = audio }
        // 값이 그대로면 화면을 다시 그리지 않는다.
        if listeningState != state { listeningState = state }
        if listeningDetail != detail { listeningDetail = detail }
        let completed = listening.phase == .completed
        if listeningCompleted != completed { listeningCompleted = completed }
    }
    #endif

    /// 렌더링 프레임마다 호출한다. 자세 신호와 새 측정값을 듣기 상태에 전달한다.
    func advanceListening(with source: any HandOrbLevelSource, now: TimeInterval) {
        // 완성된 별은 손 모양이 변해도 출발할 때까지 새 듣기를 시작하지 않는다.
        var event = starReady ? nil : listening.setPose(held: isHeld)
        if event == .started {
            // 이전 세션의 마지막 측정을 새 세션의 입력으로 쓰지 않는다.
            lastMeasurementCount = source.measurement.count
            starReady = false
        }
        // 듣기가 완료되면(말한 뒤 2초 무음) 별이 완성된 것으로 본다. 그 뒤 손바닥 자세가 풀려도 유지한다.
        if listening.phase == .completed, !starReady {
            starReady = true
            #if DEBUG
            print("[Star] 완성 · 손 간격 \(String(format: "%.2f", handGap ?? 0)) m · 이제 \(HandOrbSettings.launchHandGap) m 넘게 벌리면 출발")
            #endif
        }
        #if DEBUG
        if starReady, now - lastStarLog >= 0.5 {
            lastStarLog = now
            print("[Star] 완성 대기 · 손 간격 \(String(format: "%.2f", handGap ?? 0)) / \(HandOrbSettings.launchHandGap) m")
        }
        #endif
        if listening.isListening {
            let measurement = source.measurement
            if measurement.count != lastMeasurementCount {
                lastMeasurementCount = measurement.count
                event = listening.observe(rms: measurement.rms, now: now) ?? event
                #if DEBUG
                logPeak = max(logPeak, measurement.rms)
                logLow = min(logLow, measurement.rms)
                #endif
            }
        }
        // 발화 완료를 받은 프레임에서 바로 보관한다. 다음 프레임에 손 모양이
        // 풀리면서 듣기 상태가 초기화되어도 완성된 별은 잃지 않는다.
        if event == .completed { starReady = true }
        if let event {
            #if DEBUG
            let name = switch event {
            case .started: "시작 · 첫 발화 대기"
            case .cancelled: "취소 · 자세 풀림"
            case .completed: "완료 · 발화 뒤 무음 \(HandOrbSettings.silenceDuration)초"
            }
            print("[HandOrb] 듣기 \(name) · \(String(format: "%.2f", now))s · 기준 \(listening.threshold) · 주변 \(listening.noiseFloor ?? 0) · 내 목소리 \(listening.voiceLevel ?? 0)")
            #endif
            onListeningEvent?(event)
        }
        #if DEBUG
        updateListeningDebug(input: source.inputStatus, audio: source.audioDiagnostic, now: now, force: event != nil)
        logListeningLevels(input: source.inputStatus, now: now)
        #endif
    }

    var isHeld: Bool {
        #if targetEnvironment(simulator) && DEBUG
        simulatedHold
        #else
        reading.isHeld
        #endif
    }

    /// 방 좌표의 한 점을 머리 기준 좌표로 바꾼다. 머리 위치를 모르면 nil.
    func positionFromHead(_ point: SIMD3<Float>) -> SIMD3<Float>? {
        guard let head = tracking.headTransform() else { return nil }
        let local = simd_inverse(head) * SIMD4<Float>(point, 1)
        return SIMD3(local.x, local.y, local.z)
    }

    /// 지금 목소리를 듣고 있는지. 완료된 뒤에는 자세를 유지해도 false다.
    var isListening: Bool { listening.isListening }

    var orbPosition: SIMD3<Float>? {
        // 구는 자세가 유지되는 동안 계속 보인다. 듣기가 완료돼도 사라지지 않는다.
        guard isHeld else { return nil }
        #if targetEnvironment(simulator) && DEBUG
        return [0, 1.05, -0.8]
        #else
        // 두 손바닥의 중점보다 15cm 위에 흰 구를 띄운다.
        return orbMidpoint.map { $0 + SIMD3<Float>(0, 0.15, 0) }
        #endif
    }

    // 별이 완성됐는지(듣기 완료)와 마지막으로 잰 두 손 사이 거리.
    @ObservationIgnored private var starReady = false
    @ObservationIgnored private var handGap: Float?
    #if DEBUG
    @ObservationIgnored private var lastStarLog: TimeInterval = -.infinity
    #endif

    /// 별이 완성된 뒤(듣기 완료) 두 손 사이가 launchHandGap보다 벌어지면 true.
    /// 손을 벌리다 손바닥 자세가 풀려도 판정한다. 이때 구가 손을 떠나 앞으로 날아가 고정된다 (#47).
    var releasesStar: Bool {
        #if targetEnvironment(simulator) && DEBUG
        return isHeld && simulatedHandsApart
        #else
        return starReady && (handGap.map { $0 > HandOrbSettings.launchHandGap } ?? false)
        #endif
    }

    /// 듣기가 완료돼 별이 완성됐는지. 완성된 구는 손바닥 자세가 풀려도 손을 벌릴 때까지 그 자리에 남는다.
    var isStarReady: Bool {
        #if targetEnvironment(simulator) && DEBUG
        return false
        #else
        return starReady
        #endif
    }

    /// 별을 달았으면 호출한다. 다음 별은 손을 다시 모아 말하고 2초 조용해야 완성된다.
    func consumeStar() {
        starReady = false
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
                self.handGap = nil
            }
        }, onHands: { left, right, leftPresence, rightPresence, leftWrist, rightWrist in
            let now = ProcessInfo.processInfo.systemUptime
            // 손바닥 자세와 상관없이 두 손 사이 거리를 기록한다. 손을 벌리면 자세가 풀리기 쉬워서.
            // 방향에 필요한 관절이 가려져도 추적 중인 두 손의 위치로 간격을 잰다.
            // 손 추적 자체를 잃으면 이전 간격을 재사용하지 않는다.
            if let leftWrist, let rightWrist {
                self.handGap = simd_distance(leftWrist, rightWrist)
            } else {
                self.handGap = nil
            }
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
        handGap = nil
        starReady = false
        status = nil
        listening = HandOrbListening()
        #if DEBUG
        trackingSummary = TrackingSummary()
        leftDiagnostic = "대기 중"
        rightDiagnostic = "대기 중"
        leftScoreAvailable = false
        rightScoreAvailable = false
        #endif
        lastDebugUpdate = -.infinity
        #if DEBUG
        listeningState = "듣기 대기"
        listeningDetail = ""
        listeningLevels = ""
        audioDiagnostic = ""
        listeningCompleted = false
        lastListeningDebugUpdate = -.infinity
        #endif
        #if targetEnvironment(simulator) && DEBUG
        simulatedHold = false
        simulatedHandsApart = false
        simulatedInsideRoom = false
        #endif
    }
}
