#!/bin/bash
set -euo pipefail

app="${1:?Usage: scripts/package-dmg.sh <LocalLens.app> <new.dmg>}"
image="${2:?Provide a new DMG destination}"
[[ -d "$app" && "${app##*/}" == LocalLens.app && ! -e "$image" && "$image" == *.dmg ]]
staging="$(mktemp -d "${TMPDIR:-/tmp}/locallens-dmg.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
ditto "$app" "$staging/LocalLens.app"
ln -s /Applications "$staging/Applications"
codesign --verify --deep --strict "$staging/LocalLens.app"
hdiutil create -format ULMO -volname LocalLens -srcfolder "$staging" "$image"
hdiutil verify "$image"
shasum -a 256 "$image"
