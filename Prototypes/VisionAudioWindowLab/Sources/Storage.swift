import Foundation
import CryptoKit

enum TakeMode: String, CaseIterable, Codable, Identifiable {
    case live, sentence, silent, processingKept, processingBypassed, probe, effect
    var id: Self { self }
    var title: String {
        switch self {
        case .live: "실시간 잔향"
        case .sentence: "문장 교대"
        case .silent: "무출력 녹음 · 음성 처리 OFF"
        case .processingKept: "진단 A · 처리 유지"
        case .processingBypassed: "진단 B · 처리 우회"
        case .probe: "임시 시험음 진단"
        case .effect: "효과 적용본"
        }
    }
    var scope: String {
        switch self {
        case .live, .silent: "완전 열림부터 닫기 시작 전까지의 효과 전 입력"
        case .sentence: "문장 수집 구간의 효과 전 입력만. 에코 재생·대기 중에는 수집하지 않습니다."
        case .processingKept, .processingBypassed: "스피커 무출력 조건에서 효과 전 입력을 각각 별도 저장합니다."
        case .probe: "음성 파일 없음. 입력·출력 탭 수치와 오류만 남깁니다."
        case .effect: "선택한 원본과 설정으로 만든 오프라인 파일. 원본의 동의·만료일을 상속합니다."
        }
    }
}

struct Take: Identifiable, Codable {
    enum State: String, Codable { case pending, verified, quiet, partial, failed, recovered }
    var id = UUID()
    var owner: UUID
    var mode: TakeMode
    var started = Date()
    var ended: Date?
    var expires: Date
    var consent: Date
    var consentVersion = "prototype-v1"
    var sharingPreference: ConsentChoice?
    var tuning: Tuning
    var processing = "시작 전 · 확인되지 않음"
    var changes: [TuningChange] = []
    var state = State.pending
    var duration: Double = 0
    var quality: Quality?
    var continuity: StreamReport?
    var error: String?
    var note = ""
    var sourceID: UUID?
    var background: String?
    var comparisonID: UUID?
    var sentenceSegment: SentenceSegment?
    var file: String { "\(id.uuidString).caf" }
    var playable: Bool { duration > 0 && state != .failed && state != .pending }
}

struct ConsentChoice: Codable {
    var granted: Bool
    var date: Date
    var version: String
}

struct LocalAccount: Codable {
    var id = UUID()
    var nickname: String
    var salt = UUID().uuidString
    var digest: String
    var recordingConsent: ConsentChoice?
}

struct LabDisk: Sendable {
    let root: URL
    static func standard() throws -> Self {
        let parent = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)
        let url = parent.appending(path: "JudyVisionAudioWindowLab", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var directory = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return Self(root: url)
    }

    static func visible(_ takes: [Take], owner: UUID?, at date: Date) -> [Take] {
        guard let owner else { return [] }
        return takes.filter { $0.owner == owner && $0.expires > date }.sorted { $0.started > $1.started }
    }

    func cleanTemporaryFiles() throws {
        for name in try FileManager.default.contentsOfDirectory(atPath: root.path)
        where name.hasPrefix("Temp-") || name.hasPrefix("Stage-") || name.hasPrefix("IncomingBackground-") {
            try remove(root.appending(path: name))
        }
    }

    func read<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: root.appending(path: name)))
    }

    func write<T: Encodable>(_ value: T, _ name: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: root.appending(path: name), options: .atomic)
    }

    func metadata(_ take: Take) -> String { "take-\(take.id).json" }
    func audio(_ take: Take) -> URL { root.appending(path: take.file) }
    func save(_ take: Take) throws { try write(take, metadata(take)) }

    func load(onUnreadable: (Error) -> Void = { _ in }) throws -> [Take] {
        try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasPrefix("take-") && $0.hasSuffix(".json") }
            .compactMap { name in
                let decoded: Take
                do {
                    decoded = try read(Take.self, name)
                } catch {
                    onUnreadable(error)
                    return nil
                }
                var take = decoded
                if take.playable && !FileManager.default.fileExists(atPath: audio(take).path) {
                    take.state = .failed
                    take.error = "이전에 확정한 오디오 파일을 찾을 수 없습니다."
                }
                return take
            }
    }

    func finalize(_ take: Take, recovered: Bool = false) -> Take {
        var result = take
        do {
            let (quality, seconds, _, _) = try AudioFiles.analyze(audio(take))
            result.quality = quality
            result.duration = seconds
            if recovered { result.state = .recovered }
            else if result.error != nil || (result.continuity?.input.missingFrames ?? 0) > 0 {
                result.state = .partial
            } else {
                result.state = quality.rms < 0.003 || quality.silentFraction > 0.95 ? .quiet : .verified
            }
        } catch {
            result.state = .failed
            result.error = [result.error, error.localizedDescription].compactMap { $0 }.joined(separator: " · ")
        }
        return result
    }

    func remove(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    func delete(_ take: Take) throws {
        try remove(root.appending(path: "Export-\(take.id)"))
        try remove(audio(take))
        try remove(root.appending(path: metadata(take)))
    }

    func export(_ take: Take) throws -> URL {
        let final = root.appending(path: "Export-\(take.id)", directoryHint: .isDirectory)
        let staging = root.appending(path: "Stage-\(take.id)", directoryHint: .isDirectory)
        try remove(staging)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? remove(staging) }
        let wav = staging.appending(path: take.sourceID == nil ? "input.wav" : "effect.wav")
        let (_, duration, rate, channels) = try AudioFiles.analyze(audio(take), wav: wav)
        let (_, verified, _, _) = try AudioFiles.analyze(wav)
        guard abs(duration - verified) < 1 / rate else { throw problem("WAV 검증 중 길이 불일치") }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var metadata = try JSONSerialization.jsonObject(with: encoder.encode(take)) as? [String: Any] ?? [:]
        metadata.removeValue(forKey: "owner")
        metadata["durationSeconds"] = duration
        metadata["sampleRate"] = rate
        metadata["channels"] = channels
        metadata["sha256"] = try AudioFiles.hash(wav)
        metadata["sharingAllowed"] = false
        metadata["storageScope"] = take.mode.scope
        try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys])
            .write(to: staging.appending(path: "metadata.json"))
        try remove(final)
        try FileManager.default.moveItem(at: staging, to: final)
        return final
    }

    static func credential(_ password: String, salt: String) -> String {
        let key = SymmetricKey(data: Data(password.utf8))
        var message = Data(salt.utf8)
        message.append(contentsOf: [0, 0, 0, 1])
        var block = Data(HMAC<SHA256>.authenticationCode(for: message, using: key))
        var digest = Array(block)
        for _ in 1..<100_000 {
            block = Data(HMAC<SHA256>.authenticationCode(for: block, using: key))
            for (index, byte) in block.enumerated() { digest[index] ^= byte }
        }
        return Data(digest).base64EncodedString()
    }
}

func problem(_ description: String) -> NSError {
    NSError(domain: "VisionAudioWindowLab", code: 1, userInfo: [NSLocalizedDescriptionKey: description])
}

private struct TrackedExport: Codable {
    var name: String
    var folderBookmark: Data
    var recording: UUID
    var expires: Date
    var complete: Bool?
}

extension LabDisk {
    private func exports() throws -> [TrackedExport] {
        if !FileManager.default.fileExists(atPath: root.appending(path: "exports.json").path) { return [] }
        return try read([TrackedExport].self, "exports.json")
    }

    func copyExport(_ package: URL, to folder: URL, take: Take) throws -> String {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let bookmark = try folder.bookmarkData(options: .minimalBookmark)
        let name = "JudyAudio-\(take.id)-\(UUID())"
        let destination = folder.appending(path: name, directoryHint: .isDirectory)
        var tracking = try exports()
        tracking.append(TrackedExport(name: name, folderBookmark: bookmark, recording: take.id, expires: take.expires, complete: false))
        try write(tracking, "exports.json")
        do {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            let audio = take.sourceID == nil ? "input.wav" : "effect.wav"
            for file in ["metadata.json", audio] {
                try FileManager.default.copyItem(at: package.appending(path: file), to: destination.appending(path: file))
            }
            tracking[tracking.count - 1].complete = true
            try write(tracking, "exports.json")
            return name
        } catch {
            do {
                try remove(destination)
                tracking.removeAll { $0.name == name }
                try write(tracking, "exports.json")
            } catch { throw problem("내보내기 실패 · 부분 복사본 삭제 재시도 필요") }
            throw error
        }
    }

    func retryExportCleanup(cancelledName: String? = nil) throws {
        var tracking = try exports()
        let originalCount = tracking.count
        var failed = 0
        for copy in tracking {
            let takeExists = FileManager.default.fileExists(atPath: root.appending(path: "take-\(copy.recording).json").path)
            guard !takeExists || copy.expires <= Date() || copy.complete == false || copy.name == cancelledName else { continue }
            do {
                var stale = false
                let folder = try URL(resolvingBookmarkData: copy.folderBookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
                let scoped = folder.startAccessingSecurityScopedResource()
                defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
                let package = folder.appending(path: copy.name)
                let files: [String]
                do { files = try FileManager.default.contentsOfDirectory(atPath: package.path) }
                catch let error as NSError where error.domain == NSCocoaErrorDomain &&
                    [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
                    if copy.complete == false {
                        tracking.removeAll { $0.name == copy.name }
                    } else { failed += 1 }
                    continue
                }
                if copy.complete == false && files.isEmpty {
                    try remove(package)
                    tracking.removeAll { $0.name == copy.name }
                    continue
                }
                let meta = package.appending(path: "metadata.json")
                let object = try JSONSerialization.jsonObject(with: Data(contentsOf: meta)) as? [String: Any]
                guard object?["id"] as? String == copy.recording.uuidString else { throw problem("내보내기 복사본 ID 확인 실패") }
                // Remove metadata last so a retry can still verify the identity.
                try remove(package.appending(path: "input.wav"))
                try remove(package.appending(path: "effect.wav"))
                try remove(meta)
                if Set(files).isSubset(of: ["input.wav", "effect.wav", "metadata.json"]) { try remove(package) }
                tracking.removeAll { $0.name == copy.name }
            } catch { failed += 1 }
        }
        if tracking.count != originalCount { try write(tracking, "exports.json") }
        if failed > 0 { throw problem("추적 복사본 \(failed)개 삭제 대기 · 파일 위치 접근 확인 후 재시도") }
    }
}
