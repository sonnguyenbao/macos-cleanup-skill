# macos-cleanup-skill

A Claude Code skill that cleans up macOS disk space with a checklist.

- Scans disk use (read-only).
- Lists cleanup options with an ID, risk level and effect.
- Dry-runs the options you pick. Deletes only with `--apply`.

Options cover browser and chat-app caches, user caches and logs, package caches (npm, pnpm, uv, pip, Homebrew), Xcode DerivedData, old Python user packages, Docker, and the Trash.

## Install

```bash
git clone https://github.com/sonnguyenbao/macos-cleanup-skill ~/.claude/skills/macos-cleanup
```

## Use

```bash
~/.claude/skills/macos-cleanup/scripts/macos_clean.sh list
~/.claude/skills/macos-cleanup/scripts/macos_clean.sh scan
~/.claude/skills/macos-cleanup/scripts/macos_clean.sh clean --only npm-cache,brew-cache          # dry run
~/.claude/skills/macos-cleanup/scripts/macos_clean.sh clean --only npm-cache,brew-cache --apply  # delete
```

Requires macOS and bash. Docker, npm, pnpm, uv and Homebrew options run only when those tools are installed.

## Safety

- Dry run is the default.
- Browser profiles, chat databases, saved connections, keys and Mail are never touched.
- Apps are quit only with `--quit-apps`, and always gracefully.
- Trash, system caches and Docker images are separate, opt-in choices.

Review `scripts/macos_clean.sh` before you run it on your machine.

## License

[PolyForm Strict License 1.0.0](LICENSE). You may use this skill for noncommercial purposes. Making changes to it or distributing it requires written permission from the copyright holder.
