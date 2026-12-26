import OSLog

enum VoiceDiagnostics {
#if INPUTFLOW_DEBUG
    static let enabled = true
    static let buildFlavor = "debug"
#else
    static let enabled = false
    static let buildFlavor = "release"
#endif

    static func logger(_ category: String) -> Logger {
#if INPUTFLOW_DEBUG
        return Logger(subsystem: "local.input-defaults", category: category)
#else
        return Logger(.disabled)
#endif
    }
}
