import CoreGraphics
import Foundation
import RealityKit

enum HandOrbGlow {
    static func makeEntity() throws -> ModelEntity? {
        let size = 256
        let glowRadiusScale: Float = 1.8
        let orbEdge = 1 / Double(glowRadiusScale)
        var pixels = [UInt8]()
        pixels.reserveCapacity(size * size * 4)

        for row in 0..<size {
            for column in 0..<size {
                let x = (Double(column) + 0.5) * 2 / Double(size) - 1
                let y = (Double(row) + 0.5) * 2 / Double(size) - 1
                let radius = hypot(x, y)

                // 구의 윤곽 근처부터 밝기를 낮춰 바깥 경계에서 완만하게 0이 되게 한다.
                let remaining = 1 - min(1, max(0, (radius - orbEdge) / (1 - orbEdge)))
                let fade = remaining * remaining * remaining
                    * (10 + remaining * (-15 + 6 * remaining))
                let opacity = (0.42 - 0.10 * min(radius / orbEdge, 1))
                    * fade * (0.65 + 0.35 * remaining)

                // 구 표면에서 이어지는 색을 바깥쪽으로 그대로 펼친다.
                let colorScale = 1 / max(orbEdge, radius)
                let color = HandOrbAurora.color(atX: x * colorScale, y: y * colorScale)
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

        let texture = try TextureResource(image: image, options: .init(semantic: .color))
        var material = UnlitMaterial(texture: texture)
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        // 투명한 빛 번짐은 깊이를 기록하지 않아 주변 장면을 가리지 않는다.
        material.writesDepth = false

        let diameter = HandOrbSettings.orbMaximumRadius * 2 * glowRadiusScale
        let glow = ModelEntity(mesh: .generatePlane(width: diameter, height: diameter), materials: [material])
        glow.components.set(DynamicLightShadowComponent(castsShadow: false))
        return glow
    }
}
