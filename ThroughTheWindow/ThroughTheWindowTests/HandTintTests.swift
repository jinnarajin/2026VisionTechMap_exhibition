import Testing
@testable import ThroughTheWindow

struct HandTintTests {
    @Test func 진행도_0은_검은_방_색이고_1은_우주_색이다() {
        #expect(HandTint.color(progress: 0) == HandTint.darkRoom)
        #expect(HandTint.color(progress: 1) == HandTint.space)
    }

    @Test func 범위를_벗어난_진행도는_양_끝_색으로_잘린다() {
        #expect(HandTint.color(progress: -3) == HandTint.darkRoom)
        #expect(HandTint.color(progress: 7) == HandTint.space)
        #expect(HandTint.color(progress: .nan) == HandTint.darkRoom)
    }

    @Test func 진행도가_오르면_색이_같은_배율로_이어서_밝아진다() {
        var previous = HandTint.color(progress: 0)
        var ratios: [Double] = []
        for step in 1...100 {
            let next = HandTint.color(progress: Double(step) / 100)
            #expect(next.blue > previous.blue)
            #expect(next.red > previous.red)
            ratios.append(next.blue / previous.blue)
            previous = next
        }
        // 어느 구간에서나 같은 배율로 밝아져야 갑자기 바뀌는 곳이 없다.
        #expect((ratios.max() ?? 0) - (ratios.min() ?? 0) < 1e-9)
        #expect((ratios.max() ?? 0) < 1.02)
    }

    @Test func 방_안쪽은_검은_방이다() {
        #expect(HandTint.progress(headX: 0, headZ: 0) == 0)
        #expect(HandTint.progress(headX: 1.0, headZ: 0.5) == 0)
        #expect(HandTint.progress(headX: 0, headZ: 0.8) == 0)
        #expect(HandTint.progress(headX: -1.0, headZ: 1.0) == 0)
    }

    @Test func 바닥_가장자리에_닿으면_완전히_우주다() {
        // 바닥은 원점에서 사방으로 1.5m까지다.
        #expect(HandTint.progress(headX: 0, headZ: -1.5) == 1)
        #expect(HandTint.progress(headX: 1.5, headZ: 0) == 1)
        #expect(HandTint.progress(headX: -1.5, headZ: 0) == 1)
        #expect(HandTint.progress(headX: 0, headZ: 1.5) == 1)
        #expect(HandTint.progress(headX: 0, headZ: -3) == 1)
    }

    @Test func 통창으로_다가가는_동안_끊기지_않고_서서히_오른다() {
        // 방 한가운데(z = 0)에서 시작해 가장자리(z = -1.5)에서 끝난다.
        #expect(HandTint.progress(headX: 0, headZ: 0) == 0)
        #expect(abs(HandTint.progress(headX: 0, headZ: -0.75) - 0.5) < 1e-9)
        var previous = 0.0
        for step in 0...150 {
            let next = HandTint.progress(headX: 0, headZ: -Double(step) * 0.01)
            #expect(next >= previous)
            // 1cm 움직일 때 진행도가 2% 넘게 뛰지 않는다.
            #expect(next - previous < 0.02)
            previous = next
        }
    }

    @Test func 방으로_돌아올_때는_손이_들어오는_지점부터_어두워진다() {
        // 머리는 아직 바닥 끝 0.2m 밖이지만 방을 보고 있어 손은 이미 방 안이다.
        let returning = HandTint.progress(headX: 0, headZ: -1.7, facingRoom: 1)
        #expect(returning < 1)
        // 같은 자리에서 우주 쪽을 보고 있으면 그대로 우주 색이다.
        #expect(HandTint.progress(headX: 0, headZ: -1.7, facingRoom: 0) == 1)
        // 머리가 바닥 끝 0.4m 밖에 있을 때 손이 막 가장자리에 닿는다.
        #expect(HandTint.progress(headX: 0, headZ: -1.9, facingRoom: 1) == 1)
    }

    @Test func 나갈_때의_전환은_시선_보정의_영향을_받지_않는다() {
        for step in 0...150 {
            let z = -Double(step) * 0.01
            #expect(HandTint.progress(headX: 0, headZ: z, facingRoom: 0) == HandTint.progress(headX: 0, headZ: z))
            // 우주 쪽을 보고 있으면(음수) 보정하지 않는다.
            #expect(HandTint.progress(headX: 0, headZ: z, facingRoom: -1) == HandTint.progress(headX: 0, headZ: z))
        }
    }
}
