---
name: batch-debug
description: Live-debug a batch job of this project's batch module (a class with main() in com.example.batch). Builds the jar, starts the job suspended under JDWP through the generic BatchReplay launcher with the job name and arguments given here, attaches the debugmcp debugger, stops at a breakpoint, inspects runtime values, lets the job finish and reports its output and exit code. Probe mode does the same for any code of the project, webapp included: a disposable job, written outside the repo and deleted afterwards, calls the code under test so a breakpoint in it shows real values, with no Tomcat.
when_to_use: Use whenever the user wants to set a breakpoint in a batch job, step through one, or see what a variable actually is while a job runs with particular arguments, even if they only say "debug HelloJob with Tomcat" or "why does ImportJob exit 2 for this file". Also (probe mode) to reproduce or explain a bug in any method, webapp code included, by calling it directly under the debugger ("why does language("pt-BR") return en", "show what parseX does with this input"). Not for servlets in a running Tomcat with real requests (use tomcat-debug), compile errors or unit tests.
argument-hint: "<File.java:line> <Job> [job args...] [-- questions]  |  probe <what to call, with which inputs> <File.java:line> [-- questions]"
allowed-tools: Bash(.claude/skills/batch-debug/scripts/batch-debug.sh *), Read, Grep, Glob, Write, Edit, mcp__debugmcp__add_breakpoint, mcp__debugmcp__remove_breakpoint, mcp__debugmcp__clear_all_breakpoints, mcp__debugmcp__list_breakpoints, mcp__debugmcp__start_debugging, mcp__debugmcp__stop_debugging, mcp__debugmcp__get_debug_status, mcp__debugmcp__continue_execution, mcp__debugmcp__step_over, mcp__debugmcp__step_into, mcp__debugmcp__step_out, mcp__debugmcp__evaluate_expression, mcp__debugmcp__get_variables_values, mcp__debugmcp__list_variable_names
hooks:
  Stop:
    - hooks:
        - type: command
          command: "\"$CLAUDE_PROJECT_DIR\"/.claude/skills/batch-debug/scripts/batch-debug.sh guard"
---

Run one live debug cycle of a batch job and report what you observed at runtime:
**build → start suspended (JDWP) → breakpoints → attach → inspect → release → output + exit code → clean up**.

Request: $ARGUMENTS

## Inputs (from the request)
- **Job** (required): the class to run, as a simple name in `com.example.batch` (`HelloJob`) or fully qualified. Given only a
  file, use its class. If the request names no job, say so and stop without starting anything.
  A request starting with `probe` (or asking what some method does with given inputs, rather than how a job runs)
  is **probe mode**: the job is a disposable probe you write, see "Probe mode" below.
- **Job arguments**: everything after the job name, in order, passed through unchanged, up to a standalone `--`; what
  follows `--` is the questions, never job arguments. Quote arguments that contain spaces in the shell call. None given = run the job without arguments, and say so.
- **Breakpoint**: file + line, resolved to an absolute path under `batch/src/main/java` (in probe mode, also
  `webapp/src/main/java`). Given only a method, use its first
  executable line. None given = the first executable line of the job's `run` (or `main`), and say so. More than one is fine.
- **Questions**: what to find out. Default: confirm the hit, report the position, list the locals, and give the values
  that decide the job's path (arguments, branch conditions).

## How it fits together (why the steps look like this)
- Jobs are not started by VS Code. `batch-debug.sh start` runs
  `java -agentlib:jdwp=...,suspend=y,address=localhost:8001 -cp <jar> com.example.batch.BatchReplay <Job> [args...]`.
  `BatchReplay` loads the job by reflection and calls its `run(String[], PrintStream, PrintStream)` (or `main`), so the job
  and its arguments come straight from this skill's arguments and no launch config has to change between runs.
- `suspend=y` freezes the JVM before `main`: breakpoints added before attaching are installed while it waits, so
  even the first line of a job is hittable. A suspended JVM never ends on its own, so clean up always.
- The debugger attaches with the arg-less launch config **"Attach to Batch"** (port 8001; Tomcat's debugging uses 8000).
- Every shell step is a command of `.claude/skills/batch-debug/scripts/batch-debug.sh`, called by that exact path from the project
  root (shell state doesn't persist between Bash calls, and the fixed spelling is what the permission rule matches). It
  prints `*_OK ...` on success, or `ERROR: ...` with a non-zero exit.
- You are an observer: leave application code unchanged so the run reflects the user's code. The only files you may
  write are `.vscode/launch.json` (step 0) and, in probe mode, the probe's own `.java` file outside the repo.

## Probe mode (a disposable job for any code)
Use it to see what a method does with given inputs, for example to reproduce a bug, in code that no batch job calls,
webapp code included. No Tomcat, no HTTP, no deploy: just the code path, with real values under the debugger.
- **Where it lives:** `probe-new` creates the probe in this script's state dir (`~/.cache/batch-debug/…/probe/`), never
  in the repo, so it can't be committed. `probe-build` compiles it against **both** modules' classes plus the servlet
  API; that's how a probe can call webapp code although the batch module itself must not depend on the webapp.
- **Its package:** use the package of the code under test (`com.example.LanguageProbe` to call `HelloServlet`).
  The interesting methods are package-private, and a probe in another package fails to compile with "is not public".
- **Its shape:** the generated skeleton is a job with `public static int run(String[] args, PrintStream out,
  PrintStream err)`. Make it call the code under test with `args` and print each result. Keep it a driver: no
  assertions and no copies of the logic being probed.
- **Breakpoints go in the code under test**, not in the probe: that frame holds the values that matter. Verified:
  "Attach to Batch" hits and evaluates in webapp classes too, so no other launch config is needed.
- **Steps 1 and 2 become:**
  1. `batch-debug.sh probe-new <package.ClassName>` prints `PROBE_NEW <path>`.
  2. Fill in `run()` at that path with Edit.
  3. `batch-debug.sh probe-build` (runs `mvnw compile` for both modules, then compiles the probe) prints `PROBE_OK <fqcn>`.
  4. `batch-debug.sh start <fqcn> [inputs...]`.

  Steps 3 to 5 are unchanged.
- **Erase:** after step 5, `batch-debug.sh probe-clean`. The Stop hook also deletes a probe left behind once its job
  has ended. Report the probe's source in your report, so the reader sees exactly what was called.

## Procedure
**0. Preconditions.** `.vscode/launch.json` must contain this configuration (create the file, or merge into `configurations`):
```json
{ "type": "java", "name": "Attach to Batch", "request": "attach", "hostName": "localhost", "port": 8001,
  "projectName": "<artifactId from batch/pom.xml>", "sourcePaths": ["${workspaceFolder}/batch/src/main/java"] }
```
The JVM stops only on executable statements. If a given line is a comment, blank, an import, an annotation or a lone
brace, use the next statement and mention the move in the report.

**1. Build.** `batch-debug.sh build` (tests skipped: a failing test must not stop you debugging the code it tests). On
failure, report the compiler errors and stop; nothing has started yet.

**2. Start.** `batch-debug.sh start <Job> [args...]`. `START_OK` only means the JVM is waiting for the debugger: an unknown
job or bad arguments show up later, in step 5's output. `ERROR: port 8001 already in use` usually means a leftover JVM
from an earlier run; `batch-debug.sh stop` frees it if this script started it, otherwise report the `lsof` line and stop.

**3. Breakpoints + attach.**
1. `clear_all_breakpoints` (stale ones from earlier sessions would pause in unexpected places).
2. `add_breakpoint(fileFullPath, line[, condition])` for each breakpoint. The "no session active" warning is expected.
3. `start_debugging(fileFullPath=<the job's file>, workingDirectory=<project root>, configurationName="Attach to Batch")`
   should return `sessionActive: true`; attaching resumes the JVM.
4. `get_debug_status(waitForPauseSeconds=30)`. If it says `paused` but `stackTrace` is empty, the stack wasn't fetched
   yet: call it again with a few seconds' wait. If it says `running` or `no-session`, the line was not on the executed
   path (or the job failed before reaching it): read `batch-debug.sh output 5` and say what happened.

**4. Inspect.**
- Position: `stackTrace[0]` (`Class.method(...):line`). When reporting frames, skip JDK internals: a call through
  `BatchReplay` passes `Method.invoke`, `DirectMethodHandleAccessor` and hex-named `invokeStatic` frames.
- **Strings don't render as text**: values show a String's internals (`coder`, `hash`, `value[]`). Ask questions whose answer
  is a primitive: `s.equals("x")`, `s.length()`, `s.isEmpty()`, `s.startsWith("a")`, `s.charAt(0)`, `args.length`,
  `list.size()`, `obj == null`. To recover an unknown string, combine `length()`, `startsWith` and `charAt(i)`.
- `list_variable_names` to see what exists; `get_variables_values` for small locals. Its listing repeats each array
  element (`args[0]`, `args[1]`, `args[0]`, `args[1]` is a 2-element array); count distinct indices. Without evaluation,
  a String's `value[]` entries still give its length, and a step shows which branch a condition took.
- `step_over` / `step_into` / `step_out`, re-reading the position after each.
- Expressions run real code in the job: avoid side effects (writes, `println`, consuming streams) unless asked.
- **If `evaluate_expression` fails** ("Project ... cannot be found" / "please specify projectName"): the Java language
  server hasn't imported the batch module. Every later debugmcp call may then fail with "no active debug target ... several
  VS Code windows": re-route with `add_breakpoint` on a line you already used (it adds a harmless duplicate). Continue with
  `get_variables_values` and stepping, and tell the user to run *Java: Clean Java Language Server Workspace* in VS Code.

**5. Release and collect (also after any failure in steps 3-4).**
1. `clear_all_breakpoints`, then `continue_execution` (clearing first keeps later breakpoints from pausing the job again).
2. `batch-debug.sh output 15`: the job's stdout/stderr and `BATCH_EXIT=<code>`. `BatchReplay` codes: the job's own code;
   1 = the job threw (stack trace in the output); 2 = usage error (also: unknown job, no entry point). `running` means it
   is still paused or busy: check `get_debug_status`, continue again, then re-read.
3. `stop_debugging` if a session is still active (after the job ends debugmcp usually reports `no-session` by itself;
   ignore its canned "ROOT CAUSE ANALYSIS CHECKPOINT" text).
4. `batch-debug.sh stop`: kills the JVM if still alive; harmless otherwise.
5. Probe mode: `batch-debug.sh probe-clean` deletes the probe.

A Stop hook checks this: if the job's JVM is still alive when you end your turn, it sends you back once to finish step 5,
and on a second stop it kills the JVM itself.

## Final report (your last message; keep it tight)
1. **Result**: breakpoint hit or not (and why), the job's exit code and its output.
2. **Where**: `File.java:line` in `Class.method`, plus the application frames that led there (no JDK frames).
3. **Findings**: each question → answer + the expression or variable read that proves it, e.g. `name.equals("Tomcat") → true`.
4. **Steps**: one line each: build, the exact `COMMAND` line from `start`, breakpoints, steps and evaluations. In probe
   mode, also the probe's `run()` body (a few lines), so the reader sees exactly what was called.
5. **Cleanup**: breakpoints cleared, debugger detached, JVM ended (`STATE exited code=N`), probe deleted (probe mode).
6. **Anomalies**: a moved breakpoint, evaluation unavailable (and the fix), surprising values. Omit if none.
