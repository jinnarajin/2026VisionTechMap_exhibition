import Foundation
import simd

struct HandsTogetherDetector {
    struct Palm {
        let center: SIMD3<Float>
        let normal: SIMD3<Float>
        var upScore: Float { normal.y }

        init(center: SIMD3<Float>, normal: SIMD3<Float>) {
            self.center = center
            self.normal = normal
        }

        init?(wrist: SIMD3<Float>, index: SIMD3<Float>, little: SIMD3<Float>, isLeft: Bool, center: SIMD3<Float>? = nil) {
            // 세 점으로 손바닥 면을 잡는다. 거울상인 왼손은 외적 순서를 반대로 한다.
            let normal = simd_cross(index - wrist, little - wrist) * (isLeft ? -1 : 1)
            let length = simd_length(normal)
            guard length.isFinite, length > 0.000001 else { return nil }
            // 단위 법선의 Y 성분은 월드 위쪽과의 내적이다. 아래를 향하면 음수다.
            self.normal = normal / length
            self.center = center ?? (wrist + index + little) / 3
        }
    }

    struct Reading {
        var leftUp: Float?
        var rightUp: Float?
        var distance: Float?
        var isHeld = false
        #if DEBUG
        var debugMidpoint: SIMD3<Float>?
        #endif
    }

    private var candidateSince: TimeInterval?
    private var candidatePausedAt: TimeInterval?
    private var isHeld = false

    mutating func update(left: Palm?, right: Palm?, now: TimeInterval) -> Reading {
        var reading = Reading(leftUp: left?.upScore, rightUp: right?.upScore)
        let upScore = isHeld ? HandOrbSettings.exitUpScore : HandOrbSettings.enterUpScore
        guard let left, let right else {
            let weakestKnownScore = min(left?.upScore ?? 1, right?.upScore ?? 1)
            if !isHeld, candidateSince != nil, weakestKnownScore >= upScore {
                // 시작 직전 관절이 잠깐 가려지면 타이머를 멈춘다.
                let pausedAt = candidatePausedAt ?? now
                if now - pausedAt <= HandOrbSettings.candidateTrackingGap {
                    candidatePausedAt = pausedAt
                    return reading
                }
            }

            candidateSince = nil
            candidatePausedAt = nil
            isHeld = false
            return reading
        }

        if let pausedAt = candidatePausedAt {
            let gap = now - pausedAt
            // 가려진 시간은 자세 유지 시간에 포함하지 않는다.
            candidateSince = gap <= HandOrbSettings.candidateTrackingGap
                ? candidateSince.map { $0 + gap }
                : nil
            candidatePausedAt = nil
        }

        let distance = simd_distance(left.center, right.center)
        // 손 사이 거리는 디버그에 표시하고 자세 조건에는 사용하지 않는다.
        if min(left.upScore, right.upScore) >= upScore {
            let start = candidateSince ?? now
            candidateSince = start
            isHeld = isHeld || now - start >= HandOrbSettings.holdDuration
        } else {
            candidateSince = nil
            isHeld = false
        }
        reading.distance = distance
        #if DEBUG
        if isHeld { reading.debugMidpoint = (left.center + right.center) / 2 }
        #endif
        reading.isHeld = isHeld
        return reading
    }
}
