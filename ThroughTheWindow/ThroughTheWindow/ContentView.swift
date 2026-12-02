import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissWindow) private var dismissWindow

    @State private var step = 0
    @State private var showsOpeningError = false

    private let guides = [
        Guide(title: "두 손을 앞으로 모아보세요", message: "여러분의 이야기를 담을 별이 생성됩니다.", image: "onboardingHands", imageTop: 67.5),
        Guide(title: "별에게 이야기를 들려주세요", message: "여러분의 이야기를 담은 별 안에 목소리가 녹음되고,\n말을 마치고 잠시 기다리면 하나의 별이 완성돼요.", image: "onboardingVoiceWave", imageTop: 72.5),
        Guide(title: "우주에 저장해요", message: "빛이 모여 만들어진 별을 나만의 우주에 남겨보세요.", image: "onboardingStar", imageTop: 75),
        Guide(title: "여정을 마무리해요", message: "별을 우주에 저장하고 처음 열었던 커튼을 닫으면 앱이 종료됩니다.", image: "onboardingCurtain", imageTop: 75)
    ]

    var body: some View {
        Group {
            if step == 0 {
                introduction
            } else {
                instructions(guides[step - 1])
            }
        }
        .foregroundStyle(.white)
        .frame(width: 640, height: 360)
        .alert("체험을 열 수 없어요", isPresented: $showsOpeningError) {
            Button("확인", role: .cancel) {}
        } message: {
            Text("잠시 뒤 시작하기를 다시 눌러주세요.")
        }
    }

    // Figma의 1280×720 프레임을 visionOS의 640×360pt 창에 1:2로 배치한다.
    private var introduction: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Would You?")
                    .font(.custom("Pretendard-Light", size: 32))
                    .accessibilityAddTraits(.isHeader)
                Text("마음속 이야기를 우주에 들려주세요.")
                    .font(.custom("Pretendard-Light", size: 11))
            }
            .padding(.top, 82)

            Text("이곳은 어떤 고민도 판단하지 않아요.\n당신의 이야기는 하나의 별이 되어 우주에 남습니다.")
                .font(.custom("Pretendard-Light", size: 11))
                .lineSpacing(6)
                .padding(.top, 186)

            Button("시작하기") { step = 1 }
                .buttonStyle(PillStyle(primary: true, width: 110))
                .padding(.top, 296)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.leading, 62)
    }

    private func instructions(_ guide: Guide) -> some View {
        ZStack(alignment: .top) {
            Image(guide.image)
                .resizable()
                .scaledToFit()
                .frame(width: 453, height: 193.5)
                .padding(.top, guide.imageTop)
                .accessibilityHidden(true)
                .allowsHitTesting(false)

            VStack(spacing: 6) {
                Text(guide.title)
                    .font(.system(size: 16, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(guide.message)
                    .font(.custom("Pretendard-Light", size: 11))
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
            }
            .padding(.top, 36)

            HStack(spacing: 8) {
                ForEach(guides.indices, id: \.self) { index in
                    Capsule()
                        .fill(.white.opacity(index == step - 1 ? 1 : 0.42))
                        .frame(width: index == step - 1 ? 16 : 5, height: 5)
                }
            }
            .accessibilityLabel("안내 \(step) / \(guides.count)")
            .padding(.top, 268)

            HStack(spacing: 32) {
                Button("이전") { step -= 1 }
                    .buttonStyle(PillStyle(primary: false, width: 100))
                Button(step == guides.count ? "시작하기" : "다음") {
                    if step == guides.count {
                        Task { await enterRoom() }
                    } else {
                        step += 1
                    }
                }
                .buttonStyle(PillStyle(primary: true, width: step == guides.count ? 110 : 100))
            }
            .disabled(appModel.immersiveSpaceState == .inTransition)
            .padding(.top, 291)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @MainActor
    private func enterRoom() async {
        guard appModel.immersiveSpaceState == .closed else { return }
        appModel.immersiveSpaceState = .inTransition

        switch await openImmersiveSpace(id: appModel.immersiveSpaceID) {
        case .opened:
            dismissWindow(id: ThroughTheWindowApp.onboardingWindowID)
        case .userCancelled:
            appModel.immersiveSpaceState = .closed
        case .error:
            appModel.immersiveSpaceState = .closed
            showsOpeningError = true
        @unknown default:
            appModel.immersiveSpaceState = .closed
            showsOpeningError = true
        }
    }

    private struct Guide {
        let title: String
        let message: String
        let image: String
        let imageTop: CGFloat
    }

    private struct PillStyle: ButtonStyle {
        let primary: Bool
        let width: CGFloat

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.system(size: 11, weight: .semibold))
                .frame(width: width, height: 30)
                .background(primary ? Color(red: 0.025, green: 0.03, blue: 0.09) : .black.opacity(0.27), in: Capsule())
                .frame(height: 44)
                .contentShape(.interaction, Rectangle())
                .contentShape(.hoverEffect, Capsule().inset(by: 6))
                .opacity(configuration.isPressed ? 0.72 : 1)
                .hoverEffect(.highlight)
        }
    }
}

#Preview(windowStyle: .automatic) {
    ContentView()
        .environment(AppModel())
}
