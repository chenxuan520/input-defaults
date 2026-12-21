import AppKit

@main
enum SettingsTests {
    @MainActor static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("config.json")
        let store = try SettingsStore(fileURL: file)
        store.configuration.defaultSourceID = "com.apple.keylayout.ABC"
        store.addApplication(URL(fileURLWithPath: "/System/Applications/TextEdit.app"))
        store.addApplication(URL(fileURLWithPath: "/System/Applications/TextEdit.app"))
        assert(store.configuration.rules.count == 1)
        store.configuration.rules[0].sourceID = Configuration.keepCurrent
        store.configuration.enabled = false
        let reloaded = try SettingsStore(fileURL: file)
        assert(reloaded.configuration == store.configuration)
        store.configuration.rules.removeAll()
        let afterRemoval = try SettingsStore(fileURL: file)
        assert(afterRemoval.configuration.rules.isEmpty)
        try Data("invalid".utf8).write(to: file)
        do {
            _ = try SettingsStore(fileURL: file)
            fatalError("Invalid configuration was accepted")
        } catch DecodingError.dataCorrupted { }
        let invalidContents = try String(contentsOf: file, encoding: .utf8)
        assert(invalidContents == "invalid")
        print("PASS: add/deduplicate/edit/remove application, persistence, pause, invalid configuration preserved")
    }
}
