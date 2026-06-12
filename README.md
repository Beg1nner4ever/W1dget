# W1dget

W1dget is a local desktop widget runtime for AI agents.

The goal is simple: ask your coding agent for a useful desktop widget, approve the right level of trust, and have the widget appear on your Mac without hand-editing configs or learning a widget framework.

Examples:

- "Create a widget that shows whether my house lights are on."
- "Show the closest Burger Kings with a small map."
- "Make a launch countdown widget from this project plan."
- "Show open PRs that need my review."

W1dget is not using Apple's WidgetKit. It focuses on a richer desktop surface where widgets can be designed with web technology and rendered locally in controlled desktop panels.

## Product Shape

W1dget has three parts:

1. **W1dget app** - the native Mac workbench for onboarding, trust, previews, settings, and widget management.
2. **W1dget runtime** - the always-available local service that restores widgets after login, sleep, restart, display changes, or app relaunch.
3. **W1dget MCP server** - the agent-facing API that lets Claude Code, Codex, Cursor, and other MCP clients create, update, preview, and publish widgets.

The first platform target is macOS. Windows and Linux are planned as secondary targets with platform-specific runtimes.

## Agent Experience

The setup experience should feel like this:

1. Install W1dget.
2. Open "Connect your agent."
3. Pick Claude Code, Codex, Cursor, or Manual MCP.
4. W1dget configures the local MCP server or gives one copyable command.
5. W1dget tests the connection.
6. Ask your agent to create a widget.
7. The widget appears, subject to your trust settings.

No JSON, ports, or MCP details should be required for the default journey.

## Trust Model

W1dget is delegated publishing software, not manual approval software.

Users can allow agents to directly publish safe widgets while still requiring approval for new powers:

- visual-only widgets
- already-approved read-only data sources
- new network domains
- location access
- files and folders
- private connectors
- outside-world actions, such as turning off lights

New capabilities break the direct-publish lane and ask the user for consent.

## Repository Status

This repository is at the product-runtime vertical slice stage.

The original technical spike is archived in `Old Poc/`. Current development happens from the root package.

Implemented locally:

- productized `.w1dget` bundle store
- persisted widget runtime state
- WebKit desktop panels
- direct-publish trust logic
- local MCP HTTP server
- Claude Code, Codex, and Cursor setup actions
- launch-at-login foundation
- local package/sign/notary script

## Quick Links

- [Specification](SPEC.md)
- [Quickstart](QUICKSTART.md)
