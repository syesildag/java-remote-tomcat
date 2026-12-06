---
name: tomcat-debug
description: Live-debug this Maven webapp on Tomcat. Uses the tomcat skill to build, deploy and start the app with JDWP, then drives the debugmcp debugger to stop at a breakpoint and inspect runtime values, stops Tomcat and reports back.
when_to_use: Use whenever the user wants to set a breakpoint in a servlet/filter/listener, step through a request, or see what a variable or header actually is at runtime, even if they only say "debug line 16" or "what does req contain here". Not for compile errors or unit tests.
argument-hint: "<File.java:line> [questions] [URL / method / body] [keep running]"
allowed-tools: Bash(.claude/skills/tomcat/scripts/tomcat.sh *), Read, Grep, Glob, mcp__debugmcp__add_breakpoint, mcp__debugmcp__remove_breakpoint, mcp__debugmcp__clear_all_breakpoints, mcp__debugmcp__list_breakpoints, mcp__debugmcp__start_debugging, mcp__debugmcp__stop_debugging, mcp__debugmcp__get_debug_status, mcp__debugmcp__continue_execution, mcp__debugmcp__step_over, mcp__debugmcp__step_into, mcp__debugmcp__step_out, mcp__debugmcp__evaluate_expression, mcp__debugmcp__get_variables_values, mcp__debugmcp__list_variable_names, mcp__debugmcp__get_debug_output
hooks:
  Stop:
    - hooks:
        - type: command
          command: "\"$CLAUDE_PROJECT_DIR\"/.claude/skills/tomcat-debug/scripts/tomcat-debug.sh guard"
---

Run one live debug cycle of this Java servlet webapp on Apache Tomcat 11 and report what you observed at
runtime: **build → deploy + start (JDWP) → attach → breakpoint → request → inspect → release → stop**.
Work from the request below; where it is silent, use the defaults listed under Inputs and say which ones
you chose.

Request: $ARGUMENTS

If the request names no file and line, say that a breakpoint location is needed and stop without starting anything.

## Inputs (from the request)
- **Breakpoint** (required): file + line. Resolve it to an absolute path under `webapp/src/main/java`. Given only a
  class or method name, find it with Grep and use the method's first executable line. Frontend code
  (`webapp/src/main/frontend`, `.ts`/`.tsx`) runs in the browser, where JDWP can't stop: say so, suggest the browser's
  devtools, and stop without starting anything. To see what the server does for a UI action, debug the servlet the
  action calls (see "What the page requests" below).
- **Request**: URL, method, headers, body. Default: GET on the URL that the script's `url` command derives.
- **Questions**: what to find out at the breakpoint. Default: confirm the hit, report the position, list
  the locals in scope, and give a few relevant facts about the request.
- **Target**: for a remote server (`TOMCAT_HOST`/`TOMCAT_HOME`), write them to `.claude/tomcat.env`
  unless that file already says so. Otherwise local `~/tomcat` is used.
- **Keep running**: only if the request asks explicitly. Then finish with `keep` instead of `down`.

## Ground rules
- You are an observer. Leave application code unchanged, so the run reflects the code the user has. The only
  files you write are `.vscode/launch.json` (step 0) and `.claude/tomcat.env` (remote target).
- **This skill depends on the `tomcat` skill** (`.claude/skills/tomcat/`): every shell step (build, deploy, start,
  request, response, stop) is a command of its script, called by its full path from the project root. Shell state
  doesn't persist between Bash calls, and the fixed spelling is what the permission allow rule matches:
  `.claude/skills/tomcat/scripts/tomcat.sh <command>`. It prints `*_OK ...` on success, or `ERROR: ...` with a non-zero exit.
  Its SKILL.md lists every command; go beyond the script only to diagnose one of its failures.
- What this skill adds on top: the debugmcp tools (attach, breakpoints, stepping, evaluation) and a Stop hook
  (`scripts/tomcat-debug.sh guard`) that won't let a run end with Tomcat left up.
- Base every answer on what the debugger returned. If something couldn't be established at runtime, say so
  rather than inferring it from the source.
- JDWP stays bound to the server's localhost: it has no authentication, so anyone who reaches the port can run
  code. A remote server is reached through the script's ssh tunnel, so URLs and the launch config don't change.

## Procedure
**0. Preconditions.** `.vscode/launch.json` must contain this configuration (create the file, or merge into
`configurations`):
```json
{ "type": "java", "name": "Attach to Tomcat", "request": "attach", "hostName": "localhost", "port": 8000,
  "projectName": "<artifactId from webapp/pom.xml>", "sourcePaths": ["${workspaceFolder}/webapp/src/main/java"] }
```
The JVM only stops on executable statements. If the given line is a comment, blank, an import, an annotation
or a lone brace, use the next statement and mention the move in the report.

**1. Build.** Run `tomcat.sh build` (`./mvnw clean package -pl webapp -am`; exploded app in `webapp/target/<finalName>/`).
It builds the Java classes and the React frontend (Maven's own Node runs `npm ci`, the TypeScript check and rspack
into `app/main.js`). The first build downloads Node (then cached in `~/.m2`) and the npm packages, so it needs network
access and takes longer. On failure, report the errors it prints and stop: Java compiler errors, or, after
`==> frontend errors`, the TypeScript/rspack ones. Nothing has started yet, so there's nothing to clean up.

**2. Deploy + start.** Run `tomcat.sh up --debug`: it stops a running Tomcat, rsyncs the exploded dir to
`webapps/<finalName>/`, runs `catalina.sh jpda start` (JDWP `localhost:8000`) and waits for startup. Read any
SEVERE/Exception lines it prints: a failed deployment is often the real bug.

**3. Attach + breakpoint.**
1. `clear_all_breakpoints`: stale breakpoints from earlier sessions would pause unrelated requests.
2. `add_breakpoint(fileFullPath, line[, condition])`. Its "no session active" warning is expected.
3. `start_debugging(fileFullPath=<same file>, workingDirectory=<project root>, configurationName="Attach to Tomcat")`
   should return `sessionActive: true`.

**4. Trigger the request.**
- **What the page requests.** `/world` is a React app, so one page view is several requests and only some of them
  reach Java code:
  | What happens in the browser | Request | Server code |
  |---|---|---|
  | page load | `GET world?lang=xx` | `HelloServlet`: HTML shell only (fallback greeting + `<script src="app/main.js">`) |
  | the bundle loads | `GET app/main.js` | Tomcat's static file serving, no application code |
  | first render, and every language switch | `GET api/greeting?lang=xx`, `Accept: application/json` | `GreetingApiServlet` |

  Requesting `world` never reaches `GreetingApiServlet`, because only the browser's JavaScript calls the API. To debug what
  a UI action does on the server, request that action's API URL directly, with the same headers.
- URL: the request's URL if given, otherwise `tomcat.sh url <File.java>` (prints `http://localhost:8080/<finalName>/<first
  @WebServlet pattern>`). Exit code 2 means the file is not a servlet: find the `@WebServlet` whose code path
  calls into it and use that URL.
- `tomcat.sh request <url> [curl args]`, e.g. `-X POST -H 'Content-Type: application/json' -d '{"a":1}'`. curl runs
  detached because the HTTP call blocks while the breakpoint holds the thread.
- `get_debug_status(waitForPauseSeconds=30)`. Still `running`: run `tomcat.sh response 5`. A finished request means the
  line wasn't on the executed path (wrong URL or method, non-executable line). Retry at most once with a
  corrected URL or line, then report what happened and go to step 6.

**5. Inspect.**
- Read the position from `stackTrace[0]` (`Class.method(...):<line>`). `currentLine` can be `null` after a step.
- **Strings don't render as text**: `evaluate_expression` shows a String's internals (`coder`, `hash`, `value[]`).
  Ask questions whose answer is a primitive: `s == null`, `s.equals("x")`, `s.length()`, `s.startsWith("/api")`,
  `s.charAt(0)`, `list.size()`, `map.containsKey("k")`, `obj instanceof Foo`. To recover an unknown string,
  combine `startsWith`, `length()` and `substring(i).equals(...)`, or read it with `charAt(i)`.
- Use `list_variable_names` to see which locals exist. Use `get_variables_values` only for small locals: on
  `req`/`resp` it dumps Tomcat's whole object graph.
- Use `step_over` / `step_into` / `step_out`, and re-read the position after each step.
- Expressions execute real code in the live server. Avoid side effects (setters, `getWriter()`,
  `getInputStream()`, `getParameter()` on a POST body still needed) unless the request asks for them.

**6. Release and clean up (also after any failure in steps 3-5).** A suspended thread keeps the HTTP call
hanging and blocks Tomcat's shutdown, so release in this order:
1. `continue_execution` until `get_debug_status` reports `running`.
2. `tomcat.sh response 15` gives the status line and body the request produced.
3. `clear_all_breakpoints`, then `stop_debugging` (ignore its canned "ROOT CAUSE ANALYSIS CHECKPOINT" text;
   detaching does not stop Tomcat).
4. `tomcat.sh stop`, or `tomcat.sh keep` if the request asked to keep the server running.

A Stop hook checks this: if Tomcat is still up when you end your turn, it sends you back once to complete step 6, and
on a second stop it shuts Tomcat down itself.

## Troubleshooting
| Symptom | Fix |
|---|---|
| `up --debug`: `JDWP not listening on 8000` | Another process holds 8000 (`lsof -iTCP:8000 -sTCP:LISTEN`), or set `JPDA_PORT` in the env file and the launch.json `port` to match. |
| `build` fails with `==> frontend errors` | TypeScript or rspack error in `webapp/src/main/frontend`: report it (you're an observer). No `node` under `webapp/target/node`: the Node download failed (offline?). |
| Page shows the plain greeting without the Material UI card | `app/main.js` didn't load or threw: `tomcat.sh request <base>/app/main.js` then `response` (404 = stale or failed build: `build` + `up`). This is browser-side, not a breakpoint problem. |
| `start_debugging` doesn't attach | Tomcat not up (`tomcat.sh status`), or the launch config's name or port doesn't match. |
| Paused, but locals can't be evaluated | Classes compiled without `-g`; look for `<debug>false</debug>` in the pom. |
| Never hits; request returned 404 | Wrong URL. Context = `<finalName>`, path = `@WebServlet urlPatterns`; trust those over README text. |
| Never hits; request returned 200 | Line not on the executed path, or a stale deployment: rerun `tomcat.sh build` then `up --debug`. |
| Need to debug `init()` or listeners | `up --debug` can't do it: it waits for startup, and a JVM started with `suspend=y` doesn't start until a debugger attaches. Start manually with `JPDA_SUSPEND=y JPDA_ADDRESS=localhost:8000 $TOMCAT_HOME/bin/catalina.sh jpda start`, attach, then continue. |

## Final report (your last message; keep it tight)
1. **Result**: breakpoint hit or not (and why), plus the HTTP status of the request.
2. **Where**: `File.java:line` in `Class.method`, plus up to 3 application frames (skip Tomcat internals).
3. **Findings**: each question → answer + the expression that proves it, e.g.
   `req.getRequestURI().equals("/java-remote-tomcat/world") → true`.
4. **Steps**: one line each: build, deploy, URL used, steps and evaluations.
5. **Cleanup**: debugger detached, breakpoints cleared, Tomcat stopped (or kept running on request).
6. **Anomalies**: SEVERE log lines, surprising values, a moved breakpoint. Omit if none.
