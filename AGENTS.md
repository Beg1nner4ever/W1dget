# W1dget

Native macOS widgets made by AI agents over MCP. Public repo: no personal data, keys, team IDs or
real widget content in the code, gallery or screenshots.

## Commands

| What | Command |
| --- | --- |
| Engine tests | `cd W1dgetKit && swift test` |
| Build and install the app | `./scripts/install.sh` (needs `Config/Local.xcconfig`) |
| Build a release | `./scripts/release.sh`, then the steps under Releasing |
| Restart the service | `launchctl kickstart -k gui/$(id -u)/com.beg1nner.w1dget.service` |
| Service log | `log stream --predicate 'subsystem == "W1dget"'` |
| Check a look | `open -g -a W1dget --args -appLook dark` (quit the app first) |
| Redraw the icon | `swift scripts/icon.swift` |

`W1dget.xcodeproj` is generated from `project.yml`. Edit that file, never the project.

## Layout

- `W1dgetKit/`: spec, data, rendering, MCP server, service engine, and the `w1dget` CLI
- `App/`: the app; `main.swift` runs the service instead when started with `--service`
- `WidgetExtension/`: the sandboxed WidgetKit extension
- `Gallery/`: ready-made widgets, bundled as they are, listed in `catalog.json`
- `Service/w1dget.service.plist`: the launchd job that `SMAppService` registers

App, service and extension talk only through files in the App Group folder.

## Traps

- Never lay out SwiftUI or touch AppKit in the service. macOS then registers it as the running
  app, and opening W1dget fails with error -600. Draw through `Drawing.helper`.
- SwiftPM marks executables as built for macOS 14, and macOS gives those older system colors.
  Judge pictures from the Xcode build, or restamp the binary as `DrawingTests` does.
- The extension must not see secrets. Anything using `{{secret:...}}` or a command is fetched by
  the service.
- Never approve a command on the user's behalf, in code or while testing. Approval is for the
  exact text.
- Do not log command text or output.
- Every request a widget makes carries `WidgetRequest.header`, which our own server refuses. Keep it
  on any new way for widgets to go online, or a shared widget could act as an agent.
- `AppModel.init` runs inside SwiftUI's first update. Start nothing there, and never wait for a
  process on the main thread: that ran Sparkle's prompt mid-update and crashed 0.1.0 on its
  second launch. Use `start()`.
- `.clipped()` hides overflow but still lets it take clicks. Add `.allowsHitTesting(false)` to
  decorative `scaledToFill` images. Screenshots and accessibility presses do not reveal this.
- An update moves the old app aside while its service still runs. `proc_pidpath` then gives the new
  place, so the service looks dead and `kickstart` without `-k` does nothing: see `isLeftBehind`.
- After an update macOS keeps the old widget extension running and refuses what it draws ("Bundle version
  did not match"), so the desktop goes blank. The service stops it at launch (`replaceOldExtension`).
  To test an update, install over a copy whose extension is running, then check chronod's log.
- An app can't set the Edit panel's choice. A place without one shows `desktopChoice` (`Desktop.swift`),
  one per kind and size, which Put on desktop changes. An Edit panel choice always wins.
- An empty `NSToolbar` swallows clicks in the title bar. Use real toolbar items.
- The app's overviews show pictures from the helper (`w1dget-mcp pictures`). Drawing a widget or
  running its script in the app costs tens of MB it never gives back; only the detail view does.
- Text with a fixed size on a page can give the window a minimum height, which cuts off its top.
  `RootView` sets the page's minimum to 0; keep that.
- Off-screen captures (`cacheDisplay`) can't draw glass, so the toolbar can look blank in them.
- `W1dgetKit` is a framework in `project.yml` and a package for `swift test`. New engine files are
  picked up by both.
- Builds go to `*.noindex` folders, or Spotlight and macOS find a second W1dget. Unregister any copy
  you run elsewhere with `lsregister -u`.
- `W1DGET_PARAM_*` is the variable name for parameters; `WF_PARAM_*` stays for imported widgets.
- Widget sizes in `WidgetFamilyKind` are macOS's own (chronod's timeline file names hold them). Layouts are
  designed in `designArea` and always drawn through `FittedContent`, on the desktop and in the app: never
  pad or size one elsewhere.
- With another app in front, macOS draws desktop widgets in one color. `isFlattened` makes fills behind
  text faint. To see it, capture the widget's window (Notification Center) with `screencapture -l`.

## Releasing

1. Raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml` and merge.
2. Run `./scripts/release.sh` on that commit. It needs the update key in the login Keychain and a
   way to notarize; the script's header explains both.
3. Install the disk image and run `./scripts/check-launch.sh`. Updates only ask on the second
   launch, so one good launch proves little.
4. `gh release create v<version> build/release.noindex/out/W1dget.dmg build/release.noindex/out/appcast.xml`. Keep both
   file names: the website and installed apps use the `releases/latest/download/` links.

## Design

W1dget has its own look, unrelated to beg1nner's. Colors and type are in `App/Theme.swift`.

- The widgets are the content: real size, no cards around them, a name below. A healthy widget
  shows nothing else; labels are for things that need the user.
- Only the composer is loud (spruce). Butter and pink belong to Pocket, the character in the
  icon. System type, sentence case, no monospaced text outside code.
- Write for someone who has never seen code. Commands, JSON, addresses, ports and source names
  appear only in developer mode. The one exception is the text of a command waiting for
  permission: it is one click away for everyone, and Allow works only once its end was on screen.
- `Gallery/` widgets are original. Each needs a strong idea of its own, both looks, plain words,
  `parameters` for personal things (numbers with `min` and `max`), a `label` on buttons without text,
  and no key. A source throws when it can't load, so the last good data stays. Commands need a `purpose` and a `sample` in
  `catalog.json`.

## Making widgets in the app

`WidgetMaker` runs the user's own `claude` or `codex` without a window. `LocalAgent` holds the
arguments. They must keep the agent to W1dget's tools: no shell, files, browser or other
connectors. After changing them, ask the agent to list every tool it has. `ToolScope` in the address
keeps each run to its one widget; the server enforces it. What a run saved is in its
`JobRecord`, written by the service under a lock; stopping, undoing and the job row rely on that and
never on what the agent prints.

A run can't see the user's other apps. When a request needs one, the agent must save nothing and end with
`CAN'T REACH: names` (`LocalAgent.needsMarker`); anything it saved anyway is put back. The app then offers the
same request to the user's own agent in Terminal, with their connections and permissions. Never give the
unattended run those connections instead. After changing the prompt, check with both agents that a private
source stops, and that weather and battery requests still make a widget. Requests that failed are kept in the
app's settings until dismissed; never write their text to the log.

## Connecting apps

`AgentApp.all` lists the apps W1dget finds and connects. It edits each app's settings file in place:
never re-encode the file, never run the app or a login shell, and refuse what it can't
parse. A new app needs its documented user-wide file, the tests in `AgentTests` and a logo in
`Assets.xcassets/Logos` named after its id (a flat SVG: CoreSVG draws gradients and filters as nothing).

Apps connect by themselves (`Connections.connectFound`), but only when they are really installed and
have no W1dget entry. An entry that is changed or switched off, and an app the user disconnected
(`keptOutApps`), wait for a click. In a debug build, `-debugHome <folder>` stands in for the home
folder, so a test never edits your own settings.

Only Claude Code and Codex make widgets inside the app. Gemini, Grok, OpenCode and Copilot were tried
with a mock model and could still reach other servers or the user's own instructions. Don't add a
maker without that proof.

## License

The engine comes from WidgetForge (MIT, Kamil Pyć). Keep the copyright line in `LICENSE` and the
credit in the README.
