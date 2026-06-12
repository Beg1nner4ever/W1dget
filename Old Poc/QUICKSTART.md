# Quickstart

## Requirements

- macOS with Xcode command line tools
- Swift 6.2 or newer

## Run the app

```sh
swift run W1dget
```

The app seeds example widgets into:

```text
~/Library/Application Support/W1dget/widgets
```

Open a widget in the workbench and click `Publish`.

## Use the CLI

List widgets:

```sh
swift run w1dgetctl list
```

Create a new widget:

```sh
swift run w1dgetctl new daily-focus "Daily Focus"
```

Find the widget folder:

```sh
swift run w1dgetctl path
```

Enable a widget:

```sh
swift run w1dgetctl enable daily-focus
```

Then run or reload the W1dget app.

## Create a widget manually

Create:

```text
~/Library/Application Support/W1dget/widgets/my-widget.w1dget
```

Add:

```text
manifest.json
index.html
style.css
```

The widget can use ordinary browser APIs available to `WKWebView`. Keep the bundle self-contained for the current POC.

## Agent path

A coding agent can treat `.w1dget` bundles as its publish target:

1. Generate `manifest.json`.
2. Generate the web files.
3. Ask the user for any new permissions.
4. Run `swift run w1dgetctl enable <id>` during development.
5. Ask W1dget to reload.

The planned MCP server will wrap these operations directly.
