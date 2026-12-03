import SwiftUI
import UniformTypeIdentifiers
import UIKit

@main struct VisionAudioWindowLabApp: App {
    @StateObject private var lab = Lab()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup("실험 창문", id: "window") {
            WindowView(lab: lab, developerMode: true)
                .onDisappear { lab.stop(reason: "실험 창 닫힘 · 수집과 출력 중단", interrupted: true) }
                .onChange(of: scenePhase, initial: true) { _, phase in lab.scene(phase) }
        }
        .defaultSize(width: 800, height: 570)
        WindowGroup("오디오 조절", id: "controls") {
            Controls(lab: lab)
        }
        .defaultSize(width: 670, height: 790)
        .restorationBehavior(.disabled)
        .defaultWindowPlacement { _, context in
            if let window = context.windows.first(where: { $0.id == "window" }) {
                WindowPlacement(.trailing(window))
            } else {
                WindowPlacement()
            }
        }
    }
}

private final class WindowPresentation: ObservableObject {
    @Published var showVoiceSettings = false
    @Published var orbBurst = false
    var openedDeveloperTools = false
}

struct WindowView: View {
    @ObservedObject var lab: Lab
    let developerMode: Bool
    @Environment(\.openWindow) var openWindow
    @StateObject private var presentation = WindowPresentation()

    private var usesOrb: Bool { lab.mode == .live }

    var body: some View {
        ZStack {
            Color.black.opacity(0.96)
            VStack(spacing: 24) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("별이 빛나는 밤").font(.title.bold())
                        if developerMode { Text(lab.mode.title).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if developerMode {
                        Button("개발자 오디오 도구", systemImage: "slider.horizontal.3") { openWindow(id: "controls") }
                    } else if lab.phase == .closed {
                        Button("음성 및 개인정보", systemImage: "mic") { presentation.showVoiceSettings = true }
                    }
                }
                if usesOrb {
                    recordingOrb
                } else {
                    GeometryReader { geometry in
                        let width = min(420, geometry.size.width - 30)
                        let opened = lab.phase == .opening || lab.phase == .open
                        ZStack {
                            RoundedRectangle(cornerRadius: 7)
                                .fill(Color(red: 0.04, green: 0.11, blue: 0.14))
                            if opened {
                                nightSky
                                    .accessibilityHidden(true)
                            }
                            HStack(spacing: 3) {
                                shutter.offset(x: opened ? -width * 0.48 : 0)
                                shutter.offset(x: opened ? width * 0.48 : 0)
                            }
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(.white.opacity(0.75), lineWidth: 3)
                        }
                        .frame(width: width, height: min(270, geometry.size.height))
                        .clipped()
                        .animation(.easeInOut(duration: opened ? 0.60 : 0.50), value: opened)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel("창문 \(lab.phase.rawValue)")
                    }
                }
                HStack(spacing: 12) {
                    if developerMode { Text(lab.phase.rawValue).fontWeight(.semibold) }
                    if lab.recording && !lab.isSkySignalCheck { Label("듣고 있어요", systemImage: "record.circle.fill").foregroundStyle(.red) }
                    Spacer()
                    Button(usesOrb
                           ? (lab.phase == .closed ? (lab.canCollect ? "녹음 시작" : "밤하늘 보기") : "종료")
                           : (lab.phase == .closed ? "창문 열기" : "창문 닫기")) {
                        if lab.phase != .closed {
                            lab.stop()
                        } else if lab.canCollect {
                            lab.open()
                        } else {
                            lab.openScenery()
                        }
                    }
                    .disabled(lab.phase == .closing || (lab.phase == .closed && lab.working))
                    if developerMode {
                        Button("즉시 중지", role: .destructive) { lab.stop(reason: "모든 출력과 새 입력 즉시 중지", interrupted: true) }
                    }
                }
                if developerMode && lab.mode == .sentence && lab.phase == .open {
                    LabeledContent("문장 에코 볼륨", value: lab.sentencePlaybackVolume.formatted(.percent))
                    Slider(value: $lab.sentencePlaybackVolume, in: 0...0.4, step: 0.05) {
                        Text("문장 에코 볼륨")
                    }
                    HStack {
                        Button("문장 끝 · 에코 듣기", action: lab.endPhrase)
                            .disabled(!lab.recording || !lab.received)
                        Button("다음 문장 말하기", action: lab.nextPhrase)
                            .disabled(!lab.isSegmentReady)
                    }
                }
                if developerMode {
                    Text(lab.status).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                } else if lab.phase == .closed && lab.canCollect {
                    Text(usesOrb ? "준비되면 이야기를 들려주세요." : "창문이 열리면 이야기를 들려주세요.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if lab.mode == .sentence && lab.phase == .open && lab.outputActive {
                    Text("메아리가 돌아와요.").font(.footnote).foregroundStyle(.secondary)
                } else if lab.mode == .sentence && lab.recording && lab.received {
                    Button("말 끝", action: lab.endPhrase).buttonStyle(.plain)
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(30)
        }
        .glassBackgroundEffect(displayMode: .never)
        .sheet(isPresented: $presentation.showVoiceSettings) {
            VStack {
                HStack {
                    Text("음성 및 개인정보").font(.headline)
                    Spacer()
                    Button("완료") { presentation.showVoiceSettings = false }
                }.padding()
                Controls(lab: lab, visitorOnly: true)
            }
            .onAppear { lab.refreshPermission() }
        }
        .task {
            if developerMode && !presentation.openedDeveloperTools {
                presentation.openedDeveloperTools = true
                openWindow(id: "controls")
            }
            if ProcessInfo.processInfo.arguments.contains("--judy-sky-check") {
                await lab.verifySignedOutGate()
                lab.runSkySignalCheck()
            } else if ProcessInfo.processInfo.arguments.contains("--judy-file-check") {
                await lab.verifySignedOutGate()
                lab.runOfflineCheck()
            }
        }
    }

    private var recordingOrb: some View {
        let intensity = lab.recording ? min(Double(lab.level) * 15, 1) : 0
        return ZStack {
            nightSky
            if lab.phase == .opening || lab.recording {
                Circle()
                    .fill(.white)
                    .frame(width: 58, height: 58)
                    .shadow(color: .white.opacity(0.65 + intensity * 0.35), radius: 14 + intensity * 26)
                    .scaleEffect(1 + intensity * 0.5)
                    .animation(.easeOut(duration: 0.14), value: intensity)
                    .transition(.opacity)
            }
            if presentation.orbBurst {
                ZStack {
                    ForEach(0..<18) { index in
                        Circle()
                            .fill(index.isMultiple(of: 3) ? .cyan : .white)
                            .frame(width: index.isMultiple(of: 3) ? 6 : 3)
                            .offset(x: 33)
                            .rotationEffect(.degrees(Double(index) * 20))
                    }
                    Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1)
                        .frame(width: 58, height: 58)
                }
                .transition(.scale(scale: 0.35).combined(with: .opacity))
            }
        }
        .frame(maxWidth: 420, maxHeight: 270)
        .clipShape(.rect(cornerRadius: 12))
        .accessibilityHidden(true)
        .task(id: lab.voiceStarCount) {
            guard lab.voiceStarCount > 0 else {
                presentation.orbBurst = false
                return
            }
            withAnimation(.easeOut(duration: 0.30)) { presentation.orbBurst = true }
            do { try await Task.sleep(for: .milliseconds(340)) } catch { return }
            withAnimation(.easeOut(duration: 0.55)) { presentation.orbBurst = false }
        }
    }

    private var nightSky: some View {
        let voiceStars = lab.voiceStarCount + (lab.showsDemoStar ? 1 : 0)
        let resonance = lab.mode == .live ? min(Double(lab.outputLevel) * 30, 1) : 0
        return Canvas { context, size in
            if resonance > 0 {
                let center = CGPoint(x: size.width * 0.5, y: size.height * 0.55)
                context.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .radialGradient(
                        Gradient(colors: [.blue.opacity(resonance * 0.45), .clear]),
                        center: center, startRadius: 0, endRadius: size.width * 0.55
                    )
                )
            }
            for star in Self.stars {
                let rect = CGRect(
                    x: star.x * size.width, y: star.y * size.height,
                    width: star.radius * 2, height: star.radius * 2
                )
                context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(star.opacity)))
            }
            for index in 0..<voiceStars {
                let x = 0.18 + Double((index * 37 + 21) % 67) / 100
                let y = 0.18 + Double((index * 29 + 10) % 58) / 100
                let center = CGPoint(x: size.width * x, y: size.height * y)
                let halo = CGRect(x: center.x - 11, y: center.y - 11, width: 22, height: 22)
                context.fill(Path(ellipseIn: halo), with: .radialGradient(
                    Gradient(colors: [.cyan.opacity(0.6), .clear]),
                    center: center, startRadius: 0, endRadius: 11
                ))
                context.fill(Path(ellipseIn: CGRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4)), with: .color(.white))
            }
        }
        .background {
            LinearGradient(
                colors: [Color(red: 0.02, green: 0.04, blue: 0.12), Color(red: 0.09, green: 0.14, blue: 0.24)],
                startPoint: .top, endPoint: .bottom
            )
        }
    }

    private static let stars: [(x: CGFloat, y: CGFloat, radius: CGFloat, opacity: Double)] = (0..<110).map { i in
        let x = CGFloat((i * 131 + 37) % 997) / 997
        let y = CGFloat((i * 83 + i * i * 19 + 23) % 991) / 991
        return (x, y, i.isMultiple(of: 9) ? 1.2 : 0.6, 0.35 + Double(i % 7) * 0.09)
    }

    private var shutter: some View {
        Rectangle().fill(Color(red: 0.14, green: 0.17, blue: 0.19))
            .overlay(alignment: .trailing) { Rectangle().fill(.white.opacity(0.14)).frame(width: 1) }
    }
}

struct Controls: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var lab: Lab
    var visitorOnly = false
    @StateObject private var form = ControlForm()

    var body: some View {
        TabView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !visitorOnly { status }
                    account
                    access
                    if !visitorOnly { modes }
                }.padding(24)
            }.tabItem { Label(visitorOnly ? "설정" : "실험", systemImage: "waveform") }
            if !visitorOnly {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        effects
                        backgrounds
                        presets
                    }.padding(24)
                }.tabItem { Label("오디오", systemImage: "slider.horizontal.3") }
            }
            NavigationStack {
                List(lab.visibleTakes) { take in
                    Button {
                        form.selected = take
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(take.mode.title).font(.headline)
                            Text(take.started.formatted(date: .abbreviated, time: .standard))
                            Text("\(take.state.label) · \(take.duration, specifier: "%.2f")초").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .overlay {
                    if lab.visibleTakes.isEmpty {
                        ContentUnavailableView(lab.account == nil ? "관람 시작 후 확인" : "저장된 녹음 없음", systemImage: "waveform")
                    }
                }
                .sheet(item: $form.selected) { selection in
                    NavigationStack {
                        Group {
                            if let take = lab.visibleTakes.first(where: { $0.id == selection.id }) {
                                TakeDetail(lab: lab, take: take)
                            } else {
                                ContentUnavailableView("녹음을 열 수 없음", systemImage: "lock")
                            }
                        }
                        .toolbar {
                            Button("닫기") { form.selected = nil }
                        }
                    }
                }
                .onChange(of: lab.account?.id) { _, _ in form.selected = nil }
            }.tabItem { Label("녹음", systemImage: "folder") }
            if !visitorOnly {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("진단 결과").font(.title2.bold())
                        Text("최근 진단 로그 500개")
                        Button("밤하늘 합성 신호 테스트", action: lab.runSkySignalCheck)
                            .disabled(!lab.closedAndIdle)
                        Button("합성 파일 신호 검사 · 마이크·스피커 사용 없음", action: lab.runOfflineCheck)
                            .disabled(!lab.closedAndIdle)
                        Button("만료·삭제 대기 복사본 정리", action: lab.retryCopies)
                        ForEach(lab.events.reversed()) { event in
                            VStack(alignment: .leading) {
                                Text(event.date.formatted() + " · " + event.level).font(.caption)
                                Text(event.message).textSelection(.enabled)
                            }
                            Divider()
                        }
                    }.padding(24)
                }.tabItem { Label("진단", systemImage: "stethoscope") }
            }
        }
        .confirmationDialog("음성 녹음 및 기기 내 보관", isPresented: $form.confirmCreation, titleVisibility: .visible) {
            Button("동의하고 시작") {
                lab.startVisit(nickname: form.nickname, consentDate: Date())
                if lab.account != nil { form.nickname = "" }
            }
            Button("동의하지 않음", role: .cancel) {}
        } message: {
            Text("메아리 체험을 위해 닉네임과 효과 전 음성을 이 기기에 저장해요. 녹음은 최대 1년 보관하며, 현재 관람 세션에서 재생하거나 삭제할 수 있어요. 세션이 끝나면 닉네임으로 다시 열 수 없어요. 동의하지 않아도 밤하늘을 볼 수 있어요.")
        }
        .confirmationDialog("기기 내 녹음 및 보관", isPresented: $form.confirmConsent, titleVisibility: .visible) {
            Button("설명한 범위에 동의", action: lab.confirmConsent)
            Button("동의하지 않음", role: .cancel) {}
        } message: {
            Text("녹음 구간의 효과 전 입력을 최대 1년 보관합니다. 현재 관람 세션에서 녹음을 관리할 수 있습니다. 동의 철회 시 새 수집이 즉시 중지되며 기존 파일은 목록에서 직접 삭제할 수 있습니다.")
        }
        .confirmationDialog("새 수집에 대한 동의를 철회할까요?", isPresented: $form.confirmWithdraw, titleVisibility: .visible) {
            Button("철회하고 즉시 중지", role: .destructive, action: lab.withdraw)
            Button("취소", role: .cancel) {}
        } message: { Text("현재까지 받은 부분은 구분해 보관됩니다. 녹음 목록에서 기존 파일과 연결 복사본을 삭제할 수 있습니다.") }
        .confirmationDialog("임시 시험음 재생과 입력 분석", isPresented: $form.confirmProbe, titleVisibility: .visible) {
            Button("시험음에 동의하고 실행", action: lab.armProbe)
            Button("취소", role: .cancel) {}
        } message: {
            Text("창문이 완전히 열린 뒤 1초 후 작은 시험음이 재생됩니다. 말하지 말아 주세요. 입력·출력 수치와 오류만 남기며 마이크 음성 파일은 만들지 않습니다. AEC 제거 성능을 판정하는 검사는 아닙니다.")
        }
        .fileImporter(isPresented: $form.backgroundPicker, allowedContentTypes: [.audio]) { result in
            switch result {
            case .success(let url): lab.setBackground(url)
            case .failure(let error): lab.showError(error)
            }
        }
    }

    private var status: some View {
        GroupBox("창문과 신호") {
            VStack(alignment: .leading, spacing: 10) {
                Button("밤하늘 창 다시 표시", systemImage: "macwindow") {
                    openWindow(id: "window")
                }
                HStack {
                    Button(lab.phase == .closed ? "창문 열기" : "창문 닫기") {
                        if lab.phase == .closed { lab.open() } else { lab.stop() }
                    }.disabled(lab.phase == .closed && lab.working)
                    Button("모든 출력 즉시 중지", role: .destructive) {
                        lab.stop(reason: "모든 출력과 새 입력 즉시 중지", interrupted: true)
                    }
                }
                Text(lab.phase.rawValue + " · " + lab.status)
                LabeledContent("입력", value: lab.received ? "수신" : "수신 없음")
                ProgressView(value: min(Double(lab.level) * 4, 1)) { Text("입력 레벨") }
                ProgressView(value: min(Double(lab.outputLevel) * 4, 1)) { Text("엔진 출력 레벨") }
                Text(lab.outputActive ? "출력 경로 활성" : "출력 정지")
                Text(lab.processing).font(.caption).foregroundStyle(.secondary)
                Text(lab.audioRoute).font(.caption).foregroundStyle(.secondary)
                Text("입력 RMS \(lab.level, specifier: "%.5f") · 출력 RMS \(lab.outputLevel, specifier: "%.5f")")
                    .font(.caption.monospacedDigit())
                #if targetEnvironment(simulator)
                if lab.mode == .live && lab.simulatorLiveMonitor {
                    LabeledContent("이어폰 잔향 크기", value: String(format: "×%.1f", lab.simulatorMonitorBoost))
                    Slider(value: $lab.simulatorMonitorBoost, in: KaraokeService.simulatorBoostRange, step: 0.5) {
                        Text("이어폰 잔향 크기")
                    }
                }
                #endif
                if lab.mode == .sentence {
                    Toggle("말 끝 자동 감지", isOn: setting(\.sentenceAutomatic))
                    Text("자동 감지를 켜면 에코 뒤에 별이 남고, 잔향이 끝나면 다음 말을 받습니다. 끄면 버튼으로 진행합니다.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("문장 끝 · 에코 듣기", action: lab.endPhrase).disabled(!lab.recording)
                        Button("다음 문장 말하기", action: lab.nextPhrase).disabled(!lab.isSegmentReady)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var account: some View {
        GroupBox("관람 세션") {
            VStack(alignment: .leading, spacing: 10) {
                if let account = lab.account {
                    Text(account.nickname).font(.headline)
                    Button("관람 종료", role: .destructive, action: lab.endSession)
                    Text("관람 시작 15분 뒤 자동 종료돼요.").font(.caption)
                } else {
                    TextField("닉네임", text: $form.nickname).textInputAutocapitalization(.never)
                    Button("관람 시작") { form.confirmCreation = true }
                        .disabled(!lab.closedAndIdle || !lab.diskAvailable ||
                                  form.nickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }



    private var access: some View {
        GroupBox("음성 및 개인정보") {
            VStack(alignment: .leading, spacing: 10) {
                Text("마이크는 창문 실험의 목소리 입력과 에코에 사용됩니다. 보관 파일은 앱 효과가 섞이기 전 입력입니다. AEC로 음향 재유입이 모두 제거되는지는 별도 확인이 필요합니다.")
                LabeledContent("OS 마이크", value: lab.permission)
                LabeledContent("앱 보관 동의", value: lab.consent?.formatted() ?? "미동의")
                LabeledContent("현재 저장 범위", value: currentScope)
                HStack {
                    Button("OS 마이크 권한 요청", action: lab.requestPermission)
                        .disabled(lab.account == nil || lab.consent == nil || lab.permission != "요청 전")
                    Button("앱 설정") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    if lab.consent == nil {
                        Button("보관 안내 및 동의") { form.confirmConsent = true }.disabled(lab.account == nil || !lab.closedAndIdle)
                    } else {
                        Button("동의 철회", role: .destructive) { form.confirmWithdraw = true }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var currentScope: String {
        if !lab.canCollect || lab.permission.contains("마이크 없음") {
            return "새 음성과 파생 파일을 수집하지 않습니다."
        }
        return lab.mode.scope
    }

    private var modes: some View {
        GroupBox("저장 모드") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("일반 실험", selection: Binding(get: { lab.mode }, set: lab.selectMode)) {
                    ForEach([TakeMode.live, .sentence, .silent]) { Text($0.title).tag($0) }
                    if ![.live, .sentence, .silent].contains(lab.mode) { Text(lab.mode.title).tag(lab.mode) }
                }.disabled(!lab.closedAndIdle)
                Text(lab.mode.scope)
                #if targetEnvironment(simulator)
                if lab.mode == .live {
                    Toggle("헤드폰으로 테스트 · 시스템 음성 처리 OFF", isOn: $lab.simulatorLiveMonitor)
                        .disabled(!lab.closedAndIdle)
                    Text("Mac 출력이 헤드폰으로 설정된 상태에서 켜세요. 시뮬레이터 전용 비교 경로입니다.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("잔향 없이 지연음만 듣기", isOn: $lab.microphoneDelayOnly)
                    Button("현재 세션 출력 비교") { lab.checkLiveOutput() }
                        .disabled(!lab.canCheckLiveOutput)
                    Text(lab.liveOutputCheckStatus.isEmpty ? "창문이 닫혀 있으면 버튼이 창문을 열고 바로 재생합니다. 시험 중에는 잠시 조용히 있어 주세요." : lab.liveOutputCheckStatus)
                        .font(.caption).foregroundStyle(.secondary)
                }
                #endif
                Divider()
                Text("진단 실험").font(.headline)
                Text("A와 B에서 같은 문장을 녹음하세요. 둘 다 시스템 음성 처리용 경로를 쓰며, B에서만 처리를 우회합니다. 스피커 출력은 음소거됩니다.")
                HStack {
                    Button("A · 시스템 음성 처리 켬") { lab.selectMode(.processingKept) }
                    Button("B · 시스템 음성 처리 우회") { lab.selectMode(.processingBypassed) }
                }.disabled(!lab.closedAndIdle)
                Button("임시 시험음 안내") { form.confirmProbe = true }.disabled(!lab.closedAndIdle)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var effects: some View {
        GroupBox("목소리와 잔향") {
            VStack(alignment: .leading, spacing: 12) {
                slider("목소리 출력", \.karaokeMonitor, 0...0.2, digits: 3)
                if lab.mode == .live {
                    Picker("잔향 비교", selection: $lab.spatialEchoComparison) {
                        Text("기본 잔향").tag(false)
                        Text("구에서 퍼지는 잔향").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .disabled(!lab.closedAndIdle)
                    LabeledContent("울림 크기", value: String(format: "×%.1f", lab.liveEcho.makeup))
                    Slider(value: $lab.liveEcho.makeup, in: LiveEchoSettings.makeupRange, step: 0.5) {
                        Text("울림 크기")
                    }
                    Text("조금씩 올리다가 삐 소리가 나거나 소리가 찢어지면 한 칸 내리세요.")
                        .font(.caption).foregroundStyle(.secondary)
                    Picker("울림 공간", selection: $lab.liveEcho.room) {
                        ForEach(LiveEchoSettings.Room.allCases) { Text($0.title).tag($0) }
                    }
                    LabeledContent("저음 줄이기 · Hz", value: String(format: "%.0f 아래", lab.liveEcho.lowCutHz))
                    Slider(value: $lab.liveEcho.lowCutHz, in: LiveEchoSettings.lowCutRange, step: 10) {
                        Text("저음 줄이기")
                    }
                    LabeledContent("고음 줄이기 · Hz", value: String(format: "%.0f 위", lab.liveEcho.highCutHz))
                    Slider(value: $lab.liveEcho.highCutHz, in: LiveEchoSettings.highCutRange, step: 500) {
                        Text("고음 줄이기")
                    }
                    Text("웅 하고 울리면 저음 값을 올리고, 삐 하고 울리면 고음 값을 내리세요.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                slider("딜레이 시간 · 초", \.karaokeDelay, 0.05...0.25, digits: 3)
                if lab.mode != .live { slider("에코 강도", \.karaokeDelayMix, 0...25, digits: 2) }
                Group {
                    Toggle("자연스러운 잔향만 출력", isOn: setting(\.karaokeNatural)).disabled(lab.mode == .live)
                    Toggle("부드러운 잔향", isOn: setting(\.karaokeSoftTail)).disabled(lab.mode == .live || !lab.tuning.karaokeNatural)
                    Toggle("AGC", isOn: setting(\.karaokeAGC))
                }.disabled(!lab.closedAndIdle)
                if lab.mode != .live && !(lab.tuning.karaokeNatural && lab.tuning.karaokeSoftTail) {
                    slider("리버브 wet · %", \.karaokeReverb, 0...30, digits: 2)
                }
                let room = lab.mode == .live ? "\(lab.liveEcho.room.rawValue) \(Int(KaraokeService.liveRoomMix))% · 원음 없음" :
                    (lab.tuning.karaokeNatural && lab.tuning.karaokeSoftTail ? "mediumRoom 80%" : "smallRoom")
                let gain = lab.mode == .live ? KaraokeService.liveOutputGain(lab.tuning, makeup: lab.liveEcho.makeup) : lab.tuning.voiceGain
                Text("기본 출력 게인 " + gain.formatted(.number.precision(.fractionLength(4))) + " · " +
                     room)
                    .font(.caption)
            }
        }
    }

    private var backgrounds: some View {
        GroupBox("배경음") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(lab.background == nil ? "OFF" : "파일 선택됨 · 실시간 모드 3단계")
                    Button("파일 선택") { form.backgroundPicker = true }
                    Button("끄기") { lab.setBackground(nil) }
                }.disabled(!lab.closedAndIdle)
                slider("배경음 음량 · 실효 상한 0.15", \.backgroundVolume, 0...0.2, digits: 3)
            }
        }
    }

    private var presets: some View {
        GroupBox("프리셋") {
            VStack(alignment: .leading, spacing: 10) {
                Button("Mac 기준 프리셋 · 2026-11-28") { lab.apply(lab.reference) }
                Text("Vision Pro 음량 기준은 실기에서 확인하세요. 최초 출력은 0.025입니다.").font(.caption)
                TextField("저장할 프리셋 이름", text: $form.preset)
                Button("현재 설정 저장") { lab.savePreset(form.preset) }
                ForEach(lab.presets) { value in
                    Button("불러오기 · " + value.name) { lab.apply(value.tuning) }
                }
            }.disabled(!lab.closedAndIdle)
        }
    }

    private func setting<T>(_ path: WritableKeyPath<Tuning, T>) -> Binding<T> {
        Binding(get: { lab.tuning[keyPath: path] }, set: { value in
            var changed = lab.tuning
            changed[keyPath: path] = value
            lab.apply(changed)
        })
    }

    private func slider(_ title: String, _ path: WritableKeyPath<Tuning, Double>,
                        _ range: ClosedRange<Double>, digits: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title, value: lab.tuning[keyPath: path].formatted(.number.precision(.fractionLength(digits))))
            Slider(value: setting(path), in: range) { Text(title) }
        }
    }
}

struct TakeDetail: View {
    @ObservedObject var lab: Lab
    let take: Take
    @StateObject private var form = TakeForm()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(take.mode.title).font(.title2.bold())
                Text(take.state.label)
                LabeledContent("생성 시각", value: take.started.formatted())
                LabeledContent("디코딩 길이", value: take.duration.formatted() + "초")
                LabeledContent("만료일", value: take.expires.formatted())
                LabeledContent("동의 시각·버전", value: take.consent.formatted() + " · " + take.consentVersion)
                Text(take.mode.scope)
                Text(take.processing)
                if let source = take.sourceID { Text("연결 원본 " + source.uuidString).textSelection(.enabled) }
                if let segment = take.sentenceSegment {
                    Text("문장 \(segment.index) · 수집 \(segment.captureStart.formatted(date: .omitted, time: .standard))~\(segment.captureEnd.formatted(date: .omitted, time: .standard))")
                    if let start = segment.playbackStart { Text("에코 시작 " + start.formatted()) }
                    if let end = segment.inputBlockedUntil { Text("입력 차단 종료 " + end.formatted()) }
                }
                if let pair = take.comparisonID { Text("처리 비교 " + pair.uuidString).textSelection(.enabled) }
                if let warning = take.error { Text(warning).foregroundStyle(.orange) }
                if let quality = take.quality {
                    Text("피크 \(quality.peak, specifier: "%.4f") · RMS \(quality.rms, specifier: "%.4f") · 무음 \(quality.silentFraction * 100, specifier: "%.1f")% · 포화 \(quality.clippedFraction * 100, specifier: "%.2f")%")
                    Text(quality.warnings.joined(separator: " · "))
                }
                if let stream = take.continuity {
                    Text(stream.summary)
                    Text(stream.scope).font(.caption)
                }
                DisclosureGroup("시작 설정과 변경 이력") {
                    Text(settings(take.tuning))
                    ForEach(Array(take.changes.enumerated()), id: \.offset) { _, change in
                        Text("+" + change.elapsed.formatted(.number.precision(.fractionLength(2))) + "초 · " + settings(change.tuning))
                    }
                }
                if take.playable {
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("저장본 재생 볼륨", value: lab.savedPlaybackVolume.formatted(.percent))
                        Slider(
                            value: Binding(get: { lab.savedPlaybackVolume }, set: lab.setSavedPlaybackVolume),
                            in: 0...1,
                            step: 0.05
                        ) {
                            Text("저장본 재생 볼륨")
                        }
                        .accessibilityValue(lab.savedPlaybackVolume.formatted(.percent))
                    }
                }
                HStack {
                    Button(take.sourceID == nil ? "효과 전 입력 듣기" : "효과 적용본 듣기") { lab.play(take.id) }
                        .disabled(!take.playable || !lab.closedAndIdle)
                    Button("재생 정지", action: lab.stopPlayback).disabled(lab.playback == nil)
                }
                if take.sourceID == nil {
                    Button("현재 설정으로 효과 적용본 생성·저장") { lab.render(take.id) }
                        .disabled(!take.playable || !lab.closedAndIdle || !lab.canCollect)
                    if !lab.canCollect { Text("새 효과 적용본 저장에는 현재 세션의 보관 동의와 OS 마이크 허용이 필요합니다.").font(.caption) }
                }
                if take.sourceID == nil && take.playable {
                    GroupBox("향후 다른 관람객에게 들려주기") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("이 녹음의 공유 의향을 선택합니다. 실제 재생 기능이 도입되면 대상과 보관 범위를 안내하고 다시 확인합니다.")
                                .font(.caption)
                            LabeledContent("현재 선택", value: take.sharingPreference?.granted == true ? "동의" : "미동의")
                            HStack {
                                Button("동의") { lab.setSharingPreference(take.id, granted: true) }
                                Button("미동의") { lab.setSharingPreference(take.id, granted: false) }
                            }
                            .disabled(!lab.closedAndIdle)
                        }
                    }
                }
                TextField("메모", text: $form.memo, axis: .vertical)
                Button("메모 저장") { lab.updateNote(take.id, form.memo) }.disabled(lab.working)
                HStack {
                    Button("WAV + 메타데이터 내보내기") { form.confirmExport = true }.disabled(!take.playable || !lab.closedAndIdle)
                    Button("녹음 삭제", role: .destructive) { form.confirmDelete = true }.disabled(!lab.closedAndIdle)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
        }
        .onAppear { form.memo = take.note }
        .confirmationDialog("녹음과 연결 파일을 삭제할까요?", isPresented: $form.confirmDelete, titleVisibility: .visible) {
            Button("삭제", role: .destructive) { lab.delete(take.id) }
            Button("취소", role: .cancel) {}
        } message: { Text("연결 효과 적용본과 추적한 WAV 복사본도 함께 정리합니다.") }
        .confirmationDialog("비공개 WAV와 메타데이터를 내보낼까요?", isPresented: $form.confirmExport, titleVisibility: .visible) {
            Button("기기 내 폴더 선택") { form.folderPicker = true }
            Button("취소", role: .cancel) {}
        } message: {
            Text("이 복사본에도 원본의 만료일이 적용됩니다. 저장 시 추적하지만 옮기거나 추가로 복제한 파일은 직접 삭제해야 합니다. 기기의 로컬 폴더를 선택해 주세요.")
        }
        .fileImporter(isPresented: $form.folderPicker, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let folder): lab.export(take.id, folder: folder)
            case .failure(let error): lab.showError(error)
            }
        }
    }

    private func settings(_ value: Tuning) -> String {
        "목소리 \(value.karaokeMonitor.formatted()) · 딜레이 \(value.karaokeDelay.formatted())초 · 에코 \(value.karaokeDelayMix.formatted()) · AGC 요청 \(value.karaokeAGC ? "ON" : "OFF") · 자연 \(value.karaokeNatural ? "ON" : "OFF") · 부드러운 잔향 \(value.karaokeSoftTail ? "ON" : "OFF") · 배경음 \(value.backgroundVolume.formatted())"
    }
}


private final class ControlForm: ObservableObject {
    @Published var nickname = ""
    @Published var preset = ""
    @Published var confirmConsent = false
    @Published var confirmCreation = false
    @Published var confirmWithdraw = false
    @Published var confirmProbe = false
    @Published var backgroundPicker = false
    @Published var selected: Take?
}

private final class TakeForm: ObservableObject {
    @Published var memo = ""
    @Published var confirmDelete = false
    @Published var folderPicker = false
    @Published var confirmExport = false
}
