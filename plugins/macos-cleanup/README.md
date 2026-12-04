# macos-cleanup

A Claude Code plugin with one skill. It scans macOS disk and RAM use, shows a checklist of cleanup options (each with an ID, risk level and effect), and runs only the options you choose.

## What it runs

All actions come from one bash script, `skills/macos-cleanup/scripts/macos_clean.sh`. Read it before use.

- `scan` and `ram`: read-only. They run `df`, `du`, `ps`, `sysctl`, `memory_pressure` and `find` on your home folder.
- `clean --only IDS`: a dry run. It lists what it would remove and deletes nothing.
- `clean --only IDS --apply`: deletes only the chosen items, one entry at a time with `find -depth -delete` (symlinks are removed, never followed). Some options run `brew cleanup`, `pnpm store prune`, `docker ... prune` or `xcrun simctl delete unavailable`.
- `config save`: writes `~/.config/macos-cleanup/config` (the IDs you agreed to remember, mode 600). `auto --apply` runs only those IDs. High-risk IDs are never saved. `config clear` removes the file.
- Every applied run appends one line to `~/.config/macos-cleanup/history.log`.
- After a run, a summary shows how much each option cleaned and which options still hold data (read-only measurement). Nothing more is deleted unless you choose it.
- `--apply` asks for confirmation (type `yes`). Without a terminal it refuses unless `--yes` is passed. High-risk options need an extra confirmation.
- `--quit-apps` (optional): asks running apps to quit with `osascript`. It never force-kills.

The script makes no network requests and sends no data anywhere. It does not change Claude settings or permissions. `sudo` is used only for `system-caches`, and only if it works without a password.

## Never touched

Browser profiles, passwords, chat databases, editor workspace state, SSH keys, keychains, Mail, and Docker volumes.

## Install

```bash
claude plugin marketplace add sonnguyenbao/portable-skills
claude plugin install macos-cleanup@sonnguyenbao-skills
```

License: PolyForm Strict 1.0.0 (see the `LICENSE` file at the repository root).
