import RealityKit
import UIKit

// 창밖으로 8.5초마다 한 번 별똥별이 지나간다. (#31 RestSpaceLab 코드를 가져옴)
// 머리 1개 + 점점 옅어지는 꼬리 2개, 총 막대 3개로 만든다.
enum ShootingStar {
    static let cycle = 8.5                       // 몇 초마다 한 번 떨어질지
    static let start = SIMD3<Float>(-12, 9, -15) // 시작 위치 (창 너머, 성운 앞)
    static let end = SIMD3<Float>(10, -1, -15)   // 끝 위치

    static func makeEntity() -> Entity {
        let rig = Entity()
        for _ in 0..<3 {
            rig.addChild(ModelEntity(mesh: .generateBox(width: 1, height: 0.01, depth: 0.01),
                                     materials: [material(alpha: 0)]))
        }
        return rig
    }

    static func update(_ rig: Entity, elapsed: Double) {
        let progress = elapsed.truncatingRemainder(dividingBy: cycle) / cycle
        let active = progress < 0.34                       // 주기의 앞 1/3 동안만 보인다
        let t = Float(min(progress / 0.34, 1))
        let eased = t * t * (3 - 2 * t)                    // 천천히 시작해서 천천히 끝나기
        let head = start + (end - start) * eased
        let direction = simd_normalize(end - start)
        let angle = atan2(direction.y, direction.x)

        for (index, child) in rig.children.enumerated() {
            guard let segment = child as? ModelEntity else { continue }
            let i = Float(index)
            let opacity = active ? (0.72 - i * 0.22) * sin(t * .pi) : 0
            segment.position = head - direction * (i * 0.5)
            segment.scale = [1.6 - i * 0.35, 1, 1]
            segment.orientation = simd_quatf(angle: angle, axis: [0, 0, 1])
            segment.model?.materials = [material(alpha: opacity)]
        }
    }

    private static func material(alpha: Float) -> UnlitMaterial {
        var material = UnlitMaterial(color: UIColor(red: 0.70, green: 0.84, blue: 1.0, alpha: CGFloat(alpha)))
        material.blending = .transparent(opacity: 1.0)
        return material
    }
}
