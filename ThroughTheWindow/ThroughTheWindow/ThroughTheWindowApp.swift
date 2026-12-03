//
//  ThroughTheWindowApp.swift
//  ThroughTheWindow
//
//  Created by Seojin Lee on 11/10/26.
//

import SwiftUI

@main
struct ThroughTheWindowApp: App {

    static let onboardingWindowID = "Onboarding"
    static let onboardingSize = CGSize(width: 1280, height: 720)

    @State private var appModel = AppModel()

    var body: some Scene {
        WindowGroup(id: Self.onboardingWindowID) {
            ContentView()
                .environment(appModel)
        }
        .defaultSize(width: Self.onboardingSize.width, height: Self.onboardingSize.height)
        .windowResizability(.contentSize)

        ImmersiveSpace(id: appModel.immersiveSpaceID) {
            ImmersiveView()
                // 손이 장면의 색감과 어울리도록 현실 영상에 색을 곱한다.
                .modifier(HandTintModifier())
                .environment(appModel)
                .onAppear {
                    appModel.immersiveSpaceState = .open
                }
                .onDisappear {
                    appModel.isRoomReady = false
                    appModel.immersiveSpaceState = .closed
                }
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
    }
}
