import AppKit
import Combine
import SwiftUI
import OSLog

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var store: SettingsStore!
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
    private var subscriptions = Set<AnyCancellable>()
    private let logger = Logger(subsystem: "local.input-defaults", category: "switch")

    func applicationDidFinishLaunching(_ notification: Notification) {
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
            alert.messageText = "无法读取 Input Defaults 配置"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let icon = NSImage(systemSymbolName: "character.cursor.ibeam", accessibilityDescription: "Input Defaults")?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .regular))
        icon?.isTemplate = true
        statusItem.button?.image = icon
        statusItem.button?.toolTip = "Input Defaults — 应用默认输入法"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self?.apply(to: application)
            }
            .store(in: &subscriptions)
        store.$configuration.dropFirst().sink { [weak self] _ in
            // @Published delivers before the new value is installed.
            DispatchQueue.main.async { [weak self] in
                if let application = NSWorkspace.shared.frontmostApplication { self?.apply(to: application) }
            }
        }.store(in: &subscriptions)

        if CommandLine.arguments.contains("--settings") || !FileManager.default.fileExists(atPath: SettingsStore.file.path) {
            showSettings()
        } else if let application = NSWorkspace.shared.frontmostApplication {
            apply(to: application)
        }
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
        menu.removeAllItems()
        let status = NSMenuItem(title: store.lastSwitch, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())
        addMenuItem(menu, title: "设置…", action: #selector(showSettings), key: ",")
        addMenuItem(menu, title: store.configuration.enabled ? "暂停自动切换" : "恢复自动切换", action: #selector(toggleEnabled))
        menu.addItem(.separator())
        addMenuItem(menu, title: "退出 Input Defaults", action: #selector(quit), key: "q")
    }

    private func addMenuItem(_ menu: NSMenu, title: String, action: Selector, key: String = "") {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    @objc private func toggleEnabled() { store.configuration.enabled.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func showSettings() {
        if window == nil {
            let view = NSHostingView(rootView: SettingsView(store: store))
            let created = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 540),
                                   styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            created.title = "Input Defaults 设置"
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
