<p align="center"><img src="docs/icon.png" width="128" alt="W1dget icon"></p>

# W1dget

Ask your coding agent for a desktop widget and it appears on your Mac.

W1dget is a free, open source macOS app with an MCP server. Claude Code, Codex, Cursor or any
other MCP client describes a widget, and W1dget draws it as a real macOS widget (WidgetKit), so
it sits on the desktop and in Notification Center next to Apple's own.

The MCP server runs as a background service. You can close the app: agents stay connected and
widgets keep updating.

## Install

There is no download yet, so you build it. You need macOS 14 or later, a recent Xcode,
and XcodeGen (`brew install xcodegen`).

```sh
git clone https://github.com/Beg1nner4ever/W1dget.git
cd W1dget
cp Config/Local.xcconfig.example Config/Local.xcconfig   # then set your team and prefix
./scripts/install.sh
```

The first launch adds a background item named W1dget, which macOS tells you about. You can turn
it off in W1dget's settings or in System Settings > Login Items.

## Connect an agent

Click **connect agent** in the app, or run one of these:

```sh
claude mcp add --scope user --transport http w1dget http://127.0.0.1:47631/mcp
codex mcp add w1dget --url http://127.0.0.1:47631/mcp
```

For clients that only start a command (stdio), use:

```sh
/Applications/W1dget.app/Contents/Helpers/w1dget-mcp mcp
```

Then ask for something: "make me a widget with the top Hacker News stories". To place it,
right-click the desktop, choose Edit Widgets, find W1dget and drag in a size.

## What a widget can do

- Show data from a web API, a shell command, or a small JavaScript that shapes either
- Use text, images, charts, gauges, shapes, timers and buttons, from small to extra large
- Follow light and dark mode, or always stay in one of them
- Refresh on a schedule, or run live every few seconds while the display is on
- Have variants, such as one weather widget for several cities

[Examples](Examples) has complete ones.

## Safety

- The server listens on 127.0.0.1 only and refuses requests that come from web pages.
- A shell command runs only after you have read that exact text in the app and allowed it. If an
  agent changes the command, you are asked again.
- API keys are stored in the macOS Keychain. Agents see their names, never their values, and the
  widget process never receives them.

An allowed command runs as you, with your permissions. Allow only what you understand.

## How it works

The app and the service are one program. launchd runs the service at login and restarts it if it
stops. The service answers agents, fetches data and runs allowed commands. The widget extension
is sandboxed and reads the results from a shared folder. Pictures for `preview_widget` are drawn
in a short-lived helper, so a bad layout can't take the service down.

## Credits

W1dget is built on the engine of [WidgetForge](https://github.com/PycKamil/WidgetForge) by Kamil
Pyć (MIT). Its spec format, renderer and MCP tools come from there. W1dget adds the background
service, the per-widget light or dark setting, refresh buttons that also run commands, a scheduler
that sleeps until something is due, and a new app.

The typeface is IBM Plex Mono (SIL Open Font License, see `Fonts/OFL.txt`).

## License

[MIT](LICENSE)
