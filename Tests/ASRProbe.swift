import Foundation

// Explicit file input only: this probe never opens a microphone.
@main
enum ASRProbe {
    static func main() async throws {
        guard (3...4).contains(CommandLine.arguments.count) else { fatalError("Usage: asr-probe <voice2text.local.json> <16kHz mono PCM audio> [volcengine|mimo]") }
        var settings = try SpeechSettings.imported(from: URL(fileURLWithPath: CommandLine.arguments[1]))
        if CommandLine.arguments.count == 4 {
            guard let provider = SpeechProvider(rawValue: CommandLine.arguments[3]) else { throw VoiceError("Unknown provider") }
            settings.provider = provider
        }
        let text = try await settings.selected().transcribe(file: URL(fileURLWithPath: CommandLine.arguments[2]))
        print(text)
        guard !text.isEmpty else { throw VoiceError("Empty transcript") }
    }
}
