import Foundation
import Testing
@testable import ThroughTheWindow

/// 합성 RMS로 발화·무음 상태 전이를 확인한다. 마이크와 손 추적은 쓰지 않는다.
struct HandOrbListeningTests {
    private let step = 1.0 / 15
    private let loud: Float = 0.1
    private let quiet: Float = 0.001
    /// 완료까지 필요한 무음 시간. 설정값이 바뀌어도 테스트가 따라가게 한다.
    private let silence = HandOrbSettings.silenceDuration

    /// 15Hz 간격으로 같은 값을 넣고, 그동안 나온 완료 횟수와 끝난 시각을 돌려준다.
    private func feed(_ listening: inout HandOrbListening, rms: Float, seconds: Double, from start: Double) -> (completions: Int, end: Double) {
        var completions = 0
        var time = start
        for _ in 0..<Int((seconds / step).rounded()) {
            time += step
            if listening.observe(rms: rms, now: time) == .completed { completions += 1 }
        }
        return (completions, time)
    }

    /// 자세를 잡고 조용한 0.5초가 지난 상태. 실제로도 구가 뜬 뒤에 말을 시작한다.
    private func begin() -> (listening: HandOrbListening, time: Double) {
        var listening = HandOrbListening()
        _ = listening.setPose(held: true)
        let time = feed(&listening, rms: quiet, seconds: 0.5, from: 0).end
        return (listening, time)
    }

    @Test func 첫_발화_전에는_조용해도_완료되지_않는다() {
        var listening = HandOrbListening()
        #expect(listening.setPose(held: true) == .started)
        let result = feed(&listening, rms: quiet, seconds: 10, from: 0)
        #expect(result.completions == 0)
        #expect(listening.phase == .waitingForSpeech)
    }

    @Test func 발화_후_무음_시간이_지나면_한_번만_완료된다() {
        var (listening, start) = begin()
        var result = feed(&listening, rms: loud, seconds: 1, from: start)
        #expect(listening.phase == .heardSpeech)

        // 무음 시간에서 두 구간 모자란 곳까지는 듣는 중이다.
        let frames = (silence / step).rounded()
        result = feed(&listening, rms: quiet, seconds: (frames - 2) * step, from: result.end)
        #expect(result.completions == 0)
        #expect(listening.phase == .heardSpeech)

        // 마지막 구간에서 연속 무음이 무음 시간에 닿는다.
        result = feed(&listening, rms: quiet, seconds: 2 * step, from: result.end)
        #expect(result.completions == 1)
        #expect(listening.phase == .completed)

        // 완료 뒤에는 조용하든 말하든 다시 완료되지 않는다.
        result = feed(&listening, rms: quiet, seconds: 5, from: result.end)
        #expect(result.completions == 0)
        result = feed(&listening, rms: loud, seconds: 1, from: result.end)
        #expect(listening.phase == .completed)
    }

    @Test func 무음_시간_전에_다시_말하면_완료가_늦춰진다() {
        var (listening, start) = begin()
        var result = feed(&listening, rms: loud, seconds: 1, from: start)
        result = feed(&listening, rms: quiet, seconds: silence * 0.75, from: result.end)
        result = feed(&listening, rms: loud, seconds: 0.2, from: result.end)
        #expect(listening.silence == 0)

        result = feed(&listening, rms: quiet, seconds: silence - 0.2, from: result.end)
        #expect(result.completions == 0)
        result = feed(&listening, rms: quiet, seconds: 0.3, from: result.end)
        #expect(result.completions == 1)
    }

    @Test func 기준_이상_측정이_세_번_쌓여야_발화로_본다() {
        var (listening, start) = begin()
        _ = listening.observe(rms: loud, now: start + 0.1)
        _ = listening.observe(rms: loud, now: start + 0.2)
        #expect(listening.phase == .waitingForSpeech)
        _ = listening.observe(rms: loud, now: start + 0.3)
        #expect(listening.phase == .heardSpeech)
    }

    @Test func 입력이_끊긴_시간은_무음으로_세지_않는다() {
        var (listening, start) = begin()
        let result = feed(&listening, rms: loud, seconds: 1, from: start)

        // 10초 동안 측정이 하나도 없다가(입력 미수신·권한 거부) 조용한 측정이 하나 온다.
        #expect(listening.observe(rms: quiet, now: result.end + 10) == nil)
        #expect(listening.phase == .heardSpeech)
        #expect(listening.silence == 0)
    }

    @Test func 완료_후_자세를_풀었다가_다시_모아야_새로_시작한다() {
        var (listening, start) = begin()
        var result = feed(&listening, rms: loud, seconds: 1, from: start)
        result = feed(&listening, rms: quiet, seconds: 3.2, from: result.end)
        #expect(listening.phase == .completed)

        // 자세를 유지하고 있으면 다시 시작하지 않는다.
        #expect(listening.setPose(held: true) == nil)
        #expect(listening.phase == .completed)

        // 완료 뒤에 푸는 것은 취소가 아니다.
        #expect(listening.setPose(held: false) == nil)
        #expect(listening.setPose(held: true) == .started)
        #expect(listening.phase == .waitingForSpeech)
        #expect(listening.voicedReports == 0)
        #expect(listening.silence == 0)
    }

    @Test func 완료_전에_자세를_풀면_취소된다() {
        var (listening, start) = begin()
        _ = feed(&listening, rms: loud, seconds: 1, from: start)
        #expect(listening.setPose(held: false) == .cancelled)
        #expect(listening.phase == .idle)
    }

    @Test func 다른_사람의_작은_말소리가_이어져도_무음_시간_뒤_완료된다() {
        var listening = HandOrbListening()
        _ = listening.setPose(held: true)
        // 착용자는 0.1로 말하고, 옆 사람 목소리는 그 20% 크기로 계속 들어온다.
        var result = feed(&listening, rms: 0.02, seconds: 2, from: 0)
        #expect(listening.phase == .waitingForSpeech)
        result = feed(&listening, rms: loud, seconds: 2, from: result.end)
        #expect(listening.phase == .heardSpeech)
        result = feed(&listening, rms: 0.02, seconds: silence - 0.2, from: result.end)
        #expect(result.completions == 0)
        result = feed(&listening, rms: 0.02, seconds: 0.4, from: result.end)
        #expect(result.completions == 1)
    }

    @Test func 시작하자마자_말해도_말_사이의_틈에서_기준이_내려와_발화로_잡힌다() {
        var listening = HandOrbListening()
        _ = listening.setPose(held: true)
        var time = 0.0
        // 첫 측정부터 큰 목소리가 들어오고, 음절 사이에 작은 틈이 있다.
        for _ in 0..<8 {
            time = feed(&listening, rms: loud, seconds: 3 * step, from: time).end
            time = feed(&listening, rms: 0.01, seconds: step, from: time).end
        }
        #expect(listening.phase == .heardSpeech)
    }

    @Test func 꾸준한_주변_소리만으로는_발화가_되지_않는다() {
        var listening = HandOrbListening()
        _ = listening.setPose(held: true)
        // 처음부터 0.02 크기의 소리가 이어지면 주변 소리로 보고 기준이 그 위로 올라간다.
        let result = feed(&listening, rms: 0.02, seconds: 10, from: 0)
        #expect(result.completions == 0)
        #expect(listening.phase == .waitingForSpeech)
        #expect(listening.threshold > 0.02)
    }

    @Test func 띄엄띄엄_난_큰_소리는_발화로_쌓이지_않는다() {
        var listening = HandOrbListening()
        _ = listening.setPose(held: true)
        var time = 0.0
        for _ in 0..<5 {
            // 큰 소리가 한 번 나고 2초 동안 조용하다.
            time += step
            _ = listening.observe(rms: loud, now: time)
            time = feed(&listening, rms: quiet, seconds: 2, from: time).end
        }
        #expect(listening.phase == .waitingForSpeech)
    }

    @Test func 말을_멈춘_뒤_주변_말소리가_이어져도_기준이_무너지지_않는다() {
        // 실기 로그의 크기를 따랐다: 착용자 0.1 안팎, 이후 주변 사람 0.02~0.035가 계속 들어온다.
        var (listening, time) = begin()
        time = feed(&listening, rms: 0.1, seconds: 2, from: time).end
        var completions = 0
        let others: [Float] = [0.02, 0.035, 0.025, 0.03, 0.022, 0.034]
        for index in 0..<60 {
            time += step
            if listening.observe(rms: others[index % others.count], now: time) == .completed { completions += 1 }
        }
        #expect(completions == 1)
        #expect(listening.threshold > 0.035)
    }

    @Test func 조금_작게_이어_말해도_발화로_유지된다() {
        var (listening, time) = begin()
        time = feed(&listening, rms: 0.1, seconds: 2, from: time).end
        // 착용자가 원래 크기의 60%로 계속 말한다.
        let result = feed(&listening, rms: 0.06, seconds: 5, from: time)
        #expect(result.completions == 0)
        #expect(listening.silence == 0)
    }
}
