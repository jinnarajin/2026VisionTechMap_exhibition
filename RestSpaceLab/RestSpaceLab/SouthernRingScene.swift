import RealityKit
import UIKit

// The layer depths and gas movement are artistic interpretations of a 2D image.
@MainActor
enum SouthernRingScene {
    static func add(to root: Entity) async {
        var sky = UnlitMaterial(color: UIColor(red: 0.002, green: 0.003, blue: 0.012, alpha: 1))
        sky.faceCulling = .front
        root.addChild(ModelEntity(mesh: .generateSphere(radius: 68), materials: [sky]))

        let layers: [(String, String, Float, Float)] = [
            ("SouthernRingBackdrop", "Southern Ring Backdrop", 46, -25),
            ("SouthernRingShell", "Southern Ring Shell", 37, -20.1),
            ("SouthernRingGlow", "Southern Ring Glow", 32, -17.4)
        ]
        for (asset, name, width, depth) in layers {
            guard let texture = try? await TextureResource(named: asset) else { continue }
            var material = UnlitMaterial()
            material.color = .init(tint: .white, texture: .init(texture))
            material.blending = .transparent(opacity: .init(floatLiteral: 1))
            material.faceCulling = .none
            let layer = ModelEntity(mesh: .generatePlane(width: width, height: width * 0.93125), materials: [material])
            layer.name = name
            layer.position = [0, 1, depth]
            root.addChild(layer)
        }
    }

    static func update(on root: Entity, elapsed: TimeInterval) {
        if let shell = root.findEntity(named: "Southern Ring Shell") {
            shell.position.x = Float(sin(elapsed * 0.035)) * 0.32
            shell.position.y = 1 + Float(sin(elapsed * 0.028)) * 0.14
        }
        if let glow = root.findEntity(named: "Southern Ring Glow") {
            glow.position.x = Float(sin(elapsed * 0.043 + 0.7)) * 0.25
            glow.position.y = 1 + Float(sin(elapsed * 0.037)) * 0.18
        }
    }
}
