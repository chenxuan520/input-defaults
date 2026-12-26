import AppKit
import Carbon

@main
enum VoicePermissionTests {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let serviceFile = directory.appendingPathComponent("services.json")
        var services = SpeechSettings()
        services.volcengine.appID = "test-app"
        services.volcengine.accessToken = "test-token"
        try services.save(to: serviceFile)
        for (index, permissions) in [VoicePermissions(microphone: false, accessibility: false),
                                    VoicePermissions(microphone: true, accessibility: false),
                                    VoicePermissions(microphone: false, accessibility: true)].enumerated() {
            let store = try SettingsStore(fileURL: directory.appendingPathComponent("denied-\(index).json"))
            let voice = VoiceInput(store: store, serviceFile: serviceFile, readPermissions: { permissions })
            var settings = voice.settings
            settings.enabled = true
            voice.updateSettings(settings)
            assert(!voice.settings.enabled && !voice.canStart)
            voice.toggle()
            assert(voice.phase == .idle, "Missing permissions must not start recording or request microphone access")
            assert(voice.status.contains(permissions.missing))
            voice.shutdown()
        }

        let file = directory.appendingPathComponent("revoked.json")
        let store = try SettingsStore(fileURL: file)
        var current = VoicePermissions(microphone: true, accessibility: true)
        let voice = VoiceInput(store: store, serviceFile: serviceFile, readPermissions: { current })
        assert(!voice.settings.enabled, "Permission grant alone must not enable voice input")
        var enabled = voice.settings
        enabled.enabled = true
        // A separate shortcut avoids interfering with the installed app during the test.
        enabled.shortcut = VoiceShortcut(keyCode: UInt32(kVK_F20), modifiers: 0, keyName: "F20")
        voice.updateSettings(enabled)
        assert(voice.settings.enabled && voice.canStart)
        current.accessibility = false
        voice.refreshPermissions()
        assert(!voice.settings.enabled && !voice.canStart && voice.phase == .idle)
        let reloaded = try SettingsStore(fileURL: file)
        assert(reloaded.configuration.voice?.enabled == false)
        voice.toggle()
        assert(voice.phase == .idle)
        current.accessibility = true
        voice.refreshPermissions()
        assert(voice.permissions.ready && !voice.settings.enabled)
        voice.shutdown()

        store.configuration.voice = enabled
        let restored = VoiceInput(store: store, serviceFile: serviceFile, readPermissions: { VoicePermissions(microphone: false, accessibility: true) })
        assert(!restored.settings.enabled && !restored.canStart)
        restored.shutdown()

        let blankStore = try SettingsStore(fileURL: directory.appendingPathComponent("blank.json"))
        let newFile = directory.appendingPathComponent("new-services.json")
        let unconfigured = VoiceInput(store: blankStore, serviceFile: newFile, readPermissions: { current })
        unconfigured.updateSettings(enabled)
        assert(!unconfigured.canStart && !unconfigured.settings.enabled)
        unconfigured.serviceDraft.provider = .mimo
        unconfigured.saveServices()
        assert(!unconfigured.configurationReady && !FileManager.default.fileExists(atPath: newFile.path))
        unconfigured.serviceDraft.mimo.apiKey = "test-api-key"
        unconfigured.saveServices()
        assert(unconfigured.canEnable && !unconfigured.settings.enabled)
        let saved = try SpeechSettings.load(from: newFile)
        assert(saved.provider == .mimo && saved.mimo.apiKey == "test-api-key")
        let attributes = try FileManager.default.attributesOfItem(atPath: newFile.path)
        assert(attributes[.posixPermissions] as? Int == 0o600)
        unconfigured.shutdown()
        print("PASS: deny either permission, explicit enable, revocation, startup gate, missing credentials, provider save and private file permissions")
    }
}
