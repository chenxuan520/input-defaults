import Carbon
import AVFoundation
import ApplicationServices

struct VoiceSettings: Codable, Equatable {
    var enabled = false
    var shortcut = VoiceShortcut()
}

struct VoicePermissions: Equatable {
    var microphone: Bool
    var accessibility: Bool
    var ready: Bool { microphone && accessibility }
    var missing: String {
        [(microphone, "麦克风"), (accessibility, "辅助功能")].filter { !$0.0 }.map(\.1).joined(separator: "、")
    }
    static func current() -> VoicePermissions {
        VoicePermissions(microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                         accessibility: AXIsProcessTrusted())
    }
}

struct VoiceShortcut: Codable, Equatable {
    var keyCode = UInt32(kVK_Space)
    var modifiers = UInt32(optionKey)
    var keyName = "Space"

    var label: String {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + keyName
    }
}
