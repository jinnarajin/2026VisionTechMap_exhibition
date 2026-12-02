import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissWindow) private var dismissWindow

    @State private var step = 0
    @State private var showsOpeningError = false

    private let guides = [
        Guide(title: "두 손을 앞으로 모아보세요", message: "양손을 모으면 손 위에 작은 빛이 떠오릅니다.", illustration: .hands),
        Guide(title: "별에게 이야기를 들려주세요", message: "떠오른 빛에 마음속 이야기를 들려주세요.\n말을 마치고 잠시 기다리면 빛이 별이 됩니다.", illustration: .voice),
        Guide(title: "우주에 저장해요", message: "당신의 이야기가 담긴 별을 나만의 우주에 남겨보세요.", illustration: .star),
        Guide(title: "여정을 마무리해요", message: "창문을 통해 방으로 돌아오면 여정을 마칠 수 있어요.", illustration: .curtain)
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert("체험을 열 수 없어요", isPresented: $showsOpeningError) {
            Button("확인", role: .cancel) {}
        } message: {
            Text("잠시 뒤 시작하기를 다시 눌러주세요.")
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
            Text("Would You?")
                .font(.system(size: 56, weight: .light))
                .accessibilityAddTraits(.isHeader)
            Text("마음속 이야기를 우주에 들려주세요.")
                .font(.title3)
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
            Text("이곳은 어떤 고민도 판단하지 않아요.\n당신의 이야기는 하나의 별이 되어 우주에 남습니다.")
                .font(.title3)
                .lineSpacing(5)
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
            Button("시작하기") { step = 1 }
                .buttonStyle(PillStyle(primary: true, width: 112))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 62)
        .padding(.bottom, 32)
    }

    private func instructions(_ guide: Guide) -> some View {
        VStack(spacing: 8) {
            Text(guide.title)
                .font(.system(size: 28, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(guide.message)
                .font(.system(size: 17))
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(height: 44, alignment: .top)

            guide.illustration
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityHidden(true)

            HStack(spacing: 7) {
                ForEach(guides.indices, id: \.self) { index in
                    Capsule()
                        .fill(.white.opacity(index == step - 1 ? 1 : 0.42))
                        .frame(width: index == step - 1 ? 18 : 5, height: 5)
                }
            }
            .accessibilityLabel("안내 \(step) / \(guides.count)")

            HStack(spacing: 24) {
                Button("이전") { step -= 1 }
                    .buttonStyle(PillStyle(primary: false, width: 96))
                Button(step == guides.count ? "시작하기" : "다음") {
                    if step == guides.count {
                        Task { await enterRoom() }
                    } else {
                        step += 1
                    }
                }
                .buttonStyle(PillStyle(primary: true, width: step == guides.count ? 112 : 96))
            }
            .disabled(appModel.immersiveSpaceState == .inTransition)
            .padding(.top, 10)
        }
        .padding(.horizontal, 50)
        .padding(.vertical, 26)
    }

    @MainActor
    private func enterRoom() async {
        guard appModel.immersiveSpaceState == .closed else { return }
        appModel.immersiveSpaceState = .inTransition
        switch await openImmersiveSpace(id: appModel.immersiveSpaceID) {
        case .opened:
            dismissWindow(id: "Onboarding")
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
        let illustration: Illustration
    }

    private struct PillStyle: ButtonStyle {
        let primary: Bool
        let width: CGFloat

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.system(size: 16, weight: .medium))
                .frame(width: width, height: 44)
                .background(primary ? Color(red: 0.025, green: 0.03, blue: 0.09) : .black.opacity(0.27), in: Capsule())
                .opacity(configuration.isPressed ? 0.72 : 1)
                .contentShape(.hoverEffect, Capsule())
                .hoverEffect(.highlight)
        }
    }

    private enum Illustration: View {
        case hands, voice, star, curtain

        private var lavender: Color { Color(red: 0.77, green: 0.68, blue: 1) }

        var body: some View {
            Group {
                switch self {
                case .hands:
                    VStack(spacing: -7) {
                        symbol("sparkle", size: 45)
                        HStack(spacing: -4) {
                            symbol("hand.point.up.left.fill", size: 59)
                                .scaleEffect(x: -1)
                            symbol("hand.point.up.left.fill", size: 59)
                        }
                    }
                case .voice:
                    HStack(spacing: -7) {
                        Canvas { context, size in
                            for strand in 0..<5 {
                                let wave = Path { path in
                                    for x in 0...Int(size.width) {
                                        let fraction = Double(x) / size.width
                                        let envelope = sin(fraction * .pi) * (1 - fraction * 0.55)
                                        let y = size.height / 2 + sin(fraction * 19 + Double(strand) * 0.56) * envelope * 33
                                        let point = CGPoint(x: Double(x), y: y)
                                        if x == 0 { path.move(to: point) } else { path.addLine(to: point) }
                                    }
                                }
                                context.stroke(wave, with: .color(lavender.opacity(0.35 + Double(strand) * 0.13)), lineWidth: 1.5)
                            }
                        }
                        .frame(width: 150, height: 82)
                        symbol("sparkle", size: 40)
                    }
                case .star:
                    ZStack {
                        symbol("star.fill", size: 94)
                        symbol("sparkle", size: 17).offset(x: -76, y: -18)
                        symbol("sparkle", size: 13).offset(x: 80, y: -38)
                        symbol("sparkle", size: 9).offset(x: 65, y: 37)
                    }
                case .curtain:
                    HStack(spacing: 4) {
                        curtainPanel
                        curtainPanel.scaleEffect(x: -1)
                    }
                }
            }
        }

        private func symbol(_ name: String, size: CGFloat) -> some View {
            Image(systemName: name)
                .font(.system(size: size, weight: .light))
                .foregroundStyle(.linearGradient(colors: [.white, lavender], startPoint: .top, endPoint: .bottomTrailing))
                .shadow(color: lavender.opacity(0.65), radius: 16)
        }

        private var curtainPanel: some View {
            Canvas { context, size in
                for fold in 0..<7 {
                    let index = Double(fold)
                    let foldPath = Path { path in
                        path.move(to: CGPoint(x: 31 + index * 7, y: 0))
                        path.addQuadCurve(to: CGPoint(x: index * 10, y: size.height - 7), control: CGPoint(x: 30 + index * 6, y: size.height * 0.65))
                        path.addQuadCurve(to: CGPoint(x: (index + 1) * 10, y: size.height - 7), control: CGPoint(x: index * 10 + 4, y: size.height + (fold.isMultiple(of: 2) ? 6 : -8)))
                        path.addQuadCurve(to: CGPoint(x: 38 + index * 7, y: 0), control: CGPoint(x: 37 + index * 6, y: size.height * 0.65))
                        path.closeSubpath()
                    }
                    context.fill(foldPath, with: .linearGradient(.init(colors: [lavender, .white.opacity(fold.isMultiple(of: 2) ? 0.9 : 0.62)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                }
            }
            .frame(width: 81, height: 104)
            .shadow(color: lavender.opacity(0.4), radius: 12)
        }
    }
}

#Preview(windowStyle: .automatic) {
    ContentView()
        .environment(AppModel())
}
