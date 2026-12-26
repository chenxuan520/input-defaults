import AppKit
import ApplicationServices
import Carbon
import OSLog

@MainActor
final class TextInsertion {
    private let application: NSRunningApplication
    private let element: AXUIElement
    private var observer: AXObserver?
    private var activationObserver: NSObjectProtocol?
    private var changed = false
    private static let logger = VoiceDiagnostics.logger("insertion")

    static func requestPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func capture() -> TextInsertion? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let element = focusedElement(app.processIdentifier) else { return nil }
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        guard let role = role as? String, [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) else {
            logger.notice("capture_rejected reason=unsupported_role")
            return nil
        }
        logger.notice("capture_target app=\(app.bundleIdentifier ?? "unknown", privacy: .public) role=\(role, privacy: .public)")
        return TextInsertion(application: app, element: element)
    }

    private init(application: NSRunningApplication, element: AXUIElement) {
        self.application = application
        self.element = element
        AXUIElementSetMessagingTimeout(element, 0.2)
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self, let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                if app.processIdentifier != self.application.processIdentifier {
                    self.changed = true
                    TextInsertion.logger.notice("target_changed reason=application")
                }
            }
        }
        let result = AXObserverCreate(application.processIdentifier, { _, _, _, context in
            guard let context else { return }
            MainActor.assumeIsolated {
                let insertion = Unmanaged<TextInsertion>.fromOpaque(context).takeUnretainedValue()
                if let current = TextInsertion.focusedElement(insertion.application.processIdentifier), CFEqual(current, insertion.element) { return }
                insertion.changed = true
                TextInsertion.logger.notice("target_changed reason=focused_element")
            }
        }, &observer)
        if result == .success, let observer {
            let appElement = AXUIElementCreateApplication(application.processIdentifier)
            let added = AXObserverAddNotification(observer, appElement, kAXFocusedUIElementChangedNotification as CFString,
                                                  Unmanaged.passUnretained(self).toOpaque())
            if added == .success { CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
            else { changed = true }
        } else { changed = true }
    }

    private static func focusedElement(_ pid: pid_t) -> AXUIElement? {
        var value: CFTypeRef?
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.2)
        guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private var isCurrent: Bool {
        guard !changed, AXIsProcessTrusted(), !application.isTerminated,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == application.processIdentifier,
              let current = Self.focusedElement(application.processIdentifier) else { return false }
        return CFEqual(current, element)
    }

    // 只检查原目标身份；AXValue可包含整个终端画面，不能当编辑器字符串做相等校验。
    func paste(_ text: String) async -> Bool {
        guard isCurrent else {
            Self.logger.notice("paste_rejected reason=target_unavailable")
            return false
        }
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        if subrole as? String == kAXSecureTextFieldSubrole { return false }
        guard let source = CGEventSource(stateID: .privateState),
              let commandDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Command), keyDown: true),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false),
              let commandUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Command), keyDown: false) else { return false }
        return await PasteboardDelivery.shared.paste(text, isCurrent: { self.isCurrent }) {
            commandDown.flags = .maskCommand
            down.flags = .maskCommand
            up.flags = .maskCommand
            commandUp.flags = []
            commandDown.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(10))
            down.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(10))
            up.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(10))
            commandUp.post(tap: .cghidEventTap)
            return true
        }
    }

    func stop() {
        changed = true
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        observer = nil
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
    }
}
