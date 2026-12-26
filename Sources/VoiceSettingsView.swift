import SwiftUI

struct VoiceSettingsView: View {
    @ObservedObject var voice: VoiceInput

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("语音输入").font(.title2.bold())
                Spacer()
                Toggle("启用语音输入", isOn: Binding(get: { voice.settings.enabled }, set: {
                    var next = voice.settings
                    next.enabled = $0
                    voice.updateSettings(next)
                }))
                .toggleStyle(.switch)
                .disabled(!voice.canEnable || voice.busy)
                .accessibilityIdentifier("voice-enabled")
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(voice.permissions.microphone ? "麦克风已授权" : "麦克风未授权",
                          systemImage: voice.permissions.microphone ? "checkmark.circle.fill" : "exclamationmark.circle")
                    Label(voice.permissions.accessibility ? "辅助功能已授权" : "辅助功能未授权",
                          systemImage: voice.permissions.accessibility ? "checkmark.circle.fill" : "exclamationmark.circle")
                    Spacer()
                    if !voice.permissions.ready {
                        Button(voice.requestingPermissions ? "正在请求…" : "授权权限…", action: voice.requestPermissions)
                            .disabled(voice.requestingPermissions || voice.busy)
                    }
                }
                Text("先授予两项权限并保存识别配置，才可启用。录音开始和结束均有轻提示音。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                Picker("识别服务", selection: $voice.serviceDraft.provider) {
                    ForEach(SpeechProvider.allCases) { Text($0.name).tag($0) }
                }
                .accessibilityIdentifier("voice-provider")
                if voice.serviceDraft.provider == .volcengine {
                    LabeledContent("App ID") { TextField("火山语音应用ID", text: $voice.serviceDraft.volcengine.appID) }
                    LabeledContent("Access Token") { SecureField("填写自己的Access Token", text: $voice.serviceDraft.volcengine.accessToken) }
                    LabeledContent("Resource ID") { TextField("语音资源ID", text: $voice.serviceDraft.volcengine.resourceID) }
                    Text("边录边识别，稳定文字分段填入；停止时补齐尾句。凭证与方舟 Ark API Key 不通用。")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    LabeledContent("API Key") { SecureField("填写自己的小米MiMo API Key", text: $voice.serviceDraft.mimo.apiKey) }
                    LabeledContent("模型") { TextField("模型名称", text: $voice.serviceDraft.mimo.model) }
                    Text("默认模型 mimo-v2.5-asr；停止录音后上传识别。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("保存识别配置", action: voice.saveServices)
                    Button("导入已有配置…", action: voice.importServices)
                    Spacer()
                    Text(voice.configurationReady ? "当前生效：\(voice.activeProviderName)" : "尚未配置")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("凭证只保存到本机，不包含在源码和安装包中。修改服务商或凭证后，点击保存生效。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .textFieldStyle(.roundedBorder)
            .disabled(voice.busy)
            Divider()
            HStack {
                Text("按一次录音，再按一次停止")
                Spacer()
                ShortcutRecorder(shortcut: voice.settings.shortcut) { shortcut in
                    var next = voice.settings
                    next.shortcut = shortcut
                    voice.updateSettings(next)
                }
                .frame(width: 170, height: 28)
                .disabled(voice.busy)
            }
            Text("文字粘贴到原输入框，不自动发送。转写期间再按快捷键可取消，已填入的文字保留。")
                .font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            HStack {
                Text(voice.status).font(.callout).textSelection(.enabled)
                Spacer()
                if voice.busy { Button("取消", action: voice.cancel) }
                else if !voice.lastTranscript.isEmpty { Button("复制结果", action: voice.copyLastTranscript) }
            }
        }
        .padding(24)
        .frame(minWidth: 600, minHeight: 520)
        .task {
            // System Settings may commit permission changes after the app-activation event.
            // This task is cancelled when the settings page disappears.
            while !Task.isCancelled {
                voice.refreshPermissions()
                do { try await Task.sleep(nanoseconds: 1_000_000_000) }
                catch { return }
            }
        }
    }
}
