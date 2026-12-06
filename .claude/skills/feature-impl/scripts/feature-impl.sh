#!/usr/bin/env bash
# Deterministic half of the feature-impl skill: check the test setup, compile, run tests,
# run the full build, and smoke-test the deployed feature on Tomcat.
# The code itself is written by Claude following the skill's SKILL.md.
#
# Usage: feature-impl.sh <command> [args]
#   preflight                 check JDK 25 + pom test setup (junit-jupiter, surefire); prints MISSING: lines
#   compile                   compile main + test sources                -> COMPILE_OK
#   test [Class[#method]]     run all tests or a selection               -> TEST_OK <summary>
#   verify                    clean package incl. all tests (the WAR)    -> VERIFY_OK <war>
#   smoke <path> [curl args]  deploy to Tomcat, request /<ctx>/<path>, print status + body, stop Tomcat
#                             (one call; Tomcat is always stopped again, even on failure)
#   guard                     Stop hook: block Claude's first stop while `verify` fails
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

# Print the failing tests from the surefire reports: test name + first line of the failure message.
failures() {
  local f
  for f in target/surefire-reports/*.txt; do
    [[ -f "$f" ]] || continue
    grep -qE 'FAILURE|ERROR' "$f" && sed -n '1,40p' "$f"
  done
}

summary() {
  # "Tests run: N, Failures: F, Errors: E, Skipped: S" summed over all report files.
  awk -F'[:,]' '/^Tests run:/ {r+=$2; f+=$4; e+=$6; s+=$8}
    END {printf "tests=%d failures=%d errors=%d skipped=%d\n", r, f, e, s}' \
    target/surefire-reports/*.txt 2>/dev/null || echo "tests=0"
}

cmd_preflight() {
  local missing=0
  [[ -n "$JAVA_HOME" ]] && "$JAVA_HOME/bin/java" -version 2>&1 | grep -q '"25' \
    || { echo "MISSING: JDK 25 (JAVA_HOME=$JAVA_HOME)"; missing=1; }
  grep -q '<artifactId>junit-jupiter</artifactId>' pom.xml \
    || { echo "MISSING: org.junit.jupiter:junit-jupiter (test scope; use the junit-bom 6.1.3 in dependencyManagement)"; missing=1; }
  grep -q '<artifactId>maven-surefire-plugin</artifactId>' pom.xml \
    || { echo "MISSING: org.apache.maven.plugins:maven-surefire-plugin 3.6.1 in <build><plugins>"; missing=1; }
  grep -q 'jakarta.servlet-api' pom.xml || { echo "MISSING: jakarta.servlet-api (provided)"; missing=1; }
  [[ $missing -eq 0 ]] && echo "PREFLIGHT_OK"
  return 0
}

cmd_compile() {
  info "compiling main + test sources"
  ./mvnw -q test-compile || die "compilation failed (see errors above)"
  echo "COMPILE_OK"
}

cmd_test() {
  local sel=()
  [[ $# -gt 0 ]] && sel=("-Dtest=$1" "-Dsurefire.failIfNoSpecifiedTests=false")
  info "running tests ${1:-(all)}"
  if ./mvnw -q test "${sel[@]}" >/dev/null 2>&1; then
    echo "TEST_OK $(summary)"
  else
    failures
    echo "$(summary)"
    die "tests failed (or did not compile: run compile)"
  fi
}

cmd_verify() {
  local ctx
  info "clean package (compile + all tests + WAR)"
  if ! ./mvnw -q clean package >/dev/null 2>&1; then
    # Rerun compile to surface compiler errors, or list failing tests.
    ./mvnw -q test-compile 2>&1 | grep -E 'ERROR|error:' | head -20 || true
    failures
    die "verify failed"
  fi
  ctx="$(sed -n 's:.*<finalName>\(.*\)</finalName>.*:\1:p' pom.xml | head -1)"
  echo "VERIFY_OK target/${ctx}.war $(summary)"
}

cmd_smoke() {
  [[ $# -ge 1 ]] || die "usage: smoke <path-after-context> [curl args]"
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
  curl -s -i --max-time 15 "$@" "$base/$path" | head -40
  echo
  echo "SMOKE_OK $base/$path"
}

cmd_guard() {
  local input; input="$(cat || true)"
  # Second stop attempt: never loop, let Claude report the failure.
  grep -Eq '"stop_hook_active"[[:space:]]*:[[:space:]]*true' <<<"$input" && exit 0
  local out
  if ! out="$(cmd_verify 2>&1)"; then
    out="$(tail -25 <<<"$out" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\n' ' ')"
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
  *) sed -n '2,16p' "$0"; exit 1 ;;
esac
