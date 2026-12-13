#!/bin/bash
set -euo pipefail

cli="${1:?Usage: scripts/smoke-search.sh <cli> <runtime-directory> <checkpoint-directory>}"
runtime="${2:?Provide the ARM64 runtime directory}"
model="${3:?Provide the pinned BGE checkpoint directory}"
project="$(cd "$(dirname "$0")/.." && pwd)"
base="$(mktemp -d "${TMPDIR:-/tmp}/locallens-search.XXXXXX")"
trap 'rm -rf "$base"' EXIT

mkdir "$base/corpus"
printf '%s\n' 'The battery is replenished through a USB-C cable.' > "$base/corpus/Device.txt"
printf '%s\n' 'Sunflowers follow the sun.' > "$base/corpus/Garden.txt"
printf '%s\n' 'An auditor verifies annual tax filings.' > "$base/corpus/Tax.txt"
export LOCALLENS_DATA="$base/data" LOCALLENS_RUNTIME="$runtime" LOCALLENS_WORKER="$project/Worker" LOCALLENS_MODEL="$model"

"$cli" doctor > "$base/doctor.json"
"$cli" index "$base/corpus" > "$base/index.json"
"$cli" search "How can I charge my device?" --semantic > "$base/meaning.json"
"$cli" search "USB" --keyword > "$base/keyword.json"
"$cli" search "USB-C cable" --hybrid > "$base/hybrid.json"
LOCALLENS_RUNTIME="$base/missing" "$cli" search "USB" --hybrid > "$base/fallback.json"
"$cli" search 'type:txt folder:corpus USB' --keyword > "$base/filter.json"
printf '%s\n' 'Recharge the battery by connecting the USB-C power lead to a wall charger.' > "$base/corpus/Charging Note.txt"
"$cli" index "$base/corpus" > "$base/refresh.json"
"$cli" related "$base/corpus/Device.txt" > "$base/related.json"

"$runtime/bin/python3.12" -I -B - "$base" <<'PY'
import json
from pathlib import Path
import sys

root = Path(sys.argv[1])
def read(name):
    return json.loads((root / (name + ".json")).read_text())

assert "embed_text" in read("doctor")
assert read("index") == {"files": 3, "updated": 3, "unavailable": 0}, read("index")
assert read("meaning")[0]["path"].endswith("/Device.txt"), read("meaning")
assert read("keyword")[0]["path"].endswith("/Device.txt"), read("keyword")
assert read("hybrid")[0]["match"] == "Keyword and meaning", read("hybrid")
assert read("fallback") == read("keyword"), read("fallback")
assert read("filter") == read("keyword"), read("filter")
assert read("refresh")["updated"] == 1, read("refresh")
assert read("related")[0]["path"].endswith("/Charging Note.txt"), read("related")
assert all(not hit["path"].endswith("/Device.txt") for hit in read("related"))
print("Passed: offline keyword, semantic, hybrid, filters, fallback, incremental update and related-file ranking.")
PY
