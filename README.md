# macos-cleanup-skill

A skill that cleans up macOS disk space with a checklist.

- Scans disk use (read-only).
- Reports RAM use per app (`ram`) with tips. Read-only.
- Lists cleanup options with an ID, risk level and effect.
- Dry-runs the options you pick. Deletes only with `--apply`.

Options cover browser and chat-app caches, user caches and logs, package caches (npm, pnpm, uv, pip, Homebrew), Xcode DerivedData, editor caches and obsolete extensions (Cursor, VS Code), Electron app caches, test browsers, old Python user packages, Docker, and the Trash.

## Install

```bash
git clone https://github.com/sonnguyenbao/macos-cleanup-skill ~/tools/macos-cleanup-skill
cd ~/tools/macos-cleanup-skill
```

Then connect it to your AI tool. The script is plain bash, so any tool that can run shell commands works.

| Tool | Setup |
|---|---|
| Claude Code | Copy or link the folder to `~/.claude/skills/macos-cleanup`. Uses `SKILL.md`. |
| Codex | Add `AGENTS.md` to the project, or to `~/.codex/AGENTS.md` for all projects. |
| Cursor | Open this folder as a project. Uses `.cursor/rules/macos-cleanup.mdc`. Also reads `AGENTS.md`. |
| Other tools (for example DeepSeek-based agents) | Give the tool `AGENTS.md` as its instructions, or paste it into its system prompt. Not tested here. |

The instructions in every file come from `src/body.md`. Edit that file, then run `tools/build-adapters.sh` to regenerate `SKILL.md`, `AGENTS.md` and the Cursor rule.

Tested with Claude Code. Codex, Cursor and other tools are not tested yet.

## Use

```bash
scripts/macos_clean.sh list
scripts/macos_clean.sh scan
scripts/macos_clean.sh ram
scripts/macos_clean.sh clean --only npm-cache,brew-cache          # dry run
scripts/macos_clean.sh clean --only npm-cache,brew-cache --apply  # delete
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
