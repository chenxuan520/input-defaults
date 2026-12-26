import AppKit
import SwiftUI

@MainActor
final class RefreshCheck: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var voice: VoiceInput!
    var current = VoicePermissions(microphone: false, accessibility: false)
    var reads = 0
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("inputflow-refresh-" + UUID().uuidString)

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var services = SpeechSettings()
            services.volcengine.appID = "test"
            services.volcengine.accessToken = "test"
            let serviceFile = directory.appendingPathComponent("services.json")
            try services.save(to: serviceFile)
            let store = try SettingsStore(fileURL: directory.appendingPathComponent("config.json"))
            voice = VoiceInput(store: store, serviceFile: serviceFile, readPermissions: { [unowned self] in reads += 1; return current })
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 656, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = NSHostingView(rootView: VoiceSettingsView(voice: voice))
            window.orderFront(nil)
            Task { @MainActor in
                try await Task.sleep(nanoseconds: 200_000_000)
                assert(!voice.canEnable)
                current = VoicePermissions(microphone: true, accessibility: true)
                // No app-activation notification: emulate a grant committed after it.
                try await Task.sleep(nanoseconds: 1_300_000_000)
                assert(voice.permissions.ready && voice.canEnable, "Visible settings did not refresh delayed permission grant")
                assert(!voice.settings.enabled, "Grant must not auto-enable recording")
                current.accessibility = false
                try await Task.sleep(nanoseconds: 1_200_000_000)
                assert(!voice.permissions.ready && !voice.canEnable, "Visible settings did not reflect revocation")
                window.contentView = NSView()
                try await Task.sleep(nanoseconds: 200_000_000)
                let afterDisappear = reads
                try await Task.sleep(nanoseconds: 1_200_000_000)
                assert(reads == afterDisappear, "Permission checks leaked after settings disappeared")
                voice.shutdown()
                window.orderOut(nil)
                try FileManager.default.removeItem(at: directory)
                print("PASS: native visible view refreshes late grants and revocations; no auto-enable; timer stops on disappearance")
                NSApp.terminate(nil)
            }
        } catch { fatalError(error.localizedDescription) }
    }
}

@main
enum PermissionRefreshTests {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = RefreshCheck()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
