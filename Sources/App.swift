import AppKit
import Combine
import SwiftUI
import OSLog

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var store: SettingsStore!
    private var voice: VoiceInput!
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
    private var subscriptions = Set<AnyCancellable>()
    private let logger = Logger(subsystem: "local.input-defaults", category: "switch")

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--diagnose-permissions") {
            let permissions = VoicePermissions.current()
            let services = try? SpeechSettings.load(from: SpeechSettings.file)
            let data: [String: Any] = [
                "pid": ProcessInfo.processInfo.processIdentifier,
                "bundlePath": Bundle.main.bundlePath,
                "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
                "buildFlavor": VoiceDiagnostics.buildFlavor,
                "voiceDebugLogging": VoiceDiagnostics.enabled,
                "microphone": permissions.microphone,
                "accessibility": permissions.accessibility,
                "permissionsReady": permissions.ready,
                "configurationReady": (try? services?.selected()) != nil
            ]
            if let json = try? JSONSerialization.data(withJSONObject: data, options: [.sortedKeys]) {
                FileHandle.standardOutput.write(json)
                FileHandle.standardOutput.write(Data("\n".utf8))
            }
            NSApp.terminate(nil)
            return
        }
        if let other = NSRunningApplication.runningApplications(withBundleIdentifier: "local.input-defaults")
            .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            other.activate(options: [])
            NSApp.terminate(nil)
            return
        }
        do {
            store = try SettingsStore()
        } catch {
            let alert = NSAlert()
            alert.messageText = "无法读取 InputFlow 配置"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let icon = NSImage(named: "MenuIconTemplate")
        icon?.accessibilityDescription = "InputFlow"
        icon?.isTemplate = true
        statusItem.button?.image = icon
        statusItem.button?.toolTip = "InputFlow · 语流"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        voice = VoiceInput(store: store)
        voice.$phase.sink { [weak self] phase in
            let symbol = phase == .recording ? "mic.fill" : "ellipsis"
            self?.statusItem.button?.image = phase == .idle ? NSImage(named: "MenuIconTemplate") : NSImage(systemSymbolName: symbol, accessibilityDescription: "语音输入")
        }.store(in: &subscriptions)
        voice.$status.sink { [weak self] status in
            self?.statusItem.button?.toolTip = "InputFlow — \(status)"
        }.store(in: &subscriptions)

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self?.apply(to: application)
            }
            .store(in: &subscriptions)
        store.$configuration.removeDuplicates {
            $0.enabled == $1.enabled && $0.defaultSourceID == $1.defaultSourceID && $0.rules == $1.rules
        }.dropFirst().sink { [weak self] _ in
            // @Published delivers before the new value is installed.
            DispatchQueue.main.async { [weak self] in
                if let application = NSWorkspace.shared.frontmostApplication { self?.apply(to: application) }
            }
        }.store(in: &subscriptions)

        if CommandLine.arguments.contains("--settings") || CommandLine.arguments.contains("--request-permissions") || !FileManager.default.fileExists(atPath: SettingsStore.file.path) {
            showSettings()
        } else if let application = NSWorkspace.shared.frontmostApplication {
            apply(to: application)
        }
        if CommandLine.arguments.contains("--request-permissions") { voice.requestPermissions() }
    }

    private func apply(to application: NSRunningApplication) {
        guard application.activationPolicy == .regular,
              let bundleID = application.bundleIdentifier,
              bundleID != Bundle.main.bundleIdentifier,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == application.processIdentifier,
              let target = store.configuration.target(for: bundleID, currentSourceID: InputSources.current().id)
        else { return }
        guard let source = InputSources.available().first(where: { $0.id == target }) else {
            store.lastSwitch = "\(application.localizedName ?? bundleID)：指定输入法未启用"
            return
        }
        let result = InputSources.select(source)
        let name = application.localizedName ?? bundleID
        store.lastSwitch = result == noErr ? "\(name) → \(source.name)" : "\(name)：切换失败（\(result)）"
        logger.notice("application=\(bundleID, privacy: .public) source=\(target, privacy: .public) result=\(result)")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        voice.refreshPermissions()
        menu.removeAllItems()
        let status = NSMenuItem(title: store.lastSwitch, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())
        let voiceStatus = NSMenuItem(title: voice.status, action: nil, keyEquivalent: "")
        voiceStatus.isEnabled = false
        menu.addItem(voiceStatus)
        addMenuItem(menu, title: voice.menuTitle, action: #selector(toggleVoice))
        menu.items.last?.isEnabled = voice.busy || voice.canStart
        if !voice.lastTranscript.isEmpty {
            addMenuItem(menu, title: "复制上次识别结果", action: #selector(copyVoiceResult))
        }
        menu.addItem(.separator())
        addMenuItem(menu, title: "设置…", action: #selector(showSettings), key: ",")
        addMenuItem(menu, title: store.configuration.enabled ? "暂停自动切换" : "恢复自动切换", action: #selector(toggleEnabled))
        menu.addItem(.separator())
        addMenuItem(menu, title: "退出 InputFlow", action: #selector(quit), key: "q")
    }

    private func addMenuItem(_ menu: NSMenu, title: String, action: Selector, key: String = "") {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    @objc private func toggleEnabled() { store.configuration.enabled.toggle() }
    @objc private func toggleVoice() { voice.toggle() }
    @objc private func copyVoiceResult() { voice.copyLastTranscript() }
    @objc private func quit() { NSApp.terminate(nil) }

    func applicationWillTerminate(_ notification: Notification) { voice?.shutdown() }

    @objc private func showSettings() {
        if window == nil {
            let view = NSHostingView(rootView: SettingsView(store: store, voice: voice))
            let created = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 640),
                                   styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            created.title = "InputFlow · 语流 — 设置"
            created.contentView = view
            created.isReleasedWhenClosed = false
            created.center()
            window = created
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }
}

@main
enum InputDefaultsApp {
    @MainActor static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
