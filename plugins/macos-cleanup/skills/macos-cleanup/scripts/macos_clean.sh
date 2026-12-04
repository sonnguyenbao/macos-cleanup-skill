#!/bin/bash
# macos_clean.sh — checklist-driven cleanup for the macos-cleanup skill.
# Derived from ~/scripts/macos_clean_suit.sh (left unchanged). Differences:
#   - every method has an ID, a risk level and a stated effect; you pick them with --only
#   - dry run by default; nothing is deleted without --apply
#   - no pkill -f: apps are quit gracefully with --quit-apps, and their data is skipped while they run
#   - Trash, /Library/Caches (sudo) and Docker images are separate, explicit choices
#   - browser extension data (Storage/ext), Service Worker and chat stores are never touched

set -uo pipefail
shopt -s nullglob

# id | risk | title | effect
METHODS=(
"browser-cache|low|Browser caches (Chrome, Edge, Arc, Comet, CocCoc, Brave)|Removes disk and code caches. Logins, cookies, history, bookmarks, extensions and profiles are kept. Pages load slower on the first visit."
"chat-cache|low|Chat app caches (Slack, Zalo)|Removes caches and logs. Messages stay. Images and files may download again."
"user-caches|medium|User caches and logs (~/Library/Caches, ~/Library/Logs)|Apps rebuild their caches. Running apps may show one-time errors. Browser, Slack and Zalo folders are handled by their own methods."
"updater-leftovers|low|Pending app update downloads (Application Support/Caches/*-updater)|Removes update packages that were downloaded but never installed. The app downloads them again when it updates."
"codex-logs|low|Codex archived sessions (~/.codex/archived_sessions)|Removes archived Codex sessions. Active sessions and settings are kept."
"npm-cache|low|npm cache (~/.npm/_cacache)|The next npm install downloads packages again."
"pnpm-prune|low|pnpm store prune|Removes packages that no project uses. Packages your projects use are kept."
"uv-cache|low|uv cache (~/.cache/uv)|The next uv install downloads packages again. Skipped while a uv process runs."
"pip-cache|low|pip cache (~/Library/Caches/pip)|The next pip install downloads packages again."
"brew-cache|low|Homebrew download cache and old package versions|Removes old versions and cached downloads. Installed packages keep working."
"xcode-derived|low|Xcode DerivedData and unavailable simulators|Xcode rebuilds on the next build, which is slower once. Unavailable simulators are removed."
"python-old|medium|Old Python user packages (~/Library/Python/<ver> with no matching Homebrew Python)|Removes pip packages and scripts for Python versions you no longer have. Those versions cannot run them anyway."
"brew-autoremove|medium|brew autoremove (unused dependencies)|Removes dependency packages that nothing installed needs. Read the dry-run list first."
"docker-prune|medium|Docker: stopped containers, dangling images, build cache|Removes stopped containers and unused build cache. Volumes are NOT touched. Skipped if Docker is not running."
"docker-unused-images|high|Docker: all images not used by a container|Every unused image is deleted and must be pulled again before use. Volumes are NOT touched."
"editor-cache|low|Editor caches (Cursor, VS Code, Windsurf, VSCodium)|Removes CachedData, Cache, GPUCache, logs and cached extension downloads. Settings, extensions, workspace state and chat history are kept. Skipped while the editor runs."
"editor-old-extensions|low|Obsolete editor extension versions (listed in extensions/.obsolete)|Removes old extension folders that the editor itself marked obsolete. Current extensions are kept. Skipped while the editor runs."
"electron-cache|low|Electron app caches (Discord, Notion, Postman, Figma, Linear, Obsidian)|Removes Cache, Code Cache, GPUCache and logs. Logins, workspaces and local data are kept. Skipped while the app runs."
"browser-models|medium|Browser on-device AI models|Several GB. The browser downloads them again on demand."
"test-browsers|medium|Test browser downloads (Puppeteer, Playwright, Selenium)|Removes downloaded Chromium and driver builds. The next test run downloads them again."
"gradle-m2|medium|Gradle and Maven caches (~/.gradle/caches, ~/.m2/repository)|The next build downloads dependencies again, which can be slow."
"ai-models|medium|Hugging Face and Ollama model files|Models must be downloaded again before use. Large files."
"system-caches|medium|System caches /Library/Caches (needs passwordless sudo)|Removes system-wide caches. Runs only if sudo works without a password."
"trash|high|Empty Trash|Permanent. Files in the Trash cannot be recovered."
)

usage() {
  cat <<'EOF'
Usage:
  macos_clean.sh list                      show the checklist (IDs, risk, effect)
  macos_clean.sh scan                      read-only report of disk use and developer app data
  macos_clean.sh ram                       read-only report of RAM use by app, with tips
  macos_clean.sh clean --only IDS [opts]   dry run for the chosen IDS (comma-separated)
  macos_clean.sh config show               show remembered options and the last runs
  macos_clean.sh config save --only IDS    remember IDS for auto mode (needs your consent)
  macos_clean.sh config clear              forget remembered options
  macos_clean.sh auto [--apply]            run remembered options (dry run unless --apply)

Nothing is deleted by list, scan, ram, config or a dry run.

Options:
  --apply        actually delete (default is a dry run). Asks you to confirm first
  --yes          answer the confirmation with yes. Use it only after the user agreed
  --allow-high   also allow high-risk IDs when --yes is used (high-risk IDs are never remembered)
  --quit-apps    with --apply: quit running browsers and chat apps first (graceful, never force)
EOF
}

MODE="${1:-}"
[[ $# -gt 0 ]] && shift
SUB=""
if [[ "$MODE" == config ]]; then SUB="${1:-}"; [[ $# -gt 0 ]] && shift; fi
APPLY=0 QUIT=0 ONLY="" YES=0 ALLOW_HIGH=0 AUTO=0
CONF_DIR="${MACOS_CLEAN_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/macos-cleanup}"
CONF="$CONF_DIR/config"
LOG="$CONF_DIR/history.log"
while (( $# )); do
  case "$1" in
    --apply) APPLY=1 ;;
    --yes) YES=1 ;;
    --allow-high) ALLOW_HIGH=1 ;;
    --quit-apps) QUIT=1 ;;
    --only) ONLY="${2:-}"; shift ;;
    *) echo "unknown option: $1" >&2; usage; exit 2 ;;
  esac
  shift
done

TOTAL_KB=0
ESTIMATING=0 CUR_ID="" BLOCKED="" SKIPPED="" RESULTS=""
# Options that call a tool (brew, pnpm, docker, sudo). Their size is not measured here.
TOOL_MANAGED="pnpm-prune brew-cache brew-autoremove docker-prune docker-unused-images system-caches"
section() { echo; echo "== $1"; }
kb() { [[ -e "$1" ]] || { echo 0; return; }; du -sk "$1" 2>/dev/null | awk '{print $1+0}'; }
is_running() { pgrep -f "/$1.app/" >/dev/null 2>&1; }
selected() { [[ ",$ONLY," == *",$1,"* ]]; }

method_row() { local m; for m in "${METHODS[@]}"; do [[ "${m%%|*}" == "$1" ]] && { echo "$m"; return 0; }; done; return 1; }
risk_of() { local r; r="$(method_row "$1")" || return 1; echo "$r" | cut -d'|' -f2; }
title_of() { method_row "$1" | cut -d'|' -f3; }
effect_of() { method_row "$1" | cut -d'|' -f4; }

# saved_ids: IDs remembered in the config file. The file is parsed, never sourced.
# Each ID must exist in METHODS and must not be high risk.
saved_ids() {
  [[ -f "$CONF" ]] || return 0
  local line id out=""
  line="$(grep -m1 '^auto=' "$CONF" | cut -d= -f2-)"
  for id in ${line//,/ }; do
    case "$(risk_of "$id" 2>/dev/null)" in low|medium) out+="${out:+,}$id" ;; esac
  done
  echo "$out"
}

# show_plan IDS: risk, title and effect for each ID
show_plan() {
  local id
  for id in ${1//,/ }; do
    printf '  - %-22s [%s] %s\n      effect: %s\n' "$id" "$(risk_of "$id")" "$(title_of "$id")" "$(effect_of "$id")"
  done
}

# consent MESSAGE IDS: 0 only if the user agreed. --yes counts as agreement.
# Without a terminal and without --yes it refuses. High-risk IDs need --allow-high with --yes,
# or the user must type the ID in a terminal.
consent() {
  local msg="$1" ids="$2" id answer high=""
  for id in ${ids//,/ }; do [[ "$(risk_of "$id")" == high ]] && high="$high $id"; done
  echo "$msg"
  show_plan "$ids"
  if (( YES )); then
    if [[ -n "$high" ]] && (( ! ALLOW_HIGH )); then
      echo "REFUSED: high-risk options need --allow-high:$high" >&2; return 1
    fi
    return 0
  fi
  if [[ ! -t 0 ]]; then
    echo "REFUSED: no terminal to ask you. Add --yes only after the user agreed." >&2; return 1
  fi
  read -r -p "Type 'yes' to continue: " answer
  [[ "$answer" == yes ]] || { echo "Cancelled. Nothing changed."; return 1; }
  for id in $high; do
    read -r -p "HIGH RISK. Type the ID '$id' to confirm: " answer
    [[ "$answer" == "$id" ]] || { echo "Cancelled. Nothing changed."; return 1; }
  done
  return 0
}

log_run() {
  mkdir -p "$CONF_DIR" 2>/dev/null || return 0
  printf '%s | %s | ids=%s | removed_mb=%s | free_gained_mb=%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" \
    "$( ((AUTO)) && echo auto || echo manual )" "$ONLY" "$1" "$2" >> "$LOG" 2>/dev/null
}

# remove_tree PATH: delete PATH and everything under it, depth first, one entry at a time.
# find does not follow symlinks: a link is removed itself, never its target.
# Refuses empty paths, "/" and the home folder.
remove_tree() {
  local p="$1"
  case "$p" in ""|"/"|"$HOME"|"$HOME/") echo "  refused: unsafe path '$p'" >&2; return 1 ;; esac
  find "$p" -depth -delete 2>/dev/null
}

# drop PATH: delete with --apply, otherwise report. Adds the size to the total.
drop() {
  local p="$1" s
  [[ -e "$p" || -L "$p" ]] || return 0
  s=$(kb "$p")
  if (( APPLY )); then
    remove_tree "$p"
    if [[ -e "$p" ]]; then echo "  FAILED        $((s / 1024)) MB  $p"; return 0; fi
    echo "  removed       $((s / 1024)) MB  $p"
  else
    echo "  would remove  $((s / 1024)) MB  $p"
  fi
  TOTAL_KB=$((TOTAL_KB + s))
}

drop_children() {
  local d="$1" c
  [[ -d "$d" ]] || return 0
  for c in "$d"/*; do drop "$c"; done
}

# app_gate NAME: 0 when NAME's data may be cleaned. With --quit-apps --apply it quits NAME first.
app_gate() {
  if (( ESTIMATING )); then
    is_running "$1" && BLOCKED="$BLOCKED${BLOCKED:+, }$1"
    return 0
  fi
  if is_running "$1" && (( QUIT && APPLY )); then
    osascript -e "quit app \"$1\"" >/dev/null 2>&1
    sleep 2
  fi
  if is_running "$1"; then
    echo "  skipped: $1 is running (quit it, or use --quit-apps --apply)"
    SKIPPED="$SKIPPED${SKIPPED:+; }$CUR_ID ($1 is running)"
    return 1
  fi
  return 0
}

BROWSERS=(
  "Google/Chrome|Google Chrome"
  "BraveSoftware/Brave-Browser|Brave Browser"
  "Microsoft Edge|Microsoft Edge"
  "Arc|Arc"
  "Comet|Comet"
  "CocCoc/Browser|CocCoc"
)
PROFILE_SAFE=(
  "Cache" "Code Cache" "GPUCache" "DawnGraphiteCache" "DawnWebGPUCache"
  "GrShaderCache" "ShaderCache" "VideoDecodeStats" "WebRTC Logs" "Crashpad"
  "feedv2" "shared_proto_db" "optimization_guide_hint_cache_store"
  "optimization_guide_model_metadata_store" "data_reduction_proxy_leveldb"
)
ROOT_SAFE=("Crashpad" "GrShaderCache" "GraphiteDawnCache" "ShaderCache" "component_crx_cache" "extensions_crx_cache")
ROOT_MODELS=(
  "OptGuideOnDeviceModel" "OptGuideOnDeviceClassifierModel" "OnDeviceHeadSuggestModel"
  "optimization_guide_model_store" "screen_ai" "segmentation_platform" "WasmTtsEngine"
)

# browsers cache|models
browsers() {
  local entry rel app base profile item
  for entry in "${BROWSERS[@]}"; do
    rel="${entry%%|*}"; app="${entry##*|}"
    base="$HOME/Library/Application Support/$rel"
    [[ -d "$base" ]] || continue
    echo "-- $app"
    app_gate "$app" || continue
    if [[ "$1" == cache ]]; then
      for profile in "$base"/*/; do
        profile="${profile%/}"
        [[ -f "$profile/Preferences" ]] || continue
        for item in "${PROFILE_SAFE[@]}"; do drop "$profile/$item"; done
      done
      for item in "${ROOT_SAFE[@]}"; do drop "$base/$item"; done
      drop_children "$HOME/Library/Caches/$rel"
    else
      for item in "${ROOT_MODELS[@]}"; do drop "$base/$item"; done
    fi
  done
}

chat_apps() {
  local base="$HOME/Library/Application Support"
  echo "-- Slack"
  if [[ -d "$base/Slack" ]] && app_gate "Slack"; then
    drop "$base/Slack/Cache"; drop "$base/Slack/Code Cache"
    drop "$base/Slack/GPUCache"; drop "$base/Slack/Logs"
  fi
  echo "-- Zalo"
  if [[ -d "$base/ZaloData" ]] && app_gate "Zalo"; then
    drop "$base/ZaloData/Cache"; drop "$base/ZaloData/GPUCache"
    drop "$base/ZaloData/Code Cache"; drop "$base/ZaloData/Media Cache"
    drop "$base/ZaloData/Logs"
  fi
}

user_caches() {
  # Browser and chat-app vendor folders are handled above, with the running-app check
  local skip="|Google|BraveSoftware|Microsoft Edge|Arc|Comet|CocCoc|" c name
  for c in "$HOME/Library/Caches"/*; do
    name="$(basename "$c")"
    [[ "$skip" == *"|$name|"* ]] && continue
    drop "$c"
  done
  drop_children "$HOME/Library/Logs"
}

updater_leftovers() {
  local d
  for d in "$HOME/Library/Application Support/Caches"/*-updater; do drop "$d"; done
}

# editor_dirs: "Application Support folder|App name|extensions folder"
EDITORS=(
  "Cursor|Cursor|$HOME/.cursor/extensions"
  "Code|Visual Studio Code|$HOME/.vscode/extensions"
  "Windsurf|Windsurf|$HOME/.windsurf/extensions"
  "VSCodium|VSCodium|$HOME/.vscode-oss/extensions"
)
EDITOR_SAFE=("CachedData" "Cache" "Code Cache" "GPUCache" "DawnCache" "DawnGraphiteCache" "DawnWebGPUCache" "CachedExtensionVSIXs" "logs" "Crashpad")

editor_cache() {
  local e dir app base item
  for e in "${EDITORS[@]}"; do
    IFS='|' read -r dir app _ <<< "$e"
    base="$HOME/Library/Application Support/$dir"
    [[ -d "$base" ]] || continue
    echo "-- $app"
    app_gate "$app" || continue
    for item in "${EDITOR_SAFE[@]}"; do drop "$base/$item"; done
  done
}

editor_old_extensions() {
  local e app ext obs name
  for e in "${EDITORS[@]}"; do
    IFS='|' read -r _ app ext <<< "$e"
    obs="$ext/.obsolete"
    [[ -f "$obs" ]] || continue
    echo "-- $app"
    app_gate "$app" || continue
    # .obsolete is JSON: {"publisher.name-version":true,...}. Only listed folders are removed.
    while IFS= read -r name; do
      [[ -n "$name" && "$name" != */* ]] && drop "$ext/$name"
    done < <(grep -oE '"[^"]+":true' "$obs" | sed -E 's/^"([^"]+)":true$/\1/')
  done
}

ELECTRON_APPS=(
  "discord|Discord"
  "Notion|Notion"
  "Postman|Postman"
  "Figma|Figma"
  "Linear|Linear"
  "obsidian|Obsidian"
)
ELECTRON_SAFE=("Cache" "Code Cache" "GPUCache" "DawnCache" "DawnGraphiteCache" "DawnWebGPUCache" "Crashpad" "logs" "Logs")

electron_cache() {
  local e dir app base item
  for e in "${ELECTRON_APPS[@]}"; do
    dir="${e%%|*}"; app="${e##*|}"
    base="$HOME/Library/Application Support/$dir"
    [[ -d "$base" ]] || continue
    echo "-- $app"
    app_gate "$app" || continue
    for item in "${ELECTRON_SAFE[@]}"; do drop "$base/$item"; done
  done
}

m_test_browsers() {
  drop "$HOME/.cache/puppeteer"
  drop "$HOME/.cache/selenium"
  drop "$HOME/Library/Caches/ms-playwright"
}

codex_logs() {
  drop "$HOME/.codex/archived_sessions"
}

m_npm() { drop "$HOME/.npm/_cacache"; }
m_pip() { drop "$HOME/Library/Caches/pip"; }

m_uv() {
  if (( ! ESTIMATING )) && pgrep -x uv >/dev/null 2>&1; then echo "  skipped: a uv process is running"; SKIPPED="$SKIPPED${SKIPPED:+; }$CUR_ID (uv is running)"; return; fi
  drop "$HOME/.cache/uv"
}

m_pnpm() {
  command -v pnpm >/dev/null || { echo "  pnpm not installed"; return; }
  if (( APPLY )); then pnpm store prune 2>&1 | tail -2; else echo "  would run: pnpm store prune"; fi
}

m_brew_cache() {
  command -v brew >/dev/null || { echo "  Homebrew not installed"; return; }
  if (( APPLY )); then brew cleanup --prune=all 2>&1 | tail -1; else brew cleanup -n --prune=all 2>&1 | tail -2; fi
}

m_brew_autoremove() {
  command -v brew >/dev/null || { echo "  Homebrew not installed"; return; }
  if (( APPLY )); then brew autoremove 2>&1 | tail -3; else brew autoremove --dry-run 2>&1 | tail -10; fi
}

m_xcode() {
  drop "$HOME/Library/Developer/Xcode/DerivedData"
  if (( APPLY )); then
    xcrun simctl delete unavailable 2>&1 | tail -1
  else
    echo "  would run: xcrun simctl delete unavailable"
  fi
}

m_python_old() {
  local d v
  for d in "$HOME/Library/Python"/*/; do
    d="${d%/}"; v="$(basename "$d")"
    if [[ -d "/opt/homebrew/opt/python@$v" ]]; then echo "  keep $d (Python $v installed)"; continue; fi
    drop "$d"
  done
}

docker_ready() {
  command -v docker >/dev/null || { echo "  Docker not installed"; return 1; }
  docker info >/dev/null 2>&1 || { echo "  Docker is not running. Start it, then choose this again"; return 1; }
}

m_docker_prune() {
  docker_ready || return
  if (( APPLY )); then
    docker container prune -f | tail -1
    docker image prune -f | tail -1
    docker builder prune -f | tail -1
  else
    docker system df
    echo "  would prune: stopped containers, dangling images, build cache (volumes kept)"
  fi
}

m_docker_unused_images() {
  docker_ready || return
  if (( APPLY )); then docker image prune -a -f | tail -1; else echo "  would remove every image not used by a container"; fi
}

m_gradle_m2() { drop "$HOME/.gradle/caches"; drop "$HOME/.m2/repository"; }
m_ai_models() { drop "$HOME/.cache/huggingface"; drop "$HOME/.ollama/models"; }

m_system_caches() {
  if ! sudo -n true 2>/dev/null; then
    echo "  skipped: sudo needs a password. Run yourself: sudo find /Library/Caches -mindepth 1 -depth -delete"
    return
  fi
  if (( APPLY )); then
    local c
    for c in /Library/Caches/*; do sudo find "$c" -depth -delete 2>/dev/null; done
    echo "  cleared /Library/Caches"
  else
    echo "  would clear /Library/Caches ($(du -sh /Library/Caches 2>/dev/null | cut -f1))"
  fi
}

run_method() {
  case "$1" in
    browser-cache) browsers cache ;;
    browser-models) browsers models ;;
    editor-cache) editor_cache ;;
    editor-old-extensions) editor_old_extensions ;;
    electron-cache) electron_cache ;;
    test-browsers) m_test_browsers ;;
    chat-cache) chat_apps ;;
    user-caches) user_caches ;;
    updater-leftovers) updater_leftovers ;;
    codex-logs) codex_logs ;;
    npm-cache) m_npm ;;
    pnpm-prune) m_pnpm ;;
    uv-cache) m_uv ;;
    pip-cache) m_pip ;;
    brew-cache) m_brew_cache ;;
    brew-autoremove) m_brew_autoremove ;;
    xcode-derived) m_xcode ;;
    python-old) m_python_old ;;
    docker-prune) m_docker_prune ;;
    docker-unused-images) m_docker_unused_images ;;
    gradle-m2) m_gradle_m2 ;;
    ai-models) m_ai_models ;;
    system-caches) m_system_caches ;;
    trash) drop_children "$HOME/.Trash" ;;
  esac
}

list_methods() {
  echo "Cleanup checklist. Choose IDs, then: macos_clean.sh clean --only id1,id2 [--apply]"
  echo "Risk: low = cache or log that apps rebuild. medium = must be downloaded or rebuilt again, can be slow or large."
  echo "      high = hard to recover or wide effect; always needs extra confirmation and is never remembered."
  echo "Nothing is deleted by list, scan or ram. clean is a dry run unless you add --apply."
  local m id risk title effect saved mark
  saved=",$(saved_ids),"
  for m in "${METHODS[@]}"; do
    IFS='|' read -r id risk title effect <<< "$m"
    mark="   "; [[ "$saved" == *",$id,"* ]] && mark="[auto]"
    printf '[ ] %-22s %-7s %s %s\n        effect: %s\n' "$id" "$risk" "$mark" "$title" "$effect"
  done
  echo "([auto] = remembered for 'auto'. See: macos_clean.sh config show)"
}

scan() {
  section "Disk"
  df -h / | tail -1
  section "Main folders"
  du -sh "$HOME/Library" "$HOME/Library/Application Support" "$HOME/Library/Caches" \
         /Applications "$HOME/.cursor" "$HOME/.Trash" 2>/dev/null
  section "Application Support (top 15)"
  (cd "$HOME/Library/Application Support" && du -sh -- * 2>/dev/null | sort -rh | head -15)
  section "Developer app data (read-only)"
  local d
  for d in "$HOME/.cursor/extensions" "$HOME/.vscode/extensions" \
           "$HOME/Library/Application Support/Cursor" "$HOME/Library/Application Support/Code" \
           "$HOME/Library/Application Support/Windsurf" "$HOME/Library/Application Support/Postman" \
           "$HOME/Library/Application Support/discord" "$HOME/Library/Application Support/Notion" \
           "$HOME/Library/Application Support/JetBrains" "$HOME/Library/Caches/JetBrains" \
           "$HOME/Library/Application Support/Google/AndroidStudio"* "$HOME/.android" \
           "$HOME/Library/Developer/CoreSimulator" "$HOME/Library/Developer/Xcode/iOS DeviceSupport" \
           "$HOME/Library/Developer/Xcode/Archives" "$HOME/.ollama" "$HOME/.cache/huggingface" \
           "$HOME/.cache/puppeteer" "$HOME/Library/Caches/ms-playwright" "$HOME/.cache/uv" \
           "$HOME/Library/pnpm/store" "$HOME/.cargo/registry" "$HOME/.gradle" "$HOME/.m2"; do
    [[ -e "$d" ]] && du -sh "$d" 2>/dev/null
  done | sort -rh
  section "Wasted: obsolete editor extensions"
  local e ext obs name tot=0
  for e in "${EDITORS[@]}"; do
    IFS='|' read -r _ _ ext <<< "$e"
    obs="$ext/.obsolete"; [[ -f "$obs" ]] || continue
    while IFS= read -r name; do
      [[ -n "$name" && "$name" != */* && -d "$ext/$name" ]] && tot=$((tot + $(kb "$ext/$name")))
    done < <(grep -oE '"[^"]+":true' "$obs" | sed -E 's/^"([^"]+)":true$/\1/')
  done
  echo "  $((tot / 1024)) MB  (clean with: editor-old-extensions)"
  section "Wasted: editor workspaces whose folder is gone (report only)"
  local ws f path n=0 wkb=0
  for ws in "$HOME/Library/Application Support"/{Cursor,Code,Windsurf}/User/workspaceStorage/*/; do
    f="${ws}workspace.json"; [[ -f "$f" ]] || continue
    path="$(grep -oE '"folder": *"file://[^"]+"' "$f" | sed -E 's/.*file:\/\/(.*)"/\1/')"
    [[ -n "$path" ]] || continue
    path="$(printf '%b' "${path//%/\\x}")"
    [[ -d "$path" ]] || { n=$((n + 1)); wkb=$((wkb + $(kb "$ws"))); (( n <= 5 )) && echo "  missing: $path"; }
  done
  echo "  $n orphan workspace(s), $((wkb / 1024)) MB. They hold chat history and state, so they are never auto-cleaned."
  section "Wasted: project node_modules not touched for 90+ days (report only)"
  find "$HOME/Projects" -maxdepth 4 -name node_modules -type d -prune -mtime +90 2>/dev/null \
    | while read -r d; do echo "  $(du -sh "$d" 2>/dev/null | cut -f1)  $d"; done | sort -rh | head -15
  section "Running apps"
  local app
  for app in "Google Chrome" "Brave Browser" "Microsoft Edge" "Arc" "Comet" "CocCoc" \
             "Slack" "Zalo" "Dropbox" "Cursor"; do
    is_running "$app" && echo "  running: $app"
  done
  echo "  (end)"
}

# ram: read-only. RAM per app, orphan dev processes, tips for the apps that run.
ram() {
  section "Memory"
  echo "  total: $(( $(sysctl -n hw.memsize) / 1073741824 )) GB"
  memory_pressure 2>/dev/null | grep -i 'free percentage' | sed 's/^/  /'
  section "RAM by app (RSS, all processes of the app summed; top 12)"
  ps -axo rss=,comm= | awk '{
      r=$1; $1=""; n=$0; sub(/^ +/,"",n)
      if (match(n,/[^\/]+\.app/)) a=substr(n,RSTART,RLENGTH-4)
      else { m=split(n,p,"/"); a=p[m] }
      s[a]+=r }
    END { for (k in s) printf "%7d MB  %s\n", s[k]/1024, k }' | sort -rn | head -12
  section "Orphan dev processes (parent is launchd; may be left over)"
  ps -axo pid=,ppid=,rss=,command= | awk '$2==1 && $4 ~ /\/(node|tsserver|esbuild|vite|webpack|next-server|jest|gradle|java|python[0-9.]*|ruby|bun|deno)$/ \
      { printf "  pid %s  %d MB  %s\n", $1, $3/1024, substr($0, index($0,$4), 90) }' | head -15
  echo "  (end) Review each line. Quit with: kill PID (graceful). The script never kills."
  section "Tips for apps that run now"
  local pair app tip
  for pair in \
    "Google Chrome|Open Shift+Esc (Task Manager) and close the largest tabs. Turn on Settings > Performance > Memory Saver." \
    "Brave Browser|Turn on Memory Saver. Close the largest tabs in Task Manager." \
    "Microsoft Edge|Turn on Sleeping Tabs and Efficiency mode." \
    "Arc|Archive idle tabs. Lower the auto-archive time." \
    "Cursor|Run 'Developer: Show Running Extensions'. Disable slow ones. Close unused windows and workspaces." \
    "Visual Studio Code|Run 'Developer: Show Running Extensions'. Disable slow ones. Close unused windows." \
    "Docker Desktop|Settings > Resources: lower Memory. Stop containers you do not use." \
    "Slack|Quit it when not needed. Each Electron app carries its own Chromium." \
    "Discord|Quit it when not needed. Turn off hardware acceleration if it spikes." \
    "Zalo|Quit it when not needed." \
    "Postman|Close workspaces and tabs you do not use. Quit when idle." \
    "Notion|Quit it when not needed." \
    "Spotify|Quit it when not needed." \
    "Android Studio|Help > Change Memory Settings: lower the IDE heap. Close unused projects." \
    "IntelliJ IDEA|Help > Change Memory Settings: lower the IDE heap. Close unused projects." \
    "Simulator|Run: xcrun simctl shutdown all" \
    "Ollama|Run 'ollama ps' then 'ollama stop MODEL' to unload a model." ; do
    app="${pair%%|*}"; tip="${pair#*|}"
    is_running "$app" && printf '  %-18s %s\n' "$app" "$tip"
  done
  echo "  (end)"
}

bold() { if [[ -t 1 ]]; then printf '\033[1m%s\033[0m' "$*"; else printf '%s' "$*"; fi; }
fmt_kb() { local k="$1"; if (( k < 1024 )); then echo "${k} KB"; else echo "$((k / 1024)) MB"; fi; }
tool_ready() {
  case "$1" in
    pnpm-prune) command -v pnpm >/dev/null ;;
    brew-cache|brew-autoremove) command -v brew >/dev/null ;;
    docker-prune|docker-unused-images) command -v docker >/dev/null ;;
    *) return 0 ;;
  esac
}

# summary FREE_GAINED_KB: what was cleaned, per option, then what can still be cleaned.
summary() {
  local gained="$1" line id kb verb m est rows="" unknown="" note app blocked_here
  if (( APPLY )); then verb="Cleaned"; else verb="Would clean"; fi
  echo; echo "=============================================================="
  if (( APPLY )); then
    echo "  $(bold "DONE: removed about $((TOTAL_KB / 1024)) MB. Free space gained: $((gained / 1024)) MB.")"
  else
    echo "  $(bold "DRY RUN: would remove about $((TOTAL_KB / 1024)) MB. Nothing was deleted.")"
  fi
  echo "=============================================================="
  printf '  %-24s %-7s %s\n' "Option" "Risk" "$verb"
  while IFS='|' read -r id kb; do
    [[ -n "$id" ]] || continue
    if [[ "$SKIPPED" == *"$id ("* ]]; then
      printf '  %-24s %-7s %s\n' "$id" "$(risk_of "$id")" "skipped, data kept"; continue
    fi
    case " $TOOL_MANAGED " in
      *" $id "*) printf '  %-24s %-7s %s\n' "$id" "$(risk_of "$id")" "by the tool (see output above)" ;;
      *) printf '  %-24s %-7s %s\n' "$id" "$(risk_of "$id")" "$(fmt_kb "$kb")" ;;
    esac
  done <<< "$RESULTS"
  if [[ -n "$SKIPPED" ]]; then
    echo; echo "  Skipped, data kept: $SKIPPED"
  fi

  # Measure what is left, with a read-only pass over every option.
  local sA=$APPLY sT=$TOTAL_KB sQ=$QUIT
  APPLY=0 QUIT=0 ESTIMATING=1 BLOCKED=""
  for m in "${METHODS[@]}"; do
    id="${m%%|*}"
    if (( ! sA )) && selected "$id"; then continue; fi
    case " $TOOL_MANAGED " in
      *" $id "*) selected "$id" || { tool_ready "$id" && unknown="$unknown $id"; }; continue ;;
    esac
    CUR_ID="$id"; BLOCKED=""; TOTAL_KB=0
    run_method "$id" >/dev/null 2>&1
    est=$TOTAL_KB
    if (( est >= 1024 )); then
      note=""; [[ -n "$BLOCKED" ]] && note="  [quit first: $BLOCKED]"
      rows="$rows$id|$est|$note"$'\n'
    fi
  done
  APPLY=$sA TOTAL_KB=$sT QUIT=$sQ ESTIMATING=0

  section "Still cleanable (your choice)"
  if [[ -z "$rows" && -z "$unknown" ]]; then
    echo "  Nothing else of 1 MB or more was found."
  else
    local ids="" high=""
    printf '  %-24s %-7s %-10s %s\n' "Option" "Risk" "Size" "Effect"
    while IFS='|' read -r id kb note; do
      [[ -n "$id" ]] || continue
      printf '  %-24s %-7s %-10s %s%s\n' "$id" "$(risk_of "$id")" "$(fmt_kb "$kb")" "$(effect_of "$id" | sed 's/\. .*/./')" "$note"
      [[ "$(risk_of "$id")" == high ]] && high="$high${high:+,}$id" || ids="$ids${ids:+,}$id"
    done <<< "$rows"
    [[ -n "$unknown" ]] && echo "  Size not measured (tool-managed). Dry run each to see its size:$unknown"
    echo
    [[ -n "$ids" ]] && echo "  To clean more later: macos_clean.sh clean --only $ids   (dry run first)"
    [[ -n "$high" ]] && echo "  High risk ($high): choose it on its own. It needs an extra confirmation."
    echo "  To keep this data: do nothing. Nothing else is deleted."
  fi
}

clean() {
  if [[ -z "$ONLY" ]]; then
    echo "No methods chosen. Run 'macos_clean.sh list' and pass --only IDS." >&2
    exit 2
  fi
  local m id known found
  for id in ${ONLY//,/ }; do
    found=0
    for m in "${METHODS[@]}"; do [[ "${m%%|*}" == "$id" ]] && found=1; done
    (( found )) || { echo "unknown method ID: $id" >&2; exit 2; }
  done
  if (( APPLY && ! AUTO )); then
    consent "PLAN: these options delete data. Deleted items cannot be recovered." "$ONLY" || exit 1
  fi
  if (( APPLY )); then echo "CLEAN: applying"; else echo "CLEAN: dry run, nothing deleted (add --apply)"; fi
  local free_before free_after title k0 gained=0
  free_before=$(df -k / | awk 'NR==2{print $4}')
  for m in "${METHODS[@]}"; do
    id="${m%%|*}"
    selected "$id" || continue
    title="$(echo "$m" | cut -d'|' -f3)"
    section "$title"
    echo "  risk: $(risk_of "$id"). $(effect_of "$id")"
    CUR_ID="$id"; k0=$TOTAL_KB
    run_method "$id"
    RESULTS="$RESULTS$id|$((TOTAL_KB - k0))"$'\n'
  done
  section "Total"
  if (( APPLY )); then
    free_after=$(df -k / | awk 'NR==2{print $4}')
    echo "  removed about $((TOTAL_KB / 1024)) MB; free space gained $(( (free_after - free_before) / 1024 )) MB"
    log_run "$((TOTAL_KB / 1024))" "$(( (free_after - free_before) / 1024 ))"
    echo "  logged to $LOG"
    gained=$((free_after - free_before))
  else
    echo "  would remove about $((TOTAL_KB / 1024)) MB"
  fi
  summary "$gained"
}

config_cmd() {
  local id saved
  case "$SUB" in
    show)
      echo "Config file: $CONF"
      saved="$(saved_ids)"
      if [[ -z "$saved" ]]; then echo "  No remembered options. 'auto' will not run anything."
      else echo "  Remembered for auto ($(grep -m1 '^saved_at=' "$CONF" | cut -d= -f2-)):"; show_plan "$saved"; fi
      if [[ -f "$LOG" ]]; then echo "Last runs ($LOG):"; tail -5 "$LOG" | sed 's/^/  /'; else echo "No runs logged yet."; fi ;;
    save)
      [[ -n "$ONLY" ]] || { echo "Pass --only IDS to remember." >&2; exit 2; }
      for id in ${ONLY//,/ }; do
        risk_of "$id" >/dev/null 2>&1 || { echo "unknown method ID: $id" >&2; exit 2; }
        [[ "$(risk_of "$id")" == high ]] && { echo "REFUSED: '$id' is high risk and is never remembered." >&2; exit 2; }
      done
      consent "REMEMBER: 'auto --apply' will run these options WITHOUT asking again. You can undo this with: config clear" "$ONLY" || exit 1
      mkdir -p "$CONF_DIR" && chmod 700 "$CONF_DIR"
      printf 'auto=%s\nsaved_at=%s\n' "$ONLY" "$(date '+%Y-%m-%d %H:%M:%S')" > "$CONF" && chmod 600 "$CONF"
      echo "Saved to $CONF" ;;
    clear)
      rm -f -- "$CONF"; echo "Remembered options removed. History log kept: $LOG" ;;
    *) echo "usage: macos_clean.sh config show|save --only IDS|clear" >&2; exit 2 ;;
  esac
}

auto_cmd() {
  ONLY="$(saved_ids)"
  if [[ -z "$ONLY" ]]; then
    echo "No remembered options. Save some first: macos_clean.sh config save --only IDS" >&2; exit 2
  fi
  AUTO=1
  (( QUIT )) && { echo "note: --quit-apps is ignored in auto mode. Running apps are skipped."; QUIT=0; }
  echo "AUTO: running the options you saved on $(grep -m1 '^saved_at=' "$CONF" | cut -d= -f2-)"
  clean
}

case "$MODE" in
  list) list_methods ;;
  scan) scan ;;
  ram) ram ;;
  clean) clean ;;
  config) config_cmd ;;
  auto) auto_cmd ;;
  *) usage; exit 2 ;;
esac
