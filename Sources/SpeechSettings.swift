import Foundation

enum SpeechProvider: String, Codable, CaseIterable, Identifiable {
    case volcengine, mimo
    var id: String { rawValue }
    var name: String { self == .volcengine ? "火山语音 ASR" : "小米 MiMo" }
}

struct SpeechSettings: Codable, Equatable {
    var provider = SpeechProvider.volcengine
    var volcengine = ASRConfiguration()
    var mimo = MiMoConfiguration()

    static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Input Defaults/voice-services.json")
    }

    func selected() throws -> SpeechRecognition {
        switch provider {
        case .volcengine: try volcengine.validate(); return .volcengine(volcengine)
        case .mimo: try mimo.validate(); return .mimo(mimo)
        }
    }

    static func load(from file: URL) throws -> SpeechSettings {
        guard FileManager.default.fileExists(atPath: file.path) else { return SpeechSettings() }
        return try JSONDecoder().decode(SpeechSettings.self, from: Data(contentsOf: file))
    }

    func save(to file: URL) throws {
        _ = try selected()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(self)
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    static func imported(from file: URL) throws -> SpeechSettings {
        guard let root = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any],
              let id = root["provider"] as? String, let provider = SpeechProvider(rawValue: id) else {
            throw VoiceError("请选择火山或小米的 voice2text 配置文件。")
        }
        var settings = SpeechSettings()
        settings.provider = provider
        let providers = root["providerConfig"] as? [String: Any] ?? [:]
        if provider == .volcengine || providers["volcengine"] != nil {
            var volcengineRoot = root
            volcengineRoot["provider"] = "volcengine"
            settings.volcengine = try ASRConfiguration(legacy: volcengineRoot)
        }
        if provider == .mimo || providers["mimo"] != nil {
            let config = providers["mimo"] as? [String: Any] ?? providers
            settings.mimo.apiKey = config["apiKey"] as? String ?? ""
            settings.mimo.model = config["model"] as? String ?? settings.mimo.model
            if let endpoint = config["endpoint"] as? String, let url = URL(string: endpoint) {
                settings.mimo.endpoint = url.path.hasSuffix("/v1") ? url.appendingPathComponent("chat/completions") : url
            }
            settings.mimo.language = root["language"] as? String ?? "zh"
            settings.mimo.maxDuration = root["maxDurationSeconds"] as? Double ?? 180
        }
        _ = try settings.selected()
        return settings
    }
}

enum SpeechRecognition {
    case volcengine(ASRConfiguration)
    case mimo(MiMoConfiguration)

    var maxDuration: TimeInterval {
        switch self {
        case .volcengine(let config): return config.maxDuration
        case .mimo(let config): return config.maxDuration
        }
    }

    func transcribe(file: URL) async throws -> String {
        switch self {
        case .volcengine(let config): return try await VolcengineASR.transcribe(file: file, configuration: config)
        case .mimo(let config): return try await MiMoASR.transcribe(file: file, configuration: config)
        }
    }
}
