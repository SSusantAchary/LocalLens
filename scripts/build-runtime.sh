#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
target="${1:?Usage: scripts/build-runtime.sh <new-runtime-directory>}"
if [[ -e "$target" ]]; then
    printf 'Use a new runtime output directory.\n' >&2
    exit 1
fi
[[ "$(uname -m)" == arm64 && "$(uname -s)" == Darwin ]]
scratch="$(mktemp -d "${TMPDIR:-/tmp}/locallens-runtime.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
python_url='https://github.com/astral-sh/python-build-standalone/releases/download/20250612/cpython-3.12.11%2B20250612-aarch64-apple-darwin-install_only_stripped.tar.gz'
python_hash=74dd3b2bbbcb5c87a5044e1f3513fe3b07e72fcfdeb039d0ae83b754911ac31e
curl --fail --silent --show-error --location --retry 2 "$python_url" -o "$scratch/python.tar.gz"
printf '%s  %s\n' "$python_hash" "$scratch/python.tar.gz" | shasum -a 256 -c
tar -xzf "$scratch/python.tar.gz" -C "$scratch"
"$scratch/python/bin/python3.12" -I -B -m pip --isolated install --disable-pip-version-check \
    --only-binary=:all: --require-hashes --no-compile --no-cache-dir -r "$project/Worker/arm64-requirements.lock"
"$scratch/python/bin/python3.12" -I -B -m pip check
mkdir -p "$(dirname "$target")"
mv "$scratch/python" "$target"
