#!/usr/bin/env bash
# Stop hook of the tomcat-debug skill. Everything else (build, deploy, start --debug, request, stop)
# lives in the tomcat skill's script, which this calls.
#
# Usage: tomcat-debug.sh guard
#   Reads the hook JSON on stdin. If the Tomcat that tomcat-debug started (start --debug) is still running
#   and not kept, block Claude's first stop so it finishes the debug cleanup; on the second stop, stop it.
#   A Tomcat started any other way (the tomcat skill's up/start, or not by these scripts) is never touched.
# Must never fail: a non-zero exit would surface as a hook error, and exit 2 would block Claude from stopping.

set -uo pipefail

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(pwd)}"
cd "$PROJECT_DIR" || exit 0
TOMCAT=".claude/skills/tomcat/scripts/tomcat.sh"

cmd_guard() {
  local input state; input="$(cat || true)"
  [[ -x "$TOMCAT" ]] || exit 0
  state="$("$TOMCAT" state 2>/dev/null)" || exit 0
  case "$state" in
    "STATE debug")   ;;
    "STATE stopped") "$TOMCAT" down >/dev/null 2>&1; exit 0 ;;   # just close a leftover ssh tunnel
    *)               exit 0 ;;                                   # kept, or a server tomcat-debug did not start
  esac
  if ! grep -Eq '"stop_hook_active"[[:space:]]*:[[:space:]]*true' <<<"$input"; then
    # First stop attempt: hand control back so Claude resumes the paused thread and detaches.
    printf '%s\n' '{"decision":"block","reason":"Tomcat is still running. Finish tomcat-debug step 6 (continue_execution, response, clear_all_breakpoints, stop_debugging, then tomcat.sh stop). If the user asked to keep it running, run tomcat.sh keep instead."}'
    exit 0
  fi
  "$TOMCAT" down >/dev/null 2>&1   # second attempt: clean up ourselves, never loop
  exit 0
}

case "${1:-}" in
  guard) cmd_guard ;;
  *) sed -n '2,9p' "$0"; exit 1 ;;
esac
