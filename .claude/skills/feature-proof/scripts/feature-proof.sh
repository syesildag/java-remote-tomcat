#!/usr/bin/env bash
# Deterministic half of the feature-proof skill: smoke-test an HTTP-visible feature on Tomcat.
# The browser and live-debug checks are driven by the playwright and batch-debug skills (see SKILL.md).
#
# Usage: feature-proof.sh <command> [args]
#   smoke [--expect N] <path> [curl args]
#                             deploy to Tomcat, request /<ctx>/<path>, print status + body, stop Tomcat
#                             (one call; Tomcat is always stopped again, even on failure). Fails unless
#                             the status is 2xx/3xx, or exactly N with --expect   -> SMOKE_OK HTTP <code>
#
# Uses the tomcat skill's script (and .claude/tomcat.env) for build/deploy/start/stop, so all skills
# target the same Tomcat.

set -euo pipefail

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(pwd)}"
cd "$PROJECT_DIR"
TD=".claude/skills/tomcat/scripts/tomcat.sh"

if [[ -z "${JAVA_HOME:-}" && -x /usr/libexec/java_home ]]; then
  JAVA_HOME="$(/usr/libexec/java_home -v 25 2>/dev/null || true)"
fi
export JAVA_HOME

die()  { echo "ERROR: $*" >&2; exit 1; }
info() { echo "==> $*"; }

[[ -f pom.xml ]] || die "run from the Maven project root (no pom.xml in $PROJECT_DIR)"

cmd_smoke() {
  local expect=""
  if [[ "${1:-}" == --expect ]]; then
    [[ "${2:-}" =~ ^[1-5][0-9][0-9]$ ]] || die "usage: smoke [--expect <http-status>] <path> [curl args]"
    expect="$2"; shift 2
  fi
  [[ $# -ge 1 ]] || die "usage: smoke [--expect <http-status>] <path-after-context> [curl args]"
  local path="${1#/}"; shift
  [[ -x "$TD" ]] || die "tomcat skill script not found at $TD (needed for deploy)"
  "$TD" build >/dev/null
  trap '"$TD" down >/dev/null 2>&1 || true' EXIT   # always stop Tomcat again
  local up base
  up="$("$TD" up 2>&1)" || { echo "$up" | tail -30; die "Tomcat deploy/start failed"; }
  grep -E 'SEVERE|Exception' <<<"$up" || true          # deployment problems are often the real bug
  base="$(sed -n 's/^UP_OK http=\([^ ]*\).*/\1/p' <<<"$up")"; base="${base%/}"
  [[ -n "$base" ]] || die "could not read the base URL from: $up"
  info "request $base/$path"
  # Response to a file, then print from it: piping curl into head could SIGPIPE curl (exit 23) under pipefail.
  local resp code rc=0
  resp="$(mktemp)"
  code="$(curl -s -i --max-time 15 -o "$resp" -w '%{http_code}' "$@" "$base/$path")" || rc=$?
  head -40 "$resp"; echo; rm -f "$resp"
  [[ $rc -eq 0 ]] || die "curl failed (exit $rc) for $base/$path"
  if [[ -n "$expect" ]]; then
    [[ "$code" == "$expect" ]] || die "HTTP $code, expected $expect, for $base/$path"
  elif [[ ! "$code" =~ ^[23] ]]; then
    die "HTTP $code for $base/$path (pass --expect $code if that status is the intended behaviour)"
  fi
  echo "SMOKE_OK HTTP $code $base/$path"
}

case "${1:-}" in
  smoke) shift; cmd_smoke "$@" ;;
  *) sed -n '2,/^$/p' "$0"; exit 1 ;;
esac
