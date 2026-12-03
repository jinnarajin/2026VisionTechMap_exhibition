import ARKit
import QuartzCore
import SwiftUI

/// 현실의 손이 장면과 어울리도록 현실 영상에 곱할 색.
///
/// mixed 몰입에서는 손이 카메라 영상 그대로 보여서 어두운 장면 안에서 손만 밝게 뜬다.
/// 장면이 "검은 방"에서 "우주"로 넘어가는 진행도에 맞춰 곱하는 색을 바꾼다.
/// 색을 곱하는 방식이라 어둡게 하거나 색을 입힐 수만 있고, 더 밝게는 못 한다.
nonisolated enum HandTint {
    struct RGB: Equatable {
        var red: Double
        var green: Double
        var blue: Double
    }

    // 아래 값은 실기에서 손을 보며 맞출 초기값이다. 1이면 원래 밝기, 0이면 검정.
    // 커튼이 닫힌 검은 방. 손이 거의 실루엣으로만 보이게 한다.
    static let darkRoom = RGB(red: 0.10, green: 0.11, blue: 0.16)
    // 커튼이 열린 뒤. 창 너머 우주와 달빛의 차갑고 푸른 빛을 받는 느낌으로 한다.
    static let space = RGB(red: 0.42, green: 0.50, blue: 0.78)
    // 커튼을 여는 동작 없이 전환만 재생할 때 걸리는 시간. 단위는 초.
    static let transitionDuration: TimeInterval = 3

    // 방은 원점이 한가운데인 3m × 3m다(ImmersiveView의 방 크기와 같아야 한다).
    static let roomHalfSize = 1.5
    // 바닥이 끝나는 곳(방의 가장자리)에 머리가 닿으면 완전히 우주 색이 된다.
    // 통창이 있는 앞쪽(-Z)으로는 가장자리 이만큼 앞에서부터 서서히 바뀐다. 단위는 미터.
    // 길수록 전환이 완만하다. 1.5면 방 한가운데에서 창 쪽으로 발을 떼는 순간부터 바뀐다.
    static let windowApproach = 1.5
    // 옆과 뒤는 벽으로 막혀 있어, 가장자리 바로 앞의 짧은 구간에서만 바뀐다. 단위는 미터.
    static let wallApproach = 0.3

    // 손은 머리보다 앞에 있다. 방으로 돌아올 때는 손이 먼저 방에 들어오므로,
    // 방 쪽을 보고 있으면 머리보다 이만큼 앞선 지점을 기준으로 삼는다. 단위는 미터.
    static let returnLead = 0.4

    /// 머리 위치(방 좌표, 미터)로 진행도를 정한다. 방 안쪽은 0, 바닥 가장자리부터 밖은 1.
    /// facingRoom은 시선이 방 안쪽(+Z)을 향한 정도(0~1)다. 나갈 때는 0이라 영향이 없다.
    static func progress(headX x: Double, headZ: Double, facingRoom: Double = 0) -> Double {
        guard x.isFinite, headZ.isFinite else { return 0 }
        let facing = facingRoom.isFinite ? min(max(facingRoom, 0), 1) : 0
        let z = headZ + returnLead * facing
        func ramp(_ value: Double, from start: Double, to end: Double) -> Double {
            min(max((value - start) / (end - start), 0), 1)
        }
        // 바닥 가장자리를 기준으로 얼마나 나갔는지. 방 안이면 음수, 가장자리에서 0.
        let throughWindow = ramp(-z - roomHalfSize, from: -windowApproach, to: 0)
        let pastOtherWalls = ramp(max(abs(x), z) - roomHalfSize, from: -wallApproach, to: 0)
        return max(throughWindow, pastOtherWalls)
    }

    /// 진행도(0 = 검은 방, 1 = 우주)에 해당하는 색. 범위를 벗어난 값은 잘라 쓴다.
    static func color(progress: Double) -> RGB {
        let t = progress.isFinite ? min(max(progress, 0), 1) : 0
        if t == 0 { return darkRoom }
        if t == 1 { return space }
        // 밝기는 몇 배가 됐는지로 느껴진다. 값을 일정하게 더하면 어두운 쪽에서 확 밝아져 보이므로,
        // 일정한 배율로 곱해 가며 섞어서 걷는 내내 같은 속도로 변하는 것처럼 보이게 한다.
        func mix(_ from: Double, _ to: Double) -> Double { from * pow(to / from, t) }
        return RGB(red: mix(darkRoom.red, space.red),
                   green: mix(darkRoom.green, space.green),
                   blue: mix(darkRoom.blue, space.blue))
    }
}

/// 몰입 공간의 현실 영상(손 포함)에 진행도에 맞는 색을 곱한다.
/// 진행도가 자주 바뀌어도 장면 전체가 아니라 이 수식어만 다시 계산된다.
struct HandTintModifier: ViewModifier {
    @Environment(AppModel.self) private var appModel

    func body(content: Content) -> some View {
        let rgb = HandTint.color(progress: appModel.spaceReveal)
        content
            .preferredSurroundingsEffect(
                .colorMultiply(Color(red: rgb.red, green: rgb.green, blue: rgb.blue))
            )
            .task { await followHead() }
    }

    /// 몰입 공간이 열려 있는 동안 머리 위치를 읽어 진행도를 맞춘다.
    /// 방에서 통창을 지나 밖으로 걸어 나가면 손 색감이 우주 쪽으로 넘어간다.
    private func followHead() async {
        guard WorldTrackingProvider.isSupported else { return }
        let session = ARKitSession()
        let world = WorldTrackingProvider()
        do {
            // 머리 위치는 권한 없이 읽을 수 있다.
            try await session.run([world])
        } catch {
            return
        }
        defer { session.stop() }
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(33))
            guard appModel.revealFollowsHead, world.state == .running,
                  let anchor = world.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()),
                  anchor.isTracked else { continue }
            let transform = anchor.originFromAnchorTransform
            let position = transform.columns.3
            // 기기는 -Z를 바라본다. 시선이 방 안쪽(+Z)을 향한 정도를 구한다.
            let facingRoom = Double(-transform.columns.2.z)
            let progress = HandTint.progress(headX: Double(position.x), headZ: Double(position.z),
                                             facingRoom: facingRoom)
            // 눈에 띄지 않는 변화로 화면을 다시 계산하지 않는다.
            if abs(progress - appModel.spaceReveal) > 0.002 || (progress == 0) != (appModel.spaceReveal == 0)
                || (progress == 1) != (appModel.spaceReveal == 1) {
                appModel.spaceReveal = progress
            }
        }
    }
}
