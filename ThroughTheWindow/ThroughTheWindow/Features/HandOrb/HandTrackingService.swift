import ARKit
import QuartzCore
import Foundation
import simd

@MainActor
final class HandTrackingService {
    enum HandPresence {
        case tracked, untracked, removed
    }

    enum Status {
        case tracking, denied, unavailable, failed
    }

    private enum MissingPalm: String {
        case hand = "손 전체 미추적"
        case skeleton = "손 관절 데이터 없음"
        case knuckles = "손가락 밑관절 누락"
        case wrist = "손목 및 대체점 누락"
        case geometry = "손바닥 면 계산 불가"
    }

    private struct WristReference {
        let localNormal: SIMD3<Float>
        let localCenter: SIMD3<Float>
        let time: TimeInterval
    }

    private var activeSession: ARKitSession?
    private var worldTracking: WorldTrackingProvider?

    /// 지금 머리(기기)의 위치와 방향. 울림이 들릴 방향을 구 위치에 맞추는 데 쓴다.
    func headTransform() -> simd_float4x4? {
        guard let worldTracking, worldTracking.state == .running,
              let anchor = worldTracking.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()),
              anchor.isTracked else { return nil }
        return anchor.originFromAnchorTransform
    }

    func run(
        onStatus: (Status) -> Void,
        onHands: (HandsTogetherDetector.Palm?, HandsTogetherDetector.Palm?, HandPresence, HandPresence, SIMD3<Float>?, SIMD3<Float>?) -> Void,
        onDiagnostic: (Bool, String, Bool) -> Void = { _, _, _ in }
    ) async {
        guard HandTrackingProvider.isSupported else {
            onStatus(.unavailable)
            return
        }

        let session = ARKitSession()
        let provider = HandTrackingProvider()
        let world = WorldTrackingProvider()
        activeSession = session
        worldTracking = world
        defer {
            // 이전 작업의 종료가 새 세션을 지우지 않도록 소유권을 확인한다.
            if activeSession === session { stop() }
        }

        let authorization = await session.requestAuthorization(for: [.handTracking])
        guard !Task.isCancelled, activeSession === session else { return }
        guard authorization[.handTracking] == .allowed else {
            onStatus(.denied)
            return
        }

        do {
            // 머리 위치는 권한 없이 읽을 수 있다. 지원하지 않으면 손 추적만 실행한다.
            let world = WorldTrackingProvider.isSupported ? WorldTrackingProvider() : nil
            worldTracking = world
            try await session.run([provider] + (world.map { [$0] } ?? []))
            guard !Task.isCancelled, activeSession === session else {
                session.stop()
                return
            }
            onStatus(.tracking)

            var left: HandsTogetherDetector.Palm?
            var right: HandsTogetherDetector.Palm?
            var leftPresence = HandPresence.untracked
            var rightPresence = HandPresence.untracked
            var leftWrist: SIMD3<Float>?
            var rightWrist: SIMD3<Float>?
            var wristReferences: [HandAnchor.Chirality: WristReference] = [:]
            var estimatedNormals: [HandAnchor.Chirality: (normal: SIMD3<Float>, time: TimeInterval)] = [:]
            #if DEBUG
            var previousSource: [HandAnchor.Chirality: String] = [:]
            #endif
            // 비동기 시퀀스를 MainActor에서 소비하므로 콜백도 같은 격리에서 실행된다.
            for await update in provider.anchorUpdates {
                guard !Task.isCancelled, activeSession === session else { return }
                let anchor = update.anchor
                let isLeft = anchor.chirality == .left
                let translation = anchor.originFromAnchorTransform.columns.3
                let wrist = SIMD3(translation.x, translation.y, translation.z)
                let tracked = update.event != .removed && anchor.isTracked
                let presence: HandPresence = update.event == .removed ? .removed : (tracked ? .tracked : .untracked)
                let otherWrist = isLeft ? rightWrist : leftWrist
                let handsNearby = otherWrist.map {
                    simd_distance(wrist, $0) <= HandOrbSettings.nearbyHandDistance
                } ?? false
                let chirality = anchor.chirality
                let (directPalm, missing, reliable, estimatedCount) = tracked
                    ? Self.palm(from: anchor, handsNearby: handsNearby)
                    : (nil, MissingPalm.hand, false, 0)
                let now = ProcessInfo.processInfo.systemUptime
                var palm = directPalm
                if estimatedCount == 2, let directPalm {
                    // 실측 밑관절이 하나도 없으면 연속 두 샘플의 방향을 확인한다.
                    let previous = estimatedNormals[chirality]
                    estimatedNormals[chirality] = (directPalm.normal, now)
                    if previous.map({
                        now - $0.time <= HandOrbSettings.estimatedPalmSampleGap &&
                            simd_dot($0.normal, directPalm.normal) >= HandOrbSettings.estimatedPalmNormalAgreement
                    }) != true {
                        palm = nil
                    }
                } else {
                    estimatedNormals[chirality] = nil
                }
                #if DEBUG
                let usesEstimatedKnuckles = estimatedCount > 0 && palm != nil
                #endif
                if !tracked { wristReferences[chirality] = nil }

                if let wristJoint = anchor.handSkeleton?.joint(.wrist),
                   tracked, wristJoint.isTracked, reliable || missing == .knuckles || (palm == nil && estimatedCount == 2) {
                    let transform = anchor.originFromAnchorTransform * wristJoint.anchorFromJointTransform
                    if reliable, let directPalm {
                        // 실제 밑관절로 구한 방향과 중심을 이 손의 손목 좌표에 저장한다.
                        let inverse = simd_inverse(transform)
                        let normal = inverse * SIMD4(directPalm.normal, 0)
                        let center = inverse * SIMD4(directPalm.center, 1)
                        wristReferences[chirality] = WristReference(
                            localNormal: SIMD3(normal.x, normal.y, normal.z),
                            localCenter: SIMD3(center.x, center.y, center.z),
                            time: now
                        )
                    } else if let reference = wristReferences[chirality],
                              now - reference.time <= HandOrbSettings.wristFallbackDuration {
                        // 손목의 현재 회전을 반영한다. 보정값으로 기준 시간은 연장하지 않는다.
                        let normal = transform * SIMD4(reference.localNormal, 0)
                        let center = transform * SIMD4(reference.localCenter, 1)
                        let direction = SIMD3(normal.x, normal.y, normal.z)
                        let length = simd_length(direction)
                        if length.isFinite, length > 0, center.x.isFinite, center.y.isFinite, center.z.isFinite {
                            palm = .init(center: SIMD3(center.x, center.y, center.z), normal: direction / length)
                        }
                    }
                }

                #if DEBUG
                let source: String
                if usesEstimatedKnuckles {
                    source = "추정 밑관절로 계산 (\(estimatedCount)점)"
                } else if palm != nil {
                    source = estimatedCount == 0 && directPalm != nil ? "실측 밑관절로 계산" : "손목 회전으로 보정"
                } else {
                    source = missing?.rawValue ?? "추정 밑관절 방향 확인 중"
                }
                if previousSource[chirality] != source {
                    let hand = isLeft ? "왼손" : "오른손"
                    print("[HandOrb] \(hand) 관절 상태: \(source)")
                    previousSource[chirality] = source
                    onDiagnostic(isLeft, source, palm != nil)
                }
                #endif
                if isLeft {
                    leftPresence = presence
                    leftWrist = tracked ? wrist : nil
                    left = palm
                } else {
                    rightPresence = presence
                    rightWrist = tracked ? wrist : nil
                    right = palm
                }
                onHands(left, right, leftPresence, rightPresence, leftWrist, rightWrist)
            }
            if !Task.isCancelled, activeSession === session { onStatus(.unavailable) }
        } catch {
            if !Task.isCancelled, activeSession === session { onStatus(.failed) }
        }
    }

    func stop() {
        activeSession?.stop()
        activeSession = nil
        worldTracking = nil
    }

    /// 지금 머리(기기)의 월드 위치. 방 안에 들어왔는지 잴 때 쓴다 (#47).
    func headPosition() -> SIMD3<Float>? {
        guard let column = headTransform()?.columns.3 else { return nil }
        return [column.x, column.y, column.z]
    }

    private static func palm(from anchor: HandAnchor, handsNearby: Bool) -> (HandsTogetherDetector.Palm?, MissingPalm?, Bool, Int) {
        guard let skeleton = anchor.handSkeleton else { return (nil, .skeleton, false, 0) }

        func position(_ name: HandSkeleton.JointName, allowEstimated: Bool = false) -> SIMD3<Float>? {
            let joint = skeleton.joint(name)
            guard joint.isTracked || allowEstimated else { return nil }
            // 손 기준 관절 위치를 양손이 공유하는 공간 기준 위치로 바꾼다.
            let translation = (anchor.originFromAnchorTransform * joint.anchorFromJointTransform).columns.3
            return SIMD3(translation.x, translation.y, translation.z)
        }

        let index = position(.indexFingerKnuckle)
        let middle = position(.middleFingerKnuckle)
        let ring = position(.ringFingerKnuckle)
        let little = position(.littleFingerKnuckle)
        let trackedIndexSide = index ?? middle
        let trackedLittleSide = little ?? ring
        let estimatedCount = (trackedIndexSide == nil ? 1 : 0) + (trackedLittleSide == nil ? 1 : 0)
        if estimatedCount == 2, !handsNearby || !skeleton.joint(.wrist).isTracked {
            return (nil, .knuckles, false, 0)
        }

        // 팔뚝은 손목을 보완한다. 손바닥 기준점이 잡히면 팔뚝 추적 유실로 판정을 버리지 않는다.
        let wrist = position(.wrist) ?? {
            guard let forearmWrist = position(.forearmWrist),
                  let forearmArm = position(.forearmArm),
                  simd_distance_squared(forearmWrist, forearmArm) > 0 else { return nil }
            return forearmWrist
        }()
        guard let wrist else { return (nil, .wrist, false, 0) }

        let isLeft = anchor.chirality == .left
        if let trackedIndexSide, let trackedLittleSide {
            let palm = HandsTogetherDetector.Palm(
                wrist: wrist, index: trackedIndexSide, little: trackedLittleSide, isLeft: isLeft
            )
            return (palm, palm == nil ? .geometry : nil, palm != nil, 0)
        }

        // 양쪽이 함께 잡히지 않아도 같은 쪽 밑관절 두 점이 잡히면 방향을 계산한다.
        // 검지에서 새끼손가락 쪽으로 향하는 순서를 유지해야 법선 부호가 바뀌지 않는다.
        let first = index ?? ring
        let second = middle ?? little
        if let first, let second,
           let centerIndex = trackedIndexSide ?? position(.indexFingerKnuckle, allowEstimated: true),
           let centerLittle = trackedLittleSide ?? position(.littleFingerKnuckle, allowEstimated: true) {
            let center = (wrist + centerIndex + centerLittle) / 3
            if let palm = HandsTogetherDetector.Palm(
                wrist: wrist, index: first, little: second, isLeft: isLeft, center: center
            ) {
                return (palm, nil, false, 0)
            }
        }

        // 가까운 두 손에서는 가려진 밑관절의 추정 좌표를 쓴다.
        guard let indexSide = trackedIndexSide ?? position(.indexFingerKnuckle, allowEstimated: handsNearby),
              let littleSide = trackedLittleSide ?? position(.littleFingerKnuckle, allowEstimated: handsNearby) else {
            return (nil, .knuckles, false, 0)
        }
        if estimatedCount == 2 {
            let width = simd_distance(indexSide, littleSide)
            let indexLength = simd_distance(wrist, indexSide)
            let littleLength = simd_distance(wrist, littleSide)
            guard HandOrbSettings.estimatedPalmWidth.contains(width),
                  HandOrbSettings.estimatedPalmLength.contains(indexLength),
                  HandOrbSettings.estimatedPalmLength.contains(littleLength),
                  simd_length(simd_cross(indexSide - wrist, littleSide - wrist)) >= HandOrbSettings.estimatedPalmMinimumSine * indexLength * littleLength else {
                return (nil, .geometry, false, estimatedCount)
            }
        }

        let palm = HandsTogetherDetector.Palm(
            wrist: wrist, index: indexSide, little: littleSide, isLeft: isLeft
        )
        return (palm, palm == nil ? .geometry : nil, false, estimatedCount)
    }
}
