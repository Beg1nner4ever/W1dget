#!/bin/zsh
# Builds the downloadable W1dget: universal, signed with Developer ID, notarized and stapled.
# Leaves W1dget.dmg and appcast.xml in build/release.noindex/out, ready for a GitHub release named v<version>.
#
# Needs Config/Local.xcconfig, a "Developer ID Application" certificate, and a way to notarize:
# either Config/notarize.local.sh (git-ignored; gets a file, exits 0 once Apple accepts it),
# or in the environment APP_STORE_CONNECT_API_KEY_KEY, _KEY_ID and _ISSUER_ID.
# The update key is read from the login Keychain (service w1dget-sparkle-key).
# Raise MARKETING_VERSION and CURRENT_PROJECT_VERSION in project.yml first: updates compare the latter.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -x Config/notarize.local.sh ]] ||
  : "${APP_STORE_CONNECT_API_KEY_KEY:?}" "${APP_STORE_CONNECT_API_KEY_KEY_ID:?}" "${APP_STORE_CONNECT_API_KEY_ISSUER_ID:?}"

# Changing this cuts off everyone who has W1dget installed.
public_key="FbgUmr9kFC0ejtMKQ2l76sO0NsWmrnPCFi9vELT5b08="
version=$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"/\1/p' project.yml)
team=$(sed -n 's/^DEVELOPMENT_TEAM *= *//p' Config/Local.xcconfig)
# Spotlight and Launchpad skip .noindex folders, so a build never shows up as a second W1dget.
derived=build/release.noindex
out=$derived/out
rm -rf "$out"; mkdir -p "$out"
key=$(mktemp); trap 'rm -f "$key"' EXIT
printf '%s' "${APP_STORE_CONNECT_API_KEY_KEY:-}" > "$key"

notarize() {
  [[ -x Config/notarize.local.sh ]] && { Config/notarize.local.sh "$1"; return; }
  local reply id
  reply=$(xcrun notarytool submit "$1" --key "$key" --key-id "$APP_STORE_CONNECT_API_KEY_KEY_ID" \
    --issuer "$APP_STORE_CONNECT_API_KEY_ISSUER_ID" --wait --timeout 30m --output-format json) || true
  [[ "$(print -r -- "$reply" | plutil -extract status raw -o - -)" == Accepted ]] && return
  print -r -- "$reply" >&2
  id=$(print -r -- "$reply" | plutil -extract id raw -o - -)
  xcrun notarytool log "$id" --key "$key" --key-id "$APP_STORE_CONNECT_API_KEY_KEY_ID" --issuer "$APP_STORE_CONNECT_API_KEY_ISSUER_ID" >&2
  return 1
}

echo "==> Building W1dget $version"
xcodegen generate -q
xcodebuild archive -project W1dget.xcodeproj -scheme W1dget -configuration Release -derivedDataPath "$derived" \
  -destination 'generic/platform=macOS' -archivePath "$out/W1dget.xcarchive" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" OTHER_CODE_SIGN_FLAGS=--timestamp \
  SPARKLE_PUBLIC_ED_KEY="$public_key" -quiet
# Exporting also signs Sparkle's own helpers with our certificate.
plutil -create xml1 "$out/export.plist"
plutil -insert method -string developer-id "$out/export.plist"
plutil -insert signingStyle -string manual "$out/export.plist"
plutil -insert signingCertificate -string "Developer ID Application" "$out/export.plist"
plutil -insert teamID -string "$team" "$out/export.plist"
xcodebuild -exportArchive -archivePath "$out/W1dget.xcarchive" -exportPath "$out/export" -exportOptionsPlist "$out/export.plist" -quiet
app="$out/export/W1dget.app"

for binary in MacOS/W1dget PlugIns/W1dgetWidget.appex/Contents/MacOS/W1dgetWidget Helpers/w1dget-mcp Frameworks/W1dgetKit.framework/W1dgetKit \
  Frameworks/Sparkle.framework/{Sparkle,Autoupdate,Updater.app/Contents/MacOS/Updater}; do
  archs=" $(lipo -archs "$app/Contents/$binary") "
  [[ "$archs" == *" arm64 "* && "$archs" == *" x86_64 "* ]] || { echo "$binary isn't universal" >&2; exit 1; }
done
codesign --verify --deep --strict "$app"
[[ "$(plutil -extract SUPublicEDKey raw "$app/Contents/Info.plist")" == "$public_key" ]] || { echo "The app lost its update key" >&2; exit 1; }

echo "==> Notarizing the app"
ditto -c -k --keepParent "$app" "$out/app.zip"
notarize "$out/app.zip"
xcrun stapler staple -q "$app"
spctl --assess --type execute "$app"

echo "==> Notarizing the disk image"
mkdir "$out/dmg"
ditto "$app" "$out/dmg/W1dget.app"
ln -s /Applications "$out/dmg/Applications"
hdiutil create -quiet -volname W1dget -srcfolder "$out/dmg" -format ULMO "$out/W1dget.dmg"
codesign --timestamp --sign "Developer ID Application" "$out/W1dget.dmg"
notarize "$out/W1dget.dmg"
xcrun stapler staple -q "$out/W1dget.dmg"

echo "==> Signing the update"
mkdir "$out/feed"
cp "$out/W1dget.dmg" "$out/feed/"
security find-generic-password -s w1dget-sparkle-key -w | "$derived"/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast \
  --ed-key-file - --download-url-prefix "https://github.com/Beg1nner4ever/W1dget/releases/download/v$version/" "$out/feed"
mv "$out/feed/appcast.xml" "$out/appcast.xml"
grep -q 'sparkle:edSignature' "$out/appcast.xml" || { echo "The update isn't signed" >&2; exit 1; }
# Copies of the app elsewhere can take over the widget; keep only the image.
/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister -u "$PWD/$app" || true
rm -rf "$out"/{W1dget.xcarchive,export,dmg,feed,app.zip,export.plist}
echo "==> $out/W1dget.dmg"
