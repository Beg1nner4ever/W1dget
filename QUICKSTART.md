# Quickstart

## Requirements

- macOS
- Xcode command line tools
- Swift 6.2 or newer

## Build

```sh
swift build
```

## Run the Mac app shell

```sh
swift run W1dget
```

## Inspect the MCP runtime placeholder

```sh
swift run w1dget-mcp --help
```

Run the local MCP server:

```sh
swift run w1dget-mcp
```

Smoke-test the MCP endpoint from another terminal:

```sh
curl -s http://127.0.0.1:47631/mcp \
  -H 'content-type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}'
```

## Package Locally

```sh
bash Scripts/package-macos.sh
```

Signing and notarization are skipped unless these are set:

```sh
export DEVELOPER_ID_APPLICATION="Developer ID Application: Your Name (TEAMID)"
export NOTARYTOOL_PROFILE="w1dget-notary"
```

## Current State

This is now a productized local vertical slice. The archived POC in `Old Poc/` remains as reference.
