import SwiftUI

struct ContentView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var appModel
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissWindow) private var dismissWindow

    @State private var step = 0
    @State private var showsOpeningError = false
    @State private var didOpenRoom = false
    @State private var contentOpacity = 1.0

    private let guides = [
        Guide(title: "두 손을 앞으로 모아보세요", message: "여러분의 이야기를 담을 별이 생성됩니다.", image: "onboardingHands", imageTop: 135),
        Guide(title: "별에게 이야기를 들려주세요", message: "여러분의 이야기를 담은 별 안에 목소리가 녹음되고,\n말을 마치고 2초 뒤 하나의 별이 완성돼요.", image: "onboardingVoiceWave", imageTop: 145),
        Guide(title: "우주에 저장해요", message: "직접 우주 속으로 들어가 원하는 자리에 이야기가 완성된 별을 저장해요.", image: "onboardingStar", imageTop: 150),
        Guide(title: "여정을 마무리해요", message: "별을 우주에 저장하고 처음 열었던 커튼을 닫으면 앱이 종료됩니다.", image: "onboardingCurtain", imageTop: 150)
    ]
    #if DEBUG
    @State private var revealPlayback: Task<Void, Never>?
    #endif

    var body: some View {
        Group {
            if step == 0 {
                introduction
            } else {
                instructions(guides[step - 1])
            }
        }
        .foregroundStyle(.white)
        .frame(width: ThroughTheWindowApp.onboardingSize.width, height: ThroughTheWindowApp.onboardingSize.height)
        .opacity(contentOpacity)
        #if DEBUG
        // 개발용 조정 패널(#58): 달/성운 전환과 손 색감 확인. 온보딩 화면 왼쪽 위에 겹쳐 둔다.
        .overlay(alignment: .topLeading) { debugControls }
        #endif
        .task { _ = await appModel.roomTextures() }
        .task(id: didOpenRoom && appModel.isRoomReady) {
            guard didOpenRoom && appModel.isRoomReady else { return }
            if !reduceMotion {
                withAnimation(.easeOut(duration: 0.3)) { contentOpacity = 0 }
                do { try await Task.sleep(for: .milliseconds(300)) }
                catch { contentOpacity = 1; return }
            }
            dismissWindow(id: ThroughTheWindowApp.onboardingWindowID)
        }
        .alert("체험을 열 수 없어요", isPresented: $showsOpeningError) {
            Button("확인", role: .cancel) {}
        } message: {
            Text("잠시 뒤 시작하기를 다시 눌러주세요.")
        }
    }

    private var introduction: some View {
        ZStack(alignment: .top) {
            Text("Would You?")
                .font(.custom("Pretendard-Light", size: 64))
                .accessibilityAddTraits(.isHeader)
                .position(x: 640, y: 203)

            Text("마음속 이야기를 우주에 들려주세요.")
                .font(.custom("Pretendard-Light", size: 22))
                .position(x: 640, y: 277)

            Text("이곳은 어떤 고민도 판단하지 않아요.\n당신의 이야기는 하나의 별이 되어 우주에 남습니다.")
                .font(.custom("Pretendard-Light", size: 22))
                .multilineTextAlignment(.center)
                .lineSpacing(10)
                .frame(width: 700, height: 74)
                .position(x: 640, y: 475)

            Button("시작하기") { step = 1 }
                .buttonStyle(PillStyle(primary: true, width: 220, font: .custom("Pretendard-Light", size: 22)))
                .position(x: 640, y: 620)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func instructions(_ guide: Guide) -> some View {
        ZStack(alignment: .top) {
            Image(guide.image)
                .resizable()
                .scaledToFit()
                .frame(width: 906, height: 387)
                .padding(.top, guide.imageTop)
                .accessibilityHidden(true)
                .allowsHitTesting(false)

            VStack(spacing: 12) {
                Text(guide.title)
                    .font(.custom("Pretendard-SemiBold", size: 32))
                    .accessibilityAddTraits(.isHeader)
                Text(guide.message)
                    .font(.custom("Pretendard-Light", size: 22))
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
            }
            .padding(.top, 72)

            HStack(spacing: 16) {
                ForEach(guides.indices, id: \.self) { index in
                    Capsule()
                        .fill(.white.opacity(index == step - 1 ? 1 : 0.42))
                        .frame(width: index == step - 1 ? 32 : 10, height: 10)
                }
            }
            .accessibilityLabel("안내 \(step) / \(guides.count)")
            .padding(.top, 536)

            HStack(spacing: 64) {
                Button("이전") { step -= 1 }
                    .buttonStyle(PillStyle(primary: false, width: 200))
                Button(step == guides.count ? "입장하기" : "다음") {
                    if step == guides.count {
                        Task { await enterRoom() }
                    } else {
                        step += 1
                    }
                }
                .buttonStyle(PillStyle(primary: true, width: step == guides.count ? 220 : 200))
            }
            .disabled(appModel.immersiveSpaceState != .closed)
            .padding(.top, 582)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    #if DEBUG
    private var debugControls: some View {
        @Bindable var appModel = appModel
        return VStack(alignment: .leading, spacing: 8) {
            Toggle("달 보기", isOn: $appModel.showsMoon)
            // 자동 전환을 끄면 슬라이더와 재생 버튼으로 손 색감을 직접 확인할 수 있다.
            Toggle("머리 위치로 손 색감 자동 전환", isOn: $appModel.revealFollowsHead)
            Text("손 색감 진행도 \(appModel.spaceReveal.formatted(.number.precision(.fractionLength(2))))")
            Slider(value: $appModel.spaceReveal, in: 0...1)
                .frame(width: 320)
                .disabled(appModel.revealFollowsHead)
            Button(revealPlayback == nil ? "검은 방 → 우주 전환 재생" : "전환 멈추기") {
                if let revealPlayback {
                    revealPlayback.cancel()
                    self.revealPlayback = nil
                } else {
                    appModel.revealFollowsHead = false
                    revealPlayback = Task {
                        // 검은 방에서 시작해 정해진 시간 동안 일정한 속도로 올린다.
                        let start = ContinuousClock.now
                        while !Task.isCancelled {
                            let elapsed = (ContinuousClock.now - start) / .seconds(HandTint.transitionDuration)
                            appModel.spaceReveal = min(elapsed, 1)
                            if elapsed >= 1 { break }
                            try? await Task.sleep(for: .milliseconds(16))
                        }
                        revealPlayback = nil
                    }
                }
            }
        }
        .font(.callout)
        .padding(24)
    }
    #endif

    @MainActor
    private func enterRoom() async {
        guard appModel.immersiveSpaceState == .closed else { return }
        appModel.immersiveSpaceState = .inTransition

        _ = await appModel.roomTextures()
        switch await openImmersiveSpace(id: appModel.immersiveSpaceID) {
        case .opened:
            didOpenRoom = true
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
        var font: Font = .custom("Pretendard-SemiBold", size: 22)

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(font)
                .frame(width: width, height: 60)
                .background(primary ? Color(red: 0.025, green: 0.03, blue: 0.09) : .black.opacity(0.27), in: Capsule())
                .frame(height: 88)
                .contentShape(.interaction, Rectangle())
                .contentShape(.hoverEffect, Capsule().inset(by: 12))
                .opacity(configuration.isPressed ? 0.72 : 1)
                .hoverEffect(.highlight)
        }
    }
}

#Preview(windowStyle: .automatic) {
    ContentView()
        .environment(AppModel())
}
