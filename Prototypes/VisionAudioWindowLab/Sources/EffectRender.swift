import Foundation
import AVFoundation
/// No microphone or speaker rendering. Stream the SAME saved take through the effect graph.
enum EffectRender {
    static func render(source:URL,destination:URL,tuning:Tuning,roomMixOverride: Float? = nil) throws {
        let input=try AVAudioFile(forReading:source)
        guard input.length>0, input.processingFormat.channelCount==1 else{throw NSError(domain:"Isolation",code:1)}
        guard judy_make_reverb() != nil, judy_make_delay() != nil, judy_audio_graph_available() else {
            throw NSError(domain: "Karaoke", code: 12, userInfo: [
                NSLocalizedDescriptionKey: "Apple 오디오 유닛을 사용할 수 없어 파일 효과를 렌더링하지 못했습니다."
            ])
        }
        let service=KaraokeService(),player=AVAudioPlayerNode(),format=input.processingFormat
        service.engine.attach(player)
        var t=tuning;t.karaokeStage=2
        try service.prepareGraph(source:player,format:format,url:destination,tuning:t,recordInput:false,roomMixOverride:roomMixOverride)
        try service.engine.enableManualRenderingMode(.offline,format:format,maximumFrameCount:4096)
        let output=try AVAudioFile(forWriting:destination,settings:format.settings)
        let b=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:4096)!
        defer {service.stop();if #available(macOS 15.0,*){output.close()}}
        player.scheduleFile(input,at:nil);try service.engine.start();player.play()
        let total=input.length+AVAudioFramePosition(format.sampleRate*2)
        var retries=0
        while service.engine.manualRenderingSampleTime<total {
            try Task.checkCancellation()
            let n=AVAudioFrameCount(min(4096,total-service.engine.manualRenderingSampleTime))
            switch try service.engine.renderOffline(n,to:b) {
            case .success:try output.write(from:b);retries=0
            case .cannotDoInCurrentContext:retries += 1;if retries>100{throw NSError(domain:"Isolation",code:2)}
            default:throw NSError(domain:"Isolation",code:3,userInfo:[NSLocalizedDescriptionKey:"효과 적용본 생성 중 입력 부족 또는 렌더 오류"])
            }
        }
    }
}


extension EffectRender {
    static func checkSyntheticSignal(in root: URL, tuning: Tuning) throws -> String {
        let input = root.appending(path: "Temp-\(UUID()).caf")
        let rendered = root.appending(path: "Temp-\(UUID()).caf")
        defer {
            try? FileManager.default.removeItem(at: input)
            try? FileManager.default.removeItem(at: rendered)
        }
        let rate = 48_000.0
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 12_000)!
        buffer.frameLength = 12_000
        let samples = buffer.floatChannelData![0]
        for index in 0..<Int(buffer.frameLength) {
            samples[index] = Float(0.15 * sin(2 * .pi * 440 * Double(index) / rate))
        }
        let file = try AVAudioFile(forWriting: input, settings: format.settings)
        try file.write(from: buffer)
        file.close()
        let before = try AudioFiles.hash(input)
        try render(source: input, destination: rendered, tuning: tuning)
        let (quality, _, _, _) = try AudioFiles.analyze(rendered)
        let result = try AVAudioFile(forReading: rendered)
        let data = AVAudioPCMBuffer(pcmFormat: result.processingFormat, frameCapacity: 24_000)!
        try result.read(into: data)
        let values = UnsafeBufferPointer(start: data.floatChannelData![0], count: Int(data.frameLength))
        let delayedFrames = Int(rate * tuning.karaokeDelay)
        guard values.prefix(delayedFrames - 256).allSatisfy({ abs($0) < 0.00001 }),
              values.dropFirst(delayedFrames).contains(where: { abs($0) > 0.0005 }),
              try AudioFiles.hash(input) == before else {
            throw problem("지연 시작·출력·원본 해시 검사 불일치")
        }
        let adjusted = root.appending(path: "Temp-\(UUID()).caf")
        defer { try? FileManager.default.removeItem(at: adjusted) }
        try render(source: input, destination: adjusted, tuning: tuning, roomMixOverride: 30)
        let tailStart = AVAudioFramePosition((0.25 + tuning.karaokeDelay + 0.08) * rate)
        func tailLevel(_ url: URL, limit: Double) throws -> Double {
            let rms = try AudioFiles.analyze(url).0.rms
            let gain = AudioFiles.playbackGain(rms: rms, maximum: limit)
            let audio = try AVAudioFile(forReading: url)
            audio.framePosition = tailStart
            let tail = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 24_000)!
            try audio.read(into: tail)
            guard let channel = tail.floatChannelData?[0], tail.frameLength > 0 else {
                throw problem("잔향 측정 버퍼 없음")
            }
            let samples = UnsafeBufferPointer(start: channel, count: Int(tail.frameLength))
            let energy = samples.reduce(0.0) { sum, value in
                let sample = Double(AudioFiles.limitedPlaybackSample(value, gain: gain))
                return sum + sample * sample
            }
            return sqrt(energy / Double(samples.count))
        }
        let previousTail = try tailLevel(rendered, limit: 32)
        let adjustedTail = try tailLevel(adjusted, limit: 12)
        let comparison = String(format: " · 문장 잔향 RMS 80%% %.6f → 30%% %.6f", previousTail, adjustedTail)
        return "파일 신호 진단 통과 · 48kHz 모노 입력 · 지연 전 무출력 · 지연 후 효과 출력 · 입력 해시 일치 · " +
            String(format: "출력 피크 %.5f", quality.peak) + comparison
    }
}
