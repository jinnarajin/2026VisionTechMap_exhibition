import RealityKit
import SwiftUI
import UIKit

enum SpaceScene: String {
    case cliffs = "cosmic-cliffs"
    case starMap = "deep-star-map"
    case southernRing = "southern-ring"
}

struct StarfieldImmersiveView: View {
    let scene: SpaceScene
    @State private var startDate = Date()

    private let stars = StarfieldCatalog.makeStars(count: 760)

    var body: some View {
        TimelineView(.animation) { timeline in
            RealityView { content in
                let root = Entity()
                root.name = "Cosmic Root"

                switch scene {
                case .cliffs:
                    root.addChild(await CosmicCliffsScene.makeBackground())
                    await CosmicCliffsScene.add(to: root)
                case .starMap:
                    await DeepStarMapScene.add(to: root)
                case .southernRing:
                    await SouthernRingScene.add(to: root)
                }
                root.addChild(makeStars())
                root.addChild(makeShootingStarRig())

                content.add(root)
            } update: { content in
                guard let root = content.entities.first else { return }
                let elapsed = timeline.date.timeIntervalSince(startDate)

                if scene == .cliffs { CosmicCliffsScene.update(on: root, elapsed: elapsed) }
                if scene == .southernRing { SouthernRingScene.update(on: root, elapsed: elapsed) }
                updateStars(on: root, elapsed: elapsed)
                updateShootingStars(on: root, elapsed: elapsed)
            }
        }
    }

    private func makeStars() -> Entity {
        let field = Entity()
        field.name = "Stars"

        for star in stars {
            let model = ModelEntity(
                mesh: .generateSphere(radius: star.radius),
                materials: [starMaterial(for: star, elapsed: 0)]
            )
            model.position = star.position
            field.addChild(model)
        }

        return field
    }

    private func makeShootingStarRig() -> Entity {
        let rig = Entity()
        rig.name = "Shooting Star Rig"

        for _ in 0..<3 {
            let segment = ModelEntity(
                mesh: .generateBox(width: 1.0, height: 0.018, depth: 0.018),
                materials: [makeTransparentUnlit(red: 0.72, green: 0.84, blue: 1.0, alpha: 0)]
            )
            rig.addChild(segment)
        }

        return rig
    }

    private func updateStars(on root: Entity, elapsed: TimeInterval) {
        guard let field = root.findEntity(named: "Stars") else { return }

        for (star, entity) in zip(stars, field.children) {
            entity.setUnlitMaterial(starMaterial(for: star, elapsed: elapsed))
        }
    }

    private func updateShootingStars(on root: Entity, elapsed: TimeInterval) {
        let cycle = 8.5
        let progress = (elapsed.truncatingRemainder(dividingBy: cycle)) / cycle
        let active = progress < 0.34
        let normalized = min(max(progress / 0.34, 0), 1)

        let start = SIMD3<Float>(-28, 18, -43)
        let end = SIMD3<Float>(25, -7, -49)
        let eased = Float(normalized * normalized * (3 - 2 * normalized))
        let head = start + (end - start) * eased
        let direction = simd_normalize(end - start)
        let angle = atan2(direction.y, direction.x)

        guard let rig = root.findEntity(named: "Shooting Star Rig") else { return }

        for index in 0..<3 {
            guard index < rig.children.count, let segment = rig.children[index] as? ModelEntity else { continue }
            let tailOffset = Float(index) * 1.08
            let opacity = active ? (0.72 - Float(index) * 0.22) * sin(Float(normalized) * .pi) : 0
            let length = 3.5 - Float(index) * 0.74

            segment.position = head - direction * tailOffset
            segment.scale = SIMD3<Float>(length, 1, 1)
            segment.orientation = simd_quatf(angle: angle, axis: SIMD3<Float>(0, 0, 1))
            segment.setUnlitMaterial(makeTransparentUnlit(red: 0.70, green: 0.84, blue: 1.0, alpha: CGFloat(opacity)))
        }
    }

    private func starMaterial(for star: StarfieldCatalog.Star, elapsed: TimeInterval) -> UnlitMaterial {
        let wave = sin(elapsed * star.twinkleSpeed + star.phase)
        let slowWave = sin(elapsed * 0.37 + star.phase * 0.43)
        let sparkle = max(0, sin(elapsed * star.sparkleSpeed + star.phase * 1.7))
        let brightnessCurve = Float(0.64 + 0.24 * wave + 0.12 * slowWave + 0.22 * pow(sparkle, 9))
        let brightness = star.baseBrightness * brightnessCurve

        return makeUnlit(
            red: min(star.tint.x * brightness, 1),
            green: min(star.tint.y * brightness, 1),
            blue: min(star.tint.z * brightness, 1),
            alpha: 1
        )
    }

    private func makeUnlit(red: Float, green: Float, blue: Float, alpha: CGFloat) -> UnlitMaterial {
        UnlitMaterial(color: UIColor(
            red: CGFloat(red),
            green: CGFloat(green),
            blue: CGFloat(blue),
            alpha: alpha
        ))
    }

    private func makeTransparentUnlit(red: Float, green: Float, blue: Float, alpha: CGFloat) -> UnlitMaterial {
        var material = UnlitMaterial(color: UIColor(
            red: CGFloat(red),
            green: CGFloat(green),
            blue: CGFloat(blue),
            alpha: alpha
        ))
        material.blending = .transparent(opacity: .init(floatLiteral: 1.0))
        return material
    }
}

private enum StarfieldCatalog {
    struct Star {
        let position: SIMD3<Float>
        let radius: Float
        let baseBrightness: Float
        let twinkleSpeed: Double
        let sparkleSpeed: Double
        let phase: Double
        let tint: SIMD3<Float>
    }

    static func makeStars(count: Int) -> [Star] {
        var generator = SeededRandom(seed: 0x5A7A_F13D)
        return (0..<count).map { _ in
            let direction = randomSkyDirection(using: &generator)
            let distance = Float.random(in: 36...62, using: &generator)
            let radius = Float.random(in: 0.006...0.026, using: &generator)
            let brightness = Float.random(in: 0.42...1.0, using: &generator)
            let coolness = Float.random(in: 0...1, using: &generator)

            return Star(
                position: direction * distance,
                radius: radius,
                baseBrightness: brightness,
                twinkleSpeed: Double.random(in: 0.48...1.85, using: &generator),
                sparkleSpeed: Double.random(in: 2.2...5.8, using: &generator),
                phase: Double.random(in: 0...(.pi * 2), using: &generator),
                tint: SIMD3<Float>(
                    0.82 + coolness * 0.18,
                    0.86 + coolness * 0.12,
                    0.94 + coolness * 0.06
                )
            )
        }
    }

    private static func randomSkyDirection(using generator: inout SeededRandom) -> SIMD3<Float> {
        let theta = Float.random(in: 0...(.pi * 2), using: &generator)
        let y = Float.random(in: -1...1, using: &generator)
        let horizontal = sqrt(max(1 - y * y, 0))
        return SIMD3<Float>(
            cos(theta) * horizontal,
            y,
            sin(theta) * horizontal
        )
    }
}

private struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

private extension Entity {
    func setUnlitMaterial(_ material: UnlitMaterial) {
        guard var model = components[ModelComponent.self] else { return }
        model.materials = [material]
        components[ModelComponent.self] = model
    }
}
