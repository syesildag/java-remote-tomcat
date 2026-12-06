#!/usr/bin/env bash
# Deterministic half of the feature-impl skill: check the test setup, compile, run tests,
# run the full build, and smoke-test the deployed feature on Tomcat.
# The code itself is written by Claude following the skill's SKILL.md.
#
# Usage: feature-impl.sh <command> [args]
#   preflight                 check JDK 25 + pom test setup (junit-jupiter, surefire); prints MISSING: lines
#   compile                   compile main + test sources                -> COMPILE_OK
#   test [Class[#method]]     run all tests or a selection               -> TEST_OK <summary>
#   verify                    clean package of all modules incl. tests   -> VERIFY_OK <war> <jars...>
#   smoke [--expect N] <path> [curl args]
#                             deploy to Tomcat, request /<ctx>/<path>, print status + body, stop Tomcat
#                             (one call; Tomcat is always stopped again, even on failure). Fails unless
#                             the status is 2xx/3xx, or exactly N with --expect   -> SMOKE_OK HTTP <code>
#   guard                     Stop hook: block Claude's first stop while `verify` fails, but only during a
#                             feature-impl run (see "Run marker" below)
#
# Run marker: preflight, compile and test mark a feature-impl run as active; a successful verify ends it. The guard
# acts only while a run is active (and the marker is under 6 hours old), so it never runs `clean package` in other
# sessions: that would wipe target/classes under an attached debugger and break VS Code's hot code replace.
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

# Multi-module (root pom = parent): every module writes its own target/surefire-reports, and settings
# (junit-bom, surefire, servlet-api) can sit in the parent or a module, so look at all of them.
# grep the files directly: `cat ... | grep -q` fails under pipefail when grep exits early and cat gets SIGPIPE.
in_poms() { grep -qs -- "$1" pom.xml */pom.xml; }

# Outside $TMPDIR on purpose: the Stop hook and Claude's Bash calls can see different TMPDIRs.
STATE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/feature-impl/$(basename "$PROJECT_DIR")-$(printf %s "$PROJECT_DIR" | cksum | cut -d' ' -f1)"
RUN_MARKER="$STATE_DIR/run-active"
run_start()  { mkdir -p "$STATE_DIR" && touch "$RUN_MARKER"; }
run_end()    { rm -f "$RUN_MARKER"; }
run_active() { [[ -n "$(find "$RUN_MARKER" -mmin -360 2>/dev/null)" ]]; }

# Existing surefire report files of the root project and all modules (none -> nothing printed).
reports() {
  local f
  for f in target/surefire-reports/*.txt */target/surefire-reports/*.txt; do
    [[ -f "$f" ]] && echo "$f"
  done
  return 0
}

# Print the failing tests from the surefire reports: test name + first line of the failure message.
failures() {
  local f
  for f in $(reports); do
    grep -qE 'FAILURE|ERROR' "$f" && sed -n '1,40p' "$f"
  done
}

summary() {
  # "Tests run: N, Failures: F, Errors: E, Skipped: S" summed over all report files.
  # Explicit file list: BSD awk aborts on a missing file, so an unmatched glob must never reach it.
  local files; files="$(reports)"
  [[ -n "$files" ]] || { echo "tests=0"; return 0; }
  # shellcheck disable=SC2086  # report paths contain no spaces (module dirs + class names)
  awk -F'[:,]' '/^Tests run:/ {r+=$2; f+=$4; e+=$6; s+=$8}
    END {printf "tests=%d failures=%d errors=%d skipped=%d\n", r, f, e, s}' $files
}

cmd_preflight() {
  run_start
  local missing=0
  [[ -n "$JAVA_HOME" ]] && "$JAVA_HOME/bin/java" -version 2>&1 | grep -q '"25' \
    || { echo "MISSING: JDK 25 (JAVA_HOME=$JAVA_HOME)"; missing=1; }
  in_poms '<artifactId>junit-jupiter</artifactId>' \
    || { echo "MISSING: org.junit.jupiter:junit-jupiter (test scope; use the junit-bom 6.1.3 in dependencyManagement)"; missing=1; }
  in_poms '<artifactId>maven-surefire-plugin</artifactId>' \
    || { echo "MISSING: org.apache.maven.plugins:maven-surefire-plugin 3.6.1 in <build><plugins>"; missing=1; }
  in_poms 'jakarta.servlet-api' || { echo "MISSING: jakarta.servlet-api (provided)"; missing=1; }
  [[ $missing -eq 0 ]] && echo "PREFLIGHT_OK"
  return 0
}

cmd_compile() {
  run_start
  info "compiling main + test sources"
  ./mvnw -q test-compile || die "compilation failed (see errors above)"
  echo "COMPILE_OK"
}

cmd_test() {
  run_start
  local sel=()
  [[ $# -gt 0 ]] && sel=("-Dtest=$1" "-Dsurefire.failIfNoSpecifiedTests=false")
  info "running tests ${1:-(all)}"
  # Reports from earlier runs would be summed in and shown as current failures.
  rm -rf target/surefire-reports */target/surefire-reports
  # ${sel[@]+...}: bash 3.2 (macOS /bin/bash) treats an empty array as unbound under set -u.
  if ./mvnw -q test ${sel[@]+"${sel[@]}"} >/dev/null 2>&1; then
    echo "TEST_OK $(summary)"
  else
    failures
    echo "$(summary)"
    die "tests failed (or did not compile: run compile)"
  fi
}

cmd_verify() {
  local war jars
  info "clean package (compile + all tests + WAR + jars)"
  if ! ./mvnw -q clean package >/dev/null 2>&1; then
    # Rerun compile to surface compiler errors, or list failing tests.
    ./mvnw -q test-compile 2>&1 | grep -E 'ERROR|error:' | head -20 || true
    failures
    die "verify failed"
  fi
  war="$(ls target/*.war */target/*.war 2>/dev/null | head -1 || true)"
  jars="$(ls */target/*.jar 2>/dev/null | tr '\n' ' ' || true)"
  run_end   # the build is green: the feature-impl run is complete as far as the guard is concerned
  echo "VERIFY_OK ${war:-no-war} ${jars}$(summary)"
}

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

cmd_guard() {
  local input; input="$(cat || true)"
  # Second stop attempt: never loop, let Claude report the failure.
  grep -Eq '"stop_hook_active"[[:space:]]*:[[:space:]]*true' <<<"$input" && exit 0
  # Not inside a feature-impl run (none started, finished with VERIFY_OK, or abandoned > 6 h ago): do nothing.
  run_active || exit 0
  local out
  if ! out="$(cmd_verify 2>&1)"; then
    # JSON strings may not contain raw control characters: surefire stack traces start with tabs.
    out="$(tail -25 <<<"$out" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\t\r\n' '   ' | tr -d '\000-\037\177')"
    printf '{"decision":"block","reason":"feature-impl guard: ./mvnw clean package fails. Fix it before reporting, then run verify again. Output: %s"}\n' "$out"
  fi
  exit 0
}

case "${1:-}" in
  preflight) cmd_preflight ;;
  compile)   cmd_compile ;;
  test)      shift; cmd_test "$@" ;;
  verify)    cmd_verify ;;
  smoke)     shift; cmd_smoke "$@" ;;
  guard)     cmd_guard ;;
  *) sed -n '2,18p' "$0"; exit 1 ;;
esac
