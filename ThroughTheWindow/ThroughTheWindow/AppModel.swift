//
//  AppModel.swift
//  ThroughTheWindow
//
//  Created by Seojin Lee on 11/10/26.
//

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
    var showsMoon = false
    /// 장면이 검은 방(0)에서 우주(1)로 넘어간 정도. 손 색감이 이 값을 따라간다.
    /// 커튼(#24)이 생기면 커튼이 열린 정도를 여기에 넣는다.
    var spaceReveal: Double = 0
    /// 켜져 있으면 머리 위치(방 안인지 밖인지)가 spaceReveal을 정한다.
    var revealFollowsHead = true
    var immersiveSpaceState = ImmersiveSpaceState.closed
}
