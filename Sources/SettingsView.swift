import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var voice: VoiceInput

    private func sourceOptions(selected: String) -> some View {
        Group {
            ForEach(store.sources) { source in
                Text(source.name).tag(source.id)
            }
            if !selected.isEmpty, selected != Configuration.keepCurrent,
               !store.sources.contains(where: { $0.id == selected }) {
                Text("输入法未启用：\(selected)").tag(selected)
            }
        }
    }

    var body: some View {
        TabView {
            inputSettings.tabItem { Text("默认输入法") }
            VoiceSettingsView(voice: voice).tabItem { Text("语音输入") }
        }
        .padding(12)
    }

    private var inputSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("InputFlow · 语流").font(.title2.bold())
                    Text("自动切换输入法，用语音输入文字。")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("自动切换", isOn: $store.configuration.enabled)
                    .toggleStyle(.switch)
            }

            HStack {
                Text("全局默认").fontWeight(.medium)
                Spacer()
                Picker("全局默认", selection: $store.configuration.defaultSourceID) {
                    Text("保持当前输入法").tag("")
                    sourceOptions(selected: store.configuration.defaultSourceID)
                }
                .labelsHidden()
                .frame(width: 240)
                .accessibilityIdentifier("global-source")
            }
            Text("应用单独设置优先；手动切换会保留到下一次切回该应用。")
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            HStack {
                Text("应用默认").font(.headline)
                Spacer()
                Button("添加应用…", action: store.chooseApplications)
                    .accessibilityIdentifier("add-application")
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    if store.configuration.rules.isEmpty {
                        Text("点击“添加应用”，为常用应用选择默认输入法。")
                            .foregroundStyle(.secondary).padding(.vertical, 40)
                    }
                    ForEach($store.configuration.rules) { $rule in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.name).lineLimit(1)
                                Text(rule.bundleID).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Picker(rule.name, selection: $rule.sourceID) {
                                Text("跟随全局默认").tag("")
                                Text("保持当前输入法").tag(Configuration.keepCurrent)
                                sourceOptions(selected: rule.sourceID)
                            }
                            .labelsHidden().frame(width: 210)
                            .accessibilityIdentifier("source-\(rule.bundleID)")
                            Button {
                                store.configuration.rules.removeAll { $0.bundleID == rule.bundleID }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("移除 \(rule.name) 的单独设置")
                            .accessibilityLabel("移除 \(rule.name)")
                        }
                        .padding(.vertical, 10)
                        Divider()
                    }
                }
            }
            .frame(minHeight: 220)
            Divider()
            HStack {
                Text(store.configuration.enabled ? store.lastSwitch : "已暂停自动切换")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Text("修改自动保存").font(.caption).foregroundStyle(.secondary)
            }
            if let error = store.error {
                Text(error).foregroundStyle(.red).font(.callout).textSelection(.enabled)
            }
        }
        .padding(24)
        .frame(minWidth: 600, minHeight: 480)
        .onAppear { store.sources = InputSources.available(); voice.refreshPermissions() }
    }
}
