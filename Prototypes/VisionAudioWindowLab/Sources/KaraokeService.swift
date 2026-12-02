import AVFoundation
import Foundation

/// Reference: Apple's AVEchoTouch setup(): enable VPIO while stopped, explicit mono I/O,
/// all playback through one main mixer, input tap before app-added effects.
/// Stages 2/3 extend that reference with live mic monitoring (not present in Apple's sample).
final class KaraokeService {
    /// The delay precedes the reverb, so the reverb's dry path is still delayed.
    #if os(visionOS) && !targetEnvironment(simulator)
    static let liveRoomMix: Float = 75
    #else
    static let liveRoomMix: Float = 100
    #endif
    /// Mixer volume stops at 1, so anything above that is applied as gain in the tail filter.
    static let liveOutputGainLimit = 8.0
    var spatialEchoComparison = false
    private var spatialReflection: AVAudioMixerNode?
    private var spatialReflectionFilter: AVAudioUnitEQ?
    private var appliedOutputGain = 0.0
    private let liveTailFilter = AVAudioUnitEQ(numberOfBands: 2)
    private(set) var liveEcho = LiveEchoSettings()

    /// Call before `start` to choose the room, and during a recording to adjust it live.
    func setLiveEcho(_ settings: LiveEchoSettings) {
        let previous = liveEcho
        liveEcho = settings.clamped
        guard liveVoiceMonitor else { return }
        if liveEcho.room != previous.room, let reverb {
            reverb.loadFactoryPreset(liveEcho.room.preset)
            // Loading a preset can reset the mix.
            if outputCheckID == nil { restoreLiveMix() }
        }
        applyLiveTailFilter()
        if let tuning = lastApplied { updateVoiceGain(tuning) }
    }

    private func applyLiveTailFilter() {
        configureTailFilter(liveTailFilter)
        if let spatialReflectionFilter { configureTailFilter(spatialReflectionFilter) }
    }

    private func configureTailFilter(_ filter: AVAudioUnitEQ) {
        let lowCut = filter.bands[0], highCut = filter.bands[1]
        lowCut.filterType = .highPass; lowCut.frequency = Float(liveEcho.lowCutHz); lowCut.bypass = false
        highCut.filterType = .lowPass; highCut.frequency = Float(liveEcho.highCutHz); highCut.bypass = false
    }
    private static let liveDelayMix: Float = 100
    static let simulatorSpeakerMonitorTrim = 2.5
    private static let liveInputGainDB: Float = 6
    private var liveVoiceMonitor = false
    static let simulatorBoostRange = 1.0...6.0
    static let defaultSimulatorBoost = 5.5
    let engine = AVAudioEngine()
    private var reverb: AVAudioUnitReverb?
    private var delay: AVAudioUnitDelay?
    private let inputAdapter = AVAudioMixerNode()
    private let liveInputGain = AVAudioUnitEQ(numberOfBands: 0)
    private let silentInput = AVAudioMixerNode()
    private let voiceGain = AVAudioMixerNode()
    private var simulatorMonitor = false
    private var simulatorMonitorBoost = KaraokeService.defaultSimulatorBoost
    var echoOutputGain: Float { Float(appliedOutputGain) }
    var echoDelayMilliseconds: Double { (delay?.delayTime ?? 0) * 1000 }
    var echoWetMix: Float { delay?.wetDryMix ?? 0 }

    func setSimulatorMonitorBoost(_ boost: Double) {
        guard simulatorMonitor, boost.isFinite else { return }
        simulatorMonitorBoost = min(Self.simulatorBoostRange.upperBound, max(Self.simulatorBoostRange.lowerBound, boost))
        if let tuning = lastApplied { updateVoiceGain(tuning) }
    }

    private func updateVoiceGain(_ tuning: Tuning) {
        let monitorGain = liveVoiceMonitor ? Self.liveOutputGain(tuning, makeup: liveEcho.makeup) : tuning.voiceGain
        var gain = simulatorMonitor ? min(monitorGain, 0.08) * simulatorMonitorBoost : monitorGain
        if usesSimulatorSpeakerMix { gain *= Self.simulatorSpeakerMonitorTrim }
        gain = stage >= 2 ? min(gain, liveVoiceMonitor ? Self.liveOutputGainLimit : 1) : 0
        spatialReflection?.outputVolume = microphoneDelayOnly ? 0 : Float(gain) * 0.25
        appliedOutputGain = gain
        voiceGain.outputVolume = Float(min(gain, 1))
        if liveVoiceMonitor { liveTailFilter.globalGain = gain > 1 ? Float(20 * log10(gain)) : 0 }
    }
    static func liveOutputGain(_ tuning: Tuning, makeup: Double) -> Double {
        min(0.2, max(0, tuning.karaokeMonitor)) * makeup
    }
    private let referencePlayer = AVAudioPlayerNode()
    private let probePlayer = AVAudioPlayerNode()
    private let effectProbePlayer = AVAudioPlayerNode()
    private let effectInput = AVAudioMixerNode()
    private var checkMicFeed: AVAudioMixingDestination?
    private var outputCheckID: UUID?
    private var microphoneDelayOnly = false

    var canCheckLiveOutput: Bool { spatialReflection == nil && liveVoiceMonitor && engine.isRunning && outputCheckID == nil }

    private let backgroundGain = AVAudioMixerNode()
    private var backgroundFile: AVAudioFile?
    private var writer: CaptureWriter?
    private var tapSource: AVAudioNode?
    private var tapped = false
    private var outputTapped = false
    private var inputFrames: Int64 = 0
    private var lastInputReport: Int64 = 0
    private var outputFrames: Int64 = 0
    private var lastOutputReport: Int64 = 0
    private var liveInputWindowMaxRMS: Float = 0
    private var liveOutputWindowMaxRMS: Float = 0
    private var inputContinuity=StreamContinuity()
    private var postAECContinuity = StreamContinuity()
    private var postAECRate: Double?
    private var postAECTapInstalled = false

    var postAECSignalSummary: String? {
        guard let postAECRate, postAECContinuity.frames > 0 else { return nil }
        return postAECContinuity.signalSummary(rate: postAECRate)
    }
    private var outputContinuity=StreamContinuity()
    var inputMonitorRate: Double { ioFormat?.sampleRate ?? 48_000 }
    private(set) var outputMonitorRate: Double = 48_000
    private(set) var softerTail=false
    private var lastApplied:Tuning?
    private var roomMixOverride: Float?
    var streamReport:StreamReport {StreamReport(sampleRate:ioFormat?.sampleRate ?? 48000,input:inputContinuity,output:outputContinuity,softerTail:softerTail)}
    private(set) var natural = false
    private(set) var stage = 1
    private(set) var ioFormat: AVAudioFormat!
    private(set) var proof = "미검증"
    private var generation = UUID()
    var meter: ((Double,Float) -> Void)?
    var outputMeter: ((Float) -> Void)?
    var onFailure: ((String) -> Void)?
    var diagnostic: ((String) -> Void)?
    private var configurationObserver: NSObjectProtocol?
    var canRecoverStartup: (() -> Bool)?
    private var didRecoverStartup = false
    // 진단 전용: 실기에서 엔진 구성 변경 알림이 오는지 기록만 한다. 동작은 바꾸지 않는다.
    private var configurationLogObserver: NSObjectProtocol?
    private var engineStartUptime = 0.0

    private func recoverAfterConfigurationChange() {
        guard configurationObserver != nil, !engine.isRunning,
              !didRecoverStartup, canRecoverStartup?() == true else { return }
        didRecoverStartup = true
        logEngineState("구성 변경 후 재연결 전")
        let input = engine.inputNode
        let output = engine.outputNode
        let inputFormat = input.outputFormat(forBus: 0)
        let outputFormat = output.outputFormat(forBus: 0)
        guard input.isVoiceProcessingEnabled, output.isVoiceProcessingEnabled,
              inputFormat.channelCount > 0, inputFormat.sampleRate > 0,
              outputFormat.channelCount > 0, outputFormat.sampleRate > 0 else {
            onFailure?("오디오 재연결 실패 · 음성 처리 또는 장치 포맷을 확인할 수 없습니다.")
            return
        }
        engine.disconnectNodeOutput(input)
        engine.disconnectNodeOutput(engine.mainMixerNode)
        engine.connect(input, to: liveVoiceMonitor ? liveInputGain : inputAdapter, format: inputFormat)
        engine.connect(engine.mainMixerNode, to: output, format: outputFormat)
        do {
            try engine.start()
            logEngineState("재연결 후 엔진 시작")
            guard engine.isRunning, input.isVoiceProcessingEnabled, output.isVoiceProcessingEnabled else {
                onFailure?("오디오 재연결 후 엔진 또는 음성 처리가 중지되었습니다.")
                return
            }
            if stage == 3, backgroundFile != nil { referencePlayer.play() }
        } catch {
            onFailure?("오디오 재연결 실패 · " + error.localizedDescription)
        }
    }

    var hardwareFormats: String {
        let input = engine.inputNode.outputFormat(forBus: 0)
        let output = engine.outputNode.outputFormat(forBus: 0)
        return "입력 노드 \(input.sampleRate)Hz/\(input.channelCount)ch · 출력 노드 \(output.sampleRate)Hz/\(output.channelCount)ch"
    }

    private func logEngineState(_ point: String) {
        let input = engine.inputNode.outputFormat(forBus: 0)
        let output = engine.outputNode.inputFormat(forBus: 0)
        print(String(format: "AEC 추적 %.6f", ProcessInfo.processInfo.systemUptime)
              + " · \(point) · 실행=\(engine.isRunning) · 입력=\(input.channelCount)ch/\(input.sampleRate)Hz · 출력=\(output.channelCount)ch/\(output.sampleRate)Hz")
    }


    func start(url: URL, tuning: Tuning, background: URL? = nil, muted: Bool = false, bypassVoiceProcessing: Bool = false, recordInput: Bool = true, processed: Bool = true, simulatorMonitor: Bool = false, simulatorMonitorBoost: Double = KaraokeService.defaultSimulatorBoost) throws {
        guard !bypassVoiceProcessing || (processed && muted && (1...2).contains(tuning.karaokeStage) && background == nil) else { throw NSError(domain:"Karaoke",code:7,userInfo:[NSLocalizedDescriptionKey:"음성 처리 우회는 스피커·배경음 없는 진단에서만 허용합니다."]) }
        guard !engine.isRunning else { throw NSError(domain: "Karaoke",code:1) }
        guard [48000.0,16000,8000].contains(tuning.karaokeSampleRate) else { throw NSError(domain:"Karaoke",code:5,userInfo:[NSLocalizedDescriptionKey:"지원하는 모노 client 샘플레이트를 선택해주세요."]) }
        if simulatorMonitor {
            #if targetEnvironment(simulator)
            guard !processed, !muted, tuning.karaokeStage == 2, background == nil else {
                throw NSError(domain: "Karaoke", code: 11)
            }
            #else
            throw NSError(domain: "Karaoke", code: 11)
            #endif
        }
        self.simulatorMonitor = simulatorMonitor
        setSimulatorMonitorBoost(simulatorMonitorBoost)
        let input = engine.inputNode
        #if targetEnvironment(simulator)
        if processed {
            configurationObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
            ) { [weak self] _ in
                // The engine posts on an internal queue. Don't query or mutate it there.
                print(String(format: "AEC 추적 %.6f", ProcessInfo.processInfo.systemUptime) + " · 엔진 구성 변경 알림")
                DispatchQueue.main.async { self?.recoverAfterConfigurationChange() }
            }
            logEngineState("음성 처리 켜기 전")
        }
        #endif
        #if !targetEnvironment(simulator)
        configurationLogObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            // 알림 큐에서는 엔진을 건드리지 않고 시각만 잡는다.
            let now = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async {
                guard let self else { return }
                let since = self.engineStartUptime > 0 ? String(format: "%.3f초", now - self.engineStartUptime) : "시작 호출 전"
                self.diagnostic?("진단 · 엔진 구성 변경 알림 · start 호출 후 \(since) · 실행=\(self.engine.isRunning) · \(self.hardwareFormats)")
            }
        }
        #endif
        if processed {
            try input.setVoiceProcessingEnabled(true)
            if configurationObserver != nil { logEngineState("음성 처리 켠 직후") }
        } else if !simulatorMonitor && (!muted || background != nil || !(1...2).contains(tuning.karaokeStage)) {
            throw NSError(domain: "Karaoke", code: 11)
        }
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.channelCount > 0, inputFormat.sampleRate > 0 else {
            throw NSError(domain: "Karaoke", code: 10, userInfo: [NSLocalizedDescriptionKey: "마이크 입력 포맷을 사용할 수 없습니다 (\(inputFormat.channelCount)채널, \(inputFormat.sampleRate)Hz)."])
        }
        if processed { input.isVoiceProcessingBypassed = bypassVoiceProcessing }
        guard input.isVoiceProcessingBypassed==bypassVoiceProcessing else { throw NSError(domain:"Karaoke",code:8,userInfo:[NSLocalizedDescriptionKey:"음성 처리 우회 상태 확인 실패"]) }
        if processed { input.isVoiceProcessingAGCEnabled=tuning.karaokeAGC }
        guard !processed || input.isVoiceProcessingAGCEnabled==tuning.karaokeAGC else { throw NSError(domain:"Karaoke",code:6,userInfo:[NSLocalizedDescriptionKey:"AGC 설정 확인 실패"]) }
        guard !processed || (input.isVoiceProcessingEnabled && engine.outputNode.isVoiceProcessingEnabled) else {
            throw NSError(domain: "Karaoke",code:2,userInfo:[NSLocalizedDescriptionKey:"입력·출력 AEC 활성화 확인 실패"])
        }
        // Like the sample, choose a client format instead of adopting aggregate-device channels.
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: tuning.karaokeSampleRate, channels: 1, interleaved: false) else { throw NSError(domain:"Karaoke",code:3) }
        ioFormat = format; stage = min(3,max(1,tuning.karaokeStage))
        diagnostic?("AEC 설정 후 장치: input=\(input.outputFormat(forBus:0)) · output=\(engine.outputNode.inputFormat(forBus:0)) · client=\(format.sampleRate)Hz/mono · stage=\(stage)")
        engine.attach(inputAdapter)
        if stage >= 2 {
            engine.attach(liveInputGain)
            liveInputGain.globalGain = Self.liveInputGainDB
            engine.connect(input, to: liveInputGain, format: inputFormat)
            engine.connect(liveInputGain, to: inputAdapter, format: inputFormat)
            diagnostic?("실시간 잔향 · AEC 이후 입력 게인 +\(Int(Self.liveInputGainDB)) dB")
        } else {
            engine.connect(input, to: inputAdapter, format: nil)
        }
        try prepareGraph(source: inputAdapter, format: format, url: url, tuning: tuning, background: background, recordInput: recordInput, measureInput: true)
        if liveVoiceMonitor {
            input.installTap(onBus: 0, bufferSize: 256, format: nil) { [weak self] buffer, time in
                guard let self, let samples = buffer.floatChannelData?[0] else { return }
                self.postAECRate = buffer.format.sampleRate
                self.postAECContinuity.observe(
                    sampleTime: time.isSampleTimeValid ? time.sampleTime : nil,
                    samples: samples,
                    count: Int(buffer.frameLength)
                )
            }
            postAECTapInstalled = true
        }
        apply(tuning,muted:muted)
        engine.prepare()
        do {
            if configurationObserver != nil { logEngineState("엔진 시작 직전") }
            engineStartUptime = ProcessInfo.processInfo.systemUptime
            try engine.start()
            #if !targetEnvironment(simulator)
            diagnostic?(String(format: "진단 · engine.start() 반환 · %.3f초 걸림 · 실행=\(engine.isRunning)", ProcessInfo.processInfo.systemUptime - engineStartUptime))
            #endif
            if configurationObserver != nil { logEngineState("엔진 시작 직후") }
            func voiceProcessingMatches() -> Bool {
                !processed || (input.isVoiceProcessingBypassed == bypassVoiceProcessing &&
                    input.isVoiceProcessingAGCEnabled == tuning.karaokeAGC &&
                    input.isVoiceProcessingEnabled && engine.outputNode.isVoiceProcessingEnabled)
            }

            var processingMatches = voiceProcessingMatches()
            #if os(visionOS) && !targetEnvironment(simulator)
            if processed, !engine.isRunning {
                let session = AVAudioSession.sharedInstance()
                let currentInput = input.outputFormat(forBus: 0)
                let currentOutput = engine.outputNode.inputFormat(forBus: 0)
                let inputs = session.currentRoute.inputs.map { $0.portType.rawValue }.joined(separator: ", ")
                let outputs = session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ", ")
                let details = "입력 경로: \(inputs), 출력 경로: \(outputs) · 세션 \(session.sampleRate)Hz · \(hardwareFormats)"
                guard processingMatches, session.isInputAvailable, currentInput.isEqual(inputFormat),
                      currentOutput.channelCount > 0, currentOutput.sampleRate > 0 else {
                    throw NSError(domain: "Karaoke", code: 13, userInfo: [
                        NSLocalizedDescriptionKey: "음성 처리 중 엔진 정지 · 장치 또는 처리 상태 변경 · " + details
                    ])
                }

                diagnostic?("음성 처리 중 엔진 정지 · 같은 설정으로 1회 재시작 · " + details)
                do {
                    try engine.start()
                } catch {
                    throw NSError(domain: "Karaoke", code: 13, userInfo: [
                        NSLocalizedDescriptionKey: "오디오 엔진 재시작 실패 · " + details + " · " + error.localizedDescription,
                        NSUnderlyingErrorKey: error
                    ])
                }
                processingMatches = voiceProcessingMatches()
                diagnostic?("엔진 재시작 결과 · 실행=\(engine.isRunning) · 음성 처리 일치=\(processingMatches)")
            }
            #endif
            guard processingMatches else {
                throw NSError(domain: "Karaoke", code: 9, userInfo: [
                    NSLocalizedDescriptionKey: "엔진 시작 후 음성 처리 상태가 요청과 달라 중단했습니다."
                ])
            }
            if configurationObserver != nil { logEngineState("음성 처리 상태 검사 직후") }
            guard engine.isRunning || configurationObserver != nil else {
                throw NSError(domain: "Karaoke", code: 13, userInfo: [
                    NSLocalizedDescriptionKey: "음성 처리 상태 확인 후에도 엔진이 중지되어 있습니다. · " + hardwareFormats
                ])
            }
            proof = "입력 AEC=\(input.isVoiceProcessingEnabled) / 출력 AEC=\(engine.outputNode.isVoiceProcessingEnabled) / 엔진 실행=\(engine.isRunning) / \(format.sampleRate)Hz 모노 / 효과 경로 음성 처리=\(processed && !input.isVoiceProcessingBypassed) / 처리 우회=\(input.isVoiceProcessingBypassed) / AGC=\(processed ? String(input.isVoiceProcessingAGCEnabled) : "해당 없음") / 잔향만=\(natural || liveVoiceMonitor) / 단계 \(stage) · 음향 제거 성능은 별도 검증"
            if engine.isRunning, stage == 3, backgroundFile != nil { referencePlayer.play() }
            if configurationObserver != nil, !engine.isRunning {
                DispatchQueue.main.async { [weak self] in self?.recoverAfterConfigurationChange() }
            }
        } catch { stop(); throw error }
    }
    /// Shared by hardware and offline signal-path tests. Offline tests do not exercise AEC.
    func prepareGraph(source: AVAudioNode, format: AVAudioFormat, url: URL, tuning: Tuning, background: URL? = nil, recordInput: Bool = true, measureInput: Bool = false, roomMixOverride: Float? = nil) throws {
        self.roomMixOverride = roomMixOverride
        ioFormat = format; stage = min(3,max(1,tuning.karaokeStage)); natural=tuning.karaokeNatural;softerTail=natural && tuning.karaokeSoftTail
        liveVoiceMonitor = measureInput && stage >= 2
        let capture = recordInput ? try CaptureWriter(url:url,settings:format.settings) : nil
        writer = capture; capture?.onFailure = { [weak self] message in self?.onFailure?(message) }
        engine.attach(referencePlayer); engine.attach(backgroundGain); engine.attach(probePlayer)
        engine.connect(probePlayer,to:engine.mainMixerNode,fromBus:0,toBus:engine.mainMixerNode.nextAvailableInputBus,format:format)
        engine.connect(referencePlayer,to:backgroundGain,format:format)
        engine.connect(backgroundGain,to:engine.mainMixerNode,fromBus:0,toBus:engine.mainMixerNode.nextAvailableInputBus,format:format)
        if stage >= 2 {
            guard let reverb = judy_make_reverb(), let delay = judy_make_delay() else {
                throw NSError(domain: "Karaoke", code: 12, userInfo: [
                    NSLocalizedDescriptionKey: "이 실행 환경에서 Apple 딜레이 또는 리버브 오디오 유닛을 열 수 없습니다."
                ])
            }
            self.reverb = reverb
            self.delay = delay
            engine.attach(reverb); engine.attach(delay); engine.attach(voiceGain)
            let effectFormat=AVAudioFormat(standardFormatWithSampleRate:format.sampleRate,channels:2)!
            var effectSource = source
            if liveVoiceMonitor {
                engine.attach(effectInput)
                engine.attach(effectProbePlayer)
                engine.connect(source, to: effectInput, fromBus: 0, toBus: 0, format: format)
                engine.connect(effectProbePlayer, to: effectInput, fromBus: 0, toBus: 1, format: format)
                checkMicFeed = (source as? AVAudioMixerNode)?.destination(forMixer: effectInput, bus: 0)
                effectSource = effectInput
            }
            if natural || liveVoiceMonitor {
                // Delay is fully wet (pre-delay only), so no immediate copy of the voice is played.
                engine.connect(effectSource,to:delay,format:format)
                if !liveVoiceMonitor || !spatialEchoComparison {
                    engine.connect(delay, to: reverb, format: format)
                }
                if liveVoiceMonitor {
                    if spatialEchoComparison {
                        let reflection = AVAudioMixerNode()
                        let filter = AVAudioUnitEQ(numberOfBands: 2)
                        let environment = AVAudioEnvironmentNode()
                        spatialReflection = reflection
                        spatialReflectionFilter = filter
                        engine.attach(reflection)
                        engine.attach(filter)
                        engine.attach(environment)
                        engine.connect(delay, to: [
                            AVAudioConnectionPoint(node: reverb, bus: 0),
                            AVAudioConnectionPoint(node: filter, bus: 0)
                        ], fromBus: 0, format: format)
                        engine.connect(filter, to: reflection, format: format)
                        engine.connect(reflection, to: environment, format: format)
                        engine.connect(environment, to: engine.mainMixerNode, format: effectFormat)
                        reflection.position = AVAudio3DPoint(x: 0, y: 0, z: -1)
                        reflection.renderingAlgorithm = .HRTF
                        diagnostic?("잔향 비교 · 정면 1m 가상 구 · 공간 반사")
                    }
                    applyLiveTailFilter()
                    engine.attach(liveTailFilter)
                    engine.connect(reverb,to:liveTailFilter,format:effectFormat)
                    engine.connect(liveTailFilter,to:voiceGain,format:effectFormat)
                } else {
                    engine.connect(reverb,to:voiceGain,format:effectFormat)
                }
            } else {
                engine.connect(effectSource,to:reverb,format:format)
                engine.connect(reverb,to:delay,format:effectFormat)
                engine.connect(delay,to:voiceGain,format:effectFormat)
            }
            engine.connect(voiceGain,to:engine.mainMixerNode,fromBus:0,toBus:engine.mainMixerNode.nextAvailableInputBus,format:effectFormat)
            reverb.loadFactoryPreset(liveVoiceMonitor ? liveEcho.room.preset : (softerTail ? .mediumRoom : .smallRoom))
        }
        if stage == 1 && measureInput {
            engine.attach(silentInput)
            engine.connect(source, to: silentInput, format: format)
            engine.connect(silentInput, to: engine.mainMixerNode, fromBus: 0, toBus: engine.mainMixerNode.nextAvailableInputBus, format: format)
            silentInput.outputVolume = 0
        }
        if stage == 3 {
            guard let background else { throw NSError(domain:"Karaoke",code:4,userInfo:[NSLocalizedDescriptionKey:"3단계는 배경음 파일을 먼저 선택해주세요."]) }
            let file = try AVAudioFile(forReading:background); backgroundFile = file
            // Main mixer does any file-rate conversion; don't force the file's format onto the I/O.
            engine.disconnectNodeOutput(referencePlayer)
            engine.connect(referencePlayer,to:backgroundGain,format:file.processingFormat)
            scheduleBackground()
        }
        if recordInput || measureInput { engine.connect(engine.mainMixerNode,to:engine.outputNode,format:nil) }
        if recordInput || measureInput { source.installTap(onBus:0,bufferSize:256,format:format) { [weak self] b,time in
            if let p=b.floatChannelData?[0] {self?.inputContinuity.observe(sampleTime:time.isSampleTimeValid ? time.sampleTime:nil,samples:p,count:Int(b.frameLength))}
            _ = capture?.write(b)
            guard let self, let p = b.floatChannelData?[0] else { return }
            self.inputFrames += Int64(b.frameLength)
            let shouldReport = self.inputFrames >= self.lastInputReport
            if self.liveVoiceMonitor || shouldReport {
                let rms = Self.bufferRMS(p, count: Int(b.frameLength))
                self.liveInputWindowMaxRMS = max(self.liveInputWindowMaxRMS, rms)
            }
            if shouldReport {
                self.lastInputReport = self.inputFrames + Int64(format.sampleRate / 15)
                self.meter?(Double(self.inputFrames) / format.sampleRate, self.liveInputWindowMaxRMS)
                self.liveInputWindowMaxRMS = 0
            }
        }
        tapSource = source; tapped = true
        }
        if measureInput {
        engine.mainMixerNode.installTap(onBus:0,bufferSize:256,format:nil) { [weak self] b,time in
            guard let self,let p=b.floatChannelData?[0] else{return}
            self.outputMonitorRate = b.format.sampleRate
            self.outputContinuity.observe(sampleTime:time.isSampleTimeValid ? time.sampleTime:nil,samples:p,count:Int(b.frameLength))
            self.outputFrames += Int64(b.frameLength)
            let shouldReport = self.outputFrames >= self.lastOutputReport
            if self.liveVoiceMonitor || shouldReport {
                self.liveOutputWindowMaxRMS = max(self.liveOutputWindowMaxRMS,
                                                  Self.bufferRMS(p, count: Int(b.frameLength)))
            }
            if shouldReport {
                self.lastOutputReport = self.outputFrames + Int64(b.format.sampleRate / 15)
                self.outputMeter?(self.liveOutputWindowMaxRMS)
                self.liveOutputWindowMaxRMS = 0
            }
        }
        outputTapped = true
        }
        lastApplied = nil
        apply(tuning)
    }
    private static func bufferRMS(_ samples: UnsafePointer<Float>, count: Int) -> Float {
        var sum: Float = 0
        for index in 0..<count { sum += samples[index] * samples[index] }
        return sqrt(sum / Float(max(1, count)))
    }

    private func scheduleBackground() {
        guard let file=backgroundFile else{return};let token=generation
        referencePlayer.scheduleFile(file,at:nil,completionCallbackType:.dataPlayedBack){[weak self] _ in
            DispatchQueue.main.async {
                guard let self,self.generation==token,self.engine.isRunning else{return}
                self.scheduleBackground()
            }
        }
    }
    func playProbe(_ samples:[Float]) {
        guard let format=ioFormat,!samples.isEmpty else{return}
        let b=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(samples.count))!;b.frameLength=AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer{b.floatChannelData![0].update(from:$0.baseAddress!,count:samples.count)}
        probePlayer.scheduleBuffer(b,completionHandler:nil);probePlayer.play()
    }
    func checkLiveOutput(report: @escaping (String) -> Void) {
        guard canCheckLiveOutput, let format = ioFormat,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate * 1.8)),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = buffer.frameCapacity
        for frame in 0..<Int(buffer.frameLength) {
            let time = Double(frame) / format.sampleRate
            let envelope = max(0, min(1, time / 0.005, (0.035 - time) / 0.01))
            channel[frame] = Float(0.22 * envelope * sin(2 * Double.pi * 520 * time))
        }
        let id = UUID()
        outputCheckID = id
        // Mute only the microphone feed into the effects. The original capture tap is upstream.
        checkMicFeed?.volume = 0
        playOutputCheckStep(0, id: id, buffer: buffer, report: report)
    }

    private func playOutputCheckStep(_ step: Int, id: UUID, buffer: AVAudioPCMBuffer,
                                     report: @escaping (String) -> Void) {
        guard outputCheckID == id else { return }
        guard engine.isRunning, step < 3 else {
            endOutputCheck()
            report(engine.isRunning ? "비교 재생 완료" : "오디오 엔진이 중지되어 비교가 끝났습니다.")
            return
        }
        report(["1/3 · 직접음", "2/3 · 지연음만", "3/3 · 현재 잔향"][step])
        updateReverb()
        if step == 1 {
            reverb?.wetDryMix = 0
            delay?.wetDryMix = 100
        } else {
            delay?.wetDryMix = Self.liveDelayMix
        }
        let player = step == 0 ? probePlayer : effectProbePlayer
        if step == 0 { probePlayer.volume = voiceGain.outputVolume }
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                self?.playOutputCheckStep(step + 1, id: id, buffer: buffer, report: report)
            }
        }
        do {
            if #available(visionOS 27.0, macOS 27.0, *) {
                try player.playAudio()
            } else {
                player.play()
            }
        } catch {
            endOutputCheck()
            report("시험음 재생 실패 · " + error.localizedDescription)
        }
    }

    private func endOutputCheck() {
        guard outputCheckID != nil else { return }
        outputCheckID = nil
        probePlayer.stop()
        effectProbePlayer.stop()
        probePlayer.volume = 1
        checkMicFeed?.volume = 1
        restoreLiveMix()
    }

    func setMicrophoneDelayOnly(_ enabled: Bool) {
        microphoneDelayOnly = enabled
        guard outputCheckID == nil else { return }
        restoreLiveMix()
        if let tuning = lastApplied { updateVoiceGain(tuning) }
    }

    private func restoreLiveMix() {
        guard liveVoiceMonitor, let tuning = lastApplied else { return }
        delay?.wetDryMix = Self.liveDelayMix
        reverb?.wetDryMix = microphoneDelayOnly ? 0 : reverbMix(for: tuning)
    }

    private func updateReverb() {
        guard let tuning = lastApplied else { return }
        reverb?.wetDryMix = reverbMix(for: tuning)
    }
    private func reverbMix(for tuning: Tuning) -> Float {
        if let roomMixOverride { return roomMixOverride }
        if liveVoiceMonitor { return spatialReflection == nil ? Self.liveRoomMix : 100 }
        if softerTail { return 80 }
        return Float(min(30, max(0, tuning.karaokeReverb)))
    }

    private var usesSimulatorSpeakerMix: Bool {
        #if targetEnvironment(simulator)
        liveVoiceMonitor && !simulatorMonitor &&
            AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .builtInSpeaker }
        #else
        false
        #endif
    }

    func startBackground() { if stage==3 { referencePlayer.play() } }
    func apply(_ t:Tuning,muted:Bool=false) {
        // Stage and graph topology are fixed for the capture. Update only changed DSP parameters.
        let previous = lastApplied
        if outputCheckID == nil && (previous == nil || (!softerTail && previous?.karaokeReverb != t.karaokeReverb)) {
            reverb?.wetDryMix = microphoneDelayOnly ? 0 : reverbMix(for: t)
        }
        if previous?.karaokeDelay != t.karaokeDelay {
            delay?.delayTime = min(0.25, max(0.05, t.karaokeDelay))
        }
        if previous == nil { delay?.feedback = 0 }
        if outputCheckID == nil && (previous == nil || previous?.karaokeDelayMix != t.karaokeDelayMix) {
            delay?.wetDryMix = natural || liveVoiceMonitor ? 100 : Float(min(25, max(0, t.karaokeDelayMix)))
        }
        if previous?.voiceGain != t.voiceGain || previous?.karaokeMonitor != t.karaokeMonitor {
            updateVoiceGain(t)
        }
        if previous?.backgroundVolume != t.backgroundVolume {
            backgroundGain.outputVolume = stage == 3 ? Float(min(0.15, max(0, t.backgroundVolume))) : 0
        }
        let outputVolume: Float = muted ? 0 : 1
        if engine.mainMixerNode.outputVolume != outputVolume {
            engine.mainMixerNode.outputVolume = outputVolume
        }
        lastApplied=t
    }
    // Gate new samples before the effects while the delay and room tail decay.
    func stopAcceptingLiveInput() {
        endOutputCheck()
        writer?.stopAccepting()
        inputAdapter.outputVolume = 0
        referencePlayer.stop()
    }

    func blockInput(){
        if let observer = configurationLogObserver {
            NotificationCenter.default.removeObserver(observer)
            configurationLogObserver = nil
        }
        if let observer = configurationObserver {
            logEngineState("앱의 중지 요청 직전")
            NotificationCenter.default.removeObserver(observer)
            configurationObserver = nil
        }
        endOutputCheck();writer?.stopAccepting();engine.mainMixerNode.outputVolume=0;engine.stop();generation=UUID();referencePlayer.stop();probePlayer.stop()}
    private func removeTaps(){
        if postAECTapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            postAECTapInstalled = false
        }
        if tapped{tapSource?.removeTap(onBus:0);tapSource=nil;tapped=false}
        if outputTapped{engine.mainMixerNode.removeTap(onBus:0);outputTapped=false}
    }
    func finish() async throws {
        blockInput();removeTaps();let capture=writer;writer=nil
        await capture?.closeAsync();try capture?.check()
    }
    func stop(){blockInput();removeTaps();writer?.close();writer=nil}
    deinit { stop() }
}
