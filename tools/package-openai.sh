#!/bin/bash
# Builds a ZIP of one plugin for the OpenAI plugin portal (Skills only).
# Usage: tools/package-openai.sh macos-cleanup   -> dist/macos-cleanup-<version>.zip
set -euo pipefail
cd "$(dirname "$0")/.."
name="${1:?plugin name}"
src="plugins/$name"
[[ -f "$src/plugin.json" ]] || { echo "missing $src/plugin.json" >&2; exit 1; }
ver="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["version"])' "$src/plugin.json")"
[[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version must be semver: $ver" >&2; exit 1; }
mkdir -p dist
out="$PWD/dist/$name-$ver.zip"
rm -f "$out"
# One top-level directory, no sibling files. Skip build helpers, editor rules and hooks.
(cd plugins && zip -qr "$out" "$name" \
  -x "*/.DS_Store" "*/tools/*" "*/src/*" "*/.cursor/*" "*/AGENTS.md" "*/hooks/*" "*/.app.json")
unzip -l "$out" | tail -1
echo "built: $out"
