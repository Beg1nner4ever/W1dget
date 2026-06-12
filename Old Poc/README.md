# W1dget

W1dget is a proof-of-concept macOS desktop widget surface for AI agents.

The app does not use WidgetKit. Instead, it renders local `.w1dget` bundles as small borderless desktop panels backed by `WKWebView`. A coding agent can create a widget by writing HTML, CSS, JavaScript, and a `manifest.json` file into the local widgets folder.

## Why this shape

Apple's official widgets are powerful but constrained: widget views must be compiled into the app. W1dget explores a different product idea:

- Agents design arbitrary local widgets with web technology.
- Users approve and publish those widgets locally.
- Data can come from MCP servers, local services, files, reminders, maps, or other connectors.
- The native app owns windowing, validation, permissions, preview, reload, and trust controls.

## Widget bundle format

A widget is a directory ending in `.w1dget`:

```text
my-widget.w1dget/
  manifest.json
  index.html
  style.css
  widget.js
```

Minimal `manifest.json`:

```json
{
  "id": "lights-status",
  "name": "House Lights",
  "description": "Shows whether house lights are on.",
  "version": "0.1.0",
  "entry": "index.html",
  "enabled": false,
  "size": {
    "width": 320,
    "height": 220
  },
  "permissions": [
    {
      "id": "network.local",
      "reason": "Read light state from a local smart-home server."
    }
  ],
  "dataSources": [
    {
      "id": "lights",
      "kind": "mcp",
      "endpoint": "mcp://home/lights.status",
      "refreshSeconds": 30
    }
  ]
}
```

The `entry` file is loaded from disk with read access scoped to the widget bundle directory.

## Agent integration model

The first integration surface is intentionally simple and open:

1. Agent writes a `.w1dget` bundle to the widgets folder.
2. Agent runs `w1dgetctl enable <id>` or asks the W1dget MCP server to do the same in a later version.
3. User opens W1dget, reviews requested permissions, and publishes the widget.
4. W1dget displays the bundle in a borderless desktop panel.

Future MCP tools can wrap the same contract:

```text
w1dget.list_capabilities
w1dget.create_widget_bundle
w1dget.preview_widget
w1dget.request_permissions
w1dget.publish_widget
w1dget.reload_widget
```

## Status

This is a POC. It currently supports:

- Swift Package based macOS app.
- Local `.w1dget` bundles.
- Borderless WebKit desktop panels.
- Workbench window for listing, publishing, hiding, reloading, and revealing widgets.
- Seed examples for smart-home status and map-like places widgets.
- A small `w1dgetctl` command line helper.

Not implemented yet:

- MCP server.
- Permission enforcement.
- Live connector runtime.
- Signed app bundle.
- Persisting panel positions after drag/resize.
- Full sandbox hardening.
