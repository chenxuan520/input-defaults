import AVFoundation

actor LiveProgress {
    var ended = false
    var updatesBeforeStop = 0
    var stable = ""

    func length() -> Int { stable.count }
    func verifySegment(_ index: Int, after previous: Int) {
        precondition(stable.count > previous, "Segment \(index) produced no new stable text while recording")
        print("SEGMENT", index, "stableCharacters", stable.count)
    }

    func update(_ text: String) {
        if !ended { updatesBeforeStop += 1 }
        assert(text.hasPrefix(stable))
        stable = text
        print("STABLE", "beforeStop=\(!ended)", text)
    }
    func markStopped() { ended = true }
    func verify(final: String) {
        assert(updatesBeforeStop > 0, "No stable text before audio stream ended")
        assert(final.hasPrefix(stable), "Final transcript revised the stable prefix")
        let tail = String(final.dropFirst(stable.count))
        assert(stable + tail == final)
        print("PASS: live stable text before stop; final suffix does not duplicate stable text")
    }
}

// Replays an explicit audio fixture at microphone cadence; never opens the microphone.
@main
enum LiveASRProbe {
    static func main() async throws {
        setbuf(stdout, nil)
        guard CommandLine.arguments.count >= 3 else { fatalError("Usage: live-asr-probe <--current|voice2text.json> <16kHz mono PCM segment> [...]") }
        let settings = try CommandLine.arguments[1] == "--current"
            ? SpeechSettings.load(from: SpeechSettings.file)
            : SpeechSettings.imported(from: URL(fileURLWithPath: CommandLine.arguments[1]))
        let files = Array(CommandLine.arguments.dropFirst(2))
        let pauseSeconds = Double(ProcessInfo.processInfo.environment["INPUTFLOW_PROBE_PAUSE_SECONDS"] ?? "3")!
        let progress = LiveProgress()
        var continuation: AsyncThrowingStream<Data, Error>.Continuation!
        let audio = AsyncThrowingStream<Data, Error> { continuation = $0 }
        let sink = continuation!
        let feeder = Task {
            do {
                for (index, name) in files.enumerated() {
                    let previous = await progress.length()
                    let file = try AVAudioFile(forReading: URL(fileURLWithPath: name), commonFormat: .pcmFormatInt16, interleaved: true)
                    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 3200)!
                    while file.framePosition < file.length {
                        try Task.checkCancellation()
                        try file.read(into: buffer)
                        let audio = buffer.audioBufferList.pointee.mBuffers
                        sink.yield(Data(bytes: audio.mData!, count: Int(audio.mDataByteSize)))
                        try await Task.sleep(nanoseconds: 200_000_000)
                    }
                    // Every segment must advance before recording stops, including after a long pause.
                    let silence = index == files.count - 1 ? 3 : pauseSeconds
                    for _ in 0..<Int(silence * 5) {
                        sink.yield(Data(repeating: 0, count: 6400))
                        try await Task.sleep(nanoseconds: 200_000_000)
                    }
                    await progress.verifySegment(index + 1, after: previous)
                }
                await progress.markStopped()
                sink.finish()
            } catch { sink.finish(throwing: error) }
        }
        defer { feeder.cancel(); sink.finish() }
        let text = try await VolcengineASR.transcribe(audio: audio, configuration: settings.volcengine) { text in
            await progress.update(text)
        }
        await progress.verify(final: text)
        print("FINAL", text)
    }
}
