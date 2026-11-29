#!/bin/zsh
# Canonical launcher: rebuilds the app only when sources changed, then opens it.
# A double-clicked .command has a minimal environment, so set PATH explicitly.
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin:$PATH"

PROJECT_DIR="${0:A:h:h}"
APP="$PROJECT_DIR/build/Productivity Timer.app"
BUNDLE_ID=local.productivity-timer
STATE_DIR="$PROJECT_DIR/build/.launcher"
STAMP="$STATE_DIR/last-build-ok"
LOCK_DIR="$STATE_DIR/build.lock"
LOG="$STATE_DIR/last-build.log"
PROC_PATTERN="Productivity Timer.app/Contents/MacOS/ProductivityTimer"

HAVE_LOCK=0
release_lock() {
  # Only remove the lock if this process created it.
  if (( HAVE_LOCK )); then
    rm -rf "$LOCK_DIR"
    HAVE_LOCK=0
  fi
}
trap release_lock EXIT

# Show a macOS notification (escape backslashes, then double quotes).
notify() {
  local m=$1
  m=${m//\\/\\\\}
  m=${m//\"/\\\"}
  osascript -e "display notification \"$m\" with title \"Productivity Timer\"" >/dev/null 2>&1 || true
}

# Content hash over the build inputs: sorted "<relpath> <sha256>" lines, hashed again.
source_hash() {
  cd "$PROJECT_DIR" || return 1
  {
    print -r -- "Package.swift"
    [[ -f Package.resolved ]] && print -r -- "Package.resolved"
    [[ -d Sources ]] && find Sources -type f ! -name .DS_Store -print
    print -r -- "scripts/build-app.sh"
  } | LC_ALL=C sort | while IFS= read -r f; do
    printf '%s %s\n' "$f" "$(shasum -a 256 < "$f" | awk '{print $1}')"
  done | shasum -a 256 | awk '{print $1}'
}

# Succeeds when the app must be (re)built for the given hash.
need_build() {
  [[ -d "$APP" && -f "$STAMP" && "$(<"$STAMP")" == "$1" ]] && return 1
  return 0
}

# Take the mkdir-based lock; remove stale locks; wait up to 10 minutes.
acquire_lock() {
  local waited=0 pid
  mkdir -p "$STATE_DIR"
  while ! mkdir "$LOCK_DIR" 2>/dev/null; do
    pid="$(cat "$LOCK_DIR/pid" 2>/dev/null)"
    if [[ -z "$pid" ]]; then
      # Holder may not have written its pid yet; give it a moment before calling it stale.
      sleep 1
      pid="$(cat "$LOCK_DIR/pid" 2>/dev/null)"
    fi
    if [[ -z "$pid" ]] || ! kill -0 "$pid" 2>/dev/null; then
      echo "Removing stale build lock."
      rm -rf "$LOCK_DIR"
      continue
    fi
    if (( waited >= 600 )); then
      echo "Another build (pid $pid) is still running after 10 minutes; giving up."
      return 1
    fi
    (( waited == 0 )) && echo "Waiting for another build (pid $pid)…"
    sleep 1
    (( waited++ ))
  done
  HAVE_LOCK=1
  echo $$ > "$LOCK_DIR/pid"
}

built=0
HASH="$(source_hash)"

if need_build "$HASH"; then
  if ! acquire_lock; then
    notify "Another build is still running; gave up waiting."
    echo "Press any key to close"
    read -k 1 -s || true
    exit 1
  fi

  # Another launcher may have just built the same sources while we waited.
  if need_build "$HASH"; then
    echo "Source changed - building…"
    mkdir -p "$STATE_DIR"
    bash "$PROJECT_DIR/scripts/build-app.sh" 2>&1 | tee "$LOG"
    build_status=${pipestatus[1]}
    if (( build_status != 0 )); then
      echo
      tail -n 40 "$LOG"
      notify "Build failed. See build/.launcher/last-build.log"
      echo "Build failed. Press any key to close"
      read -k 1 -s || true
      exit 1
    fi
    print -r -- "$HASH" > "$STAMP"
    notify "Productivity Timer rebuilt."
    built=1
  fi
  release_lock
fi

# After a rebuild, quit a still-running old instance so the new one launches.
if (( built )) && pgrep -f "$PROC_PATTERN" >/dev/null 2>&1; then
  echo "Quitting running instance…"
  osascript -e 'tell application id "local.productivity-timer" to quit' >/dev/null 2>&1 || true
  for _ in {1..20}; do
    pgrep -f "$PROC_PATTERN" >/dev/null 2>&1 || break
    sleep 0.5
  done
  if pgrep -f "$PROC_PATTERN" >/dev/null 2>&1; then
    echo "Note: old instance is still running; continuing."
  fi
fi

open "$APP"
exit 0
