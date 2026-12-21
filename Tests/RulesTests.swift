import Foundation

@main
enum RulesTests {
    static func main() throws {
        var config = Configuration(defaultSourceID: "abc", rules: [
            AppRule(bundleID: "chat", name: "聊天", sourceID: "pinyin"),
            AppRule(bundleID: "terminal", name: "终端", sourceID: ""),
            AppRule(bundleID: "manual", name: "手动", sourceID: Configuration.keepCurrent)
        ])
        assert(config.target(for: "chat", currentSourceID: "abc") == "pinyin")
        assert(config.target(for: "terminal", currentSourceID: "pinyin") == "abc")
        assert(config.target(for: "unconfigured", currentSourceID: "pinyin") == "abc")
        assert(config.target(for: "manual", currentSourceID: "pinyin") == nil)
        assert(config.target(for: "chat", currentSourceID: "pinyin") == nil)
        config.enabled = false
        assert(config.target(for: "chat", currentSourceID: "abc") == nil)
        config.enabled = true
        config.defaultSourceID = ""
        assert(config.target(for: "terminal", currentSourceID: "pinyin") == nil)
        assert(config.target(for: "unconfigured", currentSourceID: "pinyin") == nil)
        assert(config.target(for: "chat", currentSourceID: "abc") == "pinyin")
        let restored = try JSONDecoder().decode(Configuration.self, from: JSONEncoder().encode(config))
        assert(restored == config)
        print("PASS: override, global fallback, keep-current, same-source skip, pause, empty default, persistence")
    }
}
