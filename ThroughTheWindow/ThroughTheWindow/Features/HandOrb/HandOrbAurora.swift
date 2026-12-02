import CoreGraphics
import Foundation
import RealityKit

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
        let size = 128
        var pixels = [UInt8]()
        pixels.reserveCapacity(size * size * 4)
        for row in 0..<size {
            for column in 0..<size {
                let x = (Double(column) + 0.5) / Double(size) * 2 - 1
                let y = (Double(row) + 0.5) / Double(size) * 2 - 1
                let radius = hypot(x, y)
                let rim = max(0, min(1, (1 - radius) / 0.46))
                let opacity = 0.92 * rim * rim * (3 - 2 * rim)
                let color = color(atX: x, y: y)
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
        material.writesDepth = false
        let radius = HandOrbSettings.orbMaximumRadius
        let colors = ModelEntity(mesh: .generatePlane(width: radius * 2, height: radius * 2), materials: [material])
        colors.position.z = radius + 0.001
        colors.components.set(DynamicLightShadowComponent(castsShadow: false))

        return colors
    }
}
