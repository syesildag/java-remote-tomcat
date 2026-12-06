---
name: feature-impl
description: Implement a feature described in the prompt in this Java project (Tomcat webapp with a React frontend, or batch jobs), write JUnit tests for it, prove the build compiles and the tests pass, smoke-test HTTP-visible changes on Tomcat, check page changes in a real browser with the playwright skill, live-debug batch job changes with the batch-debug skill, and report back.
when_to_use: Use whenever the user wants new or changed behaviour in this codebase, described in their own words ("add a ?name= parameter to HelloServlet", "add a /health endpoint returning JSON", "add a filter that logs request timings", "let HelloJob greet several names"), including when they also want tests for it, and bug fixes ("fix X, it returns Y instead of Z"): it reproduces the bug under the debugger first. Not for runtime debugging alone (use tomcat-debug or batch-debug) or pure refactors without new behaviour.
argument-hint: "<feature description> [no smoke] [no browser]"
allowed-tools: Bash(.claude/skills/feature-impl/scripts/feature-impl.sh *), Bash(.claude/skills/batch-debug/scripts/batch-debug.sh *), Skill(batch-debug), Skill(playwright), Bash(.claude/skills/playwright/scripts/pw.sh *), Bash(.claude/skills/tomcat/scripts/tomcat.sh *), Read, Grep, Glob, Edit, Write, mcp__debugmcp__add_breakpoint, mcp__debugmcp__clear_all_breakpoints, mcp__debugmcp__start_debugging, mcp__debugmcp__stop_debugging, mcp__debugmcp__get_debug_status, mcp__debugmcp__continue_execution, mcp__debugmcp__step_over, mcp__debugmcp__step_into, mcp__debugmcp__step_out, mcp__debugmcp__evaluate_expression, mcp__debugmcp__get_variables_values, mcp__debugmcp__list_variable_names
hooks:
  Stop:
    - hooks:
        - type: command
          command: "\"$CLAUDE_PROJECT_DIR\"/.claude/skills/feature-impl/scripts/feature-impl.sh guard"
---

Implement the feature described below in this Java project (Tomcat 11 webapp with Jakarta Servlet 6.1, and batch
jobs; Java 25, Maven wrapper) and prove it works: **read the feature → preflight → design → (bug: reproduce) → test first → implement →
verify → smoke + browser check (webapp) or live debug (batch) → report**. Work from the feature description below; where it is silent, choose sensible defaults
and say which.

Feature: $ARGUMENTS

If the feature description above is empty, report that the skill needs one
(e.g. `/feature-impl add a /health endpoint that returns {"status":"UP"}`) and stop without changing anything.

## The feature comes from the description
- **Feature** (required): restate the prompt as 1-3 concrete, testable behaviours before writing any code.
  That restatement is your spec: implement it and nothing else. It can be any kind of change: a new
  endpoint, a filter or listener, a change to an existing response, a utility class, a validation rule.
- **Target**: the files the prompt names. If it names none, find where the feature belongs (Grep for the
  classes, URLs or behaviour it mentions); create new classes in the package of the code they work with.
- **Constraints**: anything else the prompt fixes (names, URLs, formats, defaults, status codes). Where it is
  silent, pick the simplest option consistent with the existing code and list it under Choices.
- **Ambiguity**: if the prompt allows several readings, implement the narrowest one that satisfies its wording.
  If it is open-ended ("be creative"), choose one small, testable behaviour within what it describes. Never
  replace the requested feature with a different one.
- **Runtime check**: on unless the prompt says "no smoke" (or "no debug"). HTTP-visible feature → smoke test on
  Tomcat (step 6a), plus a browser check with the playwright skill when users see or use the change in a page
  (step 6c; "no browser" skips just that); batch job feature → live debug run with the batch-debug skill (step 6b).

## Ground rules
- Every shell step goes through one script, by its full path from the project root (shell state doesn't
  persist, and the fixed spelling is what the permission allow rule matches):
  `.claude/skills/feature-impl/scripts/feature-impl.sh <command>`. It prints `*_OK ...` on success, or
  `ERROR: ...` with a non-zero exit.
- `jakarta.*` imports only; `jakarta.servlet-api` stays `provided` (it is still on the test classpath).
- Existing behaviour, URLs and tests keep working unless the prompt changes them. A URL is
  `/<finalName>/<@WebServlet urlPatterns>`; new servlets/filters register by annotation (there is no web.xml).
- Output that ends up in HTML escapes any user-controlled input (parameters, headers, body).
- Pick the module by what the feature is: HTTP-visible (servlet, filter, listener, static page) → `webapp/`;
  a standalone job run with `java` → `batch/` (no servlet API there). Paths below are inside that module.
  A batch job's `main()` is only `System.exit(run(args, System.out, System.err))`; tests call `run()`
  (template: `batch/.../HelloJob.java`), never `main()`: `System.exit` kills the test JVM.
- Change only what the feature needs: production classes, their tests, and the module's `pom.xml` for test
  dependencies (versions belong in the root parent `pom.xml`).

## Procedure
**1. Preflight.** Run `preflight` (it checks the root and module poms). For each `MISSING:` line, add it (BOM and
plugin to the root `pom.xml`, the dependency to the module's):
```xml
<dependencyManagement><dependencies><dependency>
  <groupId>org.junit</groupId><artifactId>junit-bom</artifactId><version>6.1.3</version>
  <type>pom</type><scope>import</scope>
</dependency></dependencies></dependencyManagement>
<!-- in <dependencies> -->
<dependency><groupId>org.junit.jupiter</groupId><artifactId>junit-jupiter</artifactId><scope>test</scope></dependency>
<!-- in <build><plugins> -->
<plugin><groupId>org.apache.maven.plugins</groupId><artifactId>maven-surefire-plugin</artifactId><version>3.6.1</version></plugin>
```
Then run `compile` to confirm the untouched code builds. A missing JDK 25 is a stop: report it.

**2. Design.** Split the feature into a **pure part** (decisions on values: parsing, validating, choosing,
computing, formatting) and the **glue** (servlet/filter/listener code that reads the request and writes the
response; for a batch job, `main()`). Put the pure part in static package-private methods or a small final class: most tests go there,
with no Servlet API needed.

**2b. Reproduce (bug fixes only).** When the request says existing code behaves wrongly ("fix …", "X returns Y
instead of Z", "crashes when …"), first watch the bug happen, and see why, before writing any test or fix.
- **How:** invoke the **batch-debug** skill in probe mode with the Skill tool, `skill: "batch-debug"`, args
  `probe <the call, with the failing input> <File.java:line> -- <the deciding value: expected vs actual>`. The line is
  where the wrong value gets decided. The probe calls the code directly (webapp code too) under the debugger, with no
  Tomcat, and is deleted afterwards.
  Example: `probe HelloServlet.language("pt-BR") HelloServlet.java:83 -- primary should be "pt"; is "pt" in GREETINGS? expect fallback "en"`.
- **Use the result:**
  - The probe's input and the value it observed become the failing test in step 3, so the test reproduces exactly
    what you saw.
  - If the probe shows the code already behaves as the user expects, the bug is elsewhere (another caller, the
    frontend, the deployment) or the report is mistaken. Say so; never "fix" correct code.
- **Skip it, and say why,** when:
  - reading the code already makes the cause certain;
  - the bug only shows over HTTP or in the browser: reproduce it with the smoke test, or with the playwright skill's
    `route` mocking, instead.
- **Limit:** one probe run, a second only if the first missed the path. After the fix, the failing test turning green
  is the proof; re-running the same probe for an "after" value is optional.

**3. Tests first.** One test class per production class you add or change, in `<module>/src/test/java/<same package>/`,
named `<Class>Test` (JUnit Jupiter). Cover each behaviour from your restated spec:
- Pure part: the normal case, the absent/default case, edge cases (blank, out of range, unknown, mixed case),
  and, if the output reaches HTML, an injection case (`<script>` comes back escaped or not at all).
- Glue (if the feature touches a servlet or filter): one test through `doGet`/`doPost`/`doFilter` with Servlet
  API fakes from `java.lang.reflect.Proxy`. Don't add Mockito; the JDK proxy is enough:
```java
static HttpServletRequest request(Map<String, String> params, Map<String, String> headers) {
    ServletContext ctx = (ServletContext) Proxy.newProxyInstance(ServletContext.class.getClassLoader(),
        new Class<?>[]{ServletContext.class},
        (p, m, a) -> m.getName().equals("getServerInfo") ? "Apache Tomcat/test" : null);
    return (HttpServletRequest) Proxy.newProxyInstance(HttpServletRequest.class.getClassLoader(),
        new Class<?>[]{HttpServletRequest.class}, (p, m, a) -> switch (m.getName()) {
            case "getParameter" -> params.get((String) a[0]);
            case "getHeader" -> headers.get((String) a[0]);
            case "getServletContext" -> ctx;
            default -> m.getReturnType() == boolean.class ? false : m.getReturnType() == int.class ? 0 : null;
        });
}
// Response: back getWriter() with a StringWriter, record setContentType/setStatus/setHeader into fields.
// Filter: pass a FilterChain lambda that records whether (and with what) it was called.
```
- If you change existing behaviour, also keep or add a test proving the unchanged paths still work.
- Run `test <Class>Test`. It must fail (compile error or assertion) before the implementation exists. A test
  that passes before you implement anything isn't testing the feature: fix the test.

**4. Implement.** Make the smallest change that passes the tests. Run `test <Class>Test` until `TEST_OK`.
On a failure, read the printed surefire report; fix the code, not the assertion, unless the assertion was wrong.

**5. Verify.** Run `verify` (`clean package`: compiles everything, runs all tests, builds the WAR). It must
print `VERIFY_OK`. A Stop hook runs the same check when you end your turn: if the build is red, it sends you back once.
It only acts during a feature-impl run: `preflight`/`compile`/`test` start one and a successful `verify` ends it, so
later turns in the session (hand edits, an attached debugger doing hot swap) are left alone.

**6a. Smoke (HTTP-visible features, unless "no smoke").** Run `smoke <path-after-context> [curl args]`, e.g.
`smoke 'world?lang=tr'`, `smoke api/items -X POST -d 'x=1'`, `smoke world -H 'Accept-Language: de'`. One call
deploys, requests, prints status + body and stops Tomcat again. It prints `SMOKE_OK HTTP <code>` only for a
2xx/3xx status; when an error status is the intended behaviour (e.g. a 400 for invalid input), pass it first:
`smoke --expect 400 api/items -X POST -d 'qty=-1'`. Request each new behaviour once, plus one
existing URL to show it still works. If Tomcat is unavailable (`ERROR: no Tomcat at ...`), report that and rely
on the tests. Skip this step for features with no HTTP-visible effect and say so.

**6b. Live debug (batch job features, unless "no smoke" / "no debug").** Unit tests call `run()` directly; this run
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
`BATCH_EXIT` with the spec. A mismatch is a bug the unit tests missed: add a failing test for it, fix the code, re-run
`verify`, then debug again. If the debugger can't attach (debugmcp unavailable), report that and rely on the tests.
If the Skill tool can't find batch-debug, Read `.claude/skills/batch-debug/SKILL.md` and follow its procedure directly.

**6c. Browser check (webapp features users see or use in a page, unless "no smoke" / "no browser").** Smoke shows what
the server sends; only a browser shows what the user gets after the React app (`webapp/src/main/frontend`) has run.
The frontend has no unit tests, so for frontend behaviour this check is the test. Decide per feature:

| The feature changes… | Browser check? |
|---|---|
| frontend code (`.tsx`/`.ts`), what the page shows, or how it reacts to clicks, typing, errors | **yes** |
| a servlet's HTML or data that the page then uses (the shell, attributes React reads, JSON the UI displays) | **yes**: smoke proves the server side, the browser proves the page uses it |
| only a JSON API, headers or status codes no page uses yet, a filter, a listener | no: smoke is enough; say so |

Run it after 6a, by invoking the **playwright** skill with the Skill tool, `skill: "playwright"`, args:
`<page> <the behaviours to check, each with its expected result>`. Put all the behaviours in one invocation; a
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

The playwright skill starts Tomcat if it's down (verify's build is current, so no rebuild), takes screenshots it
looks at, and stops what it started. Compare its observations with your spec. A mismatch is a bug the tests missed:
fix it (with a failing test first if the cause is on the Java side), re-run `verify`, then check again. If Tomcat
can't start, report that and rely on smoke and tests. If the Skill tool can't find playwright, Read
`.claude/skills/playwright/SKILL.md` and follow it directly.

## Troubleshooting
| Symptom | Fix |
|---|---|
| `package jakarta.servlet... does not exist` in tests | servlet-api scope must be `provided` (not `runtime`); `provided` is on the test classpath. |
| `No tests to run` / `tests=0` | Class name must end in `Test`, live under `<module>/src/test/java` (not the root), and use `org.junit.jupiter.api.Test`. |
| Proxy throws `NullPointerException` on a primitive return | The default branch must return `false`/`0` for primitive return types (see the example). |
| Smoke returns 404 | Path is relative to the context: pass `world`, not `/java-remote-tomcat/world`. A new servlet needs `@WebServlet`. |
| Smoke: Tomcat fails to start / port 8080 busy | Another Tomcat holds 8080; stop it (`.claude/skills/tomcat/scripts/tomcat.sh stop`). |
| Browser check shows the old page | Tomcat runs an older deployment: after a green `verify`, `.claude/skills/tomcat/scripts/tomcat.sh up` redeploys the new build. |
| `verify` fails in `frontend-maven-plugin` | TypeScript or rspack error: `cd webapp/src/main/frontend && npm run build` prints it. |

## Final report (your last message; keep it tight)
1. **Feature**: the prompt's request restated as the behaviours you implemented, plus how to see each one
   (URL example, or the class/method to call).
2. **Changes**: files touched, one line each (what and why).
3. **Tests**: test names, and the RED → GREEN evidence (the failing run, then `TEST_OK tests=N ...`). For a bug: the
   probe run first (the call, `File.java:line`, the deciding value it showed), or why it was skipped.
4. **Verify**: the `VERIFY_OK` line.
5. **Runtime check**: smoke: each request → HTTP status + the relevant body line; browser: each behaviour → what
   the page showed (text, URL, request statuses, console), plus the screenshot paths, or why the check was skipped;
   batch: each debug run → `COMMAND` line, breakpoint hit (`File.java:line`), the decisive value, output and
   `BATCH_EXIT` (or why it was skipped).
6. **Choices & caveats**: how you read ambiguous parts of the prompt, defaults you picked, anything left out.
