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
"user-caches|low|User caches and logs (~/Library/Caches, ~/Library/Logs)|Apps rebuild their caches. Running apps may show one-time errors. Browser, Slack and Zalo folders are handled by their own methods."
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

Options:
  --apply        actually delete (default is a dry run)
  --quit-apps    with --apply: quit running browsers and chat apps first (graceful, never force)
EOF
}

MODE="${1:-}"
[[ $# -gt 0 ]] && shift
APPLY=0 QUIT=0 ONLY=""
while (( $# )); do
  case "$1" in
    --apply) APPLY=1 ;;
    --quit-apps) QUIT=1 ;;
    --only) ONLY="${2:-}"; shift ;;
    *) echo "unknown option: $1" >&2; usage; exit 2 ;;
  esac
  shift
done

TOTAL_KB=0
section() { echo; echo "== $1"; }
kb() { [[ -e "$1" ]] || { echo 0; return; }; du -sk "$1" 2>/dev/null | awk '{print $1+0}'; }
is_running() { pgrep -f "/$1.app/" >/dev/null 2>&1; }
selected() { [[ ",$ONLY," == *",$1,"* ]]; }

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
  if is_running "$1" && (( QUIT && APPLY )); then
    osascript -e "quit app \"$1\"" >/dev/null 2>&1
    sleep 2
  fi
  if is_running "$1"; then
    echo "  skipped: $1 is running (quit it, or use --quit-apps --apply)"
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
  if pgrep -x uv >/dev/null 2>&1; then echo "  skipped: a uv process is running"; return; fi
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
  local m id risk title effect
  for m in "${METHODS[@]}"; do
    IFS='|' read -r id risk title effect <<< "$m"
    printf '[ ] %-22s %-7s %s\n        effect: %s\n' "$id" "$risk" "$title" "$effect"
  done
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
  if (( APPLY )); then echo "CLEAN: applying"; else echo "CLEAN: dry run, nothing deleted (add --apply)"; fi
  local free_before free_after title
  free_before=$(df -k / | awk 'NR==2{print $4}')
  for m in "${METHODS[@]}"; do
    id="${m%%|*}"
    selected "$id" || continue
    title="$(echo "$m" | cut -d'|' -f3)"
    section "$title"
    run_method "$id"
  done
  section "Total"
  if (( APPLY )); then
    free_after=$(df -k / | awk 'NR==2{print $4}')
    echo "  removed about $((TOTAL_KB / 1024)) MB; free space gained $(( (free_after - free_before) / 1024 )) MB"
  else
    echo "  would remove about $((TOTAL_KB / 1024)) MB"
  fi
}

case "$MODE" in
  list) list_methods ;;
  scan) scan ;;
  ram) ram ;;
  clean) clean ;;
  *) usage; exit 2 ;;
esac
