import SwiftUI

struct ContentView: View {
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @Binding var activeScene: SpaceScene?
    @State private var isTransitioning = false
    @State private var statusText = "보고 싶은 우주 공간을 선택해 주세요."

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Rest Space Lab")
                .font(.largeTitle.weight(.bold))

            Text("성운과 은하수 중 하나를 선택해 각각 독립된 공간에서 감상하세요.")
                .font(.headline)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 10) {
                Button("코스믹 클리프스 열기") { select(.cliffs) }
                    .disabled(isTransitioning || activeScene == .cliffs)
                Button("남쪽고리 성운 열기") { select(.southernRing) }
                    .disabled(isTransitioning || activeScene == .southernRing)
                Button("은하수 별지도 열기") { select(.starMap) }
                    .disabled(isTransitioning || activeScene == .starMap)
                if activeScene != nil {
                    Button("우주 공간 닫기") {
                        Task {
                            isTransitioning = true
                            await dismissImmersiveSpace()
                            activeScene = nil
                            statusText = "우주 공간을 닫았습니다."
                            isTransitioning = false
                        }
                    }
                    .disabled(isTransitioning)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            VStack(alignment: .leading, spacing: 4) {
                Text("이미지: NASA, ESA, CSA, and STScI")
                Text("Cosmic Cliffs와 Southern Ring Nebula 이미지를 공간에 맞게 분리하고 움직임을 추가했습니다.")
                Text("Deep Star Maps 2020: NASA/Goddard Space Flight Center Scientific Visualization Studio. Gaia DR2: ESA/Gaia/DPAC.")
                HStack {
                    Link("별지도 출처", destination: URL(string: "https://svs.gsfc.nasa.gov/4851/")!)
                    Link("남쪽고리 성운 원본", destination: URL(string: "https://esawebb.org/images/weic2207b/")!)
                    Link("클리프스 원본", destination: URL(string: "https://esawebb.org/images/weic2205a/")!)
                    Link("CC BY 4.0", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Text(statusText)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(32)
        .frame(width: 620, alignment: .leading)
    }

    private func select(_ scene: SpaceScene) {
        Task {
            isTransitioning = true
            if activeScene != nil {
                await dismissImmersiveSpace()
                activeScene = nil
            }
            switch await openImmersiveSpace(id: scene.rawValue) {
            case .opened:
                activeScene = scene
                statusText = "우주 공간이 열렸습니다. Digital Crown으로 몰입도를 조절해 보세요."
            case .userCancelled:
                statusText = "열기가 취소되었습니다. 다시 눌러보세요."
            case .error:
                statusText = "우주 공간을 열지 못했습니다. 다시 시도해 주세요."
            @unknown default:
                statusText = "우주 공간을 열지 못했습니다."
            }
            isTransitioning = false
        }
    }
}
