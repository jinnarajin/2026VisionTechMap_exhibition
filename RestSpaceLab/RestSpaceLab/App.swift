import SwiftUI

@main
struct RestSpaceLabApp: App {
    @State private var immersionStyle: ImmersionStyle = .progressive(0...1, initialAmount: 1)

    @State private var activeScene: SpaceScene?

    var body: some Scene {
        WindowGroup {
            ContentView(activeScene: $activeScene)
        }

        ImmersiveSpace(id: SpaceScene.cliffs.rawValue) {
            StarfieldImmersiveView(scene: .cliffs)
                .onDisappear { if activeScene == .cliffs { activeScene = nil } }
        }
        .immersionStyle(selection: $immersionStyle, in: .progressive)

        ImmersiveSpace(id: SpaceScene.southernRing.rawValue) {
            StarfieldImmersiveView(scene: .southernRing)
                .onDisappear { if activeScene == .southernRing { activeScene = nil } }
        }
        .immersionStyle(selection: $immersionStyle, in: .progressive)

        ImmersiveSpace(id: SpaceScene.starMap.rawValue) {
            StarfieldImmersiveView(scene: .starMap)
                .onDisappear { if activeScene == .starMap { activeScene = nil } }
        }
        .immersionStyle(selection: $immersionStyle, in: .progressive)
    }
}
