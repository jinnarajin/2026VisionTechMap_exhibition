#if DEBUG
import SwiftUI

struct HandOrbDebugView: View {
    @Bindable var controller: HandOrbController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(controller.isHeld ? "자세 유지 중" : "자세 대기 중")
                .foregroundStyle(controller.isHeld ? Color.green : Color.white)
            #if targetEnvironment(simulator)
            Toggle("자세 유지 중 흉내", isOn: $controller.simulatedHold)
            Toggle("손 벌리기 흉내", isOn: $controller.simulatedHandsApart)
            Toggle("방 안 들어가기 흉내", isOn: $controller.simulatedInsideRoom)
            #else
            Text(statusText)
            Text("왼손 \(number(controller.leftScoreAvailable ? controller.reading.leftUp : nil)) · \(controller.leftDiagnostic)")
            Text("오른손 \(number(controller.rightScoreAvailable ? controller.reading.rightUp : nil)) · \(controller.rightDiagnostic)")
            Text("손 사이 거리 \(number(controller.reading.distance)) m")
            #endif
            Divider()
            // 발화와 발화 뒤 무음이 어떻게 판정되는지 보여 준다.
            Text(controller.listeningState)
                .foregroundStyle(controller.listeningCompleted ? Color.yellow : Color.white)
            Text(controller.listeningDetail)
                .foregroundStyle(.secondary)
            // 기준은 주변 소리와 내 목소리 크기에 맞춰 움직인다.
            Text(controller.listeningLevels)
                .foregroundStyle(.secondary)
            // 최근 1초 동안 마이크 버퍼가 들어왔는지, 울림이 실제로 나갔는지 보여 준다.
            Text(controller.audioDiagnostic)
                .foregroundStyle(.secondary)
        }
        .font(.callout.monospacedDigit())
        .padding(16)
        .frame(width: 420, alignment: .leading)
        .glassBackgroundEffect()
    }

    private var statusText: String {
        switch controller.status {
        case .tracking: "손 추적 중 · —는 미추적"
        case .denied: "손 추적 권한이 거부됨"
        case .unavailable: "손 추적 사용 불가"
        case .failed: "손 추적 시작 실패"
        case nil: "손 추적 준비 중"
        }
    }

    private func number(_ value: Float?) -> String {
        value?.formatted(.number.precision(.fractionLength(2))) ?? "—"
    }
}
#endif
