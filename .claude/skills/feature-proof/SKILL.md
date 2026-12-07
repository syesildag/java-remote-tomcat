---
name: feature-proof
description: Prove that behaviour works at runtime in this Java project (Tomcat 11 webapp with a React frontend, or batch jobs): smoke-test HTTP-visible behaviour on a deployed Tomcat, check what a user sees in a real browser, and live-debug batch job runs under the debugger, then report what was observed, with a verdict per behaviour. Use when the user wants proof that an endpoint, page or batch job behaves as described, not only unit tests ("smoke test /health", "does the /world language switch work", "check the page in a browser", "run HelloJob with two names under the debugger", "prove the new endpoint works on Tomcat"), or as the runtime step that feature-impl hands over after building a change. Not for writing or changing code (use feature-impl), reading a value at a breakpoint in a running servlet (use tomcat-debug), or unit tests.
argument-hint: "<behaviours, each with its expected result> | changed: <changed files> [no smoke] [no browser] [no debug]"
allowed-tools: Bash(.claude/skills/feature-proof/scripts/feature-proof.sh *), Bash(.claude/skills/feature-impl/scripts/feature-impl.sh verify), Bash(.claude/skills/batch-debug/scripts/batch-debug.sh *), Bash(.claude/skills/playwright/scripts/pw.sh *), Bash(.claude/skills/tomcat/scripts/tomcat.sh *), Skill(batch-debug), Skill(playwright), Read, Grep, Glob, mcp__debugmcp__add_breakpoint, mcp__debugmcp__clear_all_breakpoints, mcp__debugmcp__start_debugging, mcp__debugmcp__stop_debugging, mcp__debugmcp__get_debug_status, mcp__debugmcp__continue_execution, mcp__debugmcp__step_over, mcp__debugmcp__step_into, mcp__debugmcp__step_out, mcp__debugmcp__evaluate_expression, mcp__debugmcp__get_variables_values, mcp__debugmcp__list_variable_names
---

Prove the behaviours below at runtime in this Java project and report what you observed, with evidence: **classify →
smoke → live debug → browser check → report → clean up**. You observe and report; you do not change code. A mismatch
goes back to the caller (feature-impl fixes it test-first) or to the user.

Behaviours: $ARGUMENTS

If the behaviours above are empty, report that the skill needs them (e.g. `/feature-proof GET /health returns 200 and
{"status":"UP"}`) and stop. The `changed:` part is optional: when given, it tells you which checks apply.

## Ground rules
- Every Tomcat, browser and debugger step goes through its skill or script, by its full path from the project root,
  as the allow rules match it: `.claude/skills/feature-proof/scripts/feature-proof.sh <command>` for smoke tests,
  and the playwright and batch-debug skills for the rest. feature-proof.sh prints `SMOKE_OK ...` on success, or
  `ERROR: ...` with a non-zero exit.
- The build must be current before a browser check or a deployed smoke test on an existing deployment. A fresh
  `smoke` builds by itself. After edits that feature-impl has not verified, run
  `.claude/skills/feature-impl/scripts/feature-impl.sh verify` first (it prints `VERIFY_OK`).
- Use the project's own URLs: a URL is `/<finalName>/<@WebServlet urlPatterns>`, and the context path comes from
  `webapp/pom.xml`.

## Procedure
**1. Classify.** Decide which checks the behaviours need, from the `changed:` files or, if absent, from what the
behaviours name:

| The change is… | Checks |
|---|---|
| HTTP-visible (servlet, filter, listener, static page, JSON, headers, status codes) | **smoke** (step 2) |
| frontend code (`.tsx`/`.ts`), what the page shows, or how it reacts to clicks, typing, errors | **browser** (step 4) |
| a servlet's HTML or data that the page then uses (the shell, attributes React reads, JSON the UI displays) | **smoke and browser**: smoke proves the server side, the browser proves the page uses it |
| a batch job (`batch/`, a `main()` launched with `java`) | **live debug** (step 3) |
| only a JSON API, headers or status codes no page uses yet, a filter, a listener | **smoke** only; say so when you skip the browser |
| no runtime effect (a pure value class, a test helper) | nothing; say so and stop |

Skip a check that the prompt rules out: `no smoke` skips steps 2 and 3, `no browser` skips step 4, `no debug` skips
step 3. Name each skipped check in the report with the reason.

**2. Smoke (HTTP-visible behaviours).** Run `feature-proof.sh smoke <path-after-context> [curl args]`, e.g.
`smoke 'world?lang=tr'`, `smoke api/items -X POST -d 'x=1'`, `smoke world -H 'Accept-Language: de'`. One call
deploys, requests, prints status + body and stops Tomcat again. It prints `SMOKE_OK HTTP <code>` only for a
2xx/3xx status; when an error status is the intended behaviour (e.g. a 400 for invalid input), pass it first:
`smoke --expect 400 api/items -X POST -d 'qty=-1'`. Request each new behaviour once, plus one
existing URL to show it still works. If Tomcat is unavailable (`ERROR: no Tomcat at ...`), report that and stop
here for smoke; the unit tests stay the only proof.

**3. Live debug (batch job behaviours, unless "no debug").** Unit tests call `run()` directly; this run
proves the built jar does the same when the job is launched the real way (`BatchReplay <Job> [args]`), and shows the
new code executing with real values. For each new behaviour (at most 3 runs), invoke the **batch-debug** skill with
the Skill tool, `skill: "batch-debug"`, args: `<File.java:line> <Job> <job args...> -- <question>`:
- **line**: the first executable line of the new or changed logic (the branch or computation the behaviour adds,
  not `main()`), so a hit proves the new path ran.
- **job args**: arguments that exercise that behaviour, the same inputs as its unit test where possible.
- **question** (after `--`, so it is never passed to the job): the value that decides the behaviour and the expected result, e.g.
  `HelloJob.java:31 HelloJob Ada Linus -- names.size() should be 2; expect "Hello, Ada and Linus!" and exit 0`.

batch-debug builds, runs, inspects and cleans up by itself (its Stop hook kills a leftover JVM). Wait until its run is
fully cleaned up (`STATE exited code=N`) before the next run or your report. Compare each run's output and
`BATCH_EXIT` with the spec. If the debugger can't attach (debugmcp unavailable), report that and stop here for live
debug. If the Skill tool can't find batch-debug, Read `.claude/skills/batch-debug/SKILL.md` and follow its procedure directly.

**4. Browser check (page behaviours, unless "no browser").** Smoke shows what the server sends; only a browser shows
what the user gets after the React app (`webapp/src/main/frontend`) has run. The frontend has no unit tests, so for
frontend behaviour this check is the test. Invoke the **playwright** skill with the Skill tool, `skill: "playwright"`,
args: `<page> <the behaviours to check, each with its expected result>`. Put all the behaviours in one invocation; a
second one is only for re-checking after a fix. Write the checks so the browser can disprove them:
- **Act like the user does:** click the menu and the option, not `goto ?lang=xx`, when the feature is about the click.
- **Name what decides the result:** the visible text, the URL, the API request and its status, console errors,
  "no reload" (window marker).
- **For error handling, make the failure happen:** fake the API with the skill's `route` command (`--status=500`, or
  JSON of the wrong shape), check the page's reaction, then `unroute` and check that it recovers.
- **Before/after, if the feature fixes something users saw:** the same scenario that showed the problem.

Example: `world The menu offers all 6 languages after a failed first load (route api/greeting 500 → heading shows
the server greeting "Merhaba Dünya!" on ?lang=tr, error box with Retry); after unroute, Retry → api/greeting 200,
error box gone, no reload.`

The playwright skill starts Tomcat if it's down (using the current build), takes screenshots it looks at, and stops
what it started. Compare its observations with the behaviours. If Tomcat can't start, report that and stop here for
the browser check. If the Skill tool can't find playwright, Read `.claude/skills/playwright/SKILL.md` and follow it directly.

**5. Verdict and report.** For each behaviour, one verdict:
- **PROVEN**: the observed value matches the expected result, with the evidence.
- **MISMATCH**: it differs. Report the expected and the observed value, and where it was decided
  (`File.java:line` for a debug run, the request or DOM fact for smoke or browser). Do not fix it here.
- **SKIPPED**: the check was not run, and why.

A mismatch is a finding: if you were invoked by feature-impl, it fixes the code (failing test first) and calls you
again. If you were invoked by the user, say what the fix would be and ask whether to run feature-impl with it.

## Troubleshooting
| Symptom | Fix |
|---|---|
| Smoke returns 404 | Path is relative to the context: pass `world`, not `/java-remote-tomcat/world`. A new servlet needs `@WebServlet`. |
| Smoke: Tomcat fails to start / port 8080 busy | Another Tomcat holds 8080; stop it (`.claude/skills/tomcat/scripts/tomcat.sh stop`). |
| Browser check shows the old page | Tomcat runs an older deployment: after a green `verify` (`feature-impl.sh verify`), `.claude/skills/tomcat/scripts/tomcat.sh up` redeploys the new build. |
| Debug run: the breakpoint is never hit | The line is not on the path the job arguments take: pick arguments that reach it, or report the path that was taken. |

## Final report (your last message; keep it tight)
For each check run, one block:
- **Smoke**: each request → the `SMOKE_OK` line or the failing HTTP status, plus the relevant body line.
- **Browser**: each behaviour → what the page showed (text, URL, request statuses, console), plus the screenshot
  paths you looked at.
- **Live debug**: each run → `COMMAND` line, breakpoint hit (`File.java:line`), the decisive value, output and `BATCH_EXIT`.
- **Verdicts**: one PROVEN / MISMATCH / SKIPPED line per behaviour, with the reason for any skip.
