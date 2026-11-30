import AVFoundation
import Foundation

@main struct Checks {
    static func main() throws {
        try permissionsAndBoundary()
        try storageAndAudio()
        print("All prototype checks passed.")
    }

    static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw problem(message) }
    }

    static func permissionsAndBoundary() throws {
        let owner = UUID()
        let now = Date()
        let end = now.addingTimeInterval(900)
        for hasAccount in [false, true] {
            for hasConsent in [false, true] {
                for permission in [false, true] {
                    let allowed = CaptureAccess.allows(account: hasAccount ? owner : nil, consent: hasConsent ? now : nil,
                                                        foreground: true, deadline: end, permissionGranted: permission, now: now)
                    try expect(allowed == (hasAccount && hasConsent && permission), "permission/consent combination")
                }
            }
        }
        try expect(!CaptureAccess.allows(account: owner, consent: now, foreground: true, deadline: now, permissionGranted: true, now: now), "expired session")
        try expect(!CaptureAccess.allows(account: owner, consent: now, foreground: false, deadline: end, permissionGranted: true, now: now), "background")
        var window = WindowSession()
        let request = window.request()!
        try expect(!window.beginRecording(request), "recording before animation")
        try expect(window.beginOpening(request), "opening")
        window.close()
        try expect(!window.beginRecording(request), "late callback after close")
        let next = window.request()!
        try expect(!window.beginOpening(request), "late permission callback")
        try expect(window.beginOpening(next) && window.beginRecording(next), "new window")
        window.close()
        try expect(!window.owns(next), "session ended")
        var sentence = SentenceWindow()
        let id = sentence.open()
        try expect(!sentence.acceptsInput, "sentence opening")
        try expect(sentence.listen(id) && sentence.acceptsInput, "sentence capture")
        try expect(sentence.finish(id) && sentence.play(id) && !sentence.acceptsInput, "sentence playback")
        try expect(sentence.settle(id) && !sentence.acceptsInput, "sentence wait")
        sentence.close()
        try expect(!sentence.listen(id), "closed sentence")
        print("PASS access combinations, expiry, background, window token and sentence boundaries")
    }

    static func storageAndAudio() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "JudyVisionTests-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = LabDisk(root: root)
        let source = URL(filePath: "Config/mac-final-2026-11-28.json")
        let tuning = try JSONDecoder().decode(Tuning.self, from: Data(contentsOf: source))
        try expect(abs(tuning.voiceGain - 0.13783534467600225) < 1e-12, "Mac gain mapping")
        var livePhrase = PhraseDetector(silence: 2, maximum: .infinity, threshold: 0.01)
        for _ in 0..<2 {
            for time in [0.1, 0.2, 0.3] {
                try expect(!livePhrase.observe(seconds: time, rms: 0.02), "live speech stays open")
            }
            try expect(!livePhrase.observe(seconds: 1.4, rms: 0), "live pause shorter than two seconds")
            try expect(livePhrase.observe(seconds: 2.4, rms: 0) && livePhrase.speechSeen,
                       "live phrase ends after silence")
            livePhrase.reset()
            try expect(!livePhrase.speechSeen, "live detector rearms for the next phrase")
        }
        try expect(tuning.karaokeDelay == 0.12 && tuning.karaokeNatural && tuning.karaokeSoftTail && !tuning.karaokeAGC,
                   "Mac baseline")
        let preset = Preset(name: "Reference", tuning: tuning)
        try disk.write([preset], "presets.json")
        let presets = try disk.read([Preset].self, "presets.json")
        try expect(presets.first?.tuning == tuning, "preset restores exactly")
        let owner = UUID()
        let now = Date()
        let legacyAccount = try JSONDecoder().decode(
            LocalAccount.self,
            from: Data("""
            {"id":"\(owner.uuidString)","nickname":"test","salt":"test","digest":"test"}
            """.utf8)
        )
        try expect(legacyAccount.recordingConsent == nil, "legacy account does not inherit take consent")
        var account = legacyAccount
        for granted in [true, false] {
            account.recordingConsent = ConsentChoice(granted: granted, date: now, version: "prototype-v1")
            try disk.write([account], "accounts.json")
            let restored = try disk.read([LocalAccount].self, "accounts.json")
            try expect(restored.first?.recordingConsent?.granted == granted, "account consent survives reload")
        }
        var take = Take(owner: owner, mode: .live, expires: now.addingTimeInterval(350), consent: now, tuning: tuning)
        take.processing = "Synthetic input before app effects"
        try expect(take.sharingPreference == nil, "sharing defaults to private")
        take.sharingPreference = ConsentChoice(granted: true, date: now, version: "sharing-interest-v1")
        take.changes = [TuningChange(elapsed: 0.1, tuning: tuning)]
        try disk.save(take)
        try expect(disk.finalize(take).state == .failed, "missing audio must not be verified")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
        pcm.frameLength = 4800
        let samples = pcm.floatChannelData![0]
        for index in 0..<4800 { samples[index] = Float(0.15 * sin(2 * .pi * 440 * Double(index) / 48_000)) }
        let writer = try CaptureWriter(url: disk.audio(take), settings: format.settings, queueCapacity: 2, automaticDrain: false)
        try expect(try writer.write(pcm), "ring copy")
        try expect(try writer.write(pcm), "ring second copy")
        try expect(try !writer.write(pcm), "overflow explicit")
        writer.close()
        do {
            try writer.check()
            throw problem("Overflow should invalidate the recording")
        } catch let error as NSError where error.domain == "Capture" {}
        try expect(try !writer.write(pcm), "late audio blocked after close")
        let hash = try AudioFiles.hash(disk.audio(take))
        try expect(disk.finalize(take, recovered: true).state == .recovered, "recovery distinguished")
        take = disk.finalize(take)
        try expect(take.state == .verified && abs(take.duration - 0.2) < 1e-9, "full decode")
        var partial = take
        partial.error = "Synthetic write failure"
        try expect(disk.finalize(partial).state == .partial, "reported writer failure must remain partial")
        var quiet = Take(owner: owner, mode: .sentence, expires: take.expires, consent: now, tuning: tuning)
        let quietID = quiet.id
        quiet.sentenceSegment = SentenceSegment(windowID: UUID(), index: 1, captureStart: now, captureEnd: now.addingTimeInterval(0.1))
        samples.update(repeating: 0, count: 4800)
        let quietFile = try AVAudioFile(forWriting: disk.audio(quiet), settings: format.settings)
        try quietFile.write(from: pcm)
        quietFile.close()
        quiet = disk.finalize(quiet)
        try expect(quiet.state == .quiet && quiet.sentenceSegment?.index == 1 && quiet.id == quietID, "silence and sentence metadata")
        try disk.delete(quiet)
        try disk.save(take)
        let invalid = disk.root.appending(path: "take-invalid.json")
        try Data("invalid JSON".utf8).write(to: invalid)
        var unreadable = 0
        let relaunched = try disk.load { _ in unreadable += 1 }
        try expect(relaunched.first(where: { $0.id == take.id })?.sharingPreference?.granted == true,
                   "share interest survives reload per take")
        try expect(unreadable == 1, "report corrupt metadata without hiding other recordings")
        try expect(FileManager.default.fileExists(atPath: invalid.path), "keep corrupt metadata for recovery")
        try disk.remove(invalid)
        try expect(LabDisk.visible(relaunched, owner: owner, at: now).first?.changes.count == 1, "relaunch and changes")
        try expect(LabDisk.visible(relaunched, owner: UUID(), at: now).isEmpty, "owner isolation")
        try expect(LabDisk.visible(relaunched, owner: owner, at: take.expires).isEmpty, "retention bound")
        var effect = Take(owner: owner, mode: .effect, expires: take.expires, consent: take.consent, tuning: tuning)
        effect.sourceID = take.id
        do {
            try EffectRender.render(source: disk.audio(take), destination: disk.audio(effect), tuning: tuning)
            let (_, _, _, _) = try AudioFiles.analyze(disk.audio(effect))
            let file = try AVAudioFile(forReading: disk.audio(effect))
            let output = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48_000)!
            try file.read(into: output)
            let outputSamples = UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength))
            try expect(outputSamples.prefix(5000).allSatisfy { abs($0) < 1e-5 }, "no immediate voice in natural mode")
            try expect(outputSamples.dropFirst(5760).contains { abs($0) > 0.0005 }, "delayed output present")
            print("PASS Apple offline natural echo")
        } catch let error as NSError where error.domain == "Karaoke" && error.code == 12 {
            print("UNAVAILABLE Apple offline effect units in the host execution environment")
        }
        try expect(try AudioFiles.hash(disk.audio(take)) == hash, "effect never changes input file")
        let package = try disk.export(take)
        let meta = try String(contentsOf: package.appending(path: "metadata.json"), encoding: .utf8)
        try expect(!meta.contains(owner.uuidString) && meta.contains(take.id.uuidString), "private WAV metadata")
        try Data().write(to: root.appending(path: "Temp-test.caf"))
        try disk.cleanTemporaryFiles()
        try expect(!FileManager.default.fileExists(atPath: root.appending(path: "Temp-test.caf").path), "temporary cleanup")
        try disk.delete(take)
        try expect(try disk.load().isEmpty, "source removed from persistent list")
        try expect(!FileManager.default.fileExists(atPath: package.path), "verified WAV package removed")
        print("PASS preset, ring overflow, late input blocking, effect source integrity, storage recovery, ownership, expiry, WAV, deletion and cleanup")
    }
}
