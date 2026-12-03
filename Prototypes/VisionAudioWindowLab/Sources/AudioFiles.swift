import Foundation
import AVFoundation
import CryptoKit

enum AudioFiles {
    /// Stream all frames; measurements describe amplitude, not intelligibility or legal anonymity.
    static func analyze(_ url: URL, wav: URL? = nil, progress: ((Double) -> Void)? = nil) throws -> (Quality, Double, Double, UInt32) {
        let input = try AVAudioFile(forReading: url)
        let f = input.processingFormat
        guard input.length > 0 else { throw NSError(domain: "AudioFiles", code: 1, userInfo: [NSLocalizedDescriptionKey: "빈 음성 파일입니다."]) }
        var output: AVAudioFile?
        if let wav {
            output = try AVAudioFile(forWriting: wav, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: f.sampleRate, AVNumberOfChannelsKey: f.channelCount, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false], commonFormat: .pcmFormatFloat32, interleaved: false)
        }
        let buffer = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 8192)!
        var count = 0.0, sum = 0.0, peak = 0.0, clipped = 0.0, silent = 0.0
        var lastProgress = -1
        while input.framePosition < input.length {
            try Task.checkCancellation()
            try input.read(into: buffer)
            guard buffer.frameLength > 0, let data = buffer.floatChannelData else { throw NSError(domain: "AudioFiles", code: 2, userInfo: [NSLocalizedDescriptionKey: "음성 디코딩 실패"] ) }
            for channel in 0..<Int(f.channelCount) { for frame in 0..<Int(buffer.frameLength) {
                let v = Double(data[channel][frame]); guard v.isFinite else { throw NSError(domain: "AudioFiles", code: 3) }
                peak = max(peak, abs(v)); sum += v*v; count += 1
                if abs(v) >= 0.999 { clipped += 1 }; if abs(v) < 0.001 { silent += 1 }
            } }
            try output?.write(from: buffer)
            let percent = Int(Double(input.framePosition)/Double(input.length)*100)
            if percent != lastProgress { progress?(Double(percent)/100); lastProgress = percent }
        }
        if #available(macOS 15.0, *) { output?.close() }
        output = nil
        return (Quality(peak: peak, rms: sqrt(sum/count), clippedFraction: clipped/count, silentFraction: silent/count), Double(input.length)/f.sampleRate, f.sampleRate, f.channelCount)
    }
    static func playbackGain(rms: Double, maximum: Double) -> Double {
        guard rms.isFinite, rms > 0 else { return 1 }
        return min(maximum, max(1, 0.071 / rms))
    }

    static func limitedPlaybackSample(_ sample: Float, gain: Double) -> Float {
        let amplified = Double(sample) * gain
        let magnitude = abs(amplified)
        // Leave ordinary speech linear and compress peaks smoothly toward −1 dBFS.
        let limited = magnitude <= 0.5 ? magnitude : 0.5 + 0.39 * tanh((magnitude - 0.5) / 0.39)
        return Float(amplified < 0 ? -limited : limited)
    }

    static func renderLouderPlayback(_ source: URL, to destination: URL, gain: Double) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
            throw NSError(domain: "AudioFiles", code: 2)
        }
        let output = try AVAudioFile(forWriting: destination, settings: format.settings)
        while input.framePosition < input.length {
            try Task.checkCancellation()
            try input.read(into: buffer)
            guard buffer.frameLength > 0, let data = buffer.floatChannelData else {
                throw NSError(domain: "AudioFiles", code: 2)
            }
            for channel in 0..<Int(format.channelCount) {
                for frame in 0..<Int(buffer.frameLength) {
                    data[channel][frame] = limitedPlaybackSample(data[channel][frame], gain: gain)
                }
            }
            try output.write(from: buffer)
        }
        if #available(macOS 15.0, *) { output.close() }
    }

    static func hash(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        var h = SHA256()
        while let data = try handle.read(upToCount: 65536), !data.isEmpty { try Task.checkCancellation(); h.update(data: data) }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
