import AVFoundation

@MainActor
final class StreamingRecorder {
    let audio: AsyncThrowingStream<Data, Error>
    private let continuation: AsyncThrowingStream<Data, Error>.Continuation
    private let engine = AVAudioEngine()
    private var tapped = false

    init() {
        var continuation: AsyncThrowingStream<Data, Error>.Continuation!
        // Bound queued audio when a connection stalls instead of accumulating indefinitely.
        audio = AsyncThrowingStream(bufferingPolicy: .bufferingOldest(200)) { continuation = $0 }
        self.continuation = continuation
    }

    func start() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: format, to: target) else {
            throw VoiceError("麦克风格式不可用，请检查输入设备。")
        }
        let continuation = continuation
        let logger = VoiceDiagnostics.logger("audio")
        var chunks = 0
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * 16000 / format.sampleRate)) + 64
            guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
            var supplied = false
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, state in
                if supplied { state.pointee = .noDataNow; return nil }
                supplied = true
                state.pointee = .haveData
                return buffer
            }
            if status == .error {
                continuation.finish(throwing: error ?? VoiceError("麦克风音频转换失败。") as NSError)
                return
            }
            let audio = output.audioBufferList.pointee.mBuffers
            guard audio.mDataByteSize > 0, let bytes = audio.mData else { return }
            chunks += 1
            if VoiceDiagnostics.enabled && (chunks == 1 || chunks % 50 == 0) {
                let samples = bytes.assumingMemoryBound(to: Int16.self)
                let count = Int(audio.mDataByteSize) / MemoryLayout<Int16>.size
                let peak = (0..<count).reduce(0) { max($0, abs(Int(samples[$1]))) }
                logger.notice("audio_chunk count=\(chunks) bytes=\(audio.mDataByteSize) peak=\(peak)")
            }
            if case .dropped = continuation.yield(Data(bytes: bytes, count: Int(audio.mDataByteSize))) {
                continuation.finish(throwing: VoiceError("语音网络发送过慢，录音已停止，请重试。"))
            }
        }
        tapped = true
        do { try engine.start() }
        catch { stop(); throw error }
    }

    func stop() {
        engine.stop()
        if tapped { engine.inputNode.removeTap(onBus: 0); tapped = false }
        continuation.finish()
    }
}
