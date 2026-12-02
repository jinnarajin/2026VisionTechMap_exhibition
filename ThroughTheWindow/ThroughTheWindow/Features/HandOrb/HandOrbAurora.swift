import CoreGraphics
import Foundation
import RealityKit
import UIKit
#if DEBUG
import SwiftUI
#endif

enum HandOrbAurora {
    static func color(atX x: Double, y: Double) -> SIMD3<Double> {
        // 구와 글로우는 같은 좌표에서 같은 색을 읽는다.
        let pink = exp(-5 * ((x + 0.36) * (x + 0.36) + (y - 0.25) * (y - 0.25)))
        let mint = exp(-5 * ((x - 0.35) * (x - 0.35) + (y + 0.28) * (y + 0.28)))
        let lilac = exp(-3 * (x * x + y * y))
        let pinkColor = SIMD3<Double>(1, 0.44, 0.81) * pink
        let mintColor = SIMD3<Double>(0.35, 1, 0.91) * mint
        let lilacColor = SIMD3<Double>(0.69, 0.52, 1) * lilac
        return (pinkColor + mintColor + lilacColor) / (pink + mint + lilac)
    }

    static func makeEntity() throws -> ModelEntity? {
        guard let texture = try makeTexture({ x, y in
            let radius = hypot(x, y)
            let rim = max(0, min(1, (1 - radius) / 0.46))
            return (color(atX: x, y: y), 0.92 * rim * rim * (3 - 2 * rim))
        }) else { return nil }
        var material = UnlitMaterial(texture: texture)
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        material.writesDepth = false
        let radius = HandOrbSettings.orbMaximumRadius
        let colors = ModelEntity(mesh: .generatePlane(width: radius * 2, height: radius * 2), materials: [material])
        colors.position.z = radius + 0.001
        colors.components.set(DynamicLightShadowComponent(castsShadow: false))

        return colors
    }

    static func surfaceTexture() throws -> TextureResource? {
        try makeTexture { u, v in
            let longitude = u * .pi
            let latitude = v * .pi / 2
            let x = cos(latitude) * sin(longitude)
            let y = sin(latitude)
            return (color(atX: x, y: y), 1)
        }
    }

    private static func makeTexture(
        _ sample: (Double, Double) -> (SIMD3<Double>, Double)
    ) throws -> TextureResource? {
        let size = 128
        var pixels = [UInt8]()
        pixels.reserveCapacity(size * size * 4)
        for row in 0..<size {
            for column in 0..<size {
                let x = (Double(column) + 0.5) / Double(size) * 2 - 1
                let y = (Double(row) + 0.5) / Double(size) * 2 - 1
                let (color, opacity) = sample(x, y)
                pixels.append(UInt8((color.x * opacity * 255).rounded()))
                pixels.append(UInt8((color.y * opacity * 255).rounded()))
                pixels.append(UInt8((color.z * opacity * 255).rounded()))
                pixels.append(UInt8((opacity * 255).rounded()))
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(
                width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ) else { return nil }

        return try TextureResource(image: image, options: .init(semantic: .color))
    }
}

@MainActor
final class HandOrbAppearance {
    let entity: ModelEntity
    private let colors = Entity()
    private let aurora: ModelEntity?
    private let glow: ModelEntity?
    private var listeningMaterial: PhysicallyBasedMaterial
    private let completedMaterial: PhysicallyBasedMaterial
    private var phase: Float = 0

    init() {
        var white = PhysicallyBasedMaterial()
        white.baseColor = .init(tint: .white)
        white.roughness = .init(floatLiteral: 1)
        white.emissiveColor = .init(color: .white)
        white.emissiveIntensity = HandOrbSettings.orbEmissiveIntensity
        white.blending = .transparent(opacity: .init(floatLiteral: 0.9))
        listeningMaterial = white

        var completed = white
        let fallback = UIColor(red: 0.55, green: 0.45, blue: 0.8, alpha: 1)
        let texture = (try? HandOrbAurora.surfaceTexture()).map { MaterialParameters.Texture($0) }
        completed.baseColor = .init(tint: texture == nil ? fallback : .white, texture: texture)
        completed.emissiveColor = .init(color: texture == nil ? fallback : .white, texture: texture)
        completed.emissiveIntensity = HandOrbSettings.orbEmissiveIntensity * 0.26
        completed.specular = .init(floatLiteral: 0)
        completed.blending = .transparent(opacity: .init(floatLiteral: 0.24))
        completedMaterial = completed

        entity = ModelEntity(mesh: .generateSphere(radius: HandOrbSettings.orbMaximumRadius), materials: [white])
        entity.name = "HandOrb"
        entity.components.set(DynamicLightShadowComponent(castsShadow: false))
        aurora = try? HandOrbAurora.makeEntity()
        glow = try? HandOrbGlow.makeEntity()
        if let glow { colors.addChild(glow) }
        if let aurora { colors.addChild(aurora) }

        let facingViewer = Entity()
        facingViewer.components.set(BillboardComponent())
        facingViewer.addChild(colors)
        entity.addChild(facingViewer)
        apply(0)
    }

    func apply(_ intensity: Float, completed: Bool = false) {
        entity.scale = .init(repeating: 0.75 + 0.25 * intensity)
        listeningMaterial.emissiveIntensity = HandOrbSettings.orbEmissiveIntensity * (0.5 + 0.5 * intensity)
        entity.model?.materials = [completed ? completedMaterial : listeningMaterial]
        aurora?.components.set(OpacityComponent(opacity: 0.65 + 0.35 * intensity))
        glow?.components.set(OpacityComponent(opacity: 0.55 + 0.45 * intensity))
    }

    func advanceRotation(deltaTime: TimeInterval) {
        phase = (phase + Float(deltaTime) * 0.85).truncatingRemainder(dividingBy: 2 * .pi)
        colors.orientation = simd_quatf(angle: phase, axis: [0, 0, 1])
    }
}

#if DEBUG
#Preview("오로라 구 · 듣는 중 / 완료") {
    HandOrbAppearancePreview()
}

private struct HandOrbAppearancePreview: View {
    @State private var rotation: EventSubscription?

    var body: some View {
        VStack {
            RealityView { content in
                let listening = HandOrbAppearance()
                let completed = HandOrbAppearance()
                listening.entity.position.x = -0.055
                completed.entity.position.x = 0.055
                completed.apply(0, completed: true)
                content.add(listening.entity)
                content.add(completed.entity)
                rotation = content.subscribe(to: SceneEvents.Update.self) { event in
                    listening.advanceRotation(deltaTime: event.deltaTime)
                    completed.advanceRotation(deltaTime: event.deltaTime)
                }
            }
            .frame(height: 200)
            HStack {
                Text("듣는 중").frame(maxWidth: .infinity)
                Text("완료 · 지름 3cm").frame(maxWidth: .infinity)
            }
        }
        .padding()
        .frame(width: 520)
        .background(.black)
        .onDisappear { rotation?.cancel(); rotation = nil }
    }
}
#endif
