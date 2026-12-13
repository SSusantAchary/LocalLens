#!/bin/bash
set -euo pipefail

app="${1:?Usage: scripts/package-dmg.sh <LocalLens.app> <new.dmg>}"
image="${2:?Provide a new DMG destination}"
[[ -d "$app" && "${app##*/}" == LocalLens.app && ! -e "$image" && "$image" == *.dmg ]]

project="$(cd "$(dirname "$0")/.." && pwd)"
background="$project/packaging/dmg-background.png"
volume="LocalLens"
staging="$(mktemp -d "${TMPDIR:-/tmp}/locallens-dmg.XXXXXX")"
rw="$(mktemp "${TMPDIR:-/tmp}/locallens-rw.XXXXXX").dmg"
trap 'hdiutil detach "/Volumes/$volume" -force >/dev/null 2>&1 || true; rm -rf "$staging" "$rw"' EXIT

ditto "$app" "$staging/LocalLens.app"
ln -s /Applications "$staging/Applications"
codesign --verify --deep --strict "$staging/LocalLens.app"

hdiutil detach "/Volumes/$volume" -force >/dev/null 2>&1 || true
hdiutil create -format UDRW -volname "$volume" -srcfolder "$staging" "$rw" >/dev/null
hdiutil attach "$rw" >/dev/null
sleep 1

if [[ -f "$background" ]]; then
    mkdir -p "/Volumes/$volume/.background"
    cp "$background" "/Volumes/$volume/.background/background.png"
fi

osascript <<APPLESCRIPT >/dev/null 2>&1 || true
tell application "Finder"
  tell disk "$volume"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {100, 100, 740, 460}
    set theViewOptions to the icon view options of container window
    set arrangement of theViewOptions to not arranged
    set icon size of theViewOptions to 96
    set position of item "LocalLens.app" of container window to {160, 180}
    set position of item "Applications" of container window to {480, 180}
    try
      set background picture of theViewOptions to file ".background:background.png"
    end try
    close
    open
    update without registering applications
    delay 1
  end tell
end tell
APPLESCRIPT

sync
hdiutil detach "/Volumes/$volume" -force >/dev/null
hdiutil convert "$rw" -format ULMO -o "$image" >/dev/null
hdiutil verify "$image"
shasum -a 256 "$image"
