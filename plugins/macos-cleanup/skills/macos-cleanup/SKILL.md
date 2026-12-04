---
name: macos-cleanup
license: PolyForm-Strict-1.0.0
description: Clean up macOS disk space and find RAM hogs, with a checklist of options (risk and effect shown). Scan, pick cleanup IDs, dry-run, then apply only what the user approved. Covers caches, logs, npm, pnpm, uv, pip, Homebrew, Xcode, Cursor and VS Code, Electron apps, Docker, old Python packages and the Trash.
---

# macOS cleanup

The script is `scripts/macos_clean.sh` inside this skill's folder (the folder that contains `scripts/`). Run it from there, or use the full path. If you cannot find it, ask the user where the repository is.

Measure first. Show a checklist. Run only what the user picks.

## Language

Write the skill's text, the script and its output in English. Talk to the user in the language they use. If the user writes in Vietnamese, reply in Vietnamese. Keep option IDs, commands, file paths and the script's output in English, so the user can copy them. Translate the risk levels, the effects, and the summary in your own words. Do not change their meaning.

## Workflow

1. **Scan** (read-only):
   ```bash
   scripts/macos_clean.sh scan
   ```
   For RAM, run the read-only report. It shows RAM per app, leftover dev processes and tips for running apps. It kills nothing:
   ```bash
   scripts/macos_clean.sh ram
   ```
2. **Checklist:** print the options. Each has an ID, a risk level and its effect:
   ```bash
   scripts/macos_clean.sh list
   ```
   Present them as a checklist (`[ ]`) grouped by risk. Ask the user to tick the IDs they want.
3. **Dry run** the chosen IDs. Nothing is deleted:
   ```bash
   scripts/macos_clean.sh clean --only npm-cache,brew-cache
   ```
   Show the sizes it reports, and the risk and effect of each ID. Ask for a final yes to that exact list.
4. **Apply** only after the yes. `--apply` needs a confirmation. An agent shell has no terminal, so pass `--yes`, and only after the user said yes:
   ```bash
   scripts/macos_clean.sh clean --only npm-cache,brew-cache --apply --yes
   ```
   High-risk IDs also need `--allow-high` and a separate, explicit yes from the user for that ID. Add `--quit-apps` only if the user agrees to quit running browsers or chat apps. The script quits them gracefully and never force-kills.
5. **Report:** the script ends with a summary. Repeat it to the user, and do not shorten it away:
   - the line `DONE: removed about N MB. Free space gained: M MB.`
   - the table of each option and how much it cleaned, and which options were skipped
   - `Still cleanable`: options that still hold data, with size and risk. Tell the user two choices: run them later with the printed command (dry run first), or keep the data and skip. Both are fine. Do not push the user to clean more.
6. **Verify:** `df -h /` and `brew doctor` if Homebrew was used. Report the before and after sizes.

## Consent and memory

The user decides what runs. You do not.

- Before you ask for a yes, show every chosen ID with its risk and its effect. Say that deleted items cannot be recovered.
- Never pass `--yes` unless the user said yes in this conversation to the exact list of IDs.
- For a high-risk ID, say plainly what is lost and get a separate yes. Never add it to a list the user did not name.
- Do not run `clean --apply` just because the scan found something big. Do not choose IDs for the user.
- **Remember (optional):** only if the user wants to skip questions next time. Offer it once, after a successful run, and only for low and medium IDs. Explain that `auto --apply` will then run them without asking, and that `config clear` undoes it. Save with:
  ```bash
  scripts/macos_clean.sh config save --only npm-cache,brew-cache --yes
  ```
  The config is `~/.config/macos-cleanup/config`. Do not edit it by hand. High-risk IDs are never saved.
- **Auto:** run `scripts/macos_clean.sh config show` first and tell the user what is remembered. Run `auto --apply` only when the user asks for it. `auto` without `--apply` is a dry run. It never quits apps, and it skips apps that are running.
- Every applied run is logged to `~/.config/macos-cleanup/history.log`. Tell the user where it is.

## Checklist options

| ID | Risk | What it cleans | Effect |
|---|---|---|---|
| `browser-cache` | low | Chromium browser caches (Chrome, Edge, Arc, Comet, CocCoc, Brave) | Keeps logins, cookies, history, bookmarks, extensions. Slower first page load |
| `chat-cache` | low | Slack and Zalo caches and logs | Messages stay. Images may download again |
| `user-caches` | medium | `~/Library/Caches` and `~/Library/Logs` | Apps rebuild caches. Running apps may show one-time errors |
| `updater-leftovers` | low | Downloaded but not installed app updates | The app downloads them again when it updates |
| `codex-logs` | low | `~/.codex/archived_sessions` | Active sessions and settings are kept |
| `npm-cache` | low | `~/.npm/_cacache` | Next npm install downloads again |
| `pnpm-prune` | low | Packages in the pnpm store that no project uses | Project packages are kept |
| `uv-cache` | low | `~/.cache/uv` | Next uv install downloads again. Skipped while uv runs |
| `pip-cache` | low | `~/Library/Caches/pip` | Next pip install downloads again |
| `brew-cache` | low | Homebrew downloads and old package versions | Installed packages keep working |
| `xcode-derived` | low | Xcode DerivedData and unavailable simulators | Next build is slower once |
| `python-old` | medium | `~/Library/Python/<ver>` with no matching Homebrew Python | Removes packages for Python versions you no longer have |
| `brew-autoremove` | medium | Dependencies that nothing installed needs | Read the dry-run list first |
| `docker-prune` | medium | Docker stopped containers, dangling images, build cache | Volumes are kept. Skipped if Docker is not running |
| `docker-unused-images` | high | Every image not used by a container | Images must be pulled again. Volumes are kept |
| `editor-cache` | low | Cursor, VS Code, Windsurf, VSCodium caches and logs | Keeps settings, extensions, workspace state, chat history. Skipped while the editor runs |
| `editor-old-extensions` | low | Extension folders the editor marked obsolete (`extensions/.obsolete`) | Current extensions are kept. Skipped while the editor runs |
| `electron-cache` | low | Caches of Discord, Notion, Postman, Figma, Linear, Obsidian | Keeps logins and local data. Skipped while the app runs |
| `browser-models` | medium | Browser on-device AI models | Several GB. Re-downloaded on demand |
| `test-browsers` | medium | Puppeteer, Playwright, Selenium browser downloads | Next test run downloads them again |
| `gradle-m2` | medium | `~/.gradle/caches`, `~/.m2/repository` | Next build downloads dependencies again |
| `ai-models` | medium | Hugging Face and Ollama model files | Models must be downloaded again. Large |
| `system-caches` | medium | `/Library/Caches` | Needs passwordless sudo. Otherwise the user runs the command |
| `trash` | high | Empty Trash | Permanent |

Developer options are included for common tools. Only the IDs the user picks run.

## RAM report

`ram` is advice only. Tell the user which apps use the most RAM and give the matching tip. Quit an app only after the user agrees. Do not recommend killing a process by name pattern.

`scan` also lists wasted data: obsolete editor extensions, editor workspaces whose folder no longer exists, and `node_modules` not touched for 90 days. Workspaces and `node_modules` are report only. Ask per project.

## Never cleaned by the script

Ask the user explicitly before any of these, and only as a separate step:
- Browser profile data: passwords, cookies, sessions, extension storage (`Storage/ext`), Service Worker data.
- Editor workspace state (`workspaceStorage`, `globalStorage`): holds chat history.
- Chat and message stores: `ZaloData/Database`, `LarkInternational/aha`, `Cursor/User/globalStorage/state.vscdb`.
- Saved connections (`PremiumSoft CyberTech/Navicat CC/*/conn.plist`), SSH keys, keychains, `~/.env*`, `~/Documents`, `~/Desktop`.
- `~/Library/Mail`, `~/Library/Metadata`, `~/Library/Daemon Containers`, `~/Library/Containers`, `~/Library/Group Containers`, `~/Library/Biome`.
- APFS local snapshots (Time Machine backups) and `/private/var/log`.
- Docker volumes (`docker volume prune`).
- `node_modules` and virtualenvs inside projects. Ask per project.

## Rules

- **Read-only first.** Scan and dry run delete nothing.
- **Never delete data without a yes.** Report what each option removes before applying it.
- **Sparse disk images:** `ls -lh` shows the maximum size (Docker.raw can show 60G while using 5G). Measure with `du`.
- **Container symlinks:** in `~/Library/Containers/<id>/Data`, `Downloads`, `Desktop`, `Movies`, `Music` and `Pictures` link to the real home folders. Run `ls -la` before measuring a container.
- **Running apps:** the script skips their data. Stop and ask before quitting an app.
- **Installed check:** before calling data a leftover, confirm the app is absent from `/Applications` and `~/Applications`. Publisher names are not app names: PremiumSoft CyberTech makes Navicat, which is installed.
- **Do not inflate the total.** Never recommend deleting a useful cache just to raise the amount freed.

## Execution notes

- **No `set -e` with bulk deletes.** Check results by re-measuring with `du`, not by exit code.
- **Expected failures:** `Operation not permitted` on `.com.apple.containermanagerd.metadata.plist` leaves an empty shell after the contents are removed. Report it as expected. `sudo` will not help.
- **`simctl runtime delete` is silent and asynchronous.** Check later with `xcrun simctl runtime list`.
- **Agent shells have no TTY, so `sudo` fails.** Run `sudo -n true` first. If that fails, give the user one combined command and ask them to paste the output.
- **Opening a folder:** `open` fails in the sandbox. Use `osascript -e 'tell application "Finder" to open POSIX file "/path"'`.
- **Original script:** `~/scripts/macos_clean_suit.sh` is unchanged. It uses `pkill -f`, empties the Trash, runs `sudo` against `/private/var/log`, and thins APFS snapshots. This skill's script does none of those by default.

## Output

Report as a table: item, size before, size after, action. Then list what was skipped and why. Say where the history log is. Keep it short.
