import Carbon
import Foundation

struct InputSource: Identifiable {
    let id: String
    let name: String
    let reference: TISInputSource
}

@MainActor
enum InputSources {
    private static func string(_ source: TISInputSource, _ key: CFString) -> String {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return "" }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }

    private static func flag(_ source: TISInputSource, _ key: CFString) -> Bool {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(pointer).takeUnretainedValue())
    }

    private static func descriptor(_ source: TISInputSource) -> InputSource {
        let sourceID = string(source, kTISPropertyInputSourceID)
        let modeID = string(source, kTISPropertyInputModeID)
        return InputSource(
            id: modeID.isEmpty ? sourceID : sourceID + "::" + modeID,
            name: string(source, kTISPropertyLocalizedName),
            reference: source
        )
    }

    static func available() -> [InputSource] {
        let list = TISCreateInputSourceList(nil, false).takeRetainedValue() as NSArray
        var seen = Set<String>()
        return (list as! [TISInputSource]).compactMap { source in
            guard flag(source, kTISPropertyInputSourceIsEnabled),
                  flag(source, kTISPropertyInputSourceIsSelectCapable),
                  string(source, kTISPropertyInputSourceCategory) == kTISCategoryKeyboardInputSource as String
            else { return nil }
            let entry = descriptor(source)
            return seen.insert(entry.id).inserted ? entry : nil
        }
    }

    static func current() -> InputSource {
        descriptor(TISCopyCurrentKeyboardInputSource().takeRetainedValue())
    }

    static func select(_ source: InputSource) -> OSStatus {
        TISSelectInputSource(source.reference)
    }
}
