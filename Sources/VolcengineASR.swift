import AVFoundation
import zlib
import OSLog

struct VoiceError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct ASRConfiguration: Codable, Equatable {
    var endpoint = URL(string: "wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_async")!
    var appID = ""
    var accessToken = ""
    var resourceID = "volc.seedasr.sauc.duration"
    var language = "zh-CN"
    var maxDuration: TimeInterval = 180
    var endWindowSize = 800

    init() {}

    func validate() throws {
        guard endpoint.scheme == "wss", endpoint.host != nil else { throw VoiceError("火山识别地址必须是有效的 wss 地址。") }
        guard !appID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !resourceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw VoiceError("请填写火山语音的 App ID、Access Token 和 Resource ID。")
        }
        guard maxDuration.isFinite, maxDuration > 0 else { throw VoiceError("录音时长上限必须大于0秒。") }
    }

    init(file: URL) throws {
        let data = try Data(contentsOf: file)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw VoiceError("语音配置不是JSON对象。") }
        try self.init(legacy: root)
    }

    init(legacy root: [String: Any]) throws {
        guard root["provider"] as? String == "volcengine",
              let providers = root["providerConfig"] as? [String: Any] else {
            throw VoiceError("请选择使用 volcengine 的 voice2text.local.json 配置。")
        }
        let provider = providers["volcengine"] as? [String: Any] ?? providers
        func value(_ key: String, default fallback: String = "") -> String {
            let text = (provider[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? fallback : text
        }
        guard let url = URL(string: value("endpoint", default: "wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_async")),
              url.scheme == "wss", url.host != nil else { throw VoiceError("火山识别地址必须是有效的 wss 地址。") }
        endpoint = url
        appID = value("appId")
        accessToken = value("accessToken")
        resourceID = value("resourceId", default: "volc.seedasr.sauc.duration")
        guard !appID.isEmpty, !accessToken.isEmpty else { throw VoiceError("语音配置缺少 appId 或 accessToken。") }
        language = root["language"] as? String ?? "zh-CN"
        maxDuration = root["maxDurationSeconds"] as? Double ?? 180
        guard maxDuration.isFinite, maxDuration > 0 else { throw VoiceError("录音时长上限必须大于0秒。") }
        endWindowSize = root["endWindowSize"] as? Int ?? 800
        try validate()
    }

    func requestPayload() throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "user": ["uid": NSUserName(), "platform": "macOS", "app_version": "input-defaults"],
            "audio": ["format": "pcm", "codec": "raw", "rate": 16000, "bits": 16, "channel": 1, "language": language],
            "request": ["model_name": "bigmodel", "enable_itn": true, "enable_punc": true,
                        "enable_ddc": false, "result_type": "full", "show_utterances": true,
                        "end_window_size": endWindowSize]
        ])
    }
}

enum ASRProtocol {
    struct Response {
        let text: String
        let stableText: String
        let final: Bool
    }
    static let fullClientRequest: UInt8 = 0x1
    static let audioOnlyRequest: UInt8 = 0x2
    static let fullServerResponse: UInt8 = 0x9
    static let errorResponse: UInt8 = 0xF

    // The protocol supports uncompressed payloads; responses may still use gzip.
    static func frame(type: UInt8, payload: Data, final: Bool = false) -> Data {
        var result = Data([0x11, (type << 4) | (final ? 0x2 : 0), type == fullClientRequest ? 0x10 : 0, 0])
        var size = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &size) { result.append(contentsOf: $0) }
        result.append(payload)
        return result
    }

    static func response(_ data: Data) throws -> Response {
        let bytes = [UInt8](data)
        guard bytes.count >= 8, bytes[0] >> 4 == 1 else { throw VoiceError("语音服务返回了无效数据帧。") }
        let headerSize = Int(bytes[0] & 0xF) * 4
        let type = bytes[1] >> 4
        let flags = bytes[1] & 0xF
        let compression = bytes[2] & 0xF
        guard headerSize >= 4, type == fullServerResponse || type == errorResponse else {
            throw VoiceError("语音服务返回了不支持的数据帧。")
        }
        func uint32(at offset: Int) throws -> UInt32 {
            guard offset + 4 <= bytes.count else { throw VoiceError("语音响应不完整。") }
            return bytes[offset..<offset + 4].reduce(0) { ($0 << 8) | UInt32($1) }
        }
        var offset = headerSize
        var errorCode: UInt32?
        if type == errorResponse {
            errorCode = try uint32(at: offset)
            offset += 4
        } else if flags & 1 != 0 { offset += 4 }
        let length = Int(try uint32(at: offset))
        offset += 4
        guard length <= bytes.count - offset else { throw VoiceError("语音响应内容不完整。") }
        var payload = Data(bytes[offset..<offset + length])
        if compression == 1 { payload = try gunzip(payload) }
        else if compression != 0 { throw VoiceError("语音响应使用了不支持的压缩格式。") }
        if let code = errorCode {
            VoiceDiagnostics.logger("asr").error("asr_service_error code=\(code)")
            throw VoiceError("火山语音识别失败（\(code)）：\(String(decoding: payload, as: UTF8.self))")
        }
        guard bytes[2] >> 4 == 1,
              let object = try JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
            throw VoiceError("语音响应不是 JSON。")
        }
        if let code = object["code"] as? Int, code != 0, code != 1000, code != 20000000 {
            VoiceDiagnostics.logger("asr").error("asr_service_error code=\(code)")
            throw VoiceError("火山语音识别失败（\(code)）：\(object["message"] as? String ?? "未知错误")")
        }
        let result = object["result"] as? [String: Any]
        let utterances = result?["utterances"] as? [[String: Any]] ?? []
        let text = result?["text"] as? String ?? ""
        var end = text.startIndex
        for utterance in utterances {
            guard utterance["definite"] as? Bool == true, let sentence = utterance["text"] as? String, !sentence.isEmpty,
                  let range = text.range(of: sentence, range: end..<text.endIndex),
                  text[end..<range.lowerBound].allSatisfy({ $0.isWhitespace }) else { break }
            end = range.upperBound
        }
        return Response(text: text, stableText: String(text[..<end]).trimmingCharacters(in: .whitespacesAndNewlines), final: flags & 2 != 0)
    }

    private static func gunzip(_ data: Data) throws -> Data {
        var stream = z_stream()
        guard inflateInit2_(&stream, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw VoiceError("无法初始化语音响应解压。")
        }
        defer { inflateEnd(&stream) }
        return try data.withUnsafeBytes { input in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = UInt32(data.count)
            var output = Data()
            var buffer = [UInt8](repeating: 0, count: 16384)
            var status: Int32 = Z_OK
            repeat {
                status = buffer.withUnsafeMutableBytes { storage in
                    stream.next_out = storage.bindMemory(to: UInt8.self).baseAddress
                    stream.avail_out = UInt32(storage.count)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                guard status == Z_OK || status == Z_STREAM_END else { throw VoiceError("语音响应解压失败。") }
                output.append(contentsOf: buffer.prefix(buffer.count - Int(stream.avail_out)))
            } while status != Z_STREAM_END
            return output
        }
    }
}

enum VolcengineASR {
    private static let logger = VoiceDiagnostics.logger("asr")
    static func transcribe(file: URL, configuration: ASRConfiguration) async throws -> String {
        try await recognize(configuration: configuration, onStableText: { _ in }) { socket in
            try await sendAudio(file, to: socket)
        }
    }

    static func transcribe(audio: AsyncThrowingStream<Data, Error>, configuration: ASRConfiguration,
                           onStableText: @escaping @Sendable (String) async -> Void) async throws -> String {
        try await recognize(configuration: configuration, onStableText: onStableText) { socket in
            for try await chunk in audio {
                try Task.checkCancellation()
                try await socket.send(.data(ASRProtocol.frame(type: ASRProtocol.audioOnlyRequest, payload: chunk)))
            }
            try await socket.send(.data(ASRProtocol.frame(type: ASRProtocol.audioOnlyRequest, payload: Data(), final: true)))
        }
    }

    private static func recognize(configuration: ASRConfiguration,
                                  onStableText: @escaping @Sendable (String) async -> Void,
                                  sendAudio: @escaping @Sendable (URLSessionWebSocketTask) async throws -> Void) async throws -> String {
        let session = URLSession(configuration: .ephemeral)
        var request = URLRequest(url: configuration.endpoint)
        request.timeoutInterval = 30
        request.setValue(configuration.appID, forHTTPHeaderField: "X-Api-App-Key")
        request.setValue(configuration.accessToken, forHTTPHeaderField: "X-Api-Access-Key")
        request.setValue(configuration.resourceID, forHTTPHeaderField: "X-Api-Resource-Id")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Api-Connect-Id")
        logger.notice("asr_connect")
        let socket = session.webSocketTask(with: request)
        defer { socket.cancel(with: .normalClosure, reason: nil); session.invalidateAndCancel() }
        return try await withTaskCancellationHandler {
            socket.resume()
            try await socket.send(.data(ASRProtocol.frame(type: ASRProtocol.fullClientRequest, payload: configuration.requestPayload())))
            _ = try await receive(socket, timeout: 30)
            logger.notice("asr_handshake_ok")
            return try await withThrowingTaskGroup(of: String.self) { group in
                group.addTask {
                    var text = ""
                    var stableText = ""
                    while true {
                        try Task.checkCancellation()
                        let response = try await receive(socket)
                        logger.notice("asr_response characters=\(response.text.count) stableCharacters=\(response.stableText.count) final=\(response.final)")
                        if !response.text.isEmpty { text = response.text }
                        if response.stableText.count > stableText.count, response.stableText.hasPrefix(stableText) {
                            stableText = response.stableText
                            await onStableText(stableText)
                        }
                        if response.final { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
                    }
                }
                group.addTask {
                    do {
                        try await sendAudio(socket)
                        logger.notice("asr_audio_finished")
                        try await Task.sleep(nanoseconds: 30_000_000_000)
                        throw VoiceError("等待语音识别结果超时，请重试。")
                    } catch {
                        socket.cancel(with: .goingAway, reason: nil)
                        throw error
                    }
                }
                defer { group.cancelAll(); socket.cancel(with: .normalClosure, reason: nil) }
                return try await group.next() ?? ""
            }
        } onCancel: { socket.cancel(with: .goingAway, reason: nil) }
    }

    private static func receive(_ socket: URLSessionWebSocketTask, timeout: TimeInterval? = nil) async throws -> ASRProtocol.Response {
        try await withThrowingTaskGroup(of: URLSessionWebSocketTask.Message.self) { group in
            group.addTask { try await socket.receive() }
            if let timeout {
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    socket.cancel(with: .goingAway, reason: nil)
                    throw VoiceError("语音服务响应超时，请重试。")
                }
            }
            defer { group.cancelAll() }
            switch try await group.next() {
            case .data(let data): return try ASRProtocol.response(data)
            case .string: throw VoiceError("语音服务返回了非二进制消息。")
            default: throw VoiceError("语音服务返回了未知消息。")
            }
        }
    }

    private static func sendAudio(_ url: URL, to socket: URLSessionWebSocketTask) async throws {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        guard file.processingFormat.sampleRate == 16000, file.processingFormat.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 3200) else {
            throw VoiceError("录音必须为 16kHz 单声道 PCM。")
        }
        while file.framePosition < file.length {
            try Task.checkCancellation()
            try file.read(into: buffer)
            let audio = buffer.audioBufferList.pointee.mBuffers
            if let bytes = audio.mData {
                let data = Data(bytes: bytes, count: Int(audio.mDataByteSize))
                try await socket.send(.data(ASRProtocol.frame(type: ASRProtocol.audioOnlyRequest, payload: data)))
            }
        }
        try await socket.send(.data(ASRProtocol.frame(type: ASRProtocol.audioOnlyRequest, payload: Data(), final: true)))
    }
}
