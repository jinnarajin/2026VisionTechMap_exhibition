import SwiftUI
import AVFoundation
import UIKit

@MainActor final class Lab: ObservableObject {
    enum Phase: String { case closed = "닫힘", opening = "여는 중", open = "완전 열림", closing = "닫는 중" }

    @Published private(set) var phase = Phase.closed
    @Published private(set) var account: LocalAccount?
    private static let recordingConsentVersion = "prototype-v1"
    private static let sharingNoticeVersion = "sharing-interest-v1"
    @Published private(set) var consent: Date?
    @Published private(set) var takes: [Take] = []
    @Published private(set) var events: [Event] = []
    @Published private(set) var presets: [Preset] = []
    @Published private(set) var recording = false
    @Published private(set) var received = false
    @Published private(set) var level: Float = 0
    @Published private(set) var outputLevel: Float = 0
    @Published private(set) var status = "창문 닫힘 · 마이크 꺼짐"
    @Published private(set) var processing = "입력 중지"
    @Published private(set) var permission = "확인 중"
    @Published private(set) var audioRoute = "엔진 시작 전"
    @Published private(set) var working = false
    @Published private(set) var playback: UUID?
    private static let defaultSavedPlaybackVolume = 0.30
    @Published private(set) var savedPlaybackVolume = Lab.defaultSavedPlaybackVolume
    @Published var sentencePlaybackVolume = 0.2
    @Published private(set) var mode = TakeMode.live
    @Published var simulatorLiveMonitor = false
    @Published var microphoneDelayOnly = false {
        didSet {
            if mode == .live { service?.setMicrophoneDelayOnly(microphoneDelayOnly) }
        }
    }
    @Published var simulatorMonitorBoost = KaraokeService.defaultSimulatorBoost {
        didSet { service?.setSimulatorMonitorBoost(simulatorMonitorBoost) }
    }
    #if os(visionOS) && !targetEnvironment(simulator)
    @Published var spatialEchoComparison = true
    #else
    @Published var spatialEchoComparison = false
    #endif
    @Published var liveEcho = LiveEchoSettings() {
        didSet { service?.setLiveEcho(liveEcho) }
    }
    @Published private(set) var liveOutputCheckStatus = ""
    private var startWithOutputCheck = false
    private var outputCheckRunning = false
    private var outputCheckPeak: Float = 0
    private var liveInputTime = 0.0
    private var phraseTimeOffset = 0.0

    var canCheckLiveOutput: Bool {
        if closedAndIdle { return canCollect && mode == .live }
        return phase == .open && recording && service?.canCheckLiveOutput == true
    }

    func checkLiveOutput() {
        guard canCheckLiveOutput else { return }
        if closedAndIdle {
            open()
            startWithOutputCheck = phase == .opening
        } else {
            runLiveOutputCheck()
        }
    }

    private func runLiveOutputCheck() {
        guard let service, service.canCheckLiveOutput else { return }
        outputCheckRunning = true
        service.checkLiveOutput { [weak self, weak service] message in
            guard let self, let service, self.service === service else { return }
            let previous = self.liveOutputCheckStatus
            if previous.hasPrefix("1/3") || previous.hasPrefix("2/3") || previous.hasPrefix("3/3") {
                let result = String(format: "%@ · 믹서 최대 RMS %.5f", previous, self.outputCheckPeak)
                self.report(result, level: "INFO")
                print(result)
            }
            self.outputCheckPeak = 0
            self.liveOutputCheckStatus = message
            if service.canCheckLiveOutput {
                self.outputCheckRunning = false
                if self.phrase?.speechSeen != true {
                    self.phraseTimeOffset = self.liveInputTime
                }
            }
        }
    }

    @Published private(set) var voiceStarCount = 0
    @Published private(set) var showsDemoStar = false
    private var skyDemoID: UUID?
    private var skyDemoOutputPeak: Float = 0
    @Published private(set) var background: URL?
    @Published var tuning = Tuning()
    private(set) var reference = Tuning()
    private var disk: LabDisk?
    private var boundary = WindowSession()
    private var session = UUID()
    private var delegateTokens: [NSObjectProtocol] = []
    private var service: KaraokeService?
    private var active: Take?
    private var player: AVAudioPlayer?
    private var playbackCopy: URL?
    private var phrase: PhraseDetector?
    private var segmentBusy = false
    private var comparisonID: UUID?
    private var expiresAt: Date?
    private var deadlineTask: Task<Void, Never>?
    private var captureID: UUID?
    private var authorizationID: UUID?
    private var probeArmed = false
    private var modeBeforeProbe = TakeMode.live
    private var copyMaintenanceRunning = false
    private var probeInputPeakRMS: Float = 0
    private var probeOutputPeakRMS: Float = 0
    private var liveInputMaxRMS: Float = 0
    private var liveOutputMaxRMS: Float = 0
    private var liveSpeechThreshold: Float = 0
    private var timerTask: Task<Void, Never>?
    private var foreground = true
    private var sentenceIndex = 0
    private var sentenceEngine: AVAudioEngine?
    private var sentenceOutput: AVAudioPlayerNode?

    private var purgeDeferred = false

    var visibleTakes: [Take] {
        LabDisk.visible(takes, owner: account?.id, at: Date())
    }
    var isSkySignalCheck: Bool { skyDemoID != nil }
    var closedAndIdle: Bool { phase == .closed && !working && !copyMaintenanceRunning }
    var isSegmentReady: Bool { mode == .sentence && phase == .open && !recording && !segmentBusy && !working }
    var diskAvailable: Bool { disk != nil }
    var outputActive: Bool { sentenceOutput?.isPlaying == true || player?.isPlaying == true || (service != nil && (mode == .live || mode == .probe)) }

    init() {
        do {
            guard let url = Bundle.main.url(forResource: "mac-final-2026-11-28", withExtension: "json") else {
                throw problem("Mac 기준 설정 파일 누락")
            }
            reference = try JSONDecoder().decode(Tuning.self, from: Data(contentsOf: url))
            tuning = reference
            #if targetEnvironment(simulator)
            tuning.karaokeDelay = 0.22
            #elseif os(visionOS)
            tuning.karaokeMonitor = 0.191
            tuning.karaokeDelay = 0.050
            #endif
            let store = try LabDisk.standard()
            var unreadable = 0
            takes = try store.load { _ in unreadable += 1 }
            disk = store
            presets = readOptional([Preset].self, "presets.json") ?? []
            events = readOptional([Event].self, "events.json") ?? []
            if unreadable > 0 {
                report("읽을 수 없는 녹음 정보 \(unreadable)개 · 나머지 녹음은 이용 가능")
            }
            purge()
            recover()
        } catch { status = error.localizedDescription }
        refreshPermission()
        observeAudio()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled, let self else { return }
                self.purge()
            }
        }
    }

    private func observeAudio() {
        let center = NotificationCenter.default
        for name in [AVAudioSession.didBecomeInactiveNotification, AVAudioSession.routeChangeNotification,
                     AVAudioSession.mediaServicesWereResetNotification, AVAudioSession.mediaServicesWereLostNotification] {
            delegateTokens.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                if name == AVAudioSession.routeChangeNotification {
                    let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                    if reason == AVAudioSession.RouteChangeReason.categoryChange.rawValue { return }
                }
                Task { @MainActor [weak self] in
                    guard let self, self.phase != .closed || self.playback != nil else { return }
                    if name == AVAudioSession.didBecomeInactiveNotification, self.service == nil, self.playback == nil { return }
                    self.stop(reason: "오디오 경로 변경 또는 인터럽션 · 출력·수집 중단", interrupted: true)
                }
            })
        }
    }

    func scene(_ value: ScenePhase) {
        switch value {
        case .active:
            foreground = true
            if let expiresAt, expiresAt <= Date() { endSession() }
            refreshPermission()
            if phase != .closed && openToken != nil && skyDemoID == nil && !canCollect {
                stop(reason: "마이크 접근 권한 변경", interrupted: true)
            }
            purge()
        case .background:
            foreground = false
            stop(reason: "앱 백그라운드 전환 · 수집과 재생 중단", interrupted: true)
        default: break
        }
    }

    private func readOptional<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let disk, FileManager.default.fileExists(atPath: disk.root.appending(path: name).path) else { return nil }
        do { return try disk.read(type, name) }
        catch { status = "\(name) 읽기 실패 · \(error.localizedDescription)"; return nil }
    }

    func refreshPermission() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .restricted {
            permission = "기기 정책으로 제한"
            return
        }
        switch AVAudioApplication.shared.recordPermission {
        case .undetermined: permission = "요청 전"
        case .denied:
            permission = "OS 거부 · 앱 설정에서 확인"
        case .granted: permission = "OS 허용 · 입력 장치는 시작 시 확인"
        @unknown default: permission = "OS 권한 제한 또는 알 수 없음"
        }
    }

    func requestPermission() {
        guard account != nil, consent != nil, foreground, authorizationID == nil,
              AVCaptureDevice.authorizationStatus(for: .audio) != .restricted,
              AVAudioApplication.shared.recordPermission == .undetermined else { refreshPermission(); return }
        let id = UUID()
        authorizationID = id
        Task {
            _ = await AVAudioApplication.requestRecordPermission()
            guard authorizationID == id else { return }
            authorizationID = nil
            refreshPermission()
        }
    }

    func startVisit(nickname: String, consentDate: Date) {
        guard let disk, closedAndIdle, account == nil, foreground else { return }
        let name = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { status = "닉네임을 입력하세요."; return }

        do {
            let file = "accounts.json"
            let exists = FileManager.default.fileExists(atPath: disk.root.appending(path: file).path)
            var visitors = exists ? try disk.read([LocalAccount].self, file) : []
            let visitor = LocalAccount(
                nickname: name,
                recordingConsent: ConsentChoice(granted: true, date: consentDate,
                                                version: Self.recordingConsentVersion)
            )
            visitors.append(visitor)
            try disk.write(visitors, file)
            account = visitor
            consent = consentDate
            expiresAt = Date().addingTimeInterval(900)
            deadlineTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(900))
                if !Task.isCancelled { self?.endSession() }
            }
            purge()
            status = "관람 시작 · 마이크 권한을 확인하세요."
        } catch {
            status = error.localizedDescription
        }
    }

    func confirmConsent() {
        guard account != nil, phase == .closed, consent == nil else { return }
        saveRecordingConsent(granted: true)
    }

    func withdraw() {
        consent = nil
        stop(reason: "새 녹음 중단 · 보관 동의 철회 처리 중", interrupted: true)
        saveRecordingConsent(granted: false)
    }

    private func saveRecordingConsent(granted: Bool) {
        guard let disk, var current = account else { return }
        let now = Date()
        do {
            var users = try disk.read([LocalAccount].self, "accounts.json")
            guard let index = users.firstIndex(where: { $0.id == current.id }) else {
                throw problem("계정 기록을 찾을 수 없습니다.")
            }
            current.recordingConsent = ConsentChoice(granted: granted, date: now, version: Self.recordingConsentVersion)
            users[index] = current
            try disk.write(users, "accounts.json")
            account = current
            consent = granted ? now : nil
            status = granted ? "녹음·보관 동의 저장됨" : "녹음·보관 동의 철회 저장됨"
        } catch {
            report("동의 변경을 저장하지 못했습니다 · \(error.localizedDescription)")
        }
    }

    func setSharingPreference(_ id: UUID, granted: Bool) {
        guard closedAndIdle, let disk,
              let index = takes.firstIndex(where: { $0.id == id && $0.owner == account?.id && $0.expires > Date() }),
              takes[index].playable, takes[index].sourceID == nil else { return }
        var take = takes[index]
        take.sharingPreference = ConsentChoice(granted: granted, date: Date(), version: Self.sharingNoticeVersion)
        do {
            try disk.save(take)
            takes[index] = take
        } catch {
            report("공유 의향을 저장하지 못했습니다 · \(error.localizedDescription)")
        }
    }

    func endSession() {
        session = UUID()
        authorizationID = nil
        consent = nil
        audioRoute = "엔진 시작 전"
        stop(reason: "세션 종료 · 입력·출력 중지", interrupted: true)
        account = nil
        simulatorLiveMonitor = false
        microphoneDelayOnly = false
        simulatorMonitorBoost = KaraokeService.defaultSimulatorBoost
        voiceStarCount = 0
        savedPlaybackVolume = Self.defaultSavedPlaybackVolume
        sentencePlaybackVolume = 0.2
        comparisonID = nil
        expiresAt = nil
        deadlineTask?.cancel()
    }

    func selectMode(_ next: TakeMode) {
        guard closedAndIdle, next != .effect, next != .probe else { return }
        if next == .processingKept { comparisonID = UUID() }
        if next == .processingBypassed && comparisonID == nil { comparisonID = UUID() }
        mode = next
        status = next.scope
    }

    func setBackground(_ source: URL?) {
        guard closedAndIdle, let disk else { return }
        let destination = disk.root.appending(path: "Temp-Background")
        guard let source else {
            do { try disk.remove(destination); background = nil }
            catch { report(error.localizedDescription) }
            return
        }
        let scoped = source.startAccessingSecurityScopedResource()
        let staging = disk.root.appending(path: "IncomingBackground-\(UUID())")
        defer { if scoped { source.stopAccessingSecurityScopedResource() }; try? disk.remove(staging) }
        do {
            try FileManager.default.copyItem(at: source, to: staging)
            let file = try AVAudioFile(forReading: staging)
            guard file.length > 0 else { throw problem("배경음 파일이 비어 있습니다.") }
            try disk.remove(destination)
            try FileManager.default.moveItem(at: staging, to: destination)
            background = destination
            status = "배경음 선택 · 실시간 모드에서만 같은 엔진으로 재생"
        } catch { report(error.localizedDescription) }
    }

    func savePreset(_ name: String) {
        guard let disk, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            let next = presets.filter { $0.name != name } + [Preset(name: name, tuning: tuning)]
            try disk.write(next, "presets.json"); presets = next
            status = "설정 프리셋 저장"
        } catch { report(error.localizedDescription) }
    }

    func apply(_ next: Tuning) {
        var value = next
        if phase != .closed {
            value.karaokeAGC = tuning.karaokeAGC
            value.karaokeNatural = tuning.karaokeNatural
            value.karaokeSoftTail = tuning.karaokeSoftTail
        }
        guard value != tuning else { return }
        tuning = value
        if var take = active {
            if take.mode == .live {
                service?.apply(value)
            }
            take.changes.append(TuningChange(elapsed: Date().timeIntervalSince(take.started), tuning: value))
            active = take
            do { try disk?.save(take) } catch { report(error.localizedDescription) }
        }
    }

    var canCollect: Bool {
        CaptureAccess.allows(account: account?.id, consent: consent, foreground: foreground,
                             deadline: expiresAt, permissionGranted: AVAudioApplication.shared.recordPermission == .granted
                             && AVCaptureDevice.authorizationStatus(for: .audio) != .restricted)
    }

    func armProbe() {
        guard closedAndIdle else { return }
        modeBeforeProbe = mode
        mode = .probe
        probeArmed = true
        open()
    }

    func openScenery() {
        guard closedAndIdle, let token = boundary.request(), boundary.beginOpening(token) else { return }
        stopPlayback()
        phase = .opening
        status = "밤하늘 창문 여는 중"
        Task {
            try? await Task.sleep(for: .milliseconds(620))
            guard boundary.owns(token) else { return }
            phase = .open
            status = "밤하늘 감상 · 마이크 꺼짐"
        }
    }

    func open() {
        refreshPermission()
        guard closedAndIdle else { return }
        guard canCollect else {
            status = "시작 차단 · 관람 세션, 녹음·보관 동의, 마이크 권한이 필요합니다."
            probeArmed = false
            if mode == .probe { mode = modeBeforeProbe }
            return
        }
        guard mode != .probe || probeArmed, let token = boundary.request(), boundary.beginOpening(token) else { return }
        stopPlayback()
        sentenceIndex = 0
        phase = .opening
        status = "창문 여는 중 · 입력과 출력 꺼짐"
        // The orb has no shutter to wait for, so live recording starts right away.
        let openingDelay = mode == .live ? 0 : 620
        Task {
            if openingDelay > 0 { try? await Task.sleep(for: .milliseconds(openingDelay)) }
            guard boundary.owns(token) else { return }
            guard canCollect, boundary.beginRecording(token) else {
                stop(reason: "열기 취소 · 권한 또는 세션이 바뀌었습니다.")
                return
            }
            phase = .open
            startCapture(token)
        }
    }

    func nextPhrase() {
        guard isSegmentReady, let token = openToken else { return }
        startCapture(token)
    }

    private var openToken: UUID?
    private func startCapture(_ token: UUID, retryingStartup: Bool = false) {
        guard canCollect, boundary.owns(token), phase == .open, let account, let consent, let disk else {
            stop(reason: "시작 조건 변경 · 창문을 다시 열어주세요.")
            return
        }
        guard judy_audio_graph_available() else {
            report("이 실행 환경에서 오디오 믹서 또는 재생 노드를 열 수 없습니다.")
            stop(reason: status, interrupted: true)
            return
        }
        openToken = token
        let audio = KaraokeService()
        let id = UUID()
        let isProbe = mode == .probe
        probeInputPeakRMS = 0
        probeOutputPeakRMS = 0
        liveInputMaxRMS = 0
        liveOutputMaxRMS = 0
        liveInputTime = 0
        phraseTimeOffset = 0
        var take = Take(owner: account.id, mode: mode,
                        expires: Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date(),
                        consent: consent, tuning: tuning)
        take.consentVersion = Self.recordingConsentVersion
        let isInputComparison = mode == .processingKept || mode == .processingBypassed
        if isInputComparison { take.comparisonID = comparisonID }
        #if targetEnvironment(simulator)
        let simulatorMonitor = mode == .live && simulatorLiveMonitor
            && ProcessInfo.processInfo.arguments.contains("--judy-developer")
        #else
        let simulatorMonitor = false
        #endif
        var effective = tuning
        effective.karaokeStage = mode == .live ? (background == nil || simulatorMonitor ? 2 : 3) : 1
        if isInputComparison { effective.karaokeStage = 2 }
        let muted = mode != .live && !isProbe
        let usesProcessing = !simulatorMonitor && mode != .silent && mode != .sentence
        if mode == .sentence {
            sentenceIndex += 1
            take.sentenceSegment = SentenceSegment(windowID: token, index: sentenceIndex,
                                                   captureStart: take.started, captureEnd: take.started)
        }
        let audioSession = AVAudioSession.sharedInstance()
        audioRoute = "경로 확인 중"
        var pendingWritten = false
        do {
            #if targetEnvironment(simulator)
            let testsSimulatorSpeakerRate = usesProcessing && (mode == .live || isInputComparison)
            #else
            let testsSimulatorSpeakerRate = false
            #endif
            try audioSession.setCategory(.playAndRecord, mode: usesProcessing ? .voiceChat : .default)
            try audioSession.setPreferredSampleRate(testsSimulatorSpeakerRate ? 44_100 : 48_000)
            try audioSession.setActive(true)
            updateAudioRoute(audioSession)
            guard audioSession.isInputAvailable else {
                permission = "OS 허용 · 사용할 마이크 없음"
                throw problem("현재 오디오 경로에 마이크 입력이 없습니다.")
            }
            if effective.karaokeStage == 3 { take.background = "선택한 배경음 · 같은 엔진" }
            if !isProbe { try disk.save(take); pendingWritten = true }
            audio.meter = { [weak self] seconds, rms in
                DispatchQueue.main.async { self?.meter(id, seconds, rms) }
            }
            audio.outputMeter = { [weak self] rms in
                DispatchQueue.main.async {
                    guard let self, self.captureID == id else { return }
                    self.outputLevel = rms
                    if self.outputCheckRunning {
                        self.outputCheckPeak = max(self.outputCheckPeak, rms)
                        return
                    }
                    if self.mode == .probe { self.probeOutputPeakRMS = max(self.probeOutputPeakRMS, rms) }
                    if self.mode == .live { self.liveOutputMaxRMS = max(self.liveOutputMaxRMS, rms) }
                }
            }
            audio.onFailure = { [weak self] message in
                DispatchQueue.main.async {
                    guard self?.captureID == id else { return }
                    self?.stop(reason: message, interrupted: true)
                }
            }
            audio.diagnostic = { [weak self] formats in
                self?.report("\(self?.mode.title ?? "오디오") · \(formats)", level: "INFO")
            }
            audio.canRecoverStartup = { [weak self] in
                guard let self else { return false }
                return self.captureID == id && self.phase == .open && self.canCollect && !self.received
            }
            audio.spatialEchoComparison = mode == .live && spatialEchoComparison
            audio.setLiveEcho(liveEcho)
            try audio.start(url: disk.audio(take), tuning: effective, background: effective.karaokeStage == 3 ? background : nil,
                            muted: muted, bypassVoiceProcessing: mode == .processingBypassed,
                            recordInput: !isProbe, processed: usesProcessing, simulatorMonitor: simulatorMonitor,
                            simulatorMonitorBoost: simulatorMonitorBoost)
            updateAudioRoute(audioSession)
            if testsSimulatorSpeakerRate {
                let bufferMS = audioSession.ioBufferDuration * 1000
                let runtimeIO = String(format: "세션 %.0f Hz · I/O 버퍼 %.2f ms", audioSession.sampleRate, bufferMS)
                report("음성 처리 I/O · 44,100 Hz 요청 · 모드 \(audioSession.mode.rawValue) · \(runtimeIO) · \(audio.hardwareFormats)", level: "INFO")
            }
            take.processing = simulatorMonitor ? "시뮬레이터 헤드폰 테스트 · " + audio.proof : audio.proof
            take.tuning = effective
            if !isProbe { try disk.save(take) }
            captureID = id
            service = audio
            if mode == .live { audio.setMicrophoneDelayOnly(microphoneDelayOnly) }
            active = isProbe ? nil : take
            processing = take.processing
            received = false
            recording = !isProbe
            status = isProbe ? "시험음 준비 · 음성 파일 없음" : "녹음 중 · 첫 입력 대기"
            if mode == .sentence || mode == .live {
                #if targetEnvironment(simulator)
                let usesSimulatorThreshold = simulatorMonitor || mode == .sentence
                #else
                let usesSimulatorThreshold = false
                #endif
                var threshold = usesSimulatorThreshold ? min(effective.sentenceThreshold, 0.006) : effective.sentenceThreshold
                #if targetEnvironment(simulator)
                if mode == .live && usesProcessing &&
                    audioSession.currentRoute.outputs.contains(where: { $0.portType == .builtInSpeaker }) {
                    threshold = min(threshold, 0.010)
                }
                #endif
                liveSpeechThreshold = Float(threshold)
                phrase = PhraseDetector(
                    silence: mode == .live ? 3 : tuning.sentenceSilence,
                    maximum: mode == .live ? .infinity : tuning.sentenceMaximum,
                    threshold: Float(threshold)
                )
            }
            if mode == .live || mode == .processingKept || mode == .processingBypassed {
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    guard captureID == id, recording, !received else { return }
                    let message = "\(mode.title) · 4초 동안 마이크 버퍼 미수신"
                    updateAudioRoute(audioSession)
                    report("\(message) · 엔진 실행=\(audio.engine.isRunning) · \(audioRoute) · \(audio.hardwareFormats)")
                    #if !targetEnvironment(simulator)
                    if usesProcessing, !retryingStartup, mode == .live || mode == .processingKept {
                        report("첫 마이크 버퍼 미수신 · 음성 처리 유지, 오디오 세션 1회 재시도", level: "INFO")
                        finishCapture(reason: message, interrupted: true, retryStartup: token)
                        return
                    }
                    #endif
                    stop(reason: message, interrupted: true)
                }
            }
            if startWithOutputCheck {
                startWithOutputCheck = false
                runLiveOutputCheck()
            }
            if isProbe { runProbe(id) }
        } catch {
            updateAudioRoute(audioSession)
            audio.stop()
            if pendingWritten {
                take.state = .failed
                take.error = error.localizedDescription
                do { try disk.save(take); takes.append(take) }
                catch { report("시작 실패 기록 저장 오류 · \(error.localizedDescription)") }
            }
            try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
            report("오디오 시작 실패 · \(error.localizedDescription)")
            stop(reason: "시작 실패 · \(error.localizedDescription)", interrupted: true)
        }
    }

    private func updateAudioRoute(_ audioSession: AVAudioSession) {
        let route = audioSession.currentRoute
        let input = route.inputs.map(\.portName).joined(separator: ", ")
        let output = route.outputs.map(\.portName).joined(separator: ", ")
        audioRoute = "입력 \(input.isEmpty ? "없음" : input) · 출력 \(output.isEmpty ? "없음" : output) · \(Int(audioSession.sampleRate)) Hz"
    }

    private func meter(_ id: UUID, _ seconds: Double, _ rms: Float) {
        guard captureID == id, recording || mode == .probe else { return }
        if !received {
            received = true
            if skyDemoID == nil {
                status = mode == .probe ? "시험음 진단 중 · 음성 파일 없음" : "입력 수신 · 녹음 중"
            }
        }
        level = rms
        if mode == .probe { probeInputPeakRMS = max(probeInputPeakRMS, rms) }
        if mode == .live && skyDemoID == nil { liveInputMaxRMS = max(liveInputMaxRMS, rms) }
        liveInputTime = seconds
        guard !outputCheckRunning else { return }
        let phraseEnded = phrase?.observe(seconds: seconds - phraseTimeOffset, rms: rms) == true
        if mode == .sentence && (seconds >= tuning.sentenceMaximum || (tuning.sentenceAutomatic && phraseEnded)) {
            finishSentence(discardSilent: tuning.sentenceAutomatic && phrase?.speechSeen != true)
        } else if mode == .live && phraseEnded {
            let heardVoice = phrase?.speechSeen == true
            if skyDemoID == id || heardVoice {
                finishLiveRecording(id, heardVoice: heardVoice)
            }
        }
    }

    private func finishLiveRecording(_ id: UUID, heardVoice: Bool) {
        guard recording, let audio = service else { return }
        let token = openToken
        audio.stopAcceptingLiveInput()
        recording = false
        level = 0
        let isDemo = skyDemoID == id
        if heardVoice {
            if isDemo { showsDemoStar = true }
            else { voiceStarCount += 1 }
        }
        status = heardVoice ? "별이 남았어요 · 잔향 마무리 중" : "말소리가 감지되지 않았어요"
        Task {
            try? await Task.sleep(for: .seconds(tuning.sentenceSettle))
            guard captureID == id, let token, boundary.owns(token) else { return }
            let reason = heardVoice ? "별이 밤하늘에 남았어요" : "말소리가 감지되지 않았어요"
            if isDemo {
                finishCapture(reason: reason, interrupted: false)
            } else {
                stop(reason: reason)
            }
        }
    }

    private func runProbe(_ id: UUID) {
        Task {
            try? await Task.sleep(for: .seconds(1))
            guard captureID == id, canCollect, probeArmed else { return }
            let samples = (0..<14_400).map { index -> Float in
                let time = Double(index) / 48_000
                let envelope = pow(sin(.pi * time / 0.3), 2)
                return Float(0.015 * envelope * sin(2 * .pi * (420 * time + 700 * time * time)))
            }
            service?.playProbe(samples)
            try? await Task.sleep(for: .seconds(2))
            guard captureID == id else { return }
            stop(reason: "시험음 종료 · 수치만 기록")
        }
    }

    func endPhrase() {
        finishSentence()
    }

    private func finishSentence(discardSilent: Bool = false) {
        guard mode == .sentence, let token = openToken, recording, !segmentBusy else { return }
        segmentBusy = true
        finishCapture(reason: "문장 수집 완료", interrupted: false, renderPhrase: token,
                      sentenceHasSpeech: phrase?.speechSeen == true, discardSilentSentence: discardSilent)
    }

    func stop(reason: String = "창문 닫힘 · 입력·출력 중지", interrupted: Bool = false) {
        boundary.close()
        showsDemoStar = false
        openToken = nil
        authorizationID = nil
        probeArmed = false
        stopPlayback()
        finishCapture(reason: reason, interrupted: interrupted)
        if mode == .probe { mode = modeBeforeProbe }
        if phase != .closed && phase != .closing {
            phase = .closing
            Task {
                try? await Task.sleep(for: .milliseconds(520))
                if phase == .closing { phase = .closed }
            }
        }
    }

    private func finishCapture(reason: String, interrupted: Bool, renderPhrase token: UUID? = nil,
                               sentenceHasSpeech: Bool = false, discardSilentSentence: Bool = false, retryStartup: UUID? = nil) {
        status = reason
        captureID = nil
        startWithOutputCheck = false
        outputCheckRunning = false
        phrase = nil
        guard let audio = service else { return }
        audio.blockInput()
        service = nil
        liveOutputCheckStatus = ""
        level = 0; outputLevel = 0; received = false
        recording = false
        processing = "입력 중지"
        let captured = active
        let wasSkyDemo = skyDemoID != nil
        let demoPeak = skyDemoOutputPeak
        skyDemoID = nil
        active = nil
        working = true
        let ownership = session
        let ended = Date()
        if captured?.mode == .live {
            let levels = String(
                format: "실시간 잔향 · 입력 최대 RMS %.5f · 말소리 기준 %.5f · 출력 최대 RMS %.5f · 종료 시 잔향 게인 %.3f · 지연 %.0fms · 딜레이 믹스 %.1f%%",
                liveInputMaxRMS, liveSpeechThreshold, liveOutputMaxRMS, audio.echoOutputGain, audio.echoDelayMilliseconds, audio.echoWetMix
            )
            let postAEC = audio.postAECSignalSummary ?? "버퍼 없음"
            let message = "\(levels) · 마이크 노드(AEC 이후): \(postAEC) · \(audio.liveEcho.summary) · \(audioRoute) · 종료 사유: \(reason)"
            report(message, level: "INFO")
            print(message)
            status = reason
        }
        let probeMeters = String(format: "입력 최대 RMS %.5f · 엔진 출력 최대 RMS %.5f", probeInputPeakRMS, probeOutputPeakRMS)
        Task {
            var listenAgain = false
            defer {
                if token != nil { segmentBusy = false }
                finishWork()
                if let retryStartup {
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        refreshPermission()
                        guard boundary.owns(retryStartup), phase == .open, service == nil, session == ownership else { return }
                        startCapture(retryStartup, retryingStartup: true)
                    }
                }
                if listenAgain, let token, boundary.owns(token), canCollect, tuning.sentenceAutomatic {
                    nextPhrase()
                }
            }
            var failure: String?
            do { try await audio.finish() } catch { failure = error.localizedDescription }
            let continuity = audio.streamReport
            if let captured, captured.mode == .live || captured.comparisonID != nil {
                let input = continuity.input.signalSummary(rate: audio.inputMonitorRate)
                let output = continuity.output.signalSummary(rate: audio.outputMonitorRate)
                let postAEC = audio.postAECSignalSummary ?? "측정 없음"
                let message = "\(captured.mode.title) 지직거림 진단 · 시스템 입력 노드 [\(postAEC)] · 입력(증폭·변환 이후) [\(input)] · 엔진 믹서 출력 [\(output)]"
                report(message, level: "INFO")
                print(message)
                status = reason
            }
            if token == nil || !boundary.owns(token!) || mode == .sentence { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
            if wasSkyDemo {
                let passed = !interrupted && self.showsDemoStar && demoPeak > 0 && failure == nil
                let message = String(
                    format: "밤하늘 신호 테스트 %@ · 입력 %lld프레임 · 출력 최대 RMS %.5f · 별 %@",
                    passed ? "통과" : "미완료", continuity.input.frames, demoPeak,
                    self.showsDemoStar ? "생성" : "없음"
                )
                report(message, level: passed ? "INFO" : "ERROR")
                print(message)
                return
            }
            guard var take = captured, let disk else {
                let outputRMSNote = "시험음 · \(audio.proof) · \(probeMeters) · \(continuity.summary) · \(failure ?? reason)"
                report(outputRMSNote, level: interrupted || failure != nil ? "ERROR" : "INFO")
                return
            }
            if discardSilentSentence, failure == nil {
                do {
                    try disk.delete(take)
                    listenAgain = true
                } catch { report("무음 구간 정리 실패 · \(error.localizedDescription)") }
                return
            }
            take.ended = ended
            take.sentenceSegment?.captureEnd = ended
            take.expires = Calendar.current.date(byAdding: .year, value: 1, to: ended) ?? ended
            take.continuity = continuity
            take.error = failure ?? (interrupted ? reason : nil)
            let draft = take
            if take.error != nil { report(take.error!) }
            do { try disk.save(take) } catch { report("확정 전 메타데이터 기록 실패 · \(error.localizedDescription)") }
            let verified = await Task.detached(priority: .utility) { disk.finalize(draft) }.value
            do {
                try disk.save(verified)
                takes.append(verified)
                if verified.comparisonID != nil {
                    let rms = verified.quality?.rms ?? 0
                    let result = verified.state == .verified ? "녹음 신호 있음" : "비교 보류 · 유효한 녹음 신호 없음"
                    report(String(format: "%@ · %@ · 파일 RMS %.6f · %@",
                                  verified.mode.title, result, rms, verified.processing), level: "INFO")
                }
                if ownership == session {
                    status = "\(reason) · \(verified.state.label)"
                }
                if let token, boundary.owns(token), canCollect {
                    if verified.state == .verified {
                        listenAgain = await replayPhrase(verified, token: token, settings: tuning,
                                                         makeStar: sentenceHasSpeech)
                    } else {
                        status = "문장 에코 재생 보류 · \(verified.state.label) · 다음 문장 말하기"
                        listenAgain = verified.state == .quiet
                    }
                }
            } catch { report("파일 확정 정보 저장 실패 · \(error.localizedDescription)") }
        }
    }

    private func replayPhrase(_ take: Take, token: UUID, settings: Tuning, makeStar: Bool) async -> Bool {
        guard let disk else { return false }
        let source = disk.audio(take)
        do {
            status = "문장 에코 생성 · 마이크 입력 차단"
            let volume = sentencePlaybackVolume / 0.2
            let macPreset = reference
            let renderedURL = disk.root.appending(path: "Temp-\(UUID()).caf")
            defer { try? FileManager.default.removeItem(at: renderedURL) }
            let (samples, rate) = try await Task.detached(priority: .utility) {
                try EffectRender.render(source: source, destination: renderedURL, tuning: macPreset, roomMixOverride: 30)
                let file = try AVAudioFile(forReading: renderedURL)
                guard let buffer = AVAudioPCMBuffer(
                    pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)
                ) else { throw problem("문장 잔향 버퍼 생성 실패") }
                try file.read(into: buffer)
                guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else {
                    throw problem("문장 잔향 읽기 실패")
                }
                let original = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
                let energy = original.reduce(0.0) { sum, sample in
                    sum + Double(sample) * Double(sample)
                }
                let rms = sqrt(energy / Double(original.count))
                // The Mac preset has already attenuated this signal before playback.
                let gain = AudioFiles.playbackGain(rms: rms, maximum: 12) * volume
                return (
                    original.map { AudioFiles.limitedPlaybackSample($0, gain: gain) },
                    file.processingFormat.sampleRate
                )
            }.value
            guard boundary.owns(token), canCollect else { return false }
            let peak = samples.reduce(Float.zero) { max($0, abs($1)) }
            guard peak > 0 else { throw problem("문장 에코 출력 신호가 0입니다. 볼륨과 렌더 결과를 확인하세요.") }
            try startSentenceOutput(samples, rate: rate, id: take.id)
            updateAudioRoute(AVAudioSession.sharedInstance())
            report("문장 에코 · 출력 피크 \(String(format: "%.5f", peak)) · \(audioRoute)", level: "INFO")
            markSegment(take.id) { $0.playbackStart = Date() }
            status = "문장 에코 재생 · 마이크 입력 차단"
            try await Task.sleep(for: .seconds(Double(samples.count) / rate + 0.1))
            guard boundary.owns(token), canCollect else { return false }
            stopPlayback()
            markSegment(take.id) { $0.playbackEnd = Date() }
            if makeStar { voiceStarCount += 1 }
            status = "잔향 대기 · 마이크 입력 차단"
            try await Task.sleep(for: .seconds(settings.sentenceSettle))
            guard boundary.owns(token), canCollect else { return false }
            markSegment(take.id) { $0.inputBlockedUntil = Date() }
            status = "대기 · 다음 문장 말하기"
            return true
        } catch {
            if boundary.owns(token) {
                report("문장 에코 실패 · \(error.localizedDescription)")
            }
            return false
        }
    }

    private func markSegment(_ id: UUID, update: (inout SentenceSegment) -> Void) {
        guard let disk, let index = takes.firstIndex(where: { $0.id == id }),
              var segment = takes[index].sentenceSegment else { return }
        var take = takes[index]
        update(&segment)
        take.sentenceSegment = segment
        do { try disk.save(take); takes[index] = take }
        catch { report(error.localizedDescription) }
    }

    private func startSentenceOutput(_ samples: [Float], rate: Double, id: UUID) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { throw problem("문장 에코 버퍼 생성 실패") }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { pointer in
            if let base = pointer.baseAddress { channel.update(from: base, count: samples.count) }
        }
        guard judy_audio_graph_available() else { throw problem("문장 에코 오디오 유닛을 사용할 수 없습니다.") }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback)
        try session.setActive(true)
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do { try engine.start() }
        catch {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
        node.scheduleBuffer(buffer)
        node.play()
        sentenceEngine = engine
        sentenceOutput = node
        playback = id
    }

    func setSavedPlaybackVolume(_ volume: Double) {
        guard account != nil, volume.isFinite else { return }
        savedPlaybackVolume = min(1, max(0, volume))
        player?.volume = Float(savedPlaybackVolume)
    }

    func play(_ id: UUID) {
        guard closedAndIdle, let disk, let take = visibleTakes.first(where: { $0.id == id && $0.playable }) else { return }
        let source = disk.audio(take)
        let ownership = session
        stopPlayback()
        working = true
        Task {
            defer { finishWork() }
            var temporary: URL?
            defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }
            do {
                let rms = take.quality?.rms ?? 0
                // Target −23 dBFS RMS, with a maximum boost of about 18 dB.
                let gain = AudioFiles.playbackGain(rms: rms, maximum: 8)
                if gain > 1 {
                    let url = FileManager.default.temporaryDirectory.appending(path: "judy-playback-\(UUID()).caf")
                    temporary = url
                    try await Task.detached(priority: .userInitiated) {
                        try AudioFiles.renderLouderPlayback(source, to: url, gain: gain)
                    }.value
                }
                guard session == ownership, foreground,
                      visibleTakes.contains(where: { $0.id == id && $0.playable }) else { return }
                try playURL(temporary ?? source, id: id, gain: Float(savedPlaybackVolume))
                playbackCopy = temporary
                temporary = nil
                status = take.sourceID == nil ? "저장된 음성 재생" : "오프라인 효과 적용본 재생"
            } catch { report(error.localizedDescription) }
        }
    }

    private func playURL(_ url: URL, id: UUID, gain: Float) throws {
        stopPlayback()
        try AVAudioSession.sharedInstance().setCategory(.playback)
        try AVAudioSession.sharedInstance().setActive(true)
        let audio: AVAudioPlayer
        do {
            audio = try AVAudioPlayer(contentsOf: url)
            audio.volume = gain
            guard audio.prepareToPlay(), audio.play() else { throw problem("파일 재생 실패") }
        } catch {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
        player = audio
        playback = id
        Task {
            try? await Task.sleep(for: .seconds(audio.duration + 0.05))
            if player === audio { stopPlayback() }
        }
    }

    func stopPlayback() {
        if player != nil || sentenceEngine != nil {
            player?.stop()
            sentenceOutput?.stop()
            sentenceEngine?.stop()
            if service == nil { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        }
        player = nil; sentenceEngine = nil; sentenceOutput = nil; playback = nil
        if let playbackCopy { try? FileManager.default.removeItem(at: playbackCopy) }
        playbackCopy = nil
    }

    func updateNote(_ id: UUID, _ note: String) {
        guard !working, let disk, var take = visibleTakes.first(where: { $0.id == id }) else { return }
        take.note = String(note.prefix(1000))
        do {
            try disk.save(take)
            if let index = takes.firstIndex(where: { $0.id == id }) { takes[index] = take }
        } catch { report(error.localizedDescription) }
    }

    func delete(_ id: UUID) {
        guard closedAndIdle, let disk, let take = visibleTakes.first(where: { $0.id == id }) else { return }
        stopPlayback()
        do {
            for item in takes.filter({ $0.owner == take.owner && $0.sourceID == id }) + [take] {
                try disk.delete(item)
                takes.removeAll { $0.id == item.id }
            }
            status = "녹음과 연결 효과 적용본 삭제"
            scheduleCopyCleanup(disk)
        } catch { report("삭제 오류 · \(error.localizedDescription)") }
    }

    func render(_ id: UUID) {
        guard closedAndIdle, canCollect, let disk, let source = visibleTakes.first(where: { $0.id == id && $0.playable && $0.sourceID == nil }) else { return }
        var copy = Take(owner: source.owner, mode: .effect, expires: source.expires, consent: source.consent, tuning: tuning)
        copy.sourceID = source.id
        copy.consentVersion = source.consentVersion
        copy.processing = "오프라인 효과 적용 · 실시간 스피커 출력의 기록 아님"
        copy.tuning.karaokeStage = 2
        do { try disk.save(copy) } catch { report(error.localizedDescription); return }
        let draft = copy
        let ownership = session
        working = true
        Task {
            defer { finishWork() }
            do {
                let rendered = try await Task.detached(priority: .utility) {
                    try EffectRender.render(source: disk.audio(source), destination: disk.audio(draft), tuning: draft.tuning)
                    return disk.finalize(draft)
                }.value
                guard session == ownership, canCollect, source.expires > Date() else {
                    try disk.delete(draft); return
                }
                try disk.save(rendered)
                takes.append(rendered)
                status = rendered.state.label
            } catch {
                do { try disk.delete(draft) } catch { report("효과 적용본 정리 실패 · \(error.localizedDescription)") }
                report(error.localizedDescription)
            }
        }
    }

    func export(_ id: UUID, folder: URL) {
        guard closedAndIdle, let disk, visibleTakes.contains(where: { $0.id == id && $0.playable }) else { return }
        exportCopy(id, folder: folder, disk: disk)
    }

    private func exportCopy(_ id: UUID, folder: URL, disk: LabDisk) {
        guard let take = visibleTakes.first(where: { $0.id == id }) else { return }
        working = true
        let ownership = session
        Task {
            defer { finishWork() }
            do {
                let package = try await Task.detached(priority: .utility) { try disk.export(take) }.value
                guard ownership == session, take.expires > Date() else { try disk.remove(package); return }
                let copy = try await Task.detached(priority: .utility) { try disk.copyExport(package, to: folder, take: take) }.value
                if ownership != session || take.expires <= Date() {
                    try await Task.detached(priority: .utility) { try disk.retryExportCleanup(cancelledName: copy) }.value
                    try disk.remove(package)
                    return
                }
                status = "WAV와 메타데이터 내보내기 확인 · 복사본 추적 등록"
            } catch { report(error.localizedDescription) }
        }
    }

    private func finishWork() {
        working = false
        if purgeDeferred { purge() }
    }

    private func purge() {
        guard let disk else { return }
        guard !working else { purgeDeferred = true; return }
        purgeDeferred = false
        for take in takes where take.expires <= Date() {
            do {
                if playback == take.id { stopPlayback() }
                try disk.delete(take)
                takes.removeAll { $0.id == take.id }
            } catch { report("만료 파일 파기 실패 · \(error.localizedDescription)") }
        }
        scheduleCopyCleanup(disk)
    }

    private func scheduleCopyCleanup(_ disk: LabDisk) {
        guard !copyMaintenanceRunning else { return }
        copyMaintenanceRunning = true
        Task {
            defer {
                copyMaintenanceRunning = false
                objectWillChange.send()
            }
            do { try await Task.detached(priority: .utility) { try disk.retryExportCleanup() }.value }
            catch { report(error.localizedDescription) }
        }
    }

    private func recover() {
        guard let disk else { return }
        let pending = takes.filter { $0.state == .pending }
        do {
            try disk.cleanTemporaryFiles()
        } catch { report("임시 파일 시작 정리 오류 · \(error.localizedDescription)") }
        guard !pending.isEmpty else { return }
        working = true
        Task {
            defer { finishWork() }
            for take in pending {
                do {
                    if take.mode == .effect {
                        try disk.delete(take)
                        takes.removeAll { $0.id == take.id }
                    } else {
                        let recovered = await Task.detached(priority: .utility) { disk.finalize(take, recovered: true) }.value
                        try disk.save(recovered)
                        if let index = takes.firstIndex(where: { $0.id == recovered.id }) { takes[index] = recovered }
                    }
                } catch { report("미완료 파일 복구 실패 · \(error.localizedDescription)") }
            }
        }
    }

    func verifySignedOutGate() async {
        while copyMaintenanceRunning || working { try? await Task.sleep(for: .milliseconds(50)) }
        guard account == nil else { return }
        open()
        let blocked = phase == .closed && !recording && service == nil
        let message = blocked ? "초기 접근 검사 통과 · 로그아웃 상태에서 창문·마이크 시작 차단" : "초기 접근 검사 실패"
        report(message, level: blocked ? "INFO" : "ERROR")
        print(message)
    }

    func runSkySignalCheck() {
        guard closedAndIdle, foreground,
              ProcessInfo.processInfo.arguments.contains("--judy-developer"),
              let disk, let token = boundary.request(), boundary.beginOpening(token) else { return }
        stopPlayback()
        mode = .live
        phase = .opening
        status = "밤하늘 테스트 · 합성 신호 준비"
        Task {
            try? await Task.sleep(for: .milliseconds(620))
            guard boundary.owns(token), boundary.beginRecording(token) else { return }
            let audio = KaraokeService()
            let source = AVAudioPlayerNode()
            let session = AVAudioSession.sharedInstance()
            do {
                let rate = 48_000.0
                guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
                      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 172_800),
                      let samples = buffer.floatChannelData?[0] else { throw problem("테스트 신호 생성 실패") }
                buffer.frameLength = buffer.frameCapacity
                for index in 0..<Int(buffer.frameLength) {
                    let t = Double(index) / rate
                    let pulse = t < 1.5 ? pow(sin(.pi * (t * 4).truncatingRemainder(dividingBy: 1)), 2) : 0
                    samples[index] = Float(0.32 * pulse * sin(2 * .pi * 220 * t))
                }
                try session.setCategory(.playback)
                try session.setActive(true)
                audio.engine.attach(source)
                try audio.prepareGraph(
                    source: source, format: format, url: disk.root,
                    tuning: reference, recordInput: false, measureInput: true
                )
                let id = UUID()
                audio.meter = { [weak self] seconds, rms in
                    DispatchQueue.main.async { self?.meter(id, seconds, rms) }
                }
                audio.outputMeter = { [weak self] rms in
                    DispatchQueue.main.async {
                        guard let self, self.skyDemoID == id else { return }
                        self.outputLevel = rms
                        self.skyDemoOutputPeak = max(self.skyDemoOutputPeak, rms)
                    }
                }
                try audio.engine.start()
                guard audio.engine.isRunning else { throw problem("테스트 오디오 엔진을 시작하지 못했습니다.") }
                service = audio
                skyDemoID = id
                skyDemoOutputPeak = 0
                captureID = id
                openToken = token
                received = false
                recording = true
                phase = .open
                phrase = PhraseDetector(silence: reference.sentenceSilence, maximum: 3.5, threshold: Float(reference.sentenceThreshold))
                status = "합성 신호 테스트 · 마이크 사용 안 함"
                source.scheduleBuffer(buffer, completionHandler: nil)
                source.play()
                try? await Task.sleep(for: .seconds(5))
                if skyDemoID == id {
                    stop(reason: "밤하늘 테스트 · 입력 또는 말 끝 감지 시간 초과", interrupted: true)
                }
            } catch {
                audio.stop()
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                stop(reason: "밤하늘 테스트 실패 · \(error.localizedDescription)", interrupted: true)
                report(status)
                print(status)
            }
        }
    }

    func runOfflineCheck() {
        guard phase == .closed, !working, let disk else { return }
        working = true
        let settings = reference
        Task {
            defer { finishWork() }
            do {
                let message = try await Task.detached(priority: .utility) {
                    try EffectRender.checkSyntheticSignal(in: disk.root, tuning: settings)
                }.value
                report(message, level: "INFO")
                print(message)
            } catch {
                let message = "파일 신호 진단 실패 · \(error.localizedDescription)"
                report(message)
                print(message)
            }
        }
    }

    func retryCopies() { purge() }

    func showError(_ error: Error) { report(error.localizedDescription) }

    private func report(_ message: String, level: String = "ERROR") {
        status = message
        events = Array((events + [Event(level: level, message: message)]).suffix(500))
        do { try disk?.write(events, "events.json") }
        catch { status += " · 진단 로그 저장 실패" }
    }
}

extension Take.State {
    var label: String {
        switch self {
        case .pending: "미확정 파일"
        case .verified: "디코딩 확인 · 저장됨"
        case .quiet: "저장됨 · 무음 또는 매우 작은 입력"
        case .partial: "부분 녹음 · 오류·끊김 확인"
        case .failed: "실패 · 재생할 수 있는 녹음 미확인"
        case .recovered: "중단 후 복구 · 끝부분 확인 필요"
        }
    }
}
