import AVFoundation

struct MiMoConfiguration: Codable, Equatable {
    var endpoint = URL(string: "https://api.xiaomimimo.com/v1/chat/completions")!
    var model = "mimo-v2.5-asr"
    var apiKey = ""
    var language = "zh"
    var maxDuration: TimeInterval = 180

    var normalizedLanguage: String {
        let value = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("zh") { return "zh" }
        if value.hasPrefix("en") { return "en" }
        return value.isEmpty ? "auto" : value
    }

    func validate() throws {
        guard endpoint.scheme == "https", endpoint.host != nil else { throw VoiceError("小米识别地址必须是有效的 https 地址。") }
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw VoiceError("请填写小米 MiMo API Key 和模型名称。")
        }
        guard ["auto", "zh", "en"].contains(normalizedLanguage) else { throw VoiceError("小米识别语言仅支持 auto、zh、en。") }
        guard maxDuration.isFinite, maxDuration > 0 else { throw VoiceError("录音时长上限必须大于0秒。") }
    }
}

enum MiMoASR {
    static func request(file: URL, configuration: MiMoConfiguration) throws -> URLRequest {
        try configuration.validate()
        let audio = try wav(file: file).base64EncodedString()
        guard audio.count <= 10 * 1024 * 1024 else { throw VoiceError("小米识别音频超出10MB Base64限制，请缩短录音。") }
        var request = URLRequest(url: configuration.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = max(90, min(300, configuration.maxDuration))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(configuration.apiKey, forHTTPHeaderField: "api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": configuration.model,
            "messages": [["role": "user", "content": [["type": "input_audio", "input_audio": ["data": "data:audio/wav;base64,\(audio)"]]]]],
            "asr_options": ["language": configuration.normalizedLanguage]
        ])
        return request
    }

    static func transcript(data: Data, status: Int) throws -> String {
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200..<300).contains(status) else {
            let error = body?["error"] as? [String: Any]
            let detail = error?["message"] as? String ?? body?["message"] as? String ?? "请检查API Key、额度和模型配置。"
            throw VoiceError("小米语音识别失败（\(status)）：\(detail)")
        }
        guard let body else { throw VoiceError("小米语音服务返回了无效JSON。") }
        let choices = body["choices"] as? [[String: Any]]
        let message = choices?.first?["message"] as? [String: Any]
        let content = message?["content"]
        let richText = (content as? [Any])?.compactMap { item -> String? in
            if let text = item as? String { return text }
            let block = item as? [String: Any]
            return block?["text"] as? String ?? block?["content"] as? String
        }.joined()
        let messageText = (content as? String ?? richText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let text = messageText.isEmpty ? (body["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : messageText
        guard !text.isEmpty else { throw VoiceError("小米语音未返回识别文字，请重试。") }
        return text
    }

    static func transcribe(file: URL, configuration: MiMoConfiguration) async throws -> String {
        try Task.checkCancellation()
        let request = try request(file: file, configuration: configuration)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw VoiceError("小米语音服务返回了无效HTTP响应。") }
        return try transcript(data: data, status: response.statusCode)
    }

    static func wav(file url: URL) throws -> Data {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        guard file.processingFormat.sampleRate == 16000, file.processingFormat.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 3200) else {
            throw VoiceError("录音必须为16kHz单声道PCM。")
        }
        // Reject before allocating the complete HTTP body.
        guard (file.length * 2 + 44 + 2) / 3 * 4 <= 10 * 1024 * 1024 else {
            throw VoiceError("小米识别音频超出10MB Base64限制，请缩短录音。")
        }
        var pcm = Data()
        while file.framePosition < file.length {
            try Task.checkCancellation()
            try file.read(into: buffer)
            let audio = buffer.audioBufferList.pointee.mBuffers
            if let bytes = audio.mData { pcm.append(Data(bytes: bytes, count: Int(audio.mDataByteSize))) }
        }
        var wav = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            var value = value.littleEndian
            withUnsafeBytes(of: &value) { wav.append(contentsOf: $0) }
        }
        append(UInt32(pcm.count + 36))
        wav.append(Data("WAVEfmt ".utf8))
        append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(16000)); append(UInt32(32000)); append(UInt16(2)); append(UInt16(16))
        wav.append(Data("data".utf8))
        append(UInt32(pcm.count))
        wav.append(pcm)
        return wav
    }
}
