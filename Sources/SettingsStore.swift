import AppKit
import Combine

@MainActor
final class SettingsStore: ObservableObject {
    static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Input Defaults/config.json")
    }

    private let fileURL: URL

    @Published var configuration: Configuration {
        didSet { save() }
    }
    @Published var sources = InputSources.available()
    @Published var error: String?
    @Published var lastSwitch = "等待切换应用"

    init(fileURL: URL? = nil) throws {
        let fileURL = fileURL ?? Self.file
        self.fileURL = fileURL
        if FileManager.default.fileExists(atPath: fileURL.path) {
            configuration = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: fileURL))
        } else {
            configuration = Configuration()
        }
    }

    private func save() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(configuration)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            error = nil
        } catch {
            self.error = "保存失败：\(error.localizedDescription)"
        }
    }

    func addApplication(_ url: URL) {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else {
            error = "所选应用没有 Bundle ID"
            return
        }
        guard !configuration.rules.contains(where: { $0.bundleID == id }) else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        configuration.rules.append(AppRule(bundleID: id, name: name, sourceID: ""))
        configuration.rules.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func chooseApplications() {
        let panel = NSOpenPanel()
        panel.title = "选择要配置默认输入法的应用"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            panel.urls.forEach(addApplication)
        }
    }
}
