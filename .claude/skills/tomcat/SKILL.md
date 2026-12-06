---
name: tomcat
description: Build this Maven webapp and run it on a local or remote Apache Tomcat 11 (build, deploy, start, stop, status, logs, send a request). The base the tomcat-debug and feature-impl skills build on.
when_to_use: Use whenever the user wants to build the WAR, deploy it, start/stop/restart Tomcat, check whether it is up, read catalina.out, or hit a URL of the deployed app ("deploy it", "start tomcat", "is the server up", "restart with the new build", "show the tomcat logs"). For breakpoints and runtime inspection use tomcat-debug; for implementing features use feature-impl.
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
  "stop it" = `stop`; "is it up?" = `status`. Run `build` before `up`/`deploy` whenever sources changed.
- Leave Tomcat in the state the user asked for. A server started here stays running until the user says
  otherwise (no Stop hook in this skill); say so in the report, with the URL.
- Settings live in `.claude/tomcat.env` (all commented out = local `~/tomcat`, HTTP 8080, JDWP 8000). For a remote
  server set `TOMCAT_HOST` (ssh destination) and `TOMCAT_HOME` (absolute path on that host) there; deploy then goes
  over rsync+ssh and HTTP/JDWP are tunnelled to localhost, so URLs stay `http://localhost:<port>/...`.
- A URL is `/<finalName from pom.xml>/<@WebServlet urlPatterns>`; `url <File.java>` derives it.

## Commands
| Command | What it does | Success line |
|---|---|---|
| `build` | `./mvnw clean package`; exploded app in `target/<finalName>/` | `BUILD_OK target/<ctx>` |
| `deploy` | rsync the exploded app into `webapps/<finalName>/` (a running Tomcat reloads it) | `DEPLOY_OK` |
| `start [--debug]` | `catalina.sh start`, wait for startup and the context's deployment; `--debug` = `jpda start` with JDWP on `localhost:$JPDA_PORT`. Refuses if already up. | `UP_OK http=...` |
| `stop` (= `down`) | `shutdown.sh`, wait for the port to free; kills only a Tomcat JVM if shutdown hangs | `DOWN_OK` |
| `up [--debug]` | `stop` if running → `deploy` → `start [--debug]` | `UP_OK http=...` |
| `keep` | mark the running server "leave running", so tomcat-debug's Stop hook doesn't stop it | `KEEP_OK` |
| `state` | one-word state for scripts and hooks | `STATE stopped\|running\|kept` |
| `status` | context, server, TOMCAT_HOME, ports 8080/8000/8005, last log lines | — |
| `logs [N]` | last N lines of `catalina.out` (default 50) | — |
| `url <File.java>` | `http://localhost:<port>/<ctx>/<first @WebServlet pattern>`; exit 2 if not a servlet | — |
| `request <url> [curl args]` | curl in the background (survives a breakpoint holding the thread) | `REQUEST_SENT` |
| `response [secs]` | wait for that curl, print status line, headers, body (`PENDING`, exit 3, if still blocked) | `CURL_EXIT n` |

For a plain synchronous check of a running server, `request` + `response` is the way: e.g.
`request http://localhost:8080/java-remote-tomcat/world?lang=tr` then `response 15`.

## Troubleshooting
| Symptom | Fix |
|---|---|
| `ERROR: no Tomcat at ~/tomcat` | Set `TOMCAT_HOME` in `.claude/tomcat.env`. |
| `start`: already listening on 8080 | Another Tomcat runs: `stop` (or `up`, which stops it first). |
| `JDWP not listening on 8000` (`--debug`) | Something else holds 8000 (`lsof -iTCP:8000 -sTCP:LISTEN`), or set `JPDA_PORT` in the env file. |
| `context /<ctx> was not deployed` | Read the SEVERE/Exception lines it printed, or `logs 100`; often a class or annotation error. |
| 404 on the app URL | Context = `<finalName>`, path = `@WebServlet urlPatterns`; trust those over README text. |

## Report
The commands run with their `*_OK` / `ERROR` lines, any SEVERE/Exception lines, the final server state
(stopped, or running at which URL, with JDWP if `--debug`), and for a request the HTTP status and relevant body lines.
