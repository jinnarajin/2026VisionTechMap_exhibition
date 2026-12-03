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
    /// 장면이 검은 방(0)에서 우주(1)로 넘어간 정도. 손 색감이 이 값을 따라간다.
    /// 커튼(#24)이 생기면 커튼이 열린 정도를 여기에 넣는다.
    var spaceReveal: Double = 0
    /// 켜져 있으면 머리 위치(방 안인지 밖인지)가 spaceReveal을 정한다.
    var revealFollowsHead = true
    var immersiveSpaceState = ImmersiveSpaceState.closed
    /// 관람객이 단 별들. 별마다 UUID를 붙여 그 자리(월드 좌표)를 저장한다 (#47).
    /// ponytail: 메모리에만 저장해서 앱을 끄면 사라진다. 다음 관람객에게도 남기려면 파일로 저장한다.
    var placedStars: [UUID: SIMD3<Float>] = [:]
}
