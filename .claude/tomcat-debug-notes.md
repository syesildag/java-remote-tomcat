# tomcat-debug: field notes from the first manual run (2026-12-05)

Input for building the `tomcat-debug` skill + agent. Everything below was executed and verified
against Tomcat 11.0.29 / Corretto 25 / debugmcp VS Code extension 2.4.4.

## Verified pipeline

| # | Step | Command / tool | Verified signal |
|---|------|----------------|-----------------|
| 1 | Build exploded WAR | `JAVA_HOME=$(/usr/libexec/java_home -v 25) ./mvnw -q clean package` | `target/java-remote-tomcat/WEB-INF/classes/...` exists. `package` already writes the exploded dir (maven-war-plugin `webappDirectory` = `target/<finalName>`); no `war:exploded` needed. |
| 2 | Deploy exploded dir | `rsync -a --delete target/java-remote-tomcat/ ~/tomcat/webapps/java-remote-tomcat/` | catalina.out: `Deploying web application directory [.../java-remote-tomcat]` + `has finished` |
| 3 | Start Tomcat with JDWP | `JPDA_ADDRESS=localhost:8000 JPDA_SUSPEND=n ~/tomcat/bin/catalina.sh jpda start` | catalina.out: `Listening for transport dt_socket at address: 8000`; `lsof` shows 8000/8080/8005 LISTEN |
| 4 | Wait for readiness | poll `curl -s -o /dev/null -w '%{http_code}' http://localhost:8080/java-remote-tomcat/` until 200 (took ~1s) | 200 |
| 5 | Breakpoint | `mcp__debugmcp__add_breakpoint(file, line)` | Can be added *before* the session; it warns "no session" but is applied on attach (confirmed). |
| 6 | Attach | `mcp__debugmcp__start_debugging(fileFullPath=<servlet .java>, workingDirectory=<repo>, configurationName="Attach to Tomcat")` | `sessionActive: true, paused: false` |
| 7 | Trigger request | `curl -s -i --max-time 120 <url>` with Bash **run_in_background: true** (it blocks while paused) | n/a |
| 8 | Wait for hit | `mcp__debugmcp__get_debug_status(waitForPauseSeconds=20)` | `status: paused`, `currentLine: 16`, full stack (Tomcat thread `http-nio-8080-exec-*`) |
| 9 | Inspect | `evaluate_expression`, `step_over`, `get_variables_values` | see gotchas |
| 10 | Release | `continue_execution` → `clear_all_breakpoints` → `stop_debugging` | curl output file shows `HTTP/1.1 200` + body |
| 11 | Stop server | `~/tomcat/bin/shutdown.sh`, poll until 8080 closed | `lsof` empty for 8000/8080/8005 |

URL rule: `http://localhost:8080/<finalName from pom.xml>/<@WebServlet urlPatterns>` → today
`/java-remote-tomcat/world` (servlet maps `/world`, NOT `/hello`).

## Required config: `.vscode/launch.json`

debugmcp does not take host/port; it runs a named VS Code launch config. Created:

```json
{ "type": "java", "name": "Attach to Tomcat", "request": "attach",
  "hostName": "localhost", "port": 8000,
  "projectName": "java-remote-tomcat",
  "sourcePaths": ["${workspaceFolder}/src/main/java"] }
```

Needs `vscjava.vscode-java-debug` (installed: 0.60.0) + `redhat.java`. For a real remote host,
change `hostName` and either set `JPDA_ADDRESS=0.0.0.0:8000` on the server (insecure: JDWP = remote
code execution, no auth) or, preferably, keep `localhost:8000` and tunnel: `ssh -N -L 8000:localhost:8000 host`.

## debugmcp gotchas (important for the agent prompt)

1. **String results are unreadable.** `evaluate_expression("req.getRequestURI()")` returns the
   `java.lang.String` internals (`coder`, `hash`, `value[0..n]` bytes) without the text.
   Workaround that works: ask for **primitives**. `s.equals("...")`, `s == null`,
   `s.length()`, `s.startsWith(..)`, `s.charAt(i)` all return readable values like
   `true (boolean)`. Agent should phrase checks as boolean hypotheses.
2. `get_variables_values(["req"])` dumps a huge recursive Tomcat object tree (RequestFacade →
   Request → ...) — noisy, burns context. Prefer targeted `evaluate_expression`.
3. After `step_over`, the returned state had `currentLine: null` but `stackTrace[0]` showed `:17`.
   Read the line from `stackTrace[0]`, not `currentLine`.
4. `stop_debugging` returns a canned "ROOT CAUSE ANALYSIS CHECKPOINT" lecture. Ignore it when the
   goal was a walkthrough, not a bug hunt.
5. Tool descriptions say to invoke a "debug-live" skill first. No such skill is installed; the
   tools work without it.
6. Stopping the debug session (detach) does NOT stop Tomcat; shutdown is a separate step.
   Always `continue_execution` before detaching/shutting down, or the paused request thread hangs
   (and `shutdown.sh` may hang waiting on it).

## Environment facts

- `JAVA_HOME` is unset in the shell; every Bash call must export it (`/usr/libexec/java_home -v 25`).
- `catalina.sh jpda start` defaults: `dt_socket`, `localhost:8000`, `suspend=n`. Use
  `JPDA_SUSPEND=y` only to debug startup code (servlet `init`, listeners) — the JVM then waits for
  the debugger before deploying.
- Stale `~/tomcat/webapps/hello.war` + `hello/` still deployed from an earlier build (harmless,
  serves `/hello/...`). Agent could optionally clean deployments it does not own.
- Debug info: maven-compiler-plugin defaults to `-g`, so line breakpoints + locals work without config.

## Design ideas for the skill/agent

- Inputs: source file + line (or the IDE selection), optional HTTP method/path/body, optional
  expressions to evaluate, target (local `~/tomcat` vs remote host via ssh).
- Skill = deterministic shell steps (build/deploy/start/stop) as a script with clear exit codes;
  agent = orchestration + debugmcp calls + reporting.
- Derive URL by reading `<finalName>` from pom.xml and `urlPatterns` from the `@WebServlet` of the
  file containing the breakpoint.
- Remote deploy options: `rsync` exploded dir over ssh into `webapps/` (autoDeploy picks it up), or
  Manager text API `curl -T app.war 'http://host:8080/manager/text/deploy?path=/ctx&update=true'`
  (requires `manager-script` role in tomcat-users.xml; WAR, not exploded).
- Guarantee cleanup in all paths (continue → clear breakpoints → stop debugging → shutdown) even
  if the breakpoint never hits (timeout on `get_debug_status`).

## Implementation (2026-12-05)

- Agent: `.claude/agents/tomcat-debug-agent.md` (preloads skill via `skills:`, explicit debugmcp tool list)
- Skill: `.claude/skills/tomcat-debug/SKILL.md` + `scripts/tomcat-debug.sh` (build|up|url|request|response|down|status)
- Script verified locally end-to-end (build, up, url, request, response, down). Remote (`TOMCAT_HOST`) path written but NOT yet tested.

## Review against Claude Code docs + skill-creator (2026-12-05)

Docs facts that shaped the design:
- Background subagents (the default) keep Bash/Read/Edit/Write/Grep/Glob and ALL MCP tools, so the tool list works.
  AskUserQuestion is removed from every subagent: the agent can't ask questions, so the delegation prompt must carry the inputs.
- Agent files are hot-reloaded (`.claude/agents/` is watched), no restart needed.
- `skills:` preloads full SKILL.md; it cannot preload skills with `disable-model-invocation: true`.
- Subagent frontmatter `hooks.Stop` becomes SubagentStop; `{"decision":"block","reason":...}` sends the
  agent back to work; `stop_hook_active` prevents loops. Project agents' hooks need workspace trust.
- Skill descriptions: `description` + `when_to_use` share a 1,536-char listing budget; keep agent descriptions short.

Fixes applied:
- SKILL.md used `S=...; $S cmd`, but shell variables don't persist between Bash calls, so every call now spells out the full path.
- Settings now come from `.claude/tomcat-debug.env`, not an env prefix, so the command line stays fixed and one allow rule matches.
- `down` kill fallback only kills a process whose cmdline has `org.apache.catalina.startup.Bootstrap`.
- Added `keep` + `guard` (SubagentStop hook): blocks once if Tomcat is still up, then runs `down` itself.
- Background curl now detached from stdio. Tested: the old version did NOT hang the Bash tool; this is hardening only.

## Corrections round 2 (2026-12-05)
- STATE_DIR moved from $TMPDIR to ~/.cache/tomcat-debug/<project>-<cksum>: the SubagentStop hook and the
  agent's Bash calls can see different TMPDIRs, so the keep-running marker / ssh socket must not depend on it.
  Verified: hook-like env (no TMPDIR, cwd=/) sees the marker; socket path 78 bytes (< 104 macOS limit).
- Port/PID checks fall back to `ss` when `lsof` is missing (common on Linux servers); error if neither.
  Never probes the JDWP port by connecting (would count as a failed handshake). ss path untested (no ss on macOS).
- Permission allow rules added to .claude/settings.json (after user switched to bypass mode): `Bash(.claude/skills/tomcat-debug/scripts/tomcat-debug.sh *)` + `mcp__debugmcp`.

## First real agent run (2026-12-05): PASS
- `tomcat-debug` subagent, HelloServlet.java:16, 3 questions; ~52s, 24 tool calls, ~26k tokens.
- Hit on first request, all answers proven with boolean/int expressions, step_over to :17 verified, HTTP 200.
- Cleanup independently verified: ports 8080/8000/8005 closed, no breakpoints, no pending curl.
- It recovered a full string (`curl/8.7.1`) via startsWith + length + substring().equals(): a good pattern to keep.
- Stop hook not observed firing (cleanup was already done, so guard exits silently either way).

## Experiment: can `context: fork` merge skill + agent? (2026-12-06)
Probe: agent `fork-probe` (tools: Read, Glob; hooks PreToolUse(Read)+Stop) and skill with
`context: fork`, `agent: fork-probe`, `background: false` plus its own PreToolUse(Read)+Stop hooks.
| Run | Tools seen | Agent hooks | Skill hooks |
|---|---|---|---|
| Agent spawned directly (control) | Read, Glob | fired (PreToolUse, Stop) | n/a |
| Forked skill, agent loaded | Read, Glob | fired (PreToolUse, Stop) | did NOT fire |
| Forked skill, agent not yet loaded | Bash, Edit, Write, Agent… (fallback, no error) | none | did NOT fire |
Conclusions:
- A forked skill uses the named agent's `tools` and frontmatter `hooks`, so the restrictions and the stop hook carry over.
- The skill's OWN frontmatter hooks don't fire for tool calls inside the fork, so the cleanup hook must live in the agent file.
- An unknown `agent:` name silently falls back to an unrestricted agent with no hook (seen in the run before the agent loaded). Risky.
- So `context: fork` cannot reduce this to one file: tools and hooks only work from the agent file. It only changes
  which file carries the procedure, and it removes the interactive inline `/tomcat-debug` mode. Decision: keep current design.

## Restructure: thin skill, agent owns the procedure (2026-12-06)
- SKILL.md is now a 14-line launcher: `context: fork`, `agent: tomcat-debug`, `argument-hint`, body = "Request: $ARGUMENTS".
- The agent body holds the whole procedure (steps 0-6, string workaround, troubleshooting, report format); `skills:` removed (would be circular).
- One source of truth: both `/tomcat-debug <args>` and direct delegation run the same agent prompt with its tools and stop hook.
- Trade-off: no inline/interactive mode anymore; every run is a one-shot agent run.
- VS Code shows hints that `when_to_use`/`agent` are unsupported: those come from Copilot's skill schema, not Claude Code's.
- Live test of the new layout still pending (agent edit needs a turn boundary to reload).
- Live test of thin-skill layout PASSED (2026-12-06): `/tomcat-debug HelloServlet.java:16 ...` forked into the agent,
  answered all questions from the debugger, HTTP 200, ports closed afterwards (verified independently).
- VS Code warning "context: fork requires github.copilot.chat.skillTool.enabled" comes from VS Code's built-in
  Copilot Chat, which also loads skills from .claude/skills (`chat.useAgentSkills` / `chat.agentSkillsLocations`).
  Irrelevant to Claude Code; Copilot couldn't use this skill anyway (no `agent:` support, no debugmcp agent).

## Decision (2026-12-06): keep thin-skill + full-agent layout
Considered moving the procedure back into SKILL.md ("one general agent + skills" pattern from Anthropic's
"Don't Build Agents, Build Skills Instead" talk). User chose to keep the current layout: SKILL.md = 14-line
`context: fork` launcher, agent = procedure + tools + guard hook. Reason: one source of truth that works the
same for `/tomcat-debug` and direct delegation, already live-tested. Don't revisit without a new requirement
(e.g. other agents needing the procedure).

## Rename (2026-12-06): agents get an `-agent` suffix
- Agents are now `tomcat-debug-agent` and `feature-impl-agent` (`.claude/agents/<name>.md`, `name:` field, and the
  skills' `agent:` line). Skills and scripts keep their names (`/tomcat-debug`, `/feature-impl`). Older entries above
  use the pre-rename agent names.

## Removal (2026-12-06): no agents, both skills run inline
- User removed both agents (`feature-impl-agent`, `tomcat-debug-agent`); `.claude/agents/` is gone. Each skill's
  SKILL.md now holds the full procedure, `allowed-tools` and its `guard` Stop hook. This supersedes the
  "keep thin-skill + full-agent layout" decision above.
- No `context: fork`: per the fork experiment above, a forked skill's own frontmatter hooks don't fire, so the
  skills run inline in the main conversation where (expected, not yet verified) skill hooks do fire.
- Trade-offs: debugger/build output lands in the main context; `allowed-tools` pre-approves but doesn't restrict
  tools (the agents' `tools:` lists did); Claude can now ask the user instead of only guessing defaults.
- Open: live-test that the Stop hooks fire inline, and whether they keep firing on later turns after the skill.

## Split (2026-12-06): new `tomcat` skill, tomcat-debug depends on it
- `.claude/skills/tomcat/` (SKILL.md + `scripts/tomcat.sh`) owns every non-debugmcp action: build, deploy,
  start [--debug], stop|down, up [--debug], keep, state, status, logs, url, request, response. No hook.
- JDWP is opt-in now: `up`/`start` = plain `catalina.sh start`; `--debug` = `jpda start` + JDWP check.
  tomcat-debug uses `up --debug`; feature-impl's smoke uses plain `up` (no port 8000 needed).
- `tomcat-debug/scripts/tomcat-debug.sh` is only the Stop-hook `guard`; it calls `tomcat.sh state` / `down`.
- Renamed: env file `.claude/tomcat-debug.env` → `.claude/tomcat.env`; state dir `~/.cache/tomcat-debug/` →
  `~/.cache/tomcat/`. settings.json allow rule now targets `tomcat.sh` (hooks need no permission rule).
- Verified 2026-12-06: plain up (8000 closed), up --debug (8000 LISTEN), start-while-running refused, guard in all
  three states (stopped → allow, running → block, 2nd stop → stops Tomcat, kept → allow), request/response
  (?lang=tr → 200 "Merhaba Dünya!"), logs, feature-impl smoke (?lang=de → 200 "Hallo Welt!").
