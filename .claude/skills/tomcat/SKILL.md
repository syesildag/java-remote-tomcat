---
name: tomcat
description: Build this Maven webapp and run it on a local or remote Apache Tomcat 11 (build, deploy, start, stop, status, logs, send a request). The base the tomcat-debug and feature-proof skills build on.
when_to_use: Use whenever the user wants to build the WAR, deploy it, start/stop/restart Tomcat, check whether it is up, read catalina.out, or hit a URL of the deployed app ("deploy it", "start tomcat", "is the server up", "restart with the new build", "show the tomcat logs", "set up hot swap", "hot reload the React page", "start the frontend dev server"). For breakpoints and runtime inspection use tomcat-debug; for implementing features use feature-impl.
argument-hint: "<build|deploy|start|stop|up|keep|status|logs|url|request|response> [args]"
allowed-tools: Bash(.claude/skills/tomcat/scripts/tomcat.sh *), Read, Grep, Glob
---

Run the Tomcat action the user asked for with this skill's script, then report the outcome.

Action: $ARGUMENTS

If the action above is empty, run `status` and report it.

## Ground rules
- Every step goes through one script, called by its full path from the project root (shell state doesn't
  persist between Bash calls, and the fixed spelling is what the permission allow rule matches):
  `.claude/skills/tomcat/scripts/tomcat.sh <command>`. It prints `*_OK ...` on success, or `ERROR: ...` with
  a non-zero exit. Go beyond the script only to diagnose one of its failures.
- Map plain requests onto commands: "deploy and run" / "restart with the new code" = `build` then `up`;
  "stop it" = `stop`; "is it up?" = `status`; "hot swap" / "change code without restarting" = see Hot swap.
  Run `build` before `up`/`deploy` whenever sources changed.
- Leave Tomcat in the state the user asked for. A server started here stays running until the user says
  otherwise (no Stop hook in this skill); say so in the report, with the URL.
- Settings live in `.claude/tomcat.env` (all commented out = local `~/tomcat`, HTTP 8080, JDWP 8000). For a remote
  server set `TOMCAT_HOST` (ssh destination) and `TOMCAT_HOME` (absolute path on that host) there; deploy then goes
  over rsync+ssh and HTTP/JDWP are tunnelled to localhost, so URLs stay `http://localhost:<port>/...`.
- A URL is `/<finalName from webapp/pom.xml>/<@WebServlet urlPatterns>`; `url <File.java>` derives it. The WAR is the
  `webapp/` module (override with `WEBAPP_DIR` in `.claude/tomcat.env`); the `batch/` module never deploys.

## Commands
| Command | What it does | Success line |
|---|---|---|
| `build` | `./mvnw clean package -pl webapp -am` (the WAR module only): Java classes plus the React frontend (Maven's own Node runs `npm ci`, the TypeScript check and rspack into `app/main.js`); exploded app in `webapp/target/<finalName>/`. On a frontend failure it reruns `npm run build` to print the TypeScript/rspack errors (`==> frontend errors`), which Maven's `-q` output hides | `BUILD_OK webapp/target/<ctx>` |
| `deploy` | rsync the exploded app into `webapps/<finalName>/`. A running Tomcat does **not** reload it (no `reloadable`, no `web.xml` to watch): new code takes effect at the next start, so use `up`. Removes a stale `webapps/<finalName>.war`, which would shadow it (refuses while Tomcat runs: use `up`) | `DEPLOY_OK` |
| `start [--debug]` | `catalina.sh start`, wait for startup and the context's deployment; `--debug` = `jpda start` with JDWP on `localhost:$JPDA_PORT`. Refuses if already up. | `UP_OK http=...` |
| `stop` (= `down`) | `shutdown.sh`, wait for the port to free; kills only a Tomcat JVM if shutdown hangs | `DOWN_OK` |
| `up [--debug]` | `stop` if running → `deploy` → `start [--debug]` | `UP_OK http=...` |
| `keep` | mark the running server "leave running", so tomcat-debug's Stop hook doesn't stop it | `KEEP_OK` |
| `state` | one-word state for scripts and hooks; `debug` = running and started with `--debug` (the only state tomcat-debug's Stop hook acts on) | `STATE stopped\|running\|kept\|debug` |
| `status` | context, server, TOMCAT_HOME, ports 8080/8000/8005, last log lines | — |
| `logs [N]` | last N lines of `catalina.out` (default 50) | — |
| `url <File.java>` | `http://localhost:<port>/<ctx>/<first @WebServlet pattern>`; exit 2 if not a servlet | — |
| `request <url> [curl args]` | curl in the background (survives a breakpoint holding the thread) | `REQUEST_SENT` |
| `response [secs]` | wait for that curl, print status line, headers, body (`PENDING`, exit 3, if still blocked) | `CURL_EXIT n` |

For a plain synchronous check of a running server, `request` + `response` is the way: e.g.
`request http://localhost:8080/java-remote-tomcat/world?lang=tr` then `response 15`.

## Hot swap (code changes without a restart)
The script has no hot-swap command of its own; it starts Tomcat so that VS Code can swap code into the running JVM.
The user's one-step route: F5 on the launch config **Tomcat: Hot Swap Dev** (its `preLaunchTask` in `.vscode/tasks.json`
runs `build`, `up --debug`, `keep`, then VS Code attaches; `.vscode/settings.json` sets `hotCodeReplace` to `auto`).
1. `build`, `up --debug`, then `keep`. `keep` stops tomcat-debug's Stop hook from shutting this
   server down when a turn ends.
2. Tell the user: in VS Code, Run and Debug → **Attach to Tomcat** (`.vscode/launch.json`, port 8000 = `JPDA_PORT`).
   Then edit and save a `.java` file. VS Code compiles it, and its Java debugger's Hot Code Replace
   (`java.debug.settings.hotCodeReplace`, default `manual`: click the ⚡ toolbar button; `auto` applies on save) redefines
   the class in the running JVM. The next request runs the new code. Needs `java.autobuild.enabled` (on by default).
3. Only **method-body** changes can be swapped. Added/removed fields or methods, changed signatures, new classes
   and annotation changes (e.g. `@WebServlet` URL) are rejected: then `build` + `up --debug` (+ `keep`).
4. Swapped code lives only in the JVM's memory, not in `webapps/`: a restart brings back the deployed code. So
   before stopping, or before trusting a restart, run `build` + `up` to deploy what was swapped.
Frontend changes (`webapp/src/main/frontend`) are not Java code, so Hot Code Replace never applies to them: use the
frontend hot reload below, or `build` + `up` (+ `keep`) and reload the page.
Claude cannot trigger a swap itself (the debugmcp tools have no class redefinition); it only prepares the server.

## Frontend hot reload (rspack dev server)
For work on the React page (`webapp/src/main/frontend`): saved `.tsx`/`.ts` changes appear in the open page in well under
a second, without a reload and keeping component state (React Fast Refresh). No Maven build or deploy is involved.
1. `build`, then `up` (or `up --debug` + `keep` to keep Java breakpoints/hot swap too). Tomcat stays the source of the
   HTML shell (`HelloServlet`) and the API.
2. Start the dev server in the background (it runs until stopped):
   `cd webapp/src/main/frontend && npm run dev` (system Node 20.19+/22.12+; without one, prefix
   `PATH="$PWD/../../../target/node:$PATH"` to use the Node Maven installed). It listens on port 3000.
   In VS Code the user can run the task **Frontend: dev server** instead; **Dev: stop everything** stops it and Tomcat.
3. Open **http://localhost:3000/java-remote-tomcat/world**. The dev server serves `app/*` from memory and proxies every
   other `/java-remote-tomcat/` path to Tomcat (`TOMCAT_URL`, default `http://localhost:8080`), so the shell and the
   API are the real ones. Port 8080 keeps serving the deployed production bundle.
4. Edits to `main.tsx` or `rspack.config.ts` need a full page reload or a dev server restart, respectively.
   Changes to the Java side still need hot swap or `build` + `up`.
5. When done: stop the dev server (Ctrl-C, or kill the `rspack serve` process) and Tomcat (`stop`). Before
   deploying, `build` produces the production bundle; the dev server never writes to `webapp/target`.

## Troubleshooting
| Symptom | Fix |
|---|---|
| `ERROR: no Tomcat at ~/tomcat` | Set `TOMCAT_HOME` in `.claude/tomcat.env`. |
| `start`: already listening on 8080 | Another Tomcat runs: `stop` (or `up`, which stops it first). |
| VS Code: "Hot code replace failed" / changes ignored | Change was not method-body-only (step 3 of Hot swap): `build` + `up --debug` + `keep`, re-attach. |
| `JDWP not listening on 8000` (`--debug`) | Something else holds 8000 (`lsof -iTCP:8000 -sTCP:LISTEN`), or set `JPDA_PORT` in the env file. |
| `context /<ctx> was not deployed` | Read the SEVERE/Exception lines it printed, or `logs 100`; often a class or annotation error. |
| 404 on the app URL | Context = `<finalName>`, path = `@WebServlet urlPatterns`; trust those over README text. |

## Report
The commands run with their `*_OK` / `ERROR` lines, any SEVERE/Exception lines, the final server state
(stopped, or running at which URL, with JDWP if `--debug`), and for a request the HTTP status and relevant body lines.
