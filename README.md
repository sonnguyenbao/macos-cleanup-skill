# portable-skills

A collection of AI skills and plugins. Each plugin lives in `plugins/<name>/`.

| Plugin | What it does |
|---|---|
| [`macos-cleanup`](plugins/macos-cleanup) | Cleans up macOS disk space with a checklist and reports RAM use. |

## macos-cleanup

A skill that cleans up macOS disk space with a checklist.

- Scans disk use (read-only).
- Reports RAM use per app (`ram`) with tips. Read-only.
- Lists cleanup options with an ID, risk level and effect.
- Dry-runs the options you pick. Deletes only with `--apply`.

Options cover browser and chat-app caches, user caches and logs, package caches (npm, pnpm, uv, pip, Homebrew), Xcode DerivedData, editor caches and obsolete extensions (Cursor, VS Code), Electron app caches, test browsers, old Python user packages, Docker, and the Trash.

## Install

### Quick install

```bash
# Claude Code plugin (Claude Code 2.1.275 or later)
/plugin marketplace add sonnguyenbao/portable-skills
/plugin install macos-cleanup@sonnguyenbao-skills

# Many AI tools, through the skills CLI
npx skills add sonnguyenbao/portable-skills
```

### OpenAI Codex and ChatGPT

The repo has a Codex catalog at `.agents/plugins/marketplace.json` and a portable manifest at `plugins/macos-cleanup/plugin.json`.

```bash
codex plugin marketplace add sonnguyenbao/portable-skills
```

Then install the plugin from the Plugins directory in the ChatGPT desktop app. The plugin runs a local script, so it is marked `requires_local_executor` (Desktop only). Not tested here.

To build the ZIP for the OpenAI plugin portal (Skills only): `tools/package-openai.sh macos-cleanup`. The ZIP is written to `dist/`.

### Manual install

```bash
git clone https://github.com/sonnguyenbao/portable-skills ~/tools/portable-skills
cd ~/tools/portable-skills/plugins/macos-cleanup/skills/macos-cleanup
```

Then connect it to your AI tool. Paths below are from the repo root. The script is plain bash, so any tool that can run shell commands works.

| Tool | Setup |
|---|---|
| Claude Code | Copy or link `plugins/macos-cleanup/skills/macos-cleanup` to `~/.claude/skills/macos-cleanup`. Uses `SKILL.md`. |
| Codex | Add `plugins/macos-cleanup/skills/macos-cleanup/AGENTS.md` to the project, or to `~/.codex/AGENTS.md` for all projects. |
| Cursor | Open `plugins/macos-cleanup/skills/macos-cleanup` as a project. Uses `.cursor/rules/macos-cleanup.mdc`. Also reads `AGENTS.md`. |
| Other tools (for example DeepSeek-based agents) | Give the tool `plugins/macos-cleanup/skills/macos-cleanup/AGENTS.md` as its instructions, or paste it into its system prompt. Not tested here. |

The instructions in every file come from `plugins/macos-cleanup/skills/macos-cleanup/src/body.md`. Edit that file, then run `plugins/macos-cleanup/skills/macos-cleanup/tools/build-adapters.sh` to regenerate `SKILL.md`, `AGENTS.md` and the Cursor rule.

Tested with Claude Code. Codex, Cursor and other tools are not tested yet.

## Use

```bash
plugins/macos-cleanup/skills/macos-cleanup/scripts/macos_clean.sh list
plugins/macos-cleanup/skills/macos-cleanup/scripts/macos_clean.sh scan
plugins/macos-cleanup/skills/macos-cleanup/scripts/macos_clean.sh ram
plugins/macos-cleanup/skills/macos-cleanup/scripts/macos_clean.sh clean --only npm-cache,brew-cache          # dry run
plugins/macos-cleanup/skills/macos-cleanup/scripts/macos_clean.sh clean --only npm-cache,brew-cache --apply  # delete
```

Requires macOS and bash. Docker, npm, pnpm, uv and Homebrew options run only when those tools are installed.

## Safety

- Dry run is the default.
- Browser profiles, chat databases, saved connections, keys and Mail are never touched.
- Apps are quit only with `--quit-apps`, and always gracefully.
- Trash, system caches and Docker images are separate, opt-in choices.

Review `plugins/macos-cleanup/skills/macos-cleanup/scripts/macos_clean.sh` before you run it on your machine.

## Add a new plugin

1. Create `plugins/<name>/` with `.claude-plugin/plugin.json` and one folder per skill: `skills/<skill-name>/SKILL.md`. Keep each skill's scripts inside its own skill folder.
2. Add an entry to `.claude-plugin/marketplace.json`: `{ "name": "<name>", "source": "./plugins/<name>", "description": "..." }`.
3. Run `claude plugin validate .` and `claude plugin validate plugins/<name>`.
4. Add a row to the plugin table above.

## License

[PolyForm Strict License 1.0.0](LICENSE). You may use this skill for noncommercial purposes. Making changes to it or distributing it requires written permission from the copyright holder.
