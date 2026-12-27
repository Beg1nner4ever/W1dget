# W1dget

Native macOS widgets made by AI agents over MCP. Public repo: no personal data, keys, team IDs or
real widget content in the code, examples or screenshots.

## Commands

| What | Command |
| --- | --- |
| Engine tests | `cd W1dgetKit && swift test` |
| Build and install the app | `./scripts/install.sh` (needs `Config/Local.xcconfig`) |
| Build a release | `./scripts/release.sh`, then the steps under Releasing |
| Restart the service | `launchctl kickstart -k gui/$(id -u)/com.beg1nner.w1dget.service` |
| Service log | `log stream --predicate 'subsystem == "W1dget"'` |
| Check a look | `open -g -a W1dget --args -look dark` (quit the app first) |
| Redraw the icon | `swift scripts/icon.swift` |

`W1dget.xcodeproj` is generated from `project.yml`. Edit that file, never the project.

## Layout

- `W1dgetKit/`: spec, data, rendering, MCP server, service engine, and the `w1dget` CLI
- `App/`: the app; `main.swift` runs the service instead when started with `--service`
- `WidgetExtension/`: the sandboxed WidgetKit extension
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
- `AppModel.init` runs inside SwiftUI's first update. Start nothing there, and never wait for a
  process on the main thread: that ran Sparkle's prompt mid-update and crashed 0.1.0 on its
  second launch. Use `start()`.
- `.clipped()` hides overflow but still lets it take clicks. Add `.allowsHitTesting(false)` to
  decorative `scaledToFill` images. Screenshots and accessibility presses do not reveal this.
- An empty `NSToolbar` swallows clicks in the title bar. Use real toolbar items.
- `W1DGET_PARAM_*` is the variable name for parameters; `WF_PARAM_*` stays for imported widgets.

## Releasing

1. Raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml` and merge.
2. Run `./scripts/release.sh` on that commit. It needs the update key in the login Keychain and a
   way to notarize; the script's header explains both.
3. Install the disk image and run `./scripts/check-launch.sh`. Updates only ask on the second
   launch, so one good launch proves little.
4. `gh release create v<version> build/release/W1dget.dmg build/release/appcast.xml`. Keep both
   file names: the website and installed apps use the `releases/latest/download/` links.

## Design

Follow the beg1nner look: IBM Plex Mono, yellow `#D4FF00` for fills only (it is unreadable as
text on paper), `[ bracket ]` buttons, `// kicker` labels, no looping animations. Everything is in
`App/Theme.swift`.

## License

The engine comes from WidgetForge (MIT, Kamil Pyć). Keep the copyright line in `LICENSE` and the
credit in the README.
