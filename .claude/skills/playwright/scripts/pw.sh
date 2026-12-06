#!/usr/bin/env bash
# The playwright skill's shell side: a thin wrapper around the globally installed Playwright CLI (`playwright cli`, the
# playwright-cli agent tool bundled with playwright 1.65+) that fixes what differs on this machine and project:
#   - the browser: `open` defaults to the Google Chrome channel, which is not installed here; this always opens the
#     Chromium build Playwright downloaded (~/Library/Caches/ms-playwright).
#   - the session: one named after the project (not `default`, so the user's own playwright-cli sessions are untouched),
#     closed automatically after PW_IDLE_MS without a command, so a forgotten browser cannot linger.
#   - the files: snapshots (.playwright-cli/*.yml) and screenshots land in a per-project cache dir, never in the repo;
#     relative paths in the CLI's output are rewritten to absolute ones, so they can be opened with Read.
#
# Usage: pw.sh <command> [args]
#   urls                     print the app's base URLs on Tomcat and on the rspack dev server, each with up/down
#   open [url] [options]     open the browser (Chromium, headless; pass --headed to watch it, --mobile for a phone)
#   shot <name> [target]     screenshot (whole viewport, or one element ref/selector) -> SHOT_OK <absolute path>.png
#   frames <video> <secs>... screenshot a recorded video at the given times (to check it) -> FRAMES_OK <paths>
#   dir                      print the artifacts dir
#   clean                    close the session and delete the artifacts dir
#   <any other command>      passed to `playwright cli -s=<session> <command> ...` unchanged: goto, snapshot, click,
#                            fill, select, eval, find, console, requests, run-code, close, ... (`playwright cli --help`)
#
# Settings (environment, all optional):
#   PW_SESSION   browser session name                        default: the project dir's name
#   PW_IDLE_MS   close the browser after this idle time      default: 900000 (15 min)
#   PW_BROWSER   browser for open                            default: chromium (the only one installed here)
# Ports come from .claude/tomcat.env (HTTP_PORT, default 8080) and the dev server's fixed 3000 (rspack.config.ts).

set -uo pipefail

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(pwd)}"
cd "$PROJECT_DIR" || exit 1
command -v playwright >/dev/null || { echo "ERROR: playwright not on PATH (expected /opt/homebrew/bin/playwright)" >&2; exit 1; }

SESSION="${PW_SESSION:-$(basename "$PROJECT_DIR")}"
IDLE_MS="${PW_IDLE_MS:-900000}"
BROWSER="${PW_BROWSER:-chromium}"
ART="${XDG_CACHE_HOME:-$HOME/.cache}/playwright-skill/$(basename "$PROJECT_DIR")-$(printf %s "$PROJECT_DIR" | cksum | cut -d' ' -f1)"
mkdir -p "$ART"

HTTP_PORT=8080
[[ -f .claude/tomcat.env ]] && HTTP_PORT="$(sed -n 's/^[[:space:]]*HTTP_PORT=\([0-9]*\).*/\1/p' .claude/tomcat.env | tail -1)"
HTTP_PORT="${HTTP_PORT:-8080}"
WEBAPP_DIR=webapp
[[ -f .claude/tomcat.env ]] && WEBAPP_DIR="$(sed -n 's/^[[:space:]]*WEBAPP_DIR=\([^[:space:]#]*\).*/\1/p' .claude/tomcat.env | tail -1)"
WEBAPP_DIR="${WEBAPP_DIR:-webapp}"
CTX="$(sed -n 's:.*<finalName>\(.*\)</finalName>.*:\1:p' "$WEBAPP_DIR/pom.xml" 2>/dev/null | head -1)"

# Run the CLI in the artifacts dir (it writes .playwright-cli/ and screenshots relative to its cwd) and make the
# paths it prints absolute. Keeps the CLI's exit code.
cli() {
  local out rc
  out="$(cd "$ART" && playwright cli -s="$SESSION" "$@" 2>&1)"; rc=$?
  printf '%s\n' "$out" | sed "s#](\.playwright-cli/#]($ART/.playwright-cli/#g; s#](\./#]($ART/#g"
  return $rc
}

up_or_down() { curl -s -o /dev/null --max-time 2 "$1" && echo up || echo down; }

case "${1:-}" in
  urls)
    [[ -n "$CTX" ]] || { echo "ERROR: no <finalName> in $WEBAPP_DIR/pom.xml" >&2; exit 1; }
    t="http://localhost:$HTTP_PORT/$CTX/"; d="http://localhost:3000/$CTX/"
    echo "TOMCAT $t ($(up_or_down "$t"))"
    echo "DEV    $d ($(up_or_down "${d}world")) rspack dev server: hot reload, shell + API proxied to Tomcat"
    ;;
  open)
    shift
    cli open --browser="$BROWSER" --idle-timeout="$IDLE_MS" "$@"
    ;;
  shot)
    [[ -n "${2:-}" ]] || { echo "usage: pw.sh shot <name> [target]" >&2; exit 2; }
    name="${2%.png}.png"; shift 2
    cli screenshot "$@" --filename="$name" >/dev/null || { echo "ERROR: screenshot failed (is the browser open? pw.sh open <url>)" >&2; exit 1; }
    echo "SHOT_OK $ART/$name"
    ;;
  frames)
    # Check a recorded video by looking at it: seek to each time and screenshot the frame. file: URLs are blocked in
    # the CLI's browser and a routed response can't be seeked (no byte ranges), so the page loads the video as a
    # fully seekable blob. Navigates the session away, so run it after recording.
    video="${2:-}"; shift 2 2>/dev/null
    [[ -f "$video" && $# -gt 0 ]] || { echo "usage: pw.sh frames <video.webm> <seconds>..." >&2; exit 2; }
    video="$(cd "$(dirname "$video")" && pwd)/$(basename "$video")"
    base="$(basename "${video%.*}")"; times="$(IFS=,; echo "$*")"
    cat > "$ART/.frames.js" <<EOF
async page => {
  await page.screencast.hideActions().catch(() => {});   // the recording's cursor overlay outlives the recording
  await page.route('http://video.check/**', r => r.request().url().endsWith('/v.webm')
    ? r.fulfill({ path: '$video', contentType: 'video/webm' })
    : r.fulfill({ contentType: 'text/html', body: '<body style="margin:0;background:#000"><video muted></video></body>' }));
  await page.goto('http://video.check/');
  const meta = await page.evaluate(async () => {
    const v = document.querySelector('video');
    v.src = URL.createObjectURL(await (await fetch('/v.webm')).blob());
    await new Promise(r => v.addEventListener('loadedmetadata', r, { once: true }));
    if (!isFinite(v.duration)) { v.currentTime = 1e6; await new Promise(r => v.addEventListener('seeked', r, { once: true })); }
    return { duration: +v.duration.toFixed(2), width: v.videoWidth, height: v.videoHeight };
  });
  const frames = [];
  for (const t of [$times]) {
    const at = await page.evaluate(t => new Promise(res => { const v = document.querySelector('video');
      v.addEventListener('seeked', () => res(v.currentTime), { once: true }); v.currentTime = t; }), Math.min(t, meta.duration));
    const path = '$ART/$base-frame-' + t + 's.png';
    await page.screenshot({ path });
    frames.push({ requested: t, at: +at.toFixed(2), path });
  }
  await page.unroute('http://video.check/**');
  return { ...meta, frames };
}
EOF
    out="$(cli run-code --filename="$ART/.frames.js")"
    if ! printf '%s' "$out" | grep -q '^### Result'; then   # no browser yet: open one and retry once
      cli open --browser="$BROWSER" --idle-timeout="$IDLE_MS" about:blank >/dev/null
      out="$(cli run-code --filename="$ART/.frames.js")"
    fi
    printf '%s\n' "$out" | grep -A1 -E '^### (Result|Error)' | grep -v '^--$'
    printf '%s' "$out" | grep -q '^### Result' && echo "FRAMES_OK $ART/$base-frame-*.png" || exit 1
    ;;
  dir)
    echo "$ART"
    ;;
  clean)
    (cd "$ART" && playwright cli -s="$SESSION" close >/dev/null 2>&1)
    rm -rf "$ART" && echo "CLEAN_OK"
    ;;
  ""|-h|--help|help)
    sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'
    ;;
  *)
    cli "$@"
    ;;
esac
