import AppKit
import Carbon
import SwiftUI

@MainActor
final class GlobalHotKey {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var pressed = false
    var onPress: (() -> Void)?

    init() {
        var events = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                      EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<GlobalHotKey>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                if GetEventKind(event) == UInt32(kEventHotKeyReleased) { owner.pressed = false }
                else if !owner.pressed {
                    owner.pressed = true
                    owner.onPress?()
                }
            }
            return noErr
        }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func register(_ shortcut: VoiceShortcut?) throws {
        var replacement: EventHotKeyRef?
        if let shortcut {
            let id = EventHotKeyID(signature: 0x49445643, id: 1) // IDVC
            let result = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id,
                                             GetApplicationEventTarget(), 0, &replacement)
            guard result == noErr else { throw VoiceError("快捷键 \(shortcut.label) 已被占用或不可注册（\(result)）。") }
        }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = replacement
        pressed = false
    }

    func stop() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }
}

struct ShortcutRecorder: NSViewRepresentable {
    let shortcut: VoiceShortcut
    let onChange: (VoiceShortcut) -> Void

    func makeNSView(context: Context) -> ShortcutButton { ShortcutButton() }
    func updateNSView(_ button: ShortcutButton, context: Context) {
        button.shortcut = shortcut
        button.onChange = onChange
        if !button.recording { button.title = shortcut.label }
    }
}

final class ShortcutButton: NSButton {
    var shortcut = VoiceShortcut()
    var onChange: ((VoiceShortcut) -> Void)?
    private(set) var recording = false
    override var acceptsFirstResponder: Bool { true }

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(beginRecording)
        toolTip = "点击后按下新的快捷键；Esc 取消。F5 可能需要先关闭系统听写快捷键。"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func beginRecording() {
        recording = true
        title = "按下快捷键…"
        window?.makeFirstResponder(self)
    }

    override func resignFirstResponder() -> Bool {
        recording = false
        title = shortcut.label
        return super.resignFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard recording else { super.keyDown(with: event); return }
        guard !event.isARepeat else { return }
        if event.keyCode == UInt16(kVK_Escape) { window?.makeFirstResponder(nil); return }
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        let functionIndex = functionKeys.firstIndex(of: Int(event.keyCode))
        let flags = event.modifierFlags
        guard functionIndex != nil || !flags.intersection([.command, .option, .control]).isEmpty else {
            title = "请加 ⌘、⌥ 或 ⌃"
            return
        }
        var modifiers: UInt32 = 0
        for (flag, value): (NSEvent.ModifierFlags, Int) in [(.command, cmdKey), (.option, optionKey), (.control, controlKey), (.shift, shiftKey)] {
            if flags.contains(flag) { modifiers |= UInt32(value) }
        }
        let name = functionIndex.map { "F\($0 + 1)" } ?? (event.keyCode == UInt16(kVK_Space) ? "Space" : (event.charactersIgnoringModifiers ?? "").uppercased())
        guard !name.isEmpty else { return }
        let next = VoiceShortcut(keyCode: UInt32(event.keyCode), modifiers: modifiers, keyName: name)
        window?.makeFirstResponder(nil)
        onChange?(next)
    }
}
