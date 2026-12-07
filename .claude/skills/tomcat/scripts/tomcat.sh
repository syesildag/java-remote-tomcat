#!/usr/bin/env bash
# The tomcat skill: build this Maven webapp and run it on a local or remote Apache Tomcat 11.
# Shared by the tomcat-debug skill (start --debug, then debugmcp) and the feature-proof skill (smoke tests).
#
# Usage: tomcat.sh <command> [args]
#   build                      ./mvnw clean package (WAR module + what it needs) -> exploded webapp in
#                              <webapp module>/target/<finalName>/
#                              Includes the React frontend (frontend-maven-plugin); if that fails, reruns
#                              npm run build to print the TypeScript/rspack errors that -q hides.
#   deploy                     rsync <webapp module>/target/<finalName>/ -> $TOMCAT_HOME/webapps/<finalName>/ (needs build)
#   start [--debug]            catalina.sh start, wait until the context is deployed; --debug adds
#                              JDWP on localhost:$JPDA_PORT (jpda start). Fails if Tomcat is already up.
#   stop | down                shutdown Tomcat (+ close ssh tunnel), wait until the port is free
#   up [--debug]               stop (if running) -> deploy -> start [--debug]
#   keep                       mark the running server as "leave running" (Stop-hook guards skip it)
#   state                      print STATE stopped | running | kept | debug   (for hooks and scripts);
#                              debug = running, started by start --debug (tomcat-debug's guard acts only on that)
#   status                     show ports, deployed context, last log lines
#   logs [N]                   last N lines of catalina.out (default 50)
#   url <File.java>            print http://<host>:<port>/<finalName>/<first @WebServlet pattern>
#   request <url> [curl args]  fire curl in the background (it blocks while a breakpoint is paused)
#   response [wait-seconds]    wait for the background curl and print status line, headers, body
#
# Settings: read from .claude/tomcat.env (project root) if present, else from the environment.
# A file keeps every invocation identical, so one permission allow rule matches it. All optional:
#   TOMCAT_HOME   Tomcat install dir (local, or on the remote host)   default: ~/tomcat
#   TOMCAT_HOST   ssh destination (user@host) of a remote Tomcat;  empty = local Tomcat
#   HTTP_PORT     Tomcat HTTP connector port                         default: 8080
#   JPDA_PORT     JDWP port for start --debug; always bound to the    default: 8000
#                 server's localhost (remote: reached through an ssh tunnel, never exposed: JDWP has no auth)
#   JAVA_HOME     default: /usr/libexec/java_home -v 25 (local only)
#   WEBAPP_DIR    the WAR module's directory, relative to the root   default: webapp if webapp/pom.xml
#                 ("." for a single-module project)                   exists, else .

set -euo pipefail

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(pwd)}"
cd "$PROJECT_DIR"
# shellcheck disable=SC1091
[[ -f .claude/tomcat.env ]] && { set -a; . .claude/tomcat.env; set +a; }
HTTP_PORT="${HTTP_PORT:-8080}"
JPDA_PORT="${JPDA_PORT:-8000}"
TOMCAT_HOST="${TOMCAT_HOST:-}"
# Per-project state (curl output, keep-running and debug-session markers, ssh control socket). Deliberately not under
# $TMPDIR: Stop hooks and Claude's Bash calls can see different TMPDIRs, and the hook must
# find the same marker/socket. Kept short: macOS caps unix socket paths at 104 bytes.
STATE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/tomcat/$(basename "$PROJECT_DIR")-$(printf %s "$PROJECT_DIR" | cksum | cut -d' ' -f1)"
SSH_SOCK="$STATE_DIR/ssh-tunnel.sock"
mkdir -p "$STATE_DIR"

if [[ -z "${JAVA_HOME:-}" && -x /usr/libexec/java_home ]]; then
  JAVA_HOME="$(/usr/libexec/java_home -v 25 2>/dev/null || true)"
fi
export JAVA_HOME

die()  { echo "ERROR: $*" >&2; exit 1; }
info() { echo "==> $*"; }

[[ -f "$PROJECT_DIR/pom.xml" ]] || die "run from the Maven project root (no pom.xml in $PROJECT_DIR)"

# Multi-module: the root pom is only the parent; the WAR (and its <finalName>) lives in a module.
if [[ -z "${WEBAPP_DIR:-}" ]]; then
  if [[ -f webapp/pom.xml ]]; then WEBAPP_DIR=webapp; else WEBAPP_DIR=.; fi
fi
WAR_POM="$WEBAPP_DIR/pom.xml"
[[ -f "$WAR_POM" ]] || die "no WAR module pom at $WAR_POM (set WEBAPP_DIR)"

# <finalName> wins; fall back to <artifactId> of the project (first one after </parent>, if any).
context_name() {
  local name
  name="$(sed -n 's:.*<finalName>\(.*\)</finalName>.*:\1:p' "$WAR_POM" | head -1)"
  [[ -z "$name" ]] && name="$(sed '/<parent>/,/<\/parent>/d' "$WAR_POM" \
                               | sed -n 's:.*<artifactId>\(.*\)</artifactId>.*:\1:p' | head -1)"
  [[ -n "$name" ]] || die "cannot determine context name from $WAR_POM"
  echo "$name"
}

CTX="$(context_name)"
OUT="${WEBAPP_DIR#./}/target/$CTX"; OUT="${OUT#./}"   # exploded webapp produced by the build

# Run a command on the Tomcat machine (locally or over ssh).
on_server() {
  if [[ -z "$TOMCAT_HOST" ]]; then bash -c "$1"; else ssh "$TOMCAT_HOST" "$1"; fi
}

if [[ -n "$TOMCAT_HOST" && -z "${TOMCAT_HOME:-}" ]]; then
  die "TOMCAT_HOST is set: also set TOMCAT_HOME to the absolute Tomcat path on that host"
fi
TC="${TOMCAT_HOME:-$HOME/tomcat}"

# PIDs listening on a TCP port, on the server. lsof (macOS, most dev boxes) or ss (Linux servers,
# where lsof is often not installed). Never probes by connecting: a stray connection to the JDWP
# port would be taken as a failed debugger handshake.
LISTENER_PIDS='if command -v lsof >/dev/null 2>&1; then lsof -tiTCP:PORT -sTCP:LISTEN 2>/dev/null;
  elif command -v ss >/dev/null 2>&1; then ss -Hltnp "sport = :PORT" 2>/dev/null | grep -o "pid=[0-9]*" | cut -d= -f2;
  else echo "NEITHER_LSOF_NOR_SS" >&2; exit 9; fi'

port_open() {  # port_open <port>: is anything listening, on the server? (ss -p hides other users' pids, so no pid check here)
  local rc=0
  on_server "if command -v lsof >/dev/null 2>&1; then lsof -iTCP:$1 -sTCP:LISTEN -nP >/dev/null 2>&1;
             elif command -v ss >/dev/null 2>&1; then ss -Hltn 'sport = :$1' | grep -q .;
             else exit 9; fi" || rc=$?
  [[ $rc -eq 9 ]] && die "cannot check ports on ${TOMCAT_HOST:-localhost}: install lsof or ss (iproute2)"
  return $rc
}

http_base() {
  echo "http://localhost:$HTTP_PORT"   # remote HTTP also goes through the tunnel
}

open_tunnel() {
  [[ -z "$TOMCAT_HOST" ]] && return 0
  if [[ -S "$SSH_SOCK" ]] && ssh -S "$SSH_SOCK" -O check "$TOMCAT_HOST" 2>/dev/null; then return 0; fi
  info "opening ssh tunnel to $TOMCAT_HOST (JDWP $JPDA_PORT, HTTP $HTTP_PORT)"
  ssh -M -S "$SSH_SOCK" -f -N -o ExitOnForwardFailure=yes \
      -L "$JPDA_PORT:localhost:$JPDA_PORT" -L "$HTTP_PORT:localhost:$HTTP_PORT" "$TOMCAT_HOST" \
    || die "ssh tunnel failed (local port $JPDA_PORT or $HTTP_PORT already in use?)"
}

close_tunnel() {
  [[ -z "$TOMCAT_HOST" ]] && return 0
  [[ -S "$SSH_SOCK" ]] && ssh -S "$SSH_SOCK" -O exit "$TOMCAT_HOST" 2>/dev/null || true
}

cmd_build() {
  info "building $CTX (JAVA_HOME=$JAVA_HOME)"
  # -pl/-am: build only the WAR module and the modules it depends on (a broken batch job must not block a deploy).
  local sel=()
  [[ "$WEBAPP_DIR" != . ]] && sel=(-pl "$WEBAPP_DIR" -am)
  # ${sel[@]+...}: bash 3.2 (macOS /bin/bash) treats an empty array as unbound under set -u.
  local log; log="$(mktemp)"
  if ! ./mvnw -q clean package ${sel[@]+"${sel[@]}"} >"$log" 2>&1; then
    cat "$log"
    # -q hides the frontend's own output: Maven only says "'npm run build' failed". Rerun it to show the
    # TypeScript / rspack errors themselves.
    grep -q "frontend-maven-plugin" "$log" && frontend_errors
    rm -f "$log"
    die "maven build failed"
  fi
  rm -f "$log"
  [[ -d "$OUT/WEB-INF" ]] || die "exploded webapp $OUT/ not produced"
  echo "BUILD_OK $OUT"
}

# The webapp's React frontend (built by frontend-maven-plugin with its own Node in <webapp>/target/node).
frontend_errors() {
  local fe="$WEBAPP_DIR/src/main/frontend" node_dir="$PROJECT_DIR/$WEBAPP_DIR/target/node"
  [[ -f "$fe/package.json" ]] || return 0
  if [[ -x "$node_dir/node" ]]; then
    echo "==> frontend errors (npm run build in $fe):"
    (cd "$fe" && PATH="$node_dir:$PATH" npm run build 2>&1 | grep -v '^$' | tail -40) || true
  else
    echo "==> frontend: Node was not installed into $node_dir (download failed? offline?); see the Maven errors above"
  fi
}

cmd_deploy() {
  [[ -d "$OUT/WEB-INF" ]] || die "$OUT/ missing; run build first"
  info "deploying $OUT/ -> $TC/webapps/$CTX/"
  if [[ -z "$TOMCAT_HOST" ]]; then
    [[ -x "$TC/bin/catalina.sh" ]] || die "no Tomcat at $TC (set TOMCAT_HOME)"
  fi
  # A webapps/<ctx>.war (e.g. copied there by hand) takes precedence over the exploded dir: Tomcat would
  # deploy the archive and may re-expand the old code over what we rsync. Remove it, but only while
  # Tomcat is stopped: deleting it from a running Tomcat undeploys the context and deletes its directory.
  if on_server "test -e \"$TC/webapps/$CTX.war\""; then
    port_open "$HTTP_PORT" && die "$TC/webapps/$CTX.war would shadow this deploy; use up (stops Tomcat, removes it) or delete it with Tomcat stopped"
    info "removing stale $TC/webapps/$CTX.war (the exploded directory is deployed instead)"
    on_server "rm -f \"$TC/webapps/$CTX.war\""
  fi
  if [[ -z "$TOMCAT_HOST" ]]; then
    rsync -a --delete "$OUT/" "$TC/webapps/$CTX/"
  else
    rsync -a --delete -e ssh "$OUT/" "$TOMCAT_HOST:$TC/webapps/$CTX/"
  fi
  echo "DEPLOY_OK $TC/webapps/$CTX/"
}

cmd_down() {
  if port_open "$HTTP_PORT"; then
    info "stopping Tomcat"
    on_server "\"$TC/bin/shutdown.sh\" >/dev/null 2>&1" || true
    local i
    for i in $(seq 1 30); do port_open "$HTTP_PORT" || break; sleep 1; done
    if port_open "$HTTP_PORT"; then
      # A request thread still suspended in a debugger can block shutdown. Kill only a Tomcat
      # JVM (Bootstrap main class), never some other process that happens to own the port.
      info "graceful shutdown timed out; killing the Tomcat JVM"
      on_server "for p in \$(${LISTENER_PIDS//PORT/$HTTP_PORT}); do
                   ps -o command= -p \$p | grep -q org.apache.catalina.startup.Bootstrap && kill \$p
                 done" || true
      sleep 2
      port_open "$HTTP_PORT" && die "Tomcat still listening on $HTTP_PORT"
    fi
  else
    info "Tomcat not running"
  fi
  close_tunnel
  rm -f "$STATE_DIR/keep-running" "$STATE_DIR/debug-session"
  echo "DOWN_OK"
}

cmd_keep() {
  port_open "$HTTP_PORT" || die "Tomcat is not running"
  touch "$STATE_DIR/keep-running"
  echo "KEEP_OK Tomcat will be left running at $(http_base)/$CTX/ (stop later with: stop)"
}

cmd_state() {
  if ! port_open "$HTTP_PORT"; then echo "STATE stopped"
  elif [[ -f "$STATE_DIR/keep-running" ]]; then echo "STATE kept"
  elif [[ -f "$STATE_DIR/debug-session" ]]; then echo "STATE debug"
  else echo "STATE running"; fi
}

cmd_start() {
  local debug=""
  case "${1:-}" in --debug) debug=1 ;; "") ;; *) die "usage: start [--debug]" ;; esac
  port_open "$HTTP_PORT" && die "Tomcat is already listening on $HTTP_PORT (stop it first, or use up)"
  [[ -z "$TOMCAT_HOST" && ! -x "$TC/bin/catalina.sh" ]] && die "no Tomcat at $TC (set TOMCAT_HOME)"
  rm -f "$STATE_DIR/keep-running" "$STATE_DIR/debug-session"

  local log_offset
  log_offset="$(on_server "wc -c < \"$TC/logs/catalina.out\" 2>/dev/null || echo 0" | tr -d ' ')"

  local java_env=""   # remote Tomcat keeps its own JAVA_HOME (setenv.sh / login env)
  [[ -z "$TOMCAT_HOST" ]] && java_env="JAVA_HOME=\"$JAVA_HOME\" "
  # USE_NOHUP: catalina.sh starts the JVM under nohup. Without it, Tomcat dies with the terminal that started it:
  # a VS Code task's (or an ssh session's) closing pty sends SIGHUP, and the JVM's shutdown hook stops Tomcat.
  java_env+="USE_NOHUP=true "
  if [[ -n "$debug" ]]; then
    info "starting Tomcat with JDWP on localhost:$JPDA_PORT"
    on_server "${java_env}JPDA_ADDRESS=localhost:$JPDA_PORT JPDA_SUSPEND=n \"$TC/bin/catalina.sh\" jpda start" >/dev/null
  else
    info "starting Tomcat"
    on_server "${java_env}\"$TC/bin/catalina.sh\" start" >/dev/null
  fi

  local i new_log=""
  for i in $(seq 1 60); do
    new_log="$(on_server "tail -c +$((log_offset + 1)) \"$TC/logs/catalina.out\" 2>/dev/null" || true)"
    grep -q 'Server startup in' <<<"$new_log" && break
    sleep 1
  done
  grep -q 'Server startup in' <<<"$new_log" || { echo "$new_log" | tail -30; die "Tomcat did not finish starting in 60s"; }
  if [[ -n "$debug" ]]; then
    grep -q "Listening for transport dt_socket at address: $JPDA_PORT" <<<"$new_log" \
      || die "JDWP not listening on $JPDA_PORT (port taken?)"
  fi
  if grep -E 'SEVERE|Exception' <<<"$new_log" | grep -q .; then
    echo "--- SEVERE/Exception lines since start ---"
    grep -E -A3 'SEVERE|Exception' <<<"$new_log" | head -40
  fi
  grep -Eq "Deployment of web application (directory \[.*/$CTX\]|archive \[.*/$CTX\.war\]) has finished" <<<"$new_log" \
    || die "context /$CTX was not deployed (see log above)"
  # Marks a server tomcat-debug owns; any other running Tomcat is left alone by its Stop hook.
  [[ -n "$debug" ]] && touch "$STATE_DIR/debug-session"

  open_tunnel
  if [[ -n "$debug" ]]; then
    echo "UP_OK http=$(http_base)/$CTX/ jdwp=localhost:$JPDA_PORT"
  else
    echo "UP_OK http=$(http_base)/$CTX/"
  fi
}

cmd_up() {
  [[ -d "$OUT/WEB-INF" ]] || die "$OUT/ missing; run build first"
  port_open "$HTTP_PORT" && cmd_down
  cmd_deploy
  cmd_start "$@"
}

cmd_url() {
  local file="${1:-}"
  [[ -f "$file" ]] || die "usage: url <path/to/File.java>"
  # Collapse the @WebServlet(...) annotation (may span lines) and take the first "/..." or "*.x" string.
  local ann pattern
  ann="$(awk '/@WebServlet/{f=1} f{printf "%s ", $0} f&&/\)/{exit}' "$file")"
  if [[ -z "$ann" ]]; then
    echo "$(http_base)/$CTX/"
    echo "NOTE: no @WebServlet in $file; find the servlet/filter that calls this code and request its URL" >&2
    exit 2
  fi
  pattern="$(grep -oE '"(/[^"]*|\*\.[^"]*)"' <<<"$ann" | head -1 | tr -d '"')"
  [[ -n "$pattern" ]] || die "could not parse a URL pattern from: $ann"
  case "$pattern" in
    \*.*)  pattern="/index${pattern#\*}" ;;   # *.do   -> /index.do
    */\*)  pattern="${pattern%\*}" ;;         # /api/* -> /api/
  esac
  echo "$(http_base)/$CTX$pattern"
}

cmd_request() {
  local url="${1:-}"; shift || true
  [[ -n "$url" ]] || die "usage: request <url> [extra curl args]"
  rm -f "$STATE_DIR/response.txt" "$STATE_DIR/curl.pid" "$STATE_DIR/curl.exit"
  # Background + exit-code file: the request hangs for as long as a breakpoint holds the thread.
  # Detached from this script's stdio so no caller ever waits on the open pipe.
  ( curl -s -i --max-time 600 "$@" "$url" > "$STATE_DIR/response.txt" 2>&1; echo $? > "$STATE_DIR/curl.exit" ) \
    </dev/null >/dev/null 2>&1 &
  echo $! > "$STATE_DIR/curl.pid"
  disown || true
  echo "REQUEST_SENT $url (response -> $STATE_DIR/response.txt)"
}

cmd_response() {
  local wait="${1:-30}" i
  [[ -f "$STATE_DIR/curl.pid" ]] || die "no request sent"
  for i in $(seq 1 "$wait"); do [[ -f "$STATE_DIR/curl.exit" ]] && break; sleep 1; done
  if [[ ! -f "$STATE_DIR/curl.exit" ]]; then
    echo "PENDING (still blocked: is the debugger paused? continue_execution first)"; exit 3
  fi
  echo "CURL_EXIT $(cat "$STATE_DIR/curl.exit")"
  cat "$STATE_DIR/response.txt"
}

cmd_status() {
  echo "context: /$CTX   server: ${TOMCAT_HOST:-local}   TOMCAT_HOME: $TC"
  for p in "$HTTP_PORT" "$JPDA_PORT" 8005; do
    if port_open "$p"; then echo "port $p: LISTEN"; else echo "port $p: closed"; fi
  done
  on_server "tail -5 \"$TC/logs/catalina.out\" 2>/dev/null" || true
}

cmd_logs() {
  local n="${1:-50}"
  [[ "$n" =~ ^[0-9]+$ ]] || die "usage: logs [N]"
  on_server "tail -n $n \"$TC/logs/catalina.out\"" || die "cannot read $TC/logs/catalina.out"
}

case "${1:-}" in
  build)       cmd_build ;;
  deploy)      cmd_deploy ;;
  start)       shift; cmd_start "$@" ;;
  stop|down)   cmd_down ;;
  up)          shift; cmd_up "$@" ;;
  keep)        cmd_keep ;;
  state)       cmd_state ;;
  status)      cmd_status ;;
  logs)        shift; cmd_logs "$@" ;;
  url)         shift; cmd_url "$@" ;;
  request)     shift; cmd_request "$@" ;;
  response)    shift; cmd_response "$@" ;;
  *) sed -n '2,31p' "$0"; exit 1 ;;
esac
