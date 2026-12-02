#!/bin/bash
# Generates the per-harness instruction files from src/body.md.
# Edit src/body.md only, then run: tools/build-adapters.sh
set -euo pipefail
cd "$(dirname "$0")/.."

DESC='Clean up macOS disk space with a checklist of options (risk and effect shown). Scan, pick cleanup IDs, dry-run, then apply only what the user approved. Covers caches, logs, npm, pnpm, uv, pip, Homebrew, Xcode, old Python packages, Docker and the Trash.'
BODY=src/body.md

# Claude Code skill
{
  echo '---'
  echo 'name: macos-cleanup'
  echo "description: $DESC"
  echo '---'
  echo
  cat "$BODY"
} > SKILL.md

# AGENTS.md: read by Codex, Cursor and other AGENTS.md-aware tools
cp "$BODY" AGENTS.md

# Cursor project rule
mkdir -p .cursor/rules
{
  echo '---'
  echo "description: $DESC"
  echo 'alwaysApply: false'
  echo '---'
  echo
  cat "$BODY"
} > .cursor/rules/macos-cleanup.mdc

echo "built: SKILL.md AGENTS.md .cursor/rules/macos-cleanup.mdc"
