import AppKit
import AVFoundation
import Carbon
import Combine

@MainActor
final class VoiceStreamingCheck: NSObject, NSApplicationDelegate {
    var exitCode: Int32 = 1
    private var target: AXUIElement?
    private var targetWindow: AXUIElement?
    private var targetWindows: [AXUIElement] = []
    private var observer: AXObserver?
    private var voice: VoiceInput?
    private var status: AnyCancellable?
    private let root = URL(fileURLWithPath: CommandLine.arguments[2])

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            do {
                let permissions = VoicePermissions.current()
                print("REAL_PERMISSIONS", permissions.microphone, permissions.accessibility)
                guard permissions.ready else { throw VoiceError("Real microphone and Accessibility permissions are required") }
                if CommandLine.arguments[1] == "sounds" {
                    try await checkSounds()
                } else {
                    try await openTarget()
                    if CommandLine.arguments[1] == "paste" { try await checkPaste() }
                    else { try await checkVoice() }
                }
                print("PASS:", CommandLine.arguments[1])
                exitCode = 0
            } catch { print("FAIL:", error.localizedDescription) }
            voice?.shutdown()
            status = nil
            if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
            observer = nil
            for window in targetWindows.reversed() {
                guard isFrontTestWindow(window) else {
                    print("CLEANUP: test document left open; foreground belongs to another window")
                    continue
                }
                key(CGKeyCode(kVK_ANSI_S), .maskCommand)
                try? await pause(0.5)
                guard isFrontTestWindow(window) else { continue }
                key(CGKeyCode(kVK_ANSI_W), .maskCommand)
                try? await pause(0.3)
            }
            NSApp.terminate(nil)
        }
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private func run(_ executable: String, _ arguments: [String]) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        try process.run()
        while process.isRunning { try await pause(0.05) }
        guard process.terminationStatus == 0 else { throw VoiceError("Command failed: \(executable)") }
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
            event.flags = flags
            event.post(tap: .cghidEventTap)
        }
    }

    private func requireTarget() throws {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.TextEdit", sameFocusedTarget() else {
            throw VoiceError("Foreground changed; stop this test without restoring focus")
        }
    }

    private func isFrontTestWindow(_ window: AXUIElement) -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == "com.apple.TextEdit",
              let focused = attribute(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedWindowAttribute) else { return false }
        return CFEqual(focused, window)
    }

    private func openTarget(_ suffix: String = "") async throws {
        let file = root.appendingPathComponent(root.lastPathComponent + suffix + ".txt")
        try "".write(to: file, atomically: true, encoding: .utf8)
        try await run("/usr/bin/open", ["-a", "TextEdit", file.path])
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == "com.apple.TextEdit",
               let focused = attribute(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedUIElementAttribute),
               CFGetTypeID(focused) == AXUIElementGetTypeID() {
                let element = focused as! AXUIElement
                if attribute(element, kAXRoleAttribute) as? String == kAXTextAreaRole,
                   let window = attribute(element, kAXWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID(),
                   (attribute(window as! AXUIElement, kAXTitleAttribute) as? String)?.contains(file.deletingPathExtension().lastPathComponent) == true {
                    target = element
                    targetWindow = (window as! AXUIElement)
                    targetWindows.append(window as! AXUIElement)
                    print("TARGET", app.bundleIdentifier!, text())
                    return
                }
            }
            try await pause(0.1)
        }
        throw VoiceError("TextEdit test document did not become the focused text area")
    }

    private func text() -> String {
        guard let target else { return "" }
        return attribute(target, kAXValueAttribute) as? String ?? ""
    }

    private func checkPaste() async throws {
        guard let insertion = TextInsertion.capture() else { throw VoiceError("Input target capture failed") }
        defer { insertion.stop() }
        let app = NSWorkspace.shared.frontmostApplication!
        AXObserverCreate(app.processIdentifier, { _, _, _, context in
            guard let context else { return }
            MainActor.assumeIsolated {
                let check = Unmanaged<VoiceStreamingCheck>.fromOpaque(context).takeUnretainedValue()
                print("FOCUS_EVENT", "sameTarget", check.sameFocusedTarget())
            }
        }, &observer)
        if let observer {
            AXObserverAddNotification(observer, AXUIElementCreateApplication(app.processIdentifier), kAXFocusedUIElementChangedNotification as CFString, Unmanaged.passUnretained(self).toOpaque())
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        var expected = ""
        for part in ["第一段。", "第二段。", "第三段。"] {
            let accepted = await insertion.paste(part)
            expected += part
            print("PASTE", accepted, "SAME_TARGET", sameFocusedTarget(), "ACTUAL", text())
            guard accepted, text() == expected else { throw VoiceError("Sequential paste failed at \(part)") }
        }
        let firstTarget = target!
        let firstWindow = targetWindow!
        try await openTarget("-other")
        try await pause(0.4)
        target = firstTarget
        targetWindow = firstWindow
        AXUIElementPerformAction(firstWindow, kAXRaiseAction as CFString)
        try await pause(0.4)
        let pastedAfterSwitch = await insertion.paste("SHOULD_NOT_INSERT")
        guard sameFocusedTarget(), !pastedAfterSwitch else {
            throw VoiceError("Leaving and returning to the original input must keep insertion stopped")
        }
        print("PASS: real input switch and return remain blocked")
    }

    private func sameFocusedTarget() -> Bool {
        guard let target, let app = NSWorkspace.shared.frontmostApplication,
              let current = attribute(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedUIElementAttribute) else { return false }
        return CFEqual(current, target)
    }

    private func checkVoice() async throws {
        let store = try SettingsStore(fileURL: root.appendingPathComponent("test-settings.json"))
        let voice = VoiceInput(store: store)
        self.voice = voice
        status = voice.$status.sink { print("VOICE_STATUS", $0) }
        var settings = voice.settings
        settings.enabled = true
        settings.shortcut = VoiceShortcut(keyCode: UInt32(kVK_F20), modifiers: UInt32(cmdKey | controlKey | optionKey | shiftKey), keyName: "F20")
        voice.updateSettings(settings)
        guard voice.canStart else { throw VoiceError("Voice input is not ready: \(voice.status)") }
        let soundFile = root.appendingPathComponent("voice-cues.caf")
        let monitor = try soundRecorder(soundFile)
        defer { monitor.stop() }
        try await pause(1)
        let startCue = monitor.currentTime
        let shortcut: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
        try requireTarget()
        key(CGKeyCode(kVK_F20), shortcut)
        try await pause(1)
        print("FRONT_AFTER_HOTKEY", NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")
        guard voice.phase == .recording else { throw VoiceError("Native hotkey did not start recording: \(voice.status)") }
        let segments = [
            ("第一段测试，今天北京天气很好。", "北京"),
            ("第二段测试，明天我们去公园散步。", "公园"),
            ("第三段测试，最后检查所有文字都已输入。", "所有文字"),
        ]
        for (index, segment) in segments.enumerated() {
            try await run("/usr/bin/afplay", [root.appendingPathComponent("segment-\(index + 1).aiff").path])
            print("FRONT_AFTER_PLAYBACK", NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline && !text().contains(segment.1) && voice.phase == .recording { try await pause(0.1) }
            print("SEGMENT", index + 1, "TRANSCRIPT", voice.lastTranscript, "TARGET", text())
            guard voice.phase == .recording, text().contains(segment.1) else {
                throw VoiceError("Microphone segment \(index + 1) did not reach the target while recording: \(voice.status)")
            }
            try await pause(1)
        }
        try await run("/usr/bin/afplay", [root.appendingPathComponent("tail.aiff").path])
        try await pause(0.15)
        print("BEFORE_STOP_TARGET", text())
        guard !text().contains("补齐") else { throw VoiceError("Tail fixture committed before stop; stop-tail path was not exercised") }
        let stopCue = monitor.currentTime
        try requireTarget()
        key(CGKeyCode(kVK_F20), shortcut)
        let deadline = Date().addingTimeInterval(15)
        while voice.busy && Date() < deadline { try await pause(0.1) }
        try await pause(2)
        print("FINAL_TRANSCRIPT", voice.lastTranscript, "FINAL_TARGET", text())
        guard !voice.busy, text().contains("补齐"), text() == voice.lastTranscript, !text().contains("\n") else {
            throw VoiceError("Final tail was lost, duplicated, or followed by Return")
        }
        monitor.stop()
        try checkSoundCapture(soundFile, [("start", startCue, startCue + 1), ("stop", stopCue, stopCue + 2)])

        let beforeCancel = text()
        try requireTarget()
        key(CGKeyCode(kVK_F20), shortcut)
        try await pause(0.5)
        guard voice.phase == .recording else { throw VoiceError("Second recording did not start") }
        voice.cancel()
        try await run("/usr/bin/afplay", [root.appendingPathComponent("cancelled.aiff").path])
        try await pause(1)
        guard voice.phase == .idle, text() == beforeCancel else { throw VoiceError("Cancelled input kept inserting text") }
        try requireTarget()
        key(CGKeyCode(kVK_ANSI_A), .maskCommand)
        key(CGKeyCode(kVK_Delete))
        try await pause(0.3)
        try requireTarget()
        key(CGKeyCode(kVK_F20), shortcut)
        try await pause(1)
        try await run("/usr/bin/afplay", [root.appendingPathComponent("resumed.aiff").path])
        let resumed = Date().addingTimeInterval(10)
        while Date() < resumed && !text().contains("恢复") && voice.phase == .recording { try await pause(0.1) }
        guard text().contains("恢复") else { throw VoiceError("Recording after cancellation did not insert text") }
        try requireTarget()
        key(CGKeyCode(kVK_F20), shortcut)
        let finished = Date().addingTimeInterval(15)
        while voice.busy && Date() < finished { try await pause(0.1) }
        try await pause(0.5)
        guard !voice.busy, text() == voice.lastTranscript else { throw VoiceError("Resumed recording did not finish intact") }
        print("PASS: cancellation stops input and the next recording succeeds")
    }

    private func soundRecorder(_ file: URL) throws -> AVAudioRecorder {
        let recorder = try AVAudioRecorder(url: file, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ])
        guard recorder.record() else { throw VoiceError("Sound capture could not start") }
        return recorder
    }

    private func checkSounds() async throws {
        let file = root.appendingPathComponent("sound-capture.caf")
        let recorder = try soundRecorder(file)
        defer { recorder.stop() }
        try await pause(1)
        var intervals: [(String, Double, Double)] = []
        for name in ["Tink", "Pop"] {
            guard let sound = NSSound(named: name) else { throw VoiceError("Missing sound \(name)") }
            let started = recorder.currentTime
            let played = sound.play()
            print("SOUND_PLAY", name, played, "volume", sound.volume)
            guard played else { throw VoiceError("Sound playback rejected: \(name)") }
            try await pause(sound.duration + 0.4)
            intervals.append((name, started, recorder.currentTime))
        }
        recorder.stop()
        try checkSoundCapture(file, intervals)
    }

    private func checkSoundCapture(_ file: URL, _ intervals: [(String, Double, Double)]) throws {
        let audio = try AVAudioFile(forReading: file)
        let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length))!
        try audio.read(into: buffer)
        let samples = buffer.floatChannelData![0]
        func rms(_ start: Double, _ end: Double) -> Double {
            let lower = Int(start * audio.processingFormat.sampleRate)
            let upper = min(Int(end * audio.processingFormat.sampleRate), Int(buffer.frameLength))
            return sqrt((lower..<upper).reduce(0.0) { $0 + Double(samples[$1] * samples[$1]) } / Double(upper - lower))
        }
        let baseline = rms(0.2, 0.8)
        for (name, start, end) in intervals {
            let signal = rms(start, end)
            print("SOUND_CAPTURE", name, "baselineRMS", baseline, "cueRMS", signal)
            guard signal > baseline * 1.5 else { throw VoiceError("No clear acoustic cue captured for \(name)") }
        }
    }
}

@main
enum VoiceStreamingProbe {
    @MainActor static func main() {
        guard CommandLine.arguments.count == 3 else { fatalError("Usage: InputFlow <paste|voice|sounds> <test-directory>") }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = VoiceStreamingCheck()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
        exit(delegate.exitCode)
    }
}
