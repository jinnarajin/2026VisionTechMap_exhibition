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
    /// 새 입력만 막는다. 이미 난 울림은 끝까지 들리게 둔다.
    func stop()
    /// 울림을 기다리지 않고 입력과 출력을 바로 정리한다.
    func shutdown()
    /// 첫 반사음이 들릴 위치. 듣는 사람 머리 기준 좌표(미터, -Z가 정면).
    func setEchoPosition(_ position: SIMD3<Float>)
    #if DEBUG
    /// 최근 1초의 입력·출력 상태 요약. Debug 패널과 콘솔에서만 쓴다.
    var audioDiagnostic: String { get }
    #endif
}

/// 마이크 입력을 재면서, 그 목소리를 공간 잔향으로 되돌려 주는 오디오 엔진.
/// 그래프와 값은 프로토타입 VisionAudioWindowLab(PR #25)의 실기 기본 경로를 따른다.
///
///     마이크(음성 처리) → +6 dB → 입력 믹서 ─(레벨 측정)
///         → 딜레이 50 ms ─┬→ 성당 리버브 → 필터 → 스테레오 출력
///                        └→ 필터 → 구 위치의 공간 음원(HRTF)
///
/// 원래 목소리는 내보내지 않고 지연된 울림만 내보낸다.
@MainActor
final class HandOrbVoiceEcho: HandOrbLevelSource {
    private let logger = Logger(subsystem: "ThroughTheWindow", category: "HandOrbVoiceEcho")
    private var task: Task<Void, Never>?
    private var tailTask: Task<Void, Never>?
    private var engine: AVAudioEngine?
    private var inputMixer: AVAudioMixerNode?
    private var reflection: AVAudioMixerNode?
    private let peaks = OrbInputPeaks()
    private var sessionIsActive = false
    private var echoPosition = SIMD3<Float>(0, -0.3, -0.5)
    private(set) var inputRMS: Float = 0
    // count는 세션이 바뀌어도 줄지 않는다. 읽는 쪽이 새 측정인지 구분하는 데 쓴다.
    private(set) var measurement: (count: Int, rms: Float) = (0, 0)
    private(set) var inputStatus = HandOrbInputStatus.stopped

    #if DEBUG
    private(set) var audioDiagnostic = "오디오 대기"
    private let outputPeaks = OrbInputPeaks()
    private var openedAt: TimeInterval?
    private var firstBufferDelay: TimeInterval?
    private var recoveryTotal = 0
    private var secondInputPeak: Float = 0
    private var windowsInSecond = 0

    /// 1초마다 입력 버퍼 수, 입력·출력 최대 크기, 엔진 상태를 요약해 남긴다.
    private func reportSecond(level: Float?) {
        if let level {
            secondInputPeak = max(secondInputPeak, level)
            if firstBufferDelay == nil, let openedAt {
                firstBufferDelay = ProcessInfo.processInfo.systemUptime - openedAt
                note(String(format: "첫 입력 버퍼 도착 · 엔진 시작 후 %.2f초", firstBufferDelay ?? 0))
            }
        }
        windowsInSecond += 1
        guard windowsInSecond >= 15 else { return }
        windowsInSecond = 0
        let buffers = peaks.takeCount()
        let output = outputPeaks.take()
        _ = outputPeaks.takeCount()
        let running = engine?.isRunning == true
        let first = firstBufferDelay.map { String(format: "%.2f초", $0) } ?? "아직 없음"
        let outputText = output.map { String(format: "%.4f", $0) } ?? "없음"
        audioDiagnostic = "엔진 \(running ? "실행" : "정지") · 입력 \(buffers)개/초 · 울림 출력 \(outputText) · 복구 \(recoveryTotal)회"
        note(String(format: "1초 요약 · 엔진 \(running ? "실행" : "정지") · 입력 버퍼 \(buffers)개 · 입력 최대 %.4f · 울림 출력 최대 \(outputText) · 첫 버퍼 \(first) · 복구 \(recoveryTotal)회", secondInputPeak))
        secondInputPeak = 0
    }
    #endif

    func start() {
        guard task == nil else { return }
        tailTask?.cancel()
        tailTask = nil
        inputRMS = 0
        inputStatus = .starting
        task = Task { [weak self] in
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard !Task.isCancelled, let self else { return }
            guard allowed else {
                self.note("마이크 권한 거부")
                self.inputStatus = .denied
                return
            }

            do {
                if let engine = self.engine, engine.isRunning {
                    // 이전 울림이 남아 있는 엔진을 그대로 이어 쓴다.
                    _ = self.peaks.take()
                    self.inputMixer?.outputVolume = 1
                    self.note("울림 엔진 이어 쓰기")
                } else {
                    self.closeEngine()
                    try self.openEngine()
                }
                var emptyWindows = 0
                var recoveries = 0
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(1.0 / 15))
                    // 음성 처리를 켠 엔진은 시작 직후 스스로 멈추는 일이 있다(프로토타입 실기 로그).
                    // 멈췄거나 1초 넘게 버퍼가 없으면 다시 살린다.
                    let stopped = self.engine?.isRunning != true
                    if stopped || emptyWindows >= 15 {
                        recoveries += 1
                        guard recoveries <= HandOrbSettings.echoRecoveryLimit else {
                            self.note("오디오 엔진 복구 한도 초과")
                            self.closeEngine()
                            self.inputStatus = .failed
                            return
                        }
                        self.note("오디오 엔진 \(stopped ? "정지" : "버퍼 없음") · 복구 \(recoveries)회째")
                        #if DEBUG
                        self.recoveryTotal += 1
                        #endif
                        try self.recoverEngine()
                        emptyWindows = 0
                        continue
                    }
                    let level = self.peaks.take()
                    #if DEBUG
                    self.reportSecond(level: level)
                    #endif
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
                }
            } catch is CancellationError {
                // stop()과 shutdown()이 입력을 먼저 정리한다.
            } catch {
                self.note("오디오 시작 실패: \(error.localizedDescription)")
                self.closeEngine()
                self.inputStatus = .failed
            }
        }
    }

    func stop() {
        guard let task else { return }
        task.cancel()
        self.task = nil
        inputRMS = 0
        inputStatus = .stopped
        guard engine?.isRunning == true else {
            closeEngine()
            return
        }
        // 새 목소리는 막고, 이미 딜레이와 리버브에 들어간 소리만 사라질 때까지 둔다.
        inputMixer?.outputVolume = 0
        tailTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(HandOrbSettings.echoTailDuration))
            guard !Task.isCancelled, let self else { return }
            self.tailTask = nil
            self.closeEngine()
        }
    }

    func shutdown() {
        task?.cancel()
        task = nil
        tailTask?.cancel()
        tailTask = nil
        inputRMS = 0
        inputStatus = .stopped
        closeEngine()
    }

    func setEchoPosition(_ position: SIMD3<Float>) {
        guard position.x.isFinite, position.y.isFinite, position.z.isFinite else { return }
        echoPosition = position
        reflection?.position = AVAudio3DPoint(x: position.x, y: position.y, z: position.z)
    }

    private func openEngine() throws {
        let session = AVAudioSession.sharedInstance()
        #if targetEnvironment(simulator)
        // 시뮬레이터는 Mac 스피커와 마이크라 음성 처리 없이 레벨만 잰다.
        try session.setCategory(.playAndRecord, mode: .default, options: .mixWithOthers)
        #else
        // 스피커로 나간 울림이 마이크로 되돌아오지 않게 시스템 음성 처리(AEC)를 쓴다.
        try session.setCategory(.playAndRecord, mode: .voiceChat)
        try session.setPreferredSampleRate(HandOrbSettings.echoSampleRate)
        #endif
        try session.setActive(true)
        sessionIsActive = true

        let engine = AVAudioEngine()
        let input = engine.inputNode
        #if !targetEnvironment(simulator)
        try input.setVoiceProcessingEnabled(true)
        input.isVoiceProcessingBypassed = false
        // 음량을 자동으로 고르게 하지 않고 말한 크기 그대로 울리게 한다.
        input.isVoiceProcessingAGCEnabled = false
        #endif
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: HandOrbSettings.echoSampleRate,
                                       channels: 1, interleaved: false),
              let stereo = AVAudioFormat(standardFormatWithSampleRate: HandOrbSettings.echoSampleRate, channels: 2) else {
            throw InputError.invalidFormat
        }

        let inputGain = AVAudioUnitEQ(numberOfBands: 0)
        let inputMixer = AVAudioMixerNode()
        let delay = AVAudioUnitDelay()
        let reverb = AVAudioUnitReverb()
        let reverbFilter = AVAudioUnitEQ(numberOfBands: 2)
        let reverbOutput = AVAudioMixerNode()
        let reflectionFilter = AVAudioUnitEQ(numberOfBands: 2)
        let reflection = AVAudioMixerNode()
        let environment = AVAudioEnvironmentNode()
        for node in [inputGain, inputMixer, delay, reverb, reverbFilter, reverbOutput,
                     reflectionFilter, reflection, environment] as [AVAudioNode] {
            engine.attach(node)
        }

        inputGain.globalGain = HandOrbSettings.echoInputGainDB
        // 딜레이는 지연된 소리만 내보낸다. 원래 목소리가 바로 겹쳐 들리지 않는다.
        delay.delayTime = HandOrbSettings.echoDelay
        delay.feedback = 0
        delay.wetDryMix = 100
        reverb.loadFactoryPreset(.cathedral)
        reverb.wetDryMix = 100
        for filter in [reverbFilter, reflectionFilter] {
            let lowCut = filter.bands[0], highCut = filter.bands[1]
            lowCut.filterType = .highPass
            lowCut.frequency = HandOrbSettings.echoLowCutHz
            lowCut.bypass = false
            highCut.filterType = .lowPass
            highCut.frequency = HandOrbSettings.echoHighCutHz
            highCut.bypass = false
        }
        // 믹서 음량은 1이 최대라, 1을 넘는 부분은 필터의 게인(dB)으로 올린다.
        let gain = HandOrbSettings.echoVoiceOutput * HandOrbSettings.echoMakeup
        reverbOutput.outputVolume = min(gain, 1)
        reverbFilter.globalGain = gain > 1 ? 20 * log10(gain) : 0
        reflection.outputVolume = gain * HandOrbSettings.echoReflectionLevel

        engine.connect(input, to: inputGain, format: inputFormat)
        engine.connect(inputGain, to: inputMixer, format: inputFormat)
        engine.connect(inputMixer, to: delay, format: mono)
        engine.connect(delay, to: [
            AVAudioConnectionPoint(node: reverb, bus: 0),
            AVAudioConnectionPoint(node: reflectionFilter, bus: 0)
        ], fromBus: 0, format: mono)
        engine.connect(reverb, to: reverbFilter, format: stereo)
        engine.connect(reverbFilter, to: reverbOutput, format: stereo)
        engine.connect(reverbOutput, to: engine.mainMixerNode, format: stereo)
        engine.connect(reflectionFilter, to: reflection, format: mono)
        engine.connect(reflection, to: environment, format: mono)
        engine.connect(environment, to: engine.mainMixerNode, format: stereo)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        reflection.renderingAlgorithm = .HRTF
        reflection.position = AVAudio3DPoint(x: echoPosition.x, y: echoPosition.y, z: echoPosition.z)
        #if targetEnvironment(simulator)
        // 음성 처리가 없는 Mac 스피커로 울림을 내면 마이크로 되돌아와 하울링이 난다.
        engine.mainMixerNode.outputVolume = 0
        #endif

        let peaks = peaks
        // 콜백 안에서 RMS를 계산하고 최대값만 공유한다. 버퍼는 보관하지 않는다.
        let measure: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void = { buffer, _ in
            guard buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] else { return }
            var rms: Float = 0
            vDSP_rmsqv(samples, vDSP_Stride(buffer.stride), &rms, vDSP_Length(buffer.frameLength))
            peaks.offer(rms)
        }
        inputMixer.installTap(onBus: 0, bufferSize: 1024, format: mono, block: measure)
        #if DEBUG
        // 스피커로 실제 나가는 울림의 크기를 잰다. 울림이 나는지 숫자로 확인하기 위한 것이다.
        let outputPeaks = outputPeaks
        let measureOutput: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void = { buffer, _ in
            guard buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] else { return }
            var rms: Float = 0
            vDSP_rmsqv(samples, vDSP_Stride(buffer.stride), &rms, vDSP_Length(buffer.frameLength))
            outputPeaks.offer(rms)
        }
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil, block: measureOutput)
        openedAt = ProcessInfo.processInfo.systemUptime
        firstBufferDelay = nil
        _ = peaks.takeCount()
        #endif

        self.engine = engine
        self.inputMixer = inputMixer
        self.reflection = reflection
        _ = peaks.take()
        engine.prepare()
        try engine.start()
        note("울림 엔진 시작 · 실행=\(engine.isRunning) · 입력 \(inputFormat.sampleRate)Hz/\(inputFormat.channelCount)ch")
    }

    /// 멈춘 엔진을 같은 설정으로 다시 시작하고, 안 되면 처음부터 다시 만든다.
    private func recoverEngine() throws {
        if let engine, !engine.isRunning {
            do {
                try engine.start()
                if engine.isRunning {
                    note("오디오 엔진 재시작 성공")
                    return
                }
            } catch {
                note("오디오 엔진 재시작 실패: \(error.localizedDescription)")
            }
        }
        closeEngine()
        try openEngine()
    }

    private func closeEngine() {
        inputRMS = 0
        if let engine {
            inputMixer?.removeTap(onBus: 0)
            #if DEBUG
            engine.mainMixerNode.removeTap(onBus: 0)
            audioDiagnostic = "오디오 꺼짐"
            #endif
            engine.stop()
            self.engine = nil
            inputMixer = nil
            reflection = nil
            note("울림 엔진 종료")
        }
        if sessionIsActive {
            sessionIsActive = false
            do {
                try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            } catch {
                note("오디오 세션 비활성화 실패: \(error.localizedDescription)")
            }
        }
    }

    private func note(_ message: String) {
        logger.debug("\(message, privacy: .public)")
        #if DEBUG
        // 실기 콘솔에서 듣기 로그와 같은 흐름으로 읽을 수 있게 한다.
        print("[HandOrb] 오디오 · \(message)")
        #endif
    }

    private nonisolated enum InputError: LocalizedError {
        case invalidFormat

        var errorDescription: String? { "마이크 입력 포맷을 사용할 수 없습니다." }
    }
}

private nonisolated final class OrbInputPeaks: Sendable {
    private let maximum = Atomic<UInt32>(0)
    private let count = Atomic<Int>(0)

    /// 마지막으로 읽은 뒤 들어온 버퍼 수.
    func takeCount() -> Int { count.exchange(0, ordering: .relaxed) }

    func offer(_ rms: Float) {
        guard rms.isFinite, rms >= 0 else { return }
        count.add(1, ordering: .relaxed)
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
