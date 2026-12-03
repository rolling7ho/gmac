#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
EVIDENCE_ROOT="$REPO_ROOT/.build/verify-evidence"
PID_FILE="$EVIDENCE_ROOT/.launched.pid"
APP_BUNDLE="/Applications/Gmac.app"
APP_BIN="$APP_BUNDLE/Contents/MacOS/Gmac"
BUNDLE_ID="com.rolling7ho.Gmac"

export PATH="$HOME/.local/bin:$PATH"

require_cua_driver() {
  if ! command -v cua-driver >/dev/null 2>&1; then
    echo "error: cua-driver not found on PATH or in $HOME/.local/bin" >&2
    exit 1
  fi
}

find_gmac_window_json() {
  cua-driver call list_windows '{"app":"Gmac"}' 2>/dev/null | node -e '
    let raw = "";
    process.stdin.on("data", (d) => (raw += d));
    process.stdin.on("end", () => {
      try {
        const parsed = JSON.parse(raw);
        const windows = Array.isArray(parsed) ? parsed : (parsed.windows || []);
        const win = windows.find((w) => w && w.kind !== "window_sharing_indicator" && w.layer === 0 && typeof w.pid === "number" && typeof w.window_id === "number");
        if (win) {
          process.stdout.write(JSON.stringify({ pid: win.pid, window_id: win.window_id, title: win.title || "" }));
          process.exit(0);
        }
      } catch {}
      process.exit(1);
    });
  '
}

cmd_doctor() {
  require_cua_driver
  echo "=== cua-driver doctor ==="
  cua-driver doctor

  echo "=== cua-driver permissions ==="
  local perm_out
  perm_out="$(cua-driver permissions status 2>&1 || true)"
  echo "$perm_out"

  echo "=== Gmac bundle ==="
  if [ -x "$APP_BIN" ]; then
    echo "ok: $APP_BIN"
  else
    echo "missing: $APP_BIN (run cd app && bash scripts/install-local.sh)" >&2
    exit 1
  fi

  echo "=== Gmac windows ==="
  if win_json="$(find_gmac_window_json)"; then
    echo "open: $win_json"
  else
    echo "closed: no Gmac window currently open"
  fi

  if echo "$perm_out" | grep -q "❌ off"; then
    echo "error: Accessibility or Screen Recording permission is off. Run cua-driver permissions grant." >&2
    exit 2
  fi
}

cmd_launch() {
  require_cua_driver
  if [ ! -x "$APP_BIN" ]; then
    echo "error: $APP_BIN not found. Build with: cd app && bash scripts/install-local.sh" >&2
    exit 1
  fi

  mkdir -p "$EVIDENCE_ROOT"

  if win_json="$(find_gmac_window_json)"; then
    echo "already running: $win_json"
    return 0
  fi

  local launched_pid=""
  local existing_pid=""
  existing_pid="$(pgrep -x Gmac | head -n 1 || true)"

  if [ -z "$existing_pid" ]; then
    "$APP_BIN" >/dev/null 2>&1 &
    launched_pid="$!"
    echo "$launched_pid" > "$PID_FILE"
  else
    cua-driver call launch_app "{\"bundle_id\":\"$BUNDLE_ID\"}" >/dev/null
  fi

  local attempt=0
  while [ "$attempt" -lt 30 ]; do
    if win_json="$(find_gmac_window_json)"; then
      echo "$win_json"
      return 0
    fi
    attempt=$((attempt + 1))
    sleep 0.5
  done

  echo "error: Gmac window did not appear within 15 seconds" >&2
  exit 1
}

cmd_screenshot() {
  local out_path="${1:-}"
  if [ -z "$out_path" ]; then
    echo "usage: $0 screenshot <out-path>" >&2
    exit 2
  fi
  require_cua_driver
  mkdir -p "$(dirname "$out_path")"

  local win_json
  if ! win_json="$(find_gmac_window_json)"; then
    echo "error: no open Gmac window found" >&2
    exit 1
  fi

  local pid wid
  pid="$(node -e "const d = JSON.parse(process.argv[1]); process.stdout.write(String(d.pid));" "$win_json")"
  wid="$(node -e "const d = JSON.parse(process.argv[1]); process.stdout.write(String(d.window_id));" "$win_json")"

  cua-driver call get_window_state "{\"pid\":$pid,\"window_id\":$wid,\"include_accessibility_tree\":false}" --screenshot-out-file "$out_path" >/dev/null
  echo "saved: $out_path"
}

cmd_cleanup() {
  if [ ! -f "$PID_FILE" ]; then
    echo "no launched Gmac PID recorded; nothing to stop"
    return 0
  fi

  local pid
  pid="$(cat "$PID_FILE" 2>/dev/null || true)"
  rm -f "$PID_FILE"

  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    kill "$pid" 2>/dev/null || true
    sleep 0.5
    if kill -0 "$pid" 2>/dev/null; then
      kill -9 "$pid" 2>/dev/null || true
    fi
    echo "stopped verification Gmac PID $pid"
  else
    echo "recorded PID already exited"
  fi
}

case "${1:-}" in
  doctor)
    cmd_doctor
    ;;
  launch)
    cmd_launch
    ;;
  screenshot)
    cmd_screenshot "${2:-}"
    ;;
  cleanup)
    cmd_cleanup
    ;;
  *)
    echo "usage: $0 {doctor|launch|screenshot <out-path>|cleanup}" >&2
    exit 2
    ;;
esac
