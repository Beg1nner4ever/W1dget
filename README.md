<p align="center"><img src="docs/icon.png" width="128" alt="W1dget icon"></p>

# W1dget

Say what you want to see. Get a widget for your desktop.

W1dget is a free, open source Mac app. Type "the weather in Paris with a chart of the next hours"
and it makes a real macOS widget, which you add to your desktop next to Apple's own.
Or start with one of the ready-made widgets in the gallery.

<p align="center"><img src="docs/gallery.png" alt="The W1dget gallery"></p>

The work is done by an AI agent you already have: Claude Code or Codex right inside the app, or
any app that speaks MCP. You can close W1dget; your widgets keep updating.

## Install

Download [W1dget.dmg](https://github.com/Beg1nner4ever/W1dget/releases/latest/download/W1dget.dmg),
drag W1dget into Applications and open it once. It needs macOS 14 or later and runs on Apple
silicon and Intel. The app tells you when there is an update and installs it.

The first launch adds a background item named W1dget, which macOS tells you about. You can turn
it off in W1dget's settings or in System Settings > Login Items.

## Make a widget

- **In the app.** With [Claude Code](https://claude.com/claude-code) or
  [Codex](https://openai.com/codex) installed and signed in, type a request and press Create. It
  runs on your own account, with W1dget's tools only, and works on that one widget.
- **From the app you already talk to.** W1dget finds the AI apps on your Mac and connects them with
  one click, under Settings > AI apps. Then ask there: "make me a widget with...". It knows Claude,
  Claude Code, Codex, Cursor, VS Code, Gemini CLI, Grok Build, OpenCode, GitHub Copilot CLI,
  Windsurf, Zed, Antigravity, Kiro, LM Studio and Goose. Any other app that speaks MCP can use the
  address W1dget gives you.
- **From the gallery.** No agent needed. Most have options, such as your city.

To put a widget on the desktop, right-click the desktop, choose Edit Widgets, find W1dget and drag
in a size. The app shows the steps for each widget.

Ask for a change any time ("bigger numbers, and make it blue"). W1dget keeps
the latest 60 versions of each widget, so you can go back.

## Developer mode

W1dget keeps code out of sight. Turn on Settings > General > Developer mode to see and edit each
widget's JSON, its data sources and errors. To connect an app by hand:

```sh
claude mcp add --scope user --transport http w1dget http://127.0.0.1:47631/mcp
codex mcp add w1dget --url http://127.0.0.1:47631/mcp
/Applications/W1dget.app/Contents/Helpers/w1dget-mcp mcp    # for clients that need stdio
```

## What a widget can do

- Show data from a web API, a shell command, or a small JavaScript that shapes either
- Use text, images, charts, gauges, shapes, timers and buttons, from small to extra large
- Follow light and dark mode, or always stay in one of them
- Refresh on a schedule, or run live every few seconds while the display is on
- Have options you change in a form, and several sets of them, such as one per city

The files in [Gallery](Gallery) are complete examples.

## Safety

- The server listens on 127.0.0.1 only and refuses requests that come from web pages.
- A shell command runs only after you have seen that exact text in the app and allowed it. If the
  command changes, you are asked again. Settings > Permissions lists what is allowed and lets you
  take it back.
- A widget someone sends you does nothing until you add it. The app first tells you which websites
  it names and whether it wants to run commands or use your keys.
- A widget's scripts can't use W1dget's own tools or read what other widgets have stored.
- Stopping a request takes back what it had saved, unless you changed the widget meanwhile.
- Connecting an app changes only W1dget's own entry in that app's settings file and keeps the rest,
  comments included. A file W1dget can't read safely is left alone. Disconnecting removes the entry.
- API keys are stored in the macOS Keychain. Agents see their names, never their values, and the
  widget process never receives them.

An allowed command runs as you: it can read or change your files and go online. A widget's script
can contact any website. Allow and add only what you trust.

## How it works

The app and the service are one program. launchd runs the service at login and restarts it if it
stops. The service answers agents, fetches data and runs allowed commands. The widget extension
is sandboxed and reads the results from a shared folder. Pictures, for agents and for the app's own
overviews, are drawn in a short-lived helper: a bad layout can't take the service down, and the
memory it takes is given back. Idle, the service uses about 4 MB. Closing the window quits the app.

## Build it yourself

You need a recent Xcode and XcodeGen (`brew install xcodegen`).

```sh
git clone https://github.com/Beg1nner4ever/W1dget.git
cd W1dget
cp Config/Local.xcconfig.example Config/Local.xcconfig   # then set your team and prefix
./scripts/install.sh
```

Copies you build yourself don't update on their own.

## Credits

W1dget is built on the engine of [WidgetForge](https://github.com/PycKamil/WidgetForge) by Kamil
Pyć (MIT). Its spec format, renderer and MCP tools come from there. W1dget adds the background
service, making widgets inside the app, a scheduler that sleeps until something is due, an original
gallery and a new app.

Updates use [Sparkle](https://sparkle-project.org) (MIT). The logos of other apps come from
[Lobe Icons](https://github.com/lobehub/lobe-icons) (MIT, LobeHub), [Devicon](https://devicon.dev) (MIT,
konpa) and [Simple Icons](https://simpleicons.org) (CC0). They are trademarks of their owners and only
show which app is meant.

## License

[MIT](LICENSE)
