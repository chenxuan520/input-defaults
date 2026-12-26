import AVFoundation

@main
enum MiMoTests {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("sample.caf")
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 320)!
        buffer.frameLength = 320
        for i in 0..<320 { buffer.int16ChannelData![0][i] = Int16(i) }
        do {
            let audio = try AVAudioFile(forWriting: file, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
            try audio.write(from: buffer)
        }
        var config = MiMoConfiguration()
        config.apiKey = "test-key"
        config.language = "zh-CN"
        let request = try MiMoASR.request(file: file, configuration: config)
        assert(request.httpMethod == "POST" && request.value(forHTTPHeaderField: "api-key") == "test-key")
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        assert(body["model"] as? String == "mimo-v2.5-asr")
        assert((body["asr_options"] as! [String: String])["language"] == "zh")
        let messages = body["messages"] as! [[String: Any]]
        let content = messages[0]["content"] as! [[String: Any]]
        let input = content[0]["input_audio"] as! [String: String]
        let uri = input["data"]!
        assert(uri.hasPrefix("data:audio/wav;base64,"))
        let wave = Data(base64Encoded: String(uri.dropFirst("data:audio/wav;base64,".count)))!
        assert(wave.count == 44 + 640)
        let wavFile = directory.appendingPathComponent("decoded.wav")
        try wave.write(to: wavFile)
        let decoded = try AVAudioFile(forReading: wavFile, commonFormat: .pcmFormatInt16, interleaved: true)
        assert(decoded.length == 320 && decoded.processingFormat.sampleRate == 16000)
        try decoded.read(into: buffer)
        assert(buffer.int16ChannelData![0][319] == 319)
        let text = try MiMoASR.transcript(data: Data(#"{"choices":[{"message":{"content":"测试文字"}}]}"#.utf8), status: 200)
        assert(text == "测试文字")
        let rich = try MiMoASR.transcript(data: Data(#"{"choices":[{"message":{"content":[{"type":"text","text":"你好"}]}}]}"#.utf8), status: 200)
        assert(rich == "你好")
        for (status, raw) in [(401, #"{"error":{"message":"Invalid API key"}}"#), (200, "{}"), (200, "not-json")] {
            do { _ = try MiMoASR.transcript(data: Data(raw.utf8), status: status); fatalError("Invalid response accepted") }
            catch { }
        }
        print("PASS: MiMo request contract, WAV decoded by AVFoundation, language normalization, plain/rich transcript, HTTP and empty-response errors")
    }
}
