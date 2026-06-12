# W1dget Specification

## Thesis

W1dget lets AI agents create useful local desktop widgets from natural-language requests.

The product should feel intuitive: the user asks an agent for a widget, W1dget handles preview, trust, publishing, persistence, and lifecycle.

## Non-Goals

- Do not build on WidgetKit for v1.
- Do not require users to hand-author JSON.
- Do not expose arbitrary native power to widget JavaScript.
- Do not make every publish require manual review.
- Do not treat Claude Code, Codex, and Cursor as one identical integration surface.

## Core Surfaces

### 1. W1dget App

Native macOS workbench.

Required v1 features:

- agent connection assistant
- installed widget gallery
- live preview before publish
- direct-publish trust settings
- permission review
- activity log
- widget position and size controls
- enable, hide, reload, delete
- troubleshooting and connection test

### 2. Desktop Runtime

Always-available local runtime.

Required v1 features:

- render approved widgets in borderless desktop panels
- persist position, size, screen, and visibility
- restore after login
- restore after app relaunch
- handle sleep and wake
- handle monitor disconnects by moving widgets back on-screen
- keep widgets running when the workbench window is closed
- quit behavior that distinguishes "close window" from "stop runtime"

Mac implementation direction:

- use a login item/background helper via Apple's current ServiceManagement path
- keep the workbench as the visible app
- keep the runtime helper responsible for panels and MCP availability

### 3. W1dget MCP Server

Agent-facing local API.

Default transport:

- local Streamable HTTP MCP at `127.0.0.1`

Fallback:

- stdio wrapper for agents or environments that prefer child-process MCP servers

Required tools:

- `w1dget_ping`
- `w1dget_get_capabilities`
- `w1dget_list_widgets`
- `w1dget_create_widget`
- `w1dget_preview_widget`
- `w1dget_publish_widget`
- `w1dget_update_widget`
- `w1dget_request_permission`
- `w1dget_delete_widget`

The server must expose clear instructions so agents can use the tools without a separate skill or rules file.

## Agent Setup

The app should provide a "Connect your agent" flow.

Supported first-party setup adapters:

- Claude Code
- Codex
- Cursor
- Manual MCP

Each adapter should:

- detect whether the tool is installed
- show the exact config change or command
- make a backup before editing config
- test the MCP connection
- offer a first demo widget prompt

Instruction packs are optional polish, not the core integration:

- Codex: optional skill/plugin later
- Claude Code: optional plugin/skill later
- Cursor: optional `.cursor/rules/*.mdc` or `AGENTS.md` snippet

The MCP server remains the durable integration contract.

## Trust And Direct Publish

W1dget should support direct publishing.

Publishing lanes:

1. **Draft only** - agent creates widgets, user publishes manually.
2. **Direct publish safe widgets** - agent can publish widgets with no new permissions.
3. **Direct publish within approved permissions** - agent can publish and update widgets using already-approved data sources.
4. **Ask before new powers** - W1dget interrupts only for new capabilities.

New capabilities include:

- location
- new network domain
- new connector
- file or folder access
- shell execution
- background refresh above policy limits
- outside-world action, such as controlling lights

Approval prompt shape:

```text
Claude wants to publish "House Lights".

It can read Home Assistant light states.
It cannot control devices.

[Publish once] [Always allow read-only updates] [Preview first] [Deny]
```

## Widget Runtime Model

Widgets are local web bundles rendered by W1dget.

Bundle direction:

```text
example.w1dget/
  manifest.json
  index.html
  style.css
  widget.js
  assets/
```

The manifest describes:

- id
- name
- size
- requested permissions
- requested data sources
- refresh policy
- whether direct publish is allowed

JavaScript runs inside WebKit with a restricted bridge:

- no shell access
- no Node runtime
- no arbitrary local file access
- no raw connector credentials
- only permission-gated `window.w1dget` APIs

## Data And Connectors

Widgets should not talk directly to privileged systems by default.

Preferred flow:

```text
connector -> W1dget snapshot store -> widget bridge -> rendered widget
```

Connector examples:

- Home Assistant
- local HTTP APIs
- MCP servers
- files selected by the user
- Reminders
- Calendar
- maps/search
- weather
- GitHub

Snapshots reduce secret exposure and make widgets durable while offline.

## Lifecycle

### Closing the Workbench Window

Widgets keep running. The runtime helper remains active.

### Quitting W1dget

Ask whether to:

- close the workbench only
- stop widgets and runtime

### Sleep And Wake

Runtime pauses with the Mac session and refreshes stale snapshots on wake.

### Restart And Login

Login item starts the runtime helper and restores enabled widgets.

### Display Changes

Widgets assigned to missing displays are moved to the nearest visible screen.

### Crashes

Runtime should persist enough state to restore on next launch. Crash loops should disable the offending widget and show a recovery notice.

## Distribution

Mac v1 should ship outside the Mac App Store first:

- signed and notarized `.dmg`
- GitHub Releases
- Homebrew Cask
- source build

The Mac App Store can be reconsidered after the security and background-runtime model is proven.

## Cross-Platform Direction

Mac is the primary target.

Windows:

- WebView2 runtime
- frameless transparent windows
- Startup Apps integration
- signed installer or MSIX

Linux:

- WebKitGTK, Tauri, or Electron runtime
- XDG autostart or systemd user service
- compositor-specific testing required
- Wayland support is a risk

Cross-platform code should share:

- manifest schema
- MCP tool contract
- permission vocabulary
- connector snapshot format
- agent setup copy where possible

Platform code should own:

- windows/panels
- background startup
- signing/installer
- OS permissions

## Pitfalls

- Arbitrary JS is the value prop and the biggest security risk.
- Manual approval for every update kills the product magic.
- Invisible direct publish is unsafe.
- MCP setup friction can sink onboarding.
- Display and sleep behavior will make the app feel broken if ignored.
- Linux desktop behavior will vary by compositor.
- A technical workbench UI will undersell the product.

## V1 Acceptance Criteria

- A user can install W1dget and connect at least one agent with minimal manual steps.
- An agent can create and directly publish a visual-only widget.
- A user can approve a read-only connector and allow future direct updates.
- Widgets persist through workbench close, app relaunch, sleep/wake, and login.
- Permission prompts are understandable to non-developers.
- The MCP server is documented and testable.
