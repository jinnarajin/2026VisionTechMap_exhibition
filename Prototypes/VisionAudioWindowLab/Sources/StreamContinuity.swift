import Foundation

/// Per-tap value state; read only after the engine and taps have stopped.
/// Timestamp gaps and exact zeros describe transport/data, not a speech-quality verdict.
struct StreamContinuity:Codable {
    var buffers=0
    var frames:Int64=0
    var timestampChecks=0
    var timestampDiscontinuities=0
    var missingFrames:Int64=0
    var overlappingFrames:Int64=0
    var maximumZeroRun=0
    private(set) var peak: Float?
    private(set) var fullScaleSamples: Int?
    private(set) var largestSampleStep: Float?
    private(set) var largestSampleStepFrame: Int64?
    private var previousSample: Float?
    private var expected:Int64?
    private var zeroRun=0
    private(set) var completedZeroRuns: [Int: Int]?
    mutating func observe(sampleTime:Int64?,samples:UnsafePointer<Float>,count:Int) {
        let firstFrame = frames
        if sampleTime == nil || sampleTime != expected { previousSample = nil }
        if let sampleTime {
            if let expected {
                timestampChecks += 1
                let delta=sampleTime-expected
                if delta != 0 {timestampDiscontinuities += 1;if delta>0{missingFrames += delta}else{overlappingFrames -= delta}}
            }
            expected=sampleTime+Int64(count)
        }else{expected=nil}
        buffers += 1;frames += Int64(count)
        for i in 0..<count {
            let sample = samples[i]
            peak = max(peak ?? 0, abs(sample))
            if abs(sample) >= 1 { fullScaleSamples = (fullScaleSamples ?? 0) + 1 }
            if let previousSample {
                let step = abs(sample - previousSample)
                if step > (largestSampleStep ?? 0) {
                    largestSampleStep = step
                    largestSampleStepFrame = firstFrame + Int64(i)
                }
            }
            previousSample = sample
            if sample == 0 {
                zeroRun += 1
                maximumZeroRun = max(maximumZeroRun, zeroRun)
            } else if zeroRun > 0 {
                if zeroRun == 1024 || zeroRun == 2048 {
                    if completedZeroRuns == nil { completedZeroRuns = [:] }
                    completedZeroRuns?[zeroRun, default: 0] += 1
                }
                zeroRun = 0
            }
        }
    }

    func signalSummary(rate: Double) -> String {
        let time = Double(largestSampleStepFrame ?? 0) / rate
        return String(format: "피크 %.4f · 풀스케일 샘플 %lld · 최대 샘플 변화 %.4f @ %.3fs · 최대 연속 0 %lld프레임 · 1024/2048프레임 0 구간 %lld/%lld회 · 누락 %lld프레임 · 겹침 %lld프레임",
                      peak ?? 0, Int64(fullScaleSamples ?? 0), largestSampleStep ?? 0, time,
                      Int64(maximumZeroRun), Int64(completedZeroRuns?[1024] ?? 0),
                      Int64(completedZeroRuns?[2048] ?? 0), missingFrames, overlappingFrames)
    }
}
struct StreamReport:Codable {
    var sampleRate:Double
    var input:StreamContinuity
    var output:StreamContinuity
    var softerTail:Bool
    var scope="탭 타임스탬프 불연속·연속 0 샘플 검사. 0 구간은 실제 침묵·음성 억제도 포함할 수 있어 오류나 AEC 원인의 확정이 아님. 출력 탭 이후 하드웨어 누락은 측정하지 않음."
    var summary:String {
        "입력 타임스탬프 불연속 \(input.timestampDiscontinuities)회(검사 \(input.timestampChecks)회), 출력 \(output.timestampDiscontinuities)회(검사 \(output.timestampChecks)회) · 입력 연속 0 최대 \(String(format:"%.1f",Double(input.maximumZeroRun)/sampleRate*1000))ms · 부드러운 잔향=\(softerTail)"
    }
}
