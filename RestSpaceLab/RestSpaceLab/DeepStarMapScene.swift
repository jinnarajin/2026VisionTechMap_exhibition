import RealityKit
import UIKit

// The galaxy and catalog stars are two layers of the same NASA sky map.
@MainActor
enum DeepStarMapScene {
    static func add(to root: Entity) async {
        var background = UnlitMaterial(color: UIColor(red: 0.002, green: 0.006, blue: 0.015, alpha: 1))
        if let texture = try? await TextureResource(named: "DeepStarGalaxy") {
            background.color = .init(tint: .white, texture: .init(texture))
        }
        background.faceCulling = .front
        root.addChild(ModelEntity(mesh: .generateSphere(radius: 68), materials: [background]))

        guard let texture = try? await TextureResource(named: "DeepStarForeground") else { return }
        var material = UnlitMaterial()
        material.color = .init(tint: .white, texture: .init(texture))
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        material.faceCulling = .front
        let stars = ModelEntity(mesh: .generateSphere(radius: 54), materials: [material])
        stars.name = "NASA Bright Star Layer"
        root.addChild(stars)
    }
}
