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
            #else
            Text(statusText)
            Text("왼손 \(number(controller.leftScoreAvailable ? controller.reading.leftUp : nil)) · \(controller.leftDiagnostic)")
            Text("오른손 \(number(controller.rightScoreAvailable ? controller.reading.rightUp : nil)) · \(controller.rightDiagnostic)")
            Text("손 사이 거리 \(number(controller.reading.distance)) m")
            #endif
        }
        .font(.callout.monospacedDigit())
        .padding(16)
        .frame(width: 310, alignment: .leading)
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
