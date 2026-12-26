import AppKit

@main
enum VoiceTests {
    @MainActor static func main() throws {
        let old = Data(#"{"enabled":true,"defaultSourceID":"abc","rules":[{"bundleID":"test.app","name":"Test","sourceID":"pinyin"}]}"#.utf8)
        var configuration = try JSONDecoder().decode(Configuration.self, from: old)
        assert(configuration.voice == nil)
        assert(configuration.target(for: "test.app", currentSourceID: "abc") == "pinyin")
        configuration.voice = VoiceSettings()
        configuration.voice?.shortcut = VoiceShortcut(keyCode: 96, modifiers: 0, keyName: "F5")
        let reloaded = try JSONDecoder().decode(Configuration.self, from: JSONEncoder().encode(configuration))
        assert(reloaded == configuration)
        assert(reloaded.voice?.shortcut.label == "F5")
        assert(VoiceShortcut().label == "⌥Space")

        // Wire-format fixtures: positive sequence response, final negative sequence, gzip, service error.
        let json = Data(#"{"result":{"text":"你好，世界。"}}"#.utf8)
        var response = Data([0x11, 0x91, 0x10, 0, 0, 0, 0, 1])
        var size = UInt32(json.count).bigEndian
        withUnsafeBytes(of: &size) { response.append(contentsOf: $0) }
        response.append(json)
        let partial = try ASRProtocol.response(response)
        assert(partial.text == "你好，世界。" && !partial.final)
        let stableJSON = Data(#"{"result":{"text":"稳定的句子。不稳定","utterances":[{"text":"稳定的句子。","definite":true},{"text":"不稳定","definite":false}]}}"#.utf8)
        var stableFrame = Data([0x11, 0x91, 0x10, 0, 0, 0, 0, 1])
        var stableSize = UInt32(stableJSON.count).bigEndian
        withUnsafeBytes(of: &stableSize) { stableFrame.append(contentsOf: $0) }
        stableFrame.append(stableJSON)
        let stableResponse = try ASRProtocol.response(stableFrame)
        assert(stableResponse.stableText == "稳定的句子。" && !stableResponse.final)
        let spacedJSON = Data(#"{"result":{"text":"第一段。 第二段。尾句","utterances":[{"text":"第一段。","definite":true},{"text":"第二段。","definite":true},{"text":"尾句","definite":false}]}}"#.utf8)
        var spacedFrame = Data([0x11, 0x91, 0x10, 0, 0, 0, 0, 2])
        var spacedSize = UInt32(spacedJSON.count).bigEndian
        withUnsafeBytes(of: &spacedSize) { spacedFrame.append(contentsOf: $0) }
        spacedFrame.append(spacedJSON)
        let spaced = try ASRProtocol.response(spacedFrame)
        assert(spaced.stableText == "第一段。 第二段。", "Stable text must preserve separators from the cumulative result")
        assert(spaced.text.hasPrefix(spaced.stableText), "The final tail must extend the same representation as stable text")
        response[1] = 0x93
        response.replaceSubrange(4..<8, with: [0xFF, 0xFF, 0xFF, 0xFF])
        let final = try ASRProtocol.response(response)
        assert(final.final)
        let compressed = Data(base64Encoded: "H4sIAAAAAAACE6tWKkotLs0pUbKqVipJrQDSSulVmQUKUNHaWgD6J/rmIQAAAA==")!
        var compressedFrame = Data([0x11, 0x93, 0x11, 0, 0xFF, 0xFF, 0xFF, 0xFF])
        var compressedSize = UInt32(compressed.count).bigEndian
        withUnsafeBytes(of: &compressedSize) { compressedFrame.append(contentsOf: $0) }
        compressedFrame.append(compressed)
        let decompressed = try ASRProtocol.response(compressedFrame)
        assert(decompressed.text == "gzip result" && decompressed.final)
        let audio = ASRProtocol.frame(type: ASRProtocol.audioOnlyRequest, payload: Data([1, 2]), final: true)
        assert(audio == Data([0x11, 0x22, 0, 0, 0, 0, 0, 2, 1, 2]))
        for truncated in [Data(), Data([0x11, 0x93, 0x10, 0]), response.dropLast()] {
            do { _ = try ASRProtocol.response(Data(truncated)); fatalError("Truncated response accepted") }
            catch { }
        }
        let errorFrame = Data([0x11, 0xF0, 0x10, 0, 0, 0, 0x0B, 0xB9, 0, 0, 0, 4]) + Data("fail".utf8)
        do { _ = try ASRProtocol.response(errorFrame); fatalError("Service error accepted") }
        catch { assert(error.localizedDescription.contains("3001")) }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("voice.json")
        let fixture: [String: Any] = ["provider": "volcengine", "providerConfig": ["volcengine": ["appId": "test", "accessToken": "test"]]]
        try JSONSerialization.data(withJSONObject: fixture).write(to: file)
        let config = try ASRConfiguration(file: file)
        assert(config.maxDuration == 180 && config.language == "zh-CN")
        let request = try JSONSerialization.jsonObject(with: config.requestPayload()) as! [String: Any]
        assert((request["audio"] as! [String: Any])["rate"] as? Int == 16000)
        try Data(#"{"provider":"mimo","providerConfig":{}}"#.utf8).write(to: file)
        do { _ = try ASRConfiguration(file: file); fatalError("Wrong provider accepted") }
        catch { }
        assert(TextInsertion.classify(role: kAXTextFieldRole, subrole: nil) == .element)
        assert(TextInsertion.classify(role: kAXTextAreaRole, subrole: nil) == .element)
        assert(TextInsertion.classify(role: kAXComboBoxRole, subrole: nil) == .element)
        assert(TextInsertion.classify(role: kAXTextFieldRole, subrole: kAXSecureTextFieldSubrole) == nil)
        assert(TextInsertion.classify(role: nil, subrole: kAXSecureTextFieldSubrole) == nil)
        assert(TextInsertion.classify(role: nil, subrole: nil) == .application)
        assert(TextInsertion.classify(role: "AXWebArea", subrole: nil) == .application)
        assert(TextInsertion.classify(role: kAXGroupRole, subrole: nil) == .application)
        assert(TextInsertion.classify(role: kAXWindowRole, subrole: nil) == .application)

        print("PASS: legacy configuration, voice persistence, shortcuts, ASR wire fixtures, errors, config validation and insertion target classification")
    }
}
