#!/bin/zsh
# Builds W1dget and installs it in /Applications, replacing the copy there.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v xcodegen >/dev/null || { echo "xcodegen is missing: brew install xcodegen"; exit 1; }
[[ -f Config/Local.xcconfig ]] || { echo "Copy Config/Local.xcconfig.example to Config/Local.xcconfig and set your team."; exit 1; }
derived="$PWD/build/install.noindex"
xcodegen generate -q
xcodebuild -project W1dget.xcodeproj -scheme W1dget -configuration Release -derivedDataPath "$derived" -destination "platform=macOS,arch=$(uname -m)" ONLY_ACTIVE_ARCH=YES DEPLOYMENT_POSTPROCESSING=YES -quiet build
app="$derived/Build/Products/Release/W1dget.app"
codesign --verify --deep --strict "$app"
osascript -e 'if application id "com.beg1nner.w1dget.app" is running then tell application id "com.beg1nner.w1dget.app" to quit' 2>/dev/null || true
# An open dialog refuses to quit. This matches the app only, not the service ("W1dget --service").
sleep 1; pkill -f '/Applications/W1dget.app/Contents/MacOS/W1dget$' || true
rm -rf /Applications/W1dget.app
ditto "$app" /Applications/W1dget.app
# macOS may otherwise resolve the widget to the build copy.
/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister -u "$app" || true
rm -rf "$app"
# The running service is still the old copy. It isn't registered yet on a first install.
launchctl kickstart -k "gui/$(id -u)/com.beg1nner.w1dget.service" 2>/dev/null || true
open -g /Applications/W1dget.app
