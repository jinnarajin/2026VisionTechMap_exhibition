import Accelerate
import AVFoundation
import OSLog
import Synchronization

nonisolated enum HandOrbInputStatus {
    case stopped, starting, receiving, noInput, denied, failed
}

@MainActor
protocol HandOrbLevelSource {
    /// 구의 시각 반응용. 버퍼가 잠깐 비어도 값을 유지한다.
    var inputRMS: Float { get }
    /// 발화 판정용. 실제 버퍼에서 나온 측정이 있을 때만 count가 올라간다.
    var measurement: (count: Int, rms: Float) { get }
    var inputStatus: HandOrbInputStatus { get }
    func start()
    func stop()
}

@MainActor
final class HandOrbMicrophone: HandOrbLevelSource {
    private let logger = Logger(subsystem: "ThroughTheWindow", category: "HandOrbMicrophone")
    private var task: Task<Void, Never>?
    private var engine: AVAudioEngine?
    private var sessionIsActive = false
    private(set) var inputRMS: Float = 0
    // count는 세션이 바뀌어도 줄지 않는다. 읽는 쪽이 새 측정인지 구분하는 데 쓴다.
    private(set) var measurement: (count: Int, rms: Float) = (0, 0)
    private(set) var inputStatus = HandOrbInputStatus.stopped

    func start() {
        guard task == nil else { return }
        inputRMS = 0
        inputStatus = .starting
        task = Task { [weak self] in
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard !Task.isCancelled, let self else { return }
            guard allowed else {
                self.logger.debug("마이크 권한 거부")
                self.inputStatus = .denied
                return
            }

            do {
                let peaks = try self.startInput()
                var emptyWindows = 0
                #if DEBUG
                var reportCount = 0
                var debugPeak: Float?
                #endif
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(1.0 / 15))
                    guard self.engine?.isRunning == true else {
                        self.logger.debug("마이크 입력 엔진 중지")
                        self.closeInput()
                        self.inputStatus = .failed
                        return
                    }
                    let level = peaks.take()
                    if let level {
                        emptyWindows = 0
                        self.inputRMS = level
                        self.measurement = (self.measurement.count + 1, level)
                        self.inputStatus = .receiving
                    } else {
                        // 버퍼 전달이 한두 구간 늦어져도 구가 순간적으로 줄지 않게 한다.
                        emptyWindows += 1
                        if emptyWindows >= 3 {
                            self.inputRMS = 0
                            self.inputStatus = .noInput
                        }
                    }
                    #if DEBUG
                    if let level { debugPeak = max(debugPeak ?? 0, level) }
                    reportCount += 1
                    if reportCount == 15 {
                        if let debugPeak {
                            self.logger.debug("최근 1초 최대 입력 RMS: \(debugPeak, privacy: .public)")
                        } else {
                            self.logger.debug("최근 1초 동안 유효한 마이크 입력 버퍼가 없습니다")
                        }
                        reportCount = 0
                        debugPeak = nil
                    }
                    #endif
                }
            } catch is CancellationError {
                // 화면에서 구를 숨길 때 stop()이 입력을 먼저 정리한다.
            } catch {
                self.logger.debug("마이크 시작 실패: \(error.localizedDescription, privacy: .public)")
                self.closeInput()
                self.inputStatus = .failed
            }
        }
    }

    func stop() {
        guard let task else { return }
        task.cancel()
        self.task = nil
        closeInput()
    }

    private func startInput() throws -> OrbInputPeaks {
        let session = AVAudioSession.sharedInstance()
        // 시스템의 다른 소리를 끊지 않고 일반 마이크 입력을 연다.
        try session.setCategory(.playAndRecord, mode: .default, options: .mixWithOthers)
        try session.setActive(true)
        sessionIsActive = true

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              format.commonFormat == .pcmFormatFloat32 else {
            throw InputError.invalidFormat
        }

        let peaks = OrbInputPeaks()
        // 콜백 안에서 첫 채널의 RMS를 계산하고 최대값만 공유한다.
        let measure: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void = { buffer, _ in
            guard buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] else { return }
            var rms: Float = 0
            vDSP_rmsqv(samples, vDSP_Stride(buffer.stride), &rms, vDSP_Length(buffer.frameLength))
            peaks.offer(rms)
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: nil, block: measure)
        self.engine = engine
        try engine.start()
        logger.debug("마이크 입력 측정 시작")
        return peaks
    }

    private func closeInput() {
        inputRMS = 0
        inputStatus = .stopped
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
            logger.debug("마이크 입력 측정 종료")
        }
        if sessionIsActive {
            sessionIsActive = false
            do {
                try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            } catch {
                logger.debug("오디오 세션 비활성화 실패: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private nonisolated enum InputError: LocalizedError {
        case invalidFormat

        var errorDescription: String? { "마이크 입력 포맷을 사용할 수 없습니다." }
    }
}

private nonisolated final class OrbInputPeaks: Sendable {
    private let maximum = Atomic<UInt32>(0)

    func offer(_ rms: Float) {
        guard rms.isFinite, rms >= 0 else { return }
        // 양수 Float의 비트 순서를 사용한다. 0은 버퍼 미수신으로 예약한다.
        let encoded = abs(rms).bitPattern + 1
        var previous = maximum.load(ordering: .relaxed)
        while encoded > previous {
            let result = maximum.compareExchange(expected: previous, desired: encoded, ordering: .relaxed)
            if result.exchanged { return }
            previous = result.original
        }
    }

    func take() -> Float? {
        let encoded = maximum.exchange(0, ordering: .relaxed)
        return encoded == 0 ? nil : Float(bitPattern: encoded - 1)
    }
}
