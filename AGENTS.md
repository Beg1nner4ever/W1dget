# w1dget

Local Mac desktop widgets that AI agents can create and publish. Swift package with three parts: `W1dget` (app), `W1dgetCore` (runtime) and `W1dgetMCP` (local MCP server). `SPEC.md` is the product spec.

- `swift build`, `swift test`, `swift run W1dget`, `swift run w1dget-mcp` (http://127.0.0.1:47631/mcp)
- `bash Scripts/package-macos.sh` builds the app; it signs and notarizes only when the variables in `QUICKSTART.md` are set.

## Rules
- Widgets are WebKit panels, not Apple's WidgetKit.
- A widget that asks for a new power (network domain, location, files, private connector, real-world action) always needs the user's consent. Never widen the direct-publish path.
- The MCP server listens on localhost only.
- Setup must not require the user to touch JSON, ports or MCP details.
- `Old Poc/` is reference only. Do not build on it.
