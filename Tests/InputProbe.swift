import Foundation

@main
enum InputProbe {
    @MainActor static func main() {
        let arguments = CommandLine.arguments
        if arguments.count == 2, arguments[1] == "list" {
            for source in InputSources.available() { print("\(source.id)\t\(source.name)") }
        } else if arguments.count == 3, arguments[1] == "select" {
            guard let source = InputSources.available().first(where: { $0.id == arguments[2] }) else {
                fatalError("Input source unavailable")
            }
            print("status=\(InputSources.select(source))")
            print("current=\(InputSources.current().id)")
        } else {
            print(InputSources.current().id)
        }
    }
}
