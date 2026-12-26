import Foundation

struct AppRule: Codable, Equatable, Identifiable {
    var bundleID: String
    var name: String
    var sourceID: String
    var id: String { bundleID }
}

struct Configuration: Codable, Equatable {
    static let keepCurrent = "keep-current"
    var enabled = true
    var defaultSourceID = ""
    var rules: [AppRule] = []
    var voice: VoiceSettings?

    func target(for bundleID: String, currentSourceID: String) -> String? {
        guard enabled else { return nil }
        let override = rules.first { $0.bundleID == bundleID }?.sourceID ?? ""
        let selected = override.isEmpty ? defaultSourceID : override
        guard !selected.isEmpty, selected != Self.keepCurrent, selected != currentSourceID else { return nil }
        return selected
    }
}
