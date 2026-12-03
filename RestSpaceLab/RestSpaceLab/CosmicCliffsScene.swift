import RealityKit
import UIKit

// The Webb nebula scene has its own sky and never loads the NASA star map.
@MainActor
enum CosmicCliffsScene {
    static func makeBackground() async -> ModelEntity {
        var material = UnlitMaterial(color: UIColor(red: 0.002, green: 0.006, blue: 0.015, alpha: 1))
        if let texture = try? await TextureResource(named: "CosmicSurroundings") {
            material.color = .init(tint: .white, texture: .init(texture))
        }
        material.faceCulling = .front
        return ModelEntity(mesh: .generateSphere(radius: 68), materials: [material])
    }

    // Three feathered layers derived from the Webb image. Their depths and
    // movement are artistic interpretations, not measured nebula geometry.
    static func add(to root: Entity) async {
        let layers: [(String, String, Float, Float, Float)] = [
            ("CosmicBackdrop", "Nebula Backdrop", 46, 0.5, -24),
            ("CosmicRidge", "Nebula Ridge", 37, 0.5, -19.3),
            ("CosmicMist", "Nebula Mist", 33, 0.5, -17.5)
        ]
        for (asset, name, width, height, depth) in layers {
            guard let texture = try? await TextureResource(named: asset) else { continue }
            var material = UnlitMaterial()
            material.color = .init(tint: .white, texture: .init(texture))
            material.blending = .transparent(opacity: .init(floatLiteral: 1))
            material.faceCulling = .none
            let layer = ModelEntity(
                mesh: .generatePlane(width: width, height: width * 1186 / 2048),
                materials: [material]
            )
            layer.name = name
            layer.position = [0, height, depth]
            root.addChild(layer)
        }

        // Subtle gas clouds continue the scene around the viewer without
        // stretching the original telescopic photograph into a panorama.
        if let texture = try? await TextureResource(named: "CosmicMist") {
            for (index, angle) in [Float.pi * 0.55, Float.pi, -Float.pi * 0.55].enumerated() {
                var material = UnlitMaterial()
                material.color = .init(tint: .white, texture: .init(texture))
                material.blending = .transparent(opacity: .init(floatLiteral: 0.7))
                material.faceCulling = .none
                let pivot = Entity()
                pivot.name = "Surrounding Mist \(index)"
                pivot.orientation = simd_quatf(angle: angle, axis: [0, 1, 0])
                let cloud = ModelEntity(mesh: .generatePlane(width: 43, height: 25), materials: [material])
                cloud.position = [0, 2, -27]
                pivot.addChild(cloud)
                root.addChild(pivot)
            }
        }
    }

    static func update(on root: Entity, elapsed: TimeInterval) {
        // Slow, independent motion makes the layers perceptible over time
        // while leaving the distant environment stable for comfort.
        if let ridge = root.findEntity(named: "Nebula Ridge") {
            ridge.position.x = Float(sin(elapsed * 0.035)) * 0.32
            ridge.position.y = 0.5 + Float(sin(elapsed * 0.025)) * 0.12
        }
        if let mist = root.findEntity(named: "Nebula Mist") {
            mist.position.x = Float(sin(elapsed * 0.035 + 1)) * 0.75
            mist.position.y = 0.5 + Float(sin(elapsed * 0.03)) * 0.30
        }
        let angles: [Float] = [.pi * 0.55, .pi, -.pi * 0.55]
        for (index, angle) in angles.enumerated() {
            guard let cloud = root.findEntity(named: "Surrounding Mist \(index)") else { continue }
            let drift = Float(sin(elapsed * 0.026 + Double(index) * 2)) * 0.025
            cloud.orientation = simd_quatf(angle: angle + drift, axis: [0, 1, 0])
        }
    }

}
