import AppKit
import AVFoundation
import Combine
import OSLog

@MainActor
final class VoiceInput: NSObject, ObservableObject, AVAudioRecorderDelegate {
    enum Phase { case idle, preparing, recording, transcribing }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var status = "语音输入就绪"
    @Published private(set) var settings: VoiceSettings
    @Published private(set) var lastTranscript = ""
    @Published private(set) var permissions: VoicePermissions
    @Published private(set) var requestingPermissions = false
    @Published var serviceDraft = SpeechSettings()
    @Published private(set) var configurationReady = false

    private let store: SettingsStore
    private let logger = VoiceDiagnostics.logger("voice")
    private let readPermissions: () -> VoicePermissions
    private let serviceFile: URL
    private var savedServices = SpeechSettings()
    private let hotKey = GlobalHotKey()
    private let startSound = NSSound(named: "Tink")
    private let stopSound = NSSound(contentsOfFile: "/System/Library/PrivateFrameworks/AssistantServices.framework/Versions/A/Resources/dt-confirm.caf", byReference: true)
        ?? NSSound(named: "Pop")
    private var recorder: AVAudioRecorder?
    private var streamingRecorder: StreamingRecorder?
    private var recordingLimit: Task<Void, Never>?
    private var insertedText = ""
    private var recordingURL: URL?
    private var configuration: SpeechRecognition?
    private var insertion: TextInsertion?
    private var operation: Task<Void, Never>?
    private var generation = UUID()
    private var sleepObserver: NSObjectProtocol?
    private var activationObserver: NSObjectProtocol?

    init(store: SettingsStore, serviceFile: URL = SpeechSettings.file,
         readPermissions: @escaping () -> VoicePermissions = VoicePermissions.current) {
        self.store = store
        self.serviceFile = serviceFile
        self.readPermissions = readPermissions
        permissions = readPermissions()
        settings = store.configuration.voice ?? VoiceSettings()
        super.init()
        var loadError: String?
        do {
            savedServices = try SpeechSettings.load(from: serviceFile)
            serviceDraft = savedServices
            configurationReady = (try? savedServices.selected()) != nil
        } catch { loadError = "无法读取识别配置：\(error.localizedDescription)" }
        hotKey.onPress = { [weak self] in self?.toggle() }
        if (!permissions.ready || !configurationReady) && settings.enabled {
            settings.enabled = false
            store.configuration.voice = settings
        }
        do { try hotKey.register(settings.enabled ? settings.shortcut : nil) }
        catch { status = error.localizedDescription }
        if !permissions.ready { status = "请先授权\(permissions.missing)，再启用语音输入。" }
        else if !configurationReady { status = "请填写并保存识别服务配置，再启用语音输入。" }
        else if !settings.enabled { status = "权限已齐备，可以启用语音输入。" }
        if let loadError { status = loadError }
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.cancel() } }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.refreshPermissions() } }
    }

    var busy: Bool { phase != .idle }
    var canEnable: Bool { permissions.ready && configurationReady }
    var canStart: Bool { settings.enabled && canEnable }
    var activeProviderName: String { savedServices.provider.name }
    var menuTitle: String {
        switch phase {
        case .idle: return "开始语音输入（\(settings.shortcut.label)）"
        case .recording: return "停止录音并转写（\(settings.shortcut.label)）"
        case .preparing, .transcribing: return "取消语音输入（\(settings.shortcut.label)）"
        }
    }

    func updateSettings(_ next: VoiceSettings) {
        guard !busy else { return }
        refreshPermissions()
        guard !next.enabled || permissions.ready else {
            status = "缺少\(permissions.missing)权限，无法启用语音输入。"
            return
        }
        guard !next.enabled || configurationReady else {
            status = "请先填写并保存识别服务配置。"
            return
        }
        do {
            if next.enabled != settings.enabled || next.shortcut != settings.shortcut {
                try hotKey.register(next.enabled ? next.shortcut : nil)
            }
            settings = next
            store.configuration.voice = next
            status = next.enabled ? "语音输入就绪" : "语音输入已关闭"
        } catch { status = error.localizedDescription }
    }

    func refreshPermissions() {
        let next = readPermissions()
        let changed = permissions != next
        permissions = next
        if !next.ready && (settings.enabled || busy) {
            cancel()
            try? hotKey.register(nil)
            settings.enabled = false
            store.configuration.voice = settings
            status = "语音输入已关闭：请授权\(next.missing)。"
        } else if changed && !busy {
            status = next.ready ? (configurationReady ? "权限已齐备，可以启用语音输入。" : "权限已齐备，请填写并保存识别配置。") : "请先授权\(next.missing)，再启用语音输入。"
        }
    }

    func requestPermissions() {
        guard !requestingPermissions, !busy else { return }
        requestingPermissions = true
        Task { [weak self] in
            let microphone = await AVCaptureDevice.requestAccess(for: .audio)
            guard let self else { return }
            self.requestingPermissions = false
            self.refreshPermissions()
            if !microphone {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            } else if !self.permissions.accessibility {
                TextInsertion.requestPermission()
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
        }
    }

    func importServices() {
        let panel = NSOpenPanel()
        panel.title = "导入已有 voice2text 配置"
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let imported = try SpeechSettings.imported(from: url)
                serviceDraft.provider = imported.provider
                if !imported.volcengine.accessToken.isEmpty { serviceDraft.volcengine = imported.volcengine }
                if !imported.mimo.apiKey.isEmpty { serviceDraft.mimo = imported.mimo }
                status = "已导入，请点击“保存识别配置”生效。"
            } catch { status = error.localizedDescription }
        }
    }

    func saveServices() {
        guard !busy else { return }
        do {
            var next = serviceDraft
            next.volcengine.appID = next.volcengine.appID.trimmingCharacters(in: .whitespacesAndNewlines)
            next.volcengine.accessToken = next.volcengine.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
            next.volcengine.resourceID = next.volcengine.resourceID.trimmingCharacters(in: .whitespacesAndNewlines)
            next.mimo.apiKey = next.mimo.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            next.mimo.model = next.mimo.model.trimmingCharacters(in: .whitespacesAndNewlines)
            try next.save(to: serviceFile)
            savedServices = next
            serviceDraft = next
            configurationReady = true
            refreshPermissions()
            status = "\(next.provider.name) 配置已保存。" + (permissions.ready ? "" : "请继续授权\(permissions.missing)。")
        } catch { status = error.localizedDescription }
    }

    func toggle() {
        refreshPermissions()
        switch phase {
        case .idle:
            guard canStart else { return }
            start()
        case .recording: finishRecording()
        case .preparing, .transcribing: cancel()
        }
    }

    private func start() {
        do {
            configuration = try savedServices.selected()
        } catch { status = "语音配置错误：\(error.localizedDescription)"; return }
        insertion = TextInsertion.capture()
        insertedText = ""
        phase = .preparing
        status = "正在准备麦克风…"
        let id = UUID()
        generation = id
        logger.notice("recording_prepare session=\(id.uuidString, privacy: .public) provider=\(self.savedServices.provider.rawValue, privacy: .public) targetCaptured=\(self.insertion != nil)")
        do {
            if case .volcengine(let config) = configuration {
                let capture = StreamingRecorder()
                streamingRecorder = capture
                try capture.start()
                let audio = capture.audio
                operation = Task { [weak self] in
                    do {
                        let text = try await VolcengineASR.transcribe(audio: audio, configuration: config) { [weak self] text in
                            await self?.receiveStableText(text, generation: id)
                        }
                        guard let self, !Task.isCancelled, self.generation == id else { return }
                        await self.complete(text, generation: id)
                    } catch {
                        guard let self, self.generation == id else { return }
                        self.fail(error)
                    }
                }
                recordingLimit = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(config.maxDuration * 1_000_000_000))
                    guard !Task.isCancelled, let self, self.generation == id else { return }
                    self.finishRecording()
                }
            } else {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("input-defaults-voice", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let url = directory.appendingPathComponent("\(id.uuidString).caf")
                recordingURL = url
                let recorder = try AVAudioRecorder(url: url, settings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
                    AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
                ])
                recorder.delegate = self
                self.recorder = recorder
                guard recorder.record(forDuration: configuration!.maxDuration) else {
                    throw VoiceError("无法开始录音，请检查麦克风是否可用。")
                }
            }
            phase = .recording
            let soundPlayed = startSound?.play() ?? false
            logger.notice("recording_started session=\(id.uuidString, privacy: .public) cuePlayed=\(soundPlayed)")
            status = insertion == nil ? "录音中… 当前目标不支持自动填入，结果可复制。" : "录音中… 再按快捷键停止"
        } catch { fail(error) }
    }

    private func finishRecording() {
        guard phase == .recording else { return }
        logger.notice("recording_stop session=\(self.generation.uuidString, privacy: .public)")
        phase = .transcribing
        status = "正在转写… 再按快捷键取消"
        recordingLimit?.cancel()
        recordingLimit = nil
        if let streamingRecorder {
            streamingRecorder.stop()
            self.streamingRecorder = nil
            let played = stopSound?.play() ?? false
            logger.notice("stop_cue played=\(played)")
            return
        }
        guard let file = recordingURL, let configuration else { return }
        recorder?.delegate = nil
        recorder?.stop()
        recorder = nil
        let played = stopSound?.play() ?? false
        logger.notice("stop_cue played=\(played)")
        let id = generation
        operation = Task { [weak self] in
            do {
                let text = try await configuration.transcribe(file: file)
                guard let self, !Task.isCancelled, self.generation == id else { return }
                await self.complete(text, generation: id)
            } catch {
                guard let self, self.generation == id else { return }
                self.fail(error)
            }
        }
    }

    private func receiveStableText(_ text: String, generation id: UUID) async {
        guard generation == id, busy else { return }
        refreshPermissions()
        guard canStart else { return }
        lastTranscript = text
        logger.notice("stable_received session=\(id.uuidString, privacy: .public) characters=\(text.count)")
        let inserted = await appendRecognizedText(text, generation: id)
        guard generation == id, busy else { return }
        if inserted {
            status = "\(phase == .recording ? "录音中" : "正在补齐尾句")… 已发送 \(insertedText.count) 字"
        } else { status = "识别中… 输入目标已变化或不支持自动填入，结果可复制。" }
    }

    private func appendRecognizedText(_ text: String, generation id: UUID) async -> Bool {
        guard generation == id else { return false }
        guard let insertion else { logger.notice("text_skipped reason=no_target"); return false }
        guard text.hasPrefix(insertedText) else { logger.notice("text_skipped reason=prefix_revised"); return false }
        let suffix = String(text.dropFirst(insertedText.count))
        let pasted = suffix.isEmpty ? true : await insertion.paste(suffix)
        logger.notice("text_delivery session=\(id.uuidString, privacy: .public) suffixCharacters=\(suffix.count) posted=\(pasted)")
        guard generation == id, !Task.isCancelled else { return false }
        guard pasted else {
            insertion.stop()
            self.insertion = nil
            return false
        }
        insertedText = text
        return true
    }

    private func complete(_ text: String, generation id: UUID) async {
        refreshPermissions()
        guard canStart else { return }
        lastTranscript = text
        logger.notice("final_received session=\(id.uuidString, privacy: .public) characters=\(text.count)")
        let inserted = text.isEmpty ? false : await appendRecognizedText(text, generation: id)
        guard generation == id, !Task.isCancelled else { return }
        if text.isEmpty { status = "未识别到语音，请重试。" }
        else if inserted { status = "识别完成，已发送粘贴（\(text.count) 字）" }
        else if !insertedText.isEmpty { status = "部分文字已填入；完整识别结果可从菜单复制。" }
        else { status = "识别完成；输入目标已变化或不支持自动填入，请从菜单复制结果。" }
        cleanup()
    }

    func cancel() {
        guard busy else { return }
        logger.notice("recording_cancel session=\(self.generation.uuidString, privacy: .public)")
        generation = UUID()
        operation?.cancel()
        cleanup()
        status = "语音输入已取消"
    }

    private func fail(_ error: Error) {
        let failure = error as NSError
        logger.error("voice_failed session=\(self.generation.uuidString, privacy: .public) domain=\(failure.domain, privacy: .public) code=\(failure.code)")
        status = error.localizedDescription
        cleanup()
    }

    private func cleanup() {
        if phase == .recording {
            let played = stopSound?.play() ?? false
            logger.notice("stop_cue reason=cleanup played=\(played)")
        }
        recordingLimit?.cancel()
        recordingLimit = nil
        streamingRecorder?.stop()
        streamingRecorder = nil
        recorder?.delegate = nil
        recorder?.stop()
        recorder = nil
        if let recordingURL { try? FileManager.default.removeItem(at: recordingURL) }
        recordingURL = nil
        configuration = nil
        insertion?.stop()
        insertion = nil
        operation = nil
        phase = .idle
        logger.notice("recording_idle session=\(self.generation.uuidString, privacy: .public)")
    }

    func copyLastTranscript() {
        guard !lastTranscript.isEmpty else { return }
        let text = lastTranscript
        cancel()
        let id = generation
        Task { [weak self] in
            let copied = await PasteboardDelivery.shared.copy(text)
            guard self?.generation == id else { return }
            self?.status = copied ? "识别结果已复制" : "复制失败，请重试。"
        }
    }

    func shutdown() {
        cancel()
        hotKey.stop()
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
        sleepObserver = nil
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.recorder === recorder, self.phase == .recording else { return }
            if flag { self.finishRecording() }
            else { self.fail(VoiceError("录音中断，请检查麦克风后重试。")) }
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor [weak self] in
            guard let self, self.recorder === recorder else { return }
            self.fail(error ?? VoiceError("录音编码失败。"))
        }
    }
}
