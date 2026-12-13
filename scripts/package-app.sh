#!/bin/bash
set -euo pipefail
project="$(cd "$(dirname "$0")/.." && pwd)"
binary="${1:?Usage: scripts/package-app.sh <LocalLens-executable> <runtime-directory> <new-LocalLens.app>}"
runtime="${2:?Provide the ARM64 runtime directory}"
app="${3:?Provide a new .app destination}"
[[ -x "$binary" && -x "$runtime/bin/python3.12" && ! -e "$app" && "$app" == *.app ]]
resources="$app/Contents/Resources"
runtime_assets="$resources/Runtime"
mkdir -p "$app/Contents/MacOS" "$runtime_assets/worker/mlx_one_worker"
install -m 755 "$binary" "$app/Contents/MacOS/LocalLens"
install -m 644 "$project/packaging/Info.plist" "$app/Contents/Info.plist"
install -m 644 "$project/Resources/LocalLens.icns" "$app/Contents/Resources/LocalLens.icns"
install -m 644 "$project/Resources/HeroMountain.png" "$app/Contents/Resources/HeroMountain.png"
install -m 644 "$project/LICENSE" "$project/NOTICE" "$app/Contents/Resources/"
install -m 644 "$project/Worker/ModelManifest.json" "$runtime_assets/worker/ModelManifest.json"
install -m 644 "$project/Worker/mlx_one_worker/main.py" "$runtime_assets/worker/mlx_one_worker/main.py"
install -m 644 "$project/Worker/arm64-requirements.lock" "$app/Contents/Resources/arm64-requirements.lock"
install -m 644 "$project/docs/THIRD_PARTY_LICENSES.md" "$app/Contents/Resources/THIRD_PARTY_LICENSES.md"
ditto "$runtime" "$runtime_assets/python"
ditto "$project/Resources/Demo" "$resources/Demo"
app_bytes="$(du -sk "$runtime_assets/python" | awk '{printf "%.0f", $1 * 1024}')"
cat > "$app/Contents/Resources/RuntimeManifest.json" <<JSON
{
    "profile": "locallens-text-baseline",
    "qualification": "development",
    "architecture": "arm64",
    "minimumMacOS": "15.0",
    "python": "3.12.11",
    "mlx": "0.32.2",
    "mlxOne": "0.1.5",
    "mlxOneRevision": "90ce1b22e1f0360e8588694dd7bd8a3cdf6dc9c6",
    "capabilities": ["text embeddings"],
    "models": ["BERT"],
    "allocatedRuntimeBytes": $app_bytes,
    "dependencyHashes": "arm64-requirements.lock",
    "licenses": "THIRD_PARTY_LICENSES.md"
}
JSON
# Local builds use an ad hoc signature. A configured Developer ID enables hardened-runtime signing.
identity="${LOCALLENS_SIGN_IDENTITY:--}"
sign_options=(--force --sign "$identity")
if [[ "$identity" != "-" ]]; then
    sign_options+=(--options runtime --timestamp)
fi
while IFS= read -r -d '' candidate; do
    if [[ "$(file -b "$candidate")" == *Mach-O* ]]; then
        codesign "${sign_options[@]}" "$candidate"
    fi
done < <(find "$runtime_assets/python" -type f \( -name '*.so' -o -name '*.dylib' -o -perm -111 \) -print0)
codesign "${sign_options[@]}" "$app"
codesign --verify --deep --strict "$app"
