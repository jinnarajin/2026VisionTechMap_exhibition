import Foundation

/// Each open request owns a token. Closing invalidates permission/animation callbacks.
struct WindowSession {
    enum Phase { case closed, requestingPermission, opening, recording }
    private(set) var phase: Phase = .closed
    private var token: UUID?
    mutating func request() -> UUID? {
        guard phase == .closed else { return nil }
        let id = UUID(); token = id; phase = .requestingPermission; return id
    }
    mutating func beginOpening(_ id: UUID) -> Bool {
        guard token == id, phase == .requestingPermission else { return false }
        phase = .opening; return true
    }
    mutating func beginRecording(_ id: UUID) -> Bool {
        guard token == id, phase == .opening else { return false }
        phase = .recording; return true
    }
    func owns(_ id: UUID) -> Bool { token == id }
    mutating func close() { token = nil; phase = .closed }
}

enum CaptureAccess {
    static func allows(account: UUID?, consent: Date?, foreground: Bool, deadline: Date?,
                       permissionGranted: Bool, now: Date = Date()) -> Bool {
        account != nil && consent != nil && foreground && permissionGranted && (deadline ?? .distantPast) > now
    }
}
