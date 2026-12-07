---
name: adversarial-review
description: Adversarial code review (relecture adversariale) of a change in this Java project (Tomcat 11 webapp with a React frontend, batch jobs). Attackers try to break the change, a refuter tries to disprove each finding, and every unit-testable finding is settled by running a proof test in a disposable copy of the code, so only findings that survive are reported, with their evidence. Report only, no code changes.
when_to_use: Use when the user wants a change challenged rather than summarised ("adversarial review", "relecture adversariale", "try to break my changes", "red-team this diff", "review HEAD~3..HEAD and prove the bugs", "is this branch really correct?"), or before committing or merging work they want checked hard. Not for implementing or fixing (use feature-impl), proving that a feature works at runtime (use feature-proof), or a quick GitHub PR comment pass (use /code-review).
argument-hint: "[ (none)=uncommitted | branch | <rev> | <a>..<b> ] [-- what the change is supposed to do]"
allowed-tools: Bash(.claude/skills/adversarial-review/scripts/adversarial-review.sh *), Agent(adversarial-finder), Agent(adversarial-refuter), Read, Grep, Glob, Write, Edit
---

Review the change below adversarially and report only what survives: **scope → intent → attack → triage → refute →
prove → verdicts → clean up → report**. Attackers assume the change is broken and try to show it; a refuter assumes
it is correct and tries to show that; executed proof tests overrule both. You orchestrate and judge, and you never
modify the repo.

Request: $ARGUMENTS

Before `--` is the target (empty = uncommitted changes vs HEAD, untracked files included; `branch` = everything since
the default branch; `<rev>` = one commit; `<a>..<b>` = a range). After `--` is the intent, optional.

## Ground rules
- Every shell step goes through one script, by its full path from the project root (the allow rule matches that
  spelling): `.claude/skills/adversarial-review/scripts/adversarial-review.sh <command>`. It prints `*_OK ...` on
  success, or `ERROR: ...` with a non-zero exit. Its state and sandbox live in `~/.cache/adversarial-review/`.
- **Report only.** The only files you write are proof tests created by `proof-new` (outside the repo). A fix goes
  to feature-impl, after the user asks for it.
- **Keep the stages blind to each other.** Finders get the diff, a lens and a neutral intent, never your opinion of
  the change or claims like "tested" or "should be safe": that framing measurably lowers what reviewers find.
  Refuters get only the finding's claim, location, scenario and evidence, never its severity, the finder's
  other reasoning or the other findings.
- **You do not overrule the stages by opinion.** A finding leaves the report only through a refuter's REFUTED, a
  GREEN proof, or a missing scenario/evidence (step 4). Each such finding is listed under Dismissed with the reason.
- Launch all agents of one stage in a single message, and wait for every one of them before the next step.

## Procedure
**1. Scope.** Run `adversarial-review.sh scope <target>`. It prints
`SCOPE_OK target=... base=<sha> head=<sha|working-tree> files=N +A -D diff=<file>` and the per-file counts. On
`ERROR: nothing to review`, report that and stop. Read the diff file. If it changes only prose (`.md`, `.txt`, comments),
report "no code to attack" and stop (run `cleanup` first). Shell scripts, TypeScript, `pom.xml` and config are code.

**2. Intent.** One neutral sentence saying what the change is supposed to do: the text after `--` if given; else the
commit subjects for a commit or range target; else what the diff itself shows ("adds a ?name= parameter to HelloServlet").
It defines "correct" for the finders and refuters. It states behaviour only, never quality.

**3. Attack.** Launch `adversarial-finder` agents (`subagent_type: "adversarial-finder"`), each with this prompt:
```
Diff file: <diff path>   (<the SCOPE_OK line>)
Changed files: <the file list>
Intent: <step 2>
Lens: <one or more lenses from the table>
```
If the diff has at most 80 changed lines (A + D), launch one finder with all three lenses. Otherwise launch three,
one lens each.

| Lens | Attacks |
|---|---|
| **Inputs & logic** | boundaries, null/empty/blank, case and Locale (Turkish dotless i, `Locale.ROOT`), encoding (UTF-8, response charset), parsing, off-by-one, ordering, overflow, exception and early-return paths, state shared across requests (servlet fields are shared by every thread) |
| **Contracts & integration** | every caller of changed code; changed signatures or JSON shapes vs their consumers (the React app in `webapp/src/main/frontend`, tests); URLs (`<finalName>` in `webapp/pom.xml`, `@WebServlet` `urlPatterns`, the context path in `rspack.config.ts`); tests that pass whether or not the change works; CLAUDE.md constraints (`jakarta.*` only, servlet-api `provided` and never in `batch`, `batch` and `webapp` independent, `main()` is one line `System.exit(run(...))`) |
| **Hostile input & failure** | untrusted values written into HTML (the server-rendered fallback), JSON or headers (escaping, CR/LF injection); path traversal; unclosed resources; swallowed exceptions and silent fallbacks; frontend fetch handling (non-2xx, wrong JSON shape, network error); pom/rspack changes that break packaging |

**4. Triage.** Collect the findings and number them `#1..`. Merge findings with the same root cause (keep the
clearest scenario, note the merge). A finding without a concrete scenario or quoted evidence goes to Dismissed
("no concrete scenario"). If more than 10 remain, keep the 10 most severe and list the rest under Dismissed as "over the cap".
If none remain, go to step 8.

**5. Refute.** Launch one `adversarial-refuter` per finding (`subagent_type: "adversarial-refuter"`). With more than
6 findings, give each refuter 2 findings from the same file. Prompt:
```
Diff file: <diff path>
Intent: <step 2>
#<n>
location: ...
claim: ...
scenario: ...
evidence: ...
```
Each returns `verdict: REFUTED | UPHELD | AMBIGUOUS` with a cited trace and a `proof:` recipe.

**6. Prove.** Candidates: every finding that the finder marked `testable: unit` or that came back with a `proof:` recipe,
except those REFUTED because the quoted code does not exist. Take at most 6, high severity first. Run
`adversarial-review.sh tree` once (`TREE_OK <dir>`, a copy of the reviewed state). Then, for each candidate:
1. `adversarial-review.sh proof-new <module> <package>.AdvProof<n>Test` prints `PROOF_NEW <file>`. Use the package of
   the code under test: the interesting methods are package-private.
2. Write the test into that file. It calls the **real** project code with the scenario's inputs and asserts the
   scenario's **expected (correct)** result, so RED means the defect is real. JUnit Jupiter only, no Mockito: fake
   servlet requests and responses with `java.lang.reflect.Proxy` the way `HelloServletTest` does (Read it for the
   pattern). No copy of the logic under test, no mock of it.
3. Check it before running: would this test pass if, and only if, the scenario does not fail? A proof that never
   reaches the scenario's path passes for the wrong reason.
4. `adversarial-review.sh prove <file>` prints one of:
   - `PROOF_RED`, with the assertion message. Check that the failure is the scenario's own assertion, or the exception
     the scenario predicts. If it is the test's own scaffolding (an NPE in a fake), fix the test and prove again.
   - `PROOF_GREEN`: the scenario does not fail.
   - `PROOF_ERROR`: the proof didn't compile or didn't run. Fix it once and prove again; after a second error, run
     `adversarial-review.sh drop <file>` and treat the finding as unprovable.

Findings in frontend code (`.ts`/`.tsx`, which has no unit tests), or marked `runtime-only`, are not proved here; their
refuter verdict stands, and the report says so.

**7. Verdicts.** Executed evidence beats argument, in both directions:

| Proof | Refuter | Final |
|---|---|---|
| RED | any | **PROVEN** |
| GREEN | any | **DISMISSED** (proof passed) |
| none / unprovable | UPHELD | **CONFIRMED** |
| none / unprovable | AMBIGUOUS | **OPEN QUESTION** |
| none / unprovable | REFUTED | **DISMISSED** (refuter's citation) |

When proof and refuter disagree (RED but REFUTED, GREEN but UPHELD), keep the proof's verdict and record the
disagreement in one line. Label each surviving finding **Important** (introduced, high severity), **Minor**
(introduced, low) or **Pre-existing** (the faulty code is not among the diff's added lines, and the change neither
added it nor made it reachable).

**8. Clean up.** Run `adversarial-review.sh cleanup`: it deletes the sandbox and checks that `git status` is unchanged
since step 1 (`CLEANUP_OK repo-unchanged`). If it says `repo-changed`, put that, with its listing, at the top of the report.

## Troubleshooting
| Symptom | Fix |
|---|---|
| `Agent type 'adversarial-finder' not found` | Subagents in `.claude/agents/` load when the session starts: restart Claude Code. Until then, use a general-purpose agent whose prompt starts with the body of `.claude/agents/adversarial-finder.md` (or `-refuter.md`) and tells it to stay read-only. |
| A subagent can't read the diff file (it is outside the repo) | Paste the diff into its prompt instead of the path. |
| `PROOF_ERROR ... is not public` | The proof is in the wrong package: `proof-new` again with the package of the code under test. |
| `PROOF_ERROR ... build failed before the test ran` | Read the log path it prints: usually Maven fetching plugins on a first run, or a module that doesn't compile in the reviewed state (that itself is a finding). |

## Final report (your last message)
```
## Adversarial review: <target label> (<N> files, +A −D)
Intent: <step 2>
Result: <p> proven · <c> confirmed · <o> open · <d> dismissed. <one sentence: should this change go in as it is?>

### Findings
1. **PROVEN · Important** `File.java:42`: <claim>
   Scenario: <input> → actual <x>, expected <y>
   Evidence: proof `AdvProof1Test` RED: `<assertion message>`   (or for CONFIRMED: the refuter's decisive trace step)
   Fix direction: <one sentence, not applied>
...
### Open questions
- `File:line`: <claim>. Decided by: <what the refuter said would decide it>
### Dismissed
- `File:line`: <claim>. <REFUTED: citation | proof GREEN | no concrete scenario | over the cap>
### Coverage
Lenses run; attacks tried without result (merged from the finders, one line each); what was not executed and why
(frontend, runtime-only); `CLEANUP_OK` line.
```
Order findings PROVEN, then CONFIRMED, Important first. With no surviving findings, say so plainly ("No finding
survived refutation") and keep Dismissed and Coverage, which show what was attacked. End by offering to fix the
proven and confirmed findings with feature-impl, which will write the failing test first.
