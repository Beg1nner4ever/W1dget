import Foundation
import W1dgetCore

@main
struct W1dgetCLI {
    static func main() throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let paths = try W1dgetPaths()
        let store = WidgetStore(paths: paths)

        guard let command = arguments.first else {
            printHelp(paths: paths)
            return
        }

        switch command {
        case "list":
            let records = try store.loadWidgets()
            if records.isEmpty {
                print("No widgets found in \(paths.widgetsDirectory.path)")
                return
            }
            for record in records {
                let state = record.manifest.enabled ? "enabled" : "disabled"
                print("\(record.manifest.id)\t\(state)\t\(record.manifest.name)")
            }

        case "new":
            guard arguments.count >= 3 else {
                throw CLIError.usage("Usage: w1dgetctl new <id> <name>")
            }
            let id = arguments[1]
            let name = arguments.dropFirst(2).joined(separator: " ")
            let record = try store.createWidget(id: id, name: name)
            print("Created \(record.bundleURL.path)")

        case "enable":
            guard arguments.count == 2 else {
                throw CLIError.usage("Usage: w1dgetctl enable <id>")
            }
            let record = try store.setEnabled(true, id: arguments[1])
            print("Enabled \(record.manifest.id)")

        case "disable":
            guard arguments.count == 2 else {
                throw CLIError.usage("Usage: w1dgetctl disable <id>")
            }
            let record = try store.setEnabled(false, id: arguments[1])
            print("Disabled \(record.manifest.id)")

        case "path":
            print(paths.widgetsDirectory.path)

        default:
            throw CLIError.usage("Unknown command: \(command)")
        }
    }

    private static func printHelp(paths: W1dgetPaths) {
        print(
            """
            W1dget local widget control

            Commands:
              w1dgetctl list
              w1dgetctl new <id> <name>
              w1dgetctl enable <id>
              w1dgetctl disable <id>
              w1dgetctl path

            Widget bundles live at:
              \(paths.widgetsDirectory.path)
            """
        )
    }
}

enum CLIError: Error, LocalizedError {
    case usage(String)

    var errorDescription: String? {
        switch self {
        case .usage(let message):
            message
        }
    }
}
