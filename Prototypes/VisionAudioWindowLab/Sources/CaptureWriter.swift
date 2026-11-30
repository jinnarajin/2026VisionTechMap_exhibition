import Foundation
import AVFoundation

struct SampleRing {
    private var storage: [Float]
    private var cursor = 0
    private(set) var count = 0
    init(capacity: Int) { storage = [Float](repeating: 0, count: max(1, capacity)) }
    mutating func append(_ pointer: UnsafePointer<Float>, count: Int) {
        for i in 0..<count { storage[cursor] = pointer[i]; cursor = (cursor+1)%storage.count }
        self.count = min(storage.count, self.count+count)
    }
    func snapshot() -> [Float] {
        let start = (cursor-count+storage.count)%storage.count
        return (0..<count).map { storage[(start+$0)%storage.count] }
    }
}

/// One audio producer, one storage consumer. Callback copies into preallocated slots only.
/// close() requires the producer to have stopped; AudioService stops/removes its tap first.
final class CaptureWriter: @unchecked Sendable {
    private let state: OpaquePointer
    private let slots: [AVAudioPCMBuffer]
    private let queue = DispatchQueue(label: "judy.capture.storage", qos: .userInitiated)
    private let queueKey = DispatchSpecificKey<Bool>()
    private var timer: DispatchSourceTimer?
    private var file: AVAudioFile?
    private var history: SampleRing
    private let rate: Double
    private var failure: Error?
    private var reported = false
    var onFailure: ((String) -> Void)?
    init(url: URL, settings: [String: Any], queueCapacity: Int = 64, automaticDrain: Bool = true) throws {
        let writer = try AVAudioFile(forWriting: url, settings: settings)
        file = writer; rate = writer.processingFormat.sampleRate
        history = SampleRing(capacity: Int(rate*20))
        slots = (0..<max(2,queueCapacity)).map { _ in AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 8192)! }
        state = rt_create(Int32(slots.count))!
        queue.setSpecific(key: queueKey, value: true)
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now(), repeating: .milliseconds(3))
        source.setEventHandler { [weak self] in if automaticDrain { self?.drain() } }
        timer = source; source.resume()
    }
    deinit { timer?.cancel(); if DispatchQueue.getSpecific(key: queueKey) == true { drain(); finalize() } else { queue.sync { drain(); finalize() } }; rt_destroy(state) }
    @discardableResult func write(_ buffer: AVAudioPCMBuffer) throws -> Bool {
        let index = rt_reserve(state)
        guard index >= 0 else { return false }
        let target = slots[Int(index)]
        guard buffer.frameLength <= target.frameCapacity, buffer.format == target.format,
              let from = buffer.floatChannelData, let to = target.floatChannelData else { rt_drop(state); return false }
        target.frameLength = buffer.frameLength
        for c in 0..<Int(buffer.format.channelCount) { to[c].update(from: from[c], count: Int(buffer.frameLength)) }
        rt_publish(state)
        return true
    }
    func stopAccepting() { rt_close(state) }
    private func drain() {
        while true {
            let index = rt_front(state); if index < 0 { break }
            let b = slots[Int(index)]
            if failure == nil, let file {
                do { try file.write(from: b); if let data = b.floatChannelData?[0] { history.append(data, count: Int(b.frameLength)) } }
                catch { failure = error }
            }
            rt_consume(state)
        }
        if rt_dropped(state) > 0, failure == nil { failure = NSError(domain: "Capture", code: 2, userInfo: [NSLocalizedDescriptionKey: "저장 대기 버퍼 초과/형식 불일치로 오디오 버퍼 \(rt_dropped(state))개 누락. 완전한 녹음이 아닙니다."]) }
        if let failure, !reported { reported = true; onFailure?(failure.localizedDescription) }
    }
    private func finalize() { if #available(macOS 15.0, *) { file?.close() }; file = nil }
    func close() { stopAccepting(); timer?.cancel(); timer = nil; queue.sync { drain(); finalize() } }
    func closeAsync() async {
        stopAccepting(); timer?.cancel(); timer = nil
        await withCheckedContinuation { continuation in queue.async { self.drain(); self.finalize(); continuation.resume() } }
    }
    func check() throws { try queue.sync { if let failure { throw failure } } }
    func snapshot() -> ([Float], Double) { queue.sync { (history.snapshot(), rate) } }
}
