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
    var immersiveSpaceState = ImmersiveSpaceState.closed
}
