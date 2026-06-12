import Foundation
import W1dgetCore

@main
struct W1dgetMCP {
    static func main() throws {
        let arguments = Set(CommandLine.arguments.dropFirst())

        if arguments.contains("--help") || arguments.contains("-h") {
            print(
                """
                w1dget-mcp

                Planned local MCP runtime for W1dget.

                Current commands:
                  --help       Show this message
                  --version    Show the package foundation version

                The v1 server will expose local Streamable HTTP MCP tools for creating,
                previewing, publishing, updating, and deleting desktop widgets.
                """
            )
            return
        }

        if arguments.contains("--version") {
            print("0.1.0-foundation")
            return
        }

        let paths = try W1dgetPaths()
        let store = WidgetStore(paths: paths)
        let trustPolicyStore = TrustPolicyStore(rootDirectory: paths.rootDirectory)
        let server = LocalMCPServer(store: store, trustPolicyStore: trustPolicyStore)
        try server.start()

        print("w1dget-mcp listening at http://127.0.0.1:47631/mcp")
        RunLoop.main.run()
    }
}
