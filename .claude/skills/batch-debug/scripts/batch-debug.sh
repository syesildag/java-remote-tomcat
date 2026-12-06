#!/usr/bin/env bash
# The batch-debug skill's shell side: build the batch module and run one job under JDWP through the generic
# com.example.batch.BatchReplay launcher, so the job and its arguments come from the command line, never from launch.json.
# The debugger side (breakpoints, attach via the "Attach to Batch" launch config, inspection) is debugmcp's.
#
# Usage: batch-debug.sh <command> [args]
#   build                    ./mvnw -q package -pl <batch module> -am -DskipTests (a failing test must not block debugging it)
#   start <Job> [args...]    run java -agentlib:jdwp=...,suspend=y,address=localhost:$BATCH_JPDA_PORT -cp <jar> BatchReplay <Job> [args...]
#                            detached; returns once JDWP listens. The JVM waits for the debugger before running main().
#                            Fails if a job started by this script is still alive or the port is taken.
#   state                    STATE none | alive pid=N | exited code=N
#   output [wait-seconds]    wait up to N s (default 10) for the job to end, then print its stdout+stderr and BATCH_EXIT=<code>
#                            (BATCH_EXIT=running if it hasn't ended)
#   stop                     kill the job's JVM if still alive (a suspended JVM never ends on its own)
#   guard                    Stop hook: reads hook JSON on stdin; if the job is still alive, block the first stop so Claude
#                            releases and detaches, kill it on the second. Never fails.
#
# Settings (environment, all optional):
#   BATCH_DIR        batch module directory, relative to the project root   default: batch
#   BATCH_JPDA_PORT  JDWP port, bound to localhost only (JDWP has no auth)  default: 8001 (Tomcat's is 8000);
#                    must match "port" of "Attach to Batch" in .vscode/launch.json
#   BATCH_MAIN       launcher class                                          default: com.example.batch.BatchReplay
#   JAVA_HOME        default: /usr/libexec/java_home -v 25
# Classpath = the module's jar only: the batch module has no runtime dependencies. Add them here when it gets some.

set -uo pipefail

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(pwd)}"
cd "$PROJECT_DIR" || exit 1
BATCH_DIR="${BATCH_DIR:-batch}"
BATCH_JPDA_PORT="${BATCH_JPDA_PORT:-8001}"
BATCH_MAIN="${BATCH_MAIN:-com.example.batch.BatchReplay}"
# Outside $TMPDIR on purpose: the Stop hook and Claude's Bash calls can see different TMPDIRs.
STATE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/batch-debug/$(basename "$PROJECT_DIR")-$(printf %s "$PROJECT_DIR" | cksum | cut -d' ' -f1)"
LOG="$STATE_DIR/job.log"; PID_FILE="$STATE_DIR/job.pid"; EXIT_FILE="$STATE_DIR/job.exit"
mkdir -p "$STATE_DIR"

if [[ -z "${JAVA_HOME:-}" && -x /usr/libexec/java_home ]]; then
  JAVA_HOME="$(/usr/libexec/java_home -v 25 2>/dev/null || true)"
fi
export JAVA_HOME

die() { echo "ERROR: $*" >&2; exit 1; }

job_pid()   { [[ -s "$PID_FILE" ]] && cat "$PID_FILE"; }
job_alive() { local p; p="$(job_pid)" && [[ -n "$p" ]] && kill -0 "$p" 2>/dev/null; }

jar_path() {
  local name
  name="$(sed -n 's:.*<finalName>\(.*\)</finalName>.*:\1:p' "$BATCH_DIR/pom.xml" | head -1)"
  [[ -n "$name" ]] || name="$(sed -n '/<parent>/,/<\/parent>/!s:.*<artifactId>\(.*\)</artifactId>.*:\1:p' "$BATCH_DIR/pom.xml" | head -1)"
  echo "$BATCH_DIR/target/$name.jar"
}

cmd_build() {
  [[ -f "$BATCH_DIR/pom.xml" ]] || die "no $BATCH_DIR/pom.xml (set BATCH_DIR)"
  ./mvnw -q package -pl "$BATCH_DIR" -am -DskipTests || die "build failed (compiler errors above)"
  echo "BUILD_OK $(jar_path)"
}

cmd_start() {
  [[ $# -ge 1 ]] || die "usage: start <Job> [args...]"
  job_alive && die "a job is still alive (pid $(job_pid)); run stop first"
  local jar; jar="$(jar_path)"
  [[ -f "$jar" ]] || die "$jar missing; run build first"
  [[ -x "$JAVA_HOME/bin/java" ]] || die "no java in JAVA_HOME=$JAVA_HOME (need JDK 25)"
  if lsof -nP -iTCP:"$BATCH_JPDA_PORT" -sTCP:LISTEN >/dev/null 2>&1; then
    die "port $BATCH_JPDA_PORT already in use: $(lsof -nP -iTCP:"$BATCH_JPDA_PORT" -sTCP:LISTEN | tail -1)"
  fi
  rm -f "$PID_FILE" "$EXIT_FILE"; : > "$LOG"
  # The wrapper records the JVM's pid and, when it ends, its exit code (lost otherwise: nobody waits for a detached job).
  nohup bash -c 'pid_file=$1 exit_file=$2; shift 2; "$@" & echo $! > "$pid_file"; wait $!; echo $? > "$exit_file"' \
    _ "$PID_FILE" "$EXIT_FILE" \
    "$JAVA_HOME/bin/java" "-agentlib:jdwp=transport=dt_socket,server=y,suspend=y,address=localhost:$BATCH_JPDA_PORT" \
    -cp "$jar" "$BATCH_MAIN" "$@" >> "$LOG" 2>&1 < /dev/null &
  local i
  for i in $(seq 1 50); do
    grep -q "Listening for transport" "$LOG" 2>/dev/null && break
    [[ -s "$EXIT_FILE" ]] && { cat "$LOG"; die "JVM exited before JDWP listened (code $(cat "$EXIT_FILE"))"; }
    sleep 0.2
  done
  grep -q "Listening for transport" "$LOG" || { cat "$LOG"; die "JDWP not listening on $BATCH_JPDA_PORT after 10 s"; }
  echo "START_OK pid=$(job_pid) port=$BATCH_JPDA_PORT suspended; attach with launch config \"Attach to Batch\""
  echo "COMMAND $BATCH_MAIN$(printf ' %q' "$@")"
}

cmd_state() {
  if job_alive; then echo "STATE alive pid=$(job_pid)"
  elif [[ -s "$EXIT_FILE" ]]; then echo "STATE exited code=$(cat "$EXIT_FILE")"
  else echo "STATE none"; fi
}

cmd_output() {
  local wait="${1:-10}" i
  for i in $(seq 1 $((wait * 5))); do job_alive || break; sleep 0.2; done
  grep -v "^Listening for transport dt_socket" "$LOG" 2>/dev/null
  if job_alive; then echo "BATCH_EXIT=running (pid $(job_pid); paused at a breakpoint, or still working)"
  elif [[ -s "$EXIT_FILE" ]]; then echo "BATCH_EXIT=$(cat "$EXIT_FILE")"
  else echo "BATCH_EXIT=unknown (no job started)"; fi
}

cmd_stop() {
  if job_alive; then
    local p i; p="$(job_pid)"
    kill "$p" 2>/dev/null
    for i in $(seq 1 25); do kill -0 "$p" 2>/dev/null || break; sleep 0.2; done
    kill -0 "$p" 2>/dev/null && kill -9 "$p" 2>/dev/null
    echo "STOP_OK killed pid $p"
  else
    echo "STOP_OK nothing running"
  fi
}

cmd_guard() {
  local input; input="$(cat || true)"
  job_alive || exit 0
  if ! grep -Eq '"stop_hook_active"[[:space:]]*:[[:space:]]*true' <<<"$input"; then
    printf '%s\n' '{"decision":"block","reason":"The batch job JVM started by batch-debug is still alive. Finish the cleanup: continue_execution, clear_all_breakpoints, stop_debugging, batch-debug.sh output, then batch-debug.sh stop."}'
    exit 0
  fi
  cmd_stop >/dev/null 2>&1   # second stop attempt: clean up ourselves, never loop
  exit 0
}

case "${1:-}" in
  build)  cmd_build ;;
  start)  shift; cmd_start "$@" ;;
  state)  cmd_state ;;
  output) shift; cmd_output "$@" ;;
  stop)   cmd_stop ;;
  guard)  cmd_guard ;;
  *) sed -n '2,25p' "$0"; exit 1 ;;
esac
