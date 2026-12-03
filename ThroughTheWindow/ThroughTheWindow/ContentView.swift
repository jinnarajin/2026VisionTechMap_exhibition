//
//  ContentView.swift
//  ThroughTheWindow
//
//  Created by Seojin Lee on 11/10/26.
//

import SwiftUI
import RealityKit
import RealityKitContent

struct ContentView: View {
    @Environment(AppModel.self) private var appModel
    #if DEBUG
    @State private var revealPlayback: Task<Void, Never>?
    #endif

    var body: some View {
        @Bindable var appModel = appModel

        VStack {
            Model3D(named: "Scene", bundle: realityKitContentBundle)
                .padding(.bottom, 50)

            Text("Hello, world!")
            #if DEBUG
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
            #endif

            ToggleImmersiveSpaceButton()
        }
        .padding()
    }
}

#Preview(windowStyle: .automatic) {
    ContentView()
        .environment(AppModel())
}
