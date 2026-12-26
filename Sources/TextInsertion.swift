import AppKit
import ApplicationServices
import Carbon
import OSLog

@MainActor
final class TextInsertion {
    enum TargetKind: Equatable {
        case element
        case application
    }

    private enum Target {
        case element(AXUIElement)
        case application
    }

    private let application: NSRunningApplication
    private let target: Target
    private var observer: AXObserver?
    private var activationObserver: NSObjectProtocol?
    private var changed = false
    private static let logger = VoiceDiagnostics.logger("insertion")

    static func requestPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func classify(role: String?, subrole: String?) -> TargetKind? {
        if subrole == kAXSecureTextFieldSubrole { return nil }
        if let role, [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) {
            return .element
        }
        return .application
    }

    static func capture() -> TextInsertion? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let bundleID = app.bundleIdentifier ?? "unknown"
        let element = focusedElement(app.processIdentifier)
        let role = element.flatMap { stringAttribute($0, kAXRoleAttribute) }
        let subrole = element.flatMap { stringAttribute($0, kAXSubroleAttribute) }
        guard let kind = classify(role: role, subrole: subrole) else {
            logger.notice("capture_rejected app=\(bundleID, privacy: .public) reason=secure_field")
            return nil
        }
        switch kind {
        case .element:
            guard let element else { return nil }
            logger.notice("capture_target app=\(bundleID, privacy: .public) mode=element role=\(role ?? "none", privacy: .public)")
            return TextInsertion(application: app, target: .element(element))
        case .application:
            logger.notice("capture_target app=\(bundleID, privacy: .public) mode=application role=\(role ?? "none", privacy: .public)")
            return TextInsertion(application: app, target: .application)
        }
    }

    private init(application: NSRunningApplication, target: Target) {
        self.application = application
        self.target = target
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
        guard case .element = target else { return }
        let result = AXObserverCreate(application.processIdentifier, { _, _, _, context in
            guard let context else { return }
            MainActor.assumeIsolated {
                let insertion = Unmanaged<TextInsertion>.fromOpaque(context).takeUnretainedValue()
                guard case .element(let captured) = insertion.target else { return }
                if let current = TextInsertion.focusedElement(insertion.application.processIdentifier), CFEqual(current, captured) { return }
                insertion.changed = true
                TextInsertion.logger.notice("target_changed reason=focused_element")
            }
        }, &observer)
        if result == .success, let observer {
            let appElement = AXUIElementCreateApplication(application.processIdentifier)
            let added = AXObserverAddNotification(observer, appElement, kAXFocusedUIElementChangedNotification as CFString,
                                                  Unmanaged.passUnretained(self).toOpaque())
            if added == .success {
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            } else {
                self.observer = nil
                TextInsertion.logger.notice("observer_unavailable reason=add_notification code=\(added.rawValue)")
            }
        } else {
            self.observer = nil
            TextInsertion.logger.notice("observer_unavailable reason=create code=\(result.rawValue)")
        }
    }

    private static func stringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func isSecureField(_ element: AXUIElement) -> Bool {
        stringAttribute(element, kAXSubroleAttribute) == kAXSecureTextFieldSubrole
    }

    private static func focusedElement(_ pid: pid_t) -> AXUIElement? {
        var value: CFTypeRef?
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.2)
        guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.2)
        return element
    }

    private var isCurrent: Bool {
        guard !changed, AXIsProcessTrusted(), !application.isTerminated,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == application.processIdentifier else { return false }
        let current = Self.focusedElement(application.processIdentifier)
        if let current, Self.isSecureField(current) { return false }
        switch target {
        case .element(let element):
            guard let current else { return false }
            return CFEqual(current, element)
        case .application:
            return true
        }
    }

    // 只检查原目标身份；AXValue可包含整个终端画面，不能当编辑器字符串做相等校验。
    func paste(_ text: String) async -> Bool {
        guard isCurrent else {
            Self.logger.notice("paste_rejected reason=target_unavailable")
            return false
        }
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
