//
//  AppModel.swift
//  ThroughTheWindow
//
//  Created by Seojin Lee on 11/10/26.
//

import RealityKit
import SwiftUI

/// Maintains app-wide state
@MainActor
@Observable
class AppModel {
    let immersiveSpaceID = "ImmersiveSpace"
    enum ImmersiveSpaceState {
        case closed
        case inTransition
        case open
    }
    private var roomTextureTask: Task<[String: TextureResource], Never>?
    var isRoomReady = false

    func roomTextures() async -> [String: TextureResource] {
        if let roomTextureTask { return await roomTextureTask.value }

        let names = ["DeepStarGalaxy", "DeepStarForeground"] + (showsMoon
            ? ["lroc_color_2k"]
            : ["SouthernRingBackdrop", "SouthernRingShell", "SouthernRingGlow"])
        let task = Task {
            var textures: [String: TextureResource] = [:]
            for name in names {
                if let texture = try? await TextureResource(named: name) {
                    textures[name] = texture
                }
            }
            return textures
        }
        roomTextureTask = task
        return await task.value
    }

    var showsMoon = false
    var immersiveSpaceState = ImmersiveSpaceState.closed
}
