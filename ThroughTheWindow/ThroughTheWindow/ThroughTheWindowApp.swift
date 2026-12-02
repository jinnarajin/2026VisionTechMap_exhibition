//
//  ThroughTheWindowApp.swift
//  ThroughTheWindow
//
//  Created by Seojin Lee on 11/10/26.
//

import SwiftUI

@main
struct ThroughTheWindowApp: App {

    @State private var appModel = AppModel()

    var body: some Scene {
        WindowGroup(id: "Onboarding") {
            ContentView()
                .environment(appModel)
        }
        .defaultSize(width: 640, height: 360)
        .windowResizability(.contentSize)

        ImmersiveSpace(id: appModel.immersiveSpaceID) {
            ImmersiveView()
                .environment(appModel)
                .onAppear {
                    appModel.immersiveSpaceState = .open
                }
                .onDisappear {
                    appModel.immersiveSpaceState = .closed
                }
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
    }
}
