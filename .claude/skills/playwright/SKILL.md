---
name: playwright
description: Drive a real browser (headless Chromium through the installed Playwright CLI, `playwright cli`) against this project's pages, on Tomcat or the rspack dev server - open a page, read what is rendered, click and type like a user, check console errors and API requests, take screenshots and look at them - and report what the browser actually showed.
when_to_use: Use whenever the user wants proof that a page works in a browser, not just over curl - "check the page in a browser", "take a screenshot of /world", "does the language switch work", "test it in playwright", "are there console errors", "what does the page look like on a phone", "prove hot reload works", "did you test it?" after a frontend change - or wants to click through, fill or inspect the React/Material UI page. Not for servlet breakpoints (use tomcat-debug), unit tests, or deploying (use tomcat).
argument-hint: "[page or URL] [what to check or do]"
allowed-tools: Bash(.claude/skills/playwright/scripts/pw.sh *), Bash(.claude/skills/tomcat/scripts/tomcat.sh *), Read, Grep, Glob
---

Check this project's web pages in a real browser and report what you observed, with evidence (values read from the
page, screenshots you looked at, console and network findings): **server up → open → look → act → verify → report →
clean up**.

Request: $ARGUMENTS

If the request is empty, check the main page (`world`) with the default checks below.

## Ground rules
- Every browser step goes through one script, by its full path from the project root (shell state doesn't persist
  between Bash calls, and the fixed spelling is what the permission rule matches):
  `.claude/skills/playwright/scripts/pw.sh <command> [args]`. It wraps `playwright cli` and handles what differs here:
  - **Browser:** `open` always uses the downloaded Chromium. Plain `playwright cli open` fails on this Mac, because it
    looks for Google Chrome, which isn't installed. Firefox and WebKit aren't downloaded either; installing them is the
    user's call.
  - **Session:** a browser session named after the project. It closes itself after 15 minutes without a command.
  - **Files:** snapshots and screenshots go to a cache dir outside the repo, and every path the script prints is absolute.
  Any command other than `urls`/`open`/`shot`/`dir`/`clean` is passed straight to the CLI.
- The full command list is in Playwright's own skill for this CLI; read it when you need a command not shown here:
  `/opt/homebrew/lib/node_modules/playwright/node_modules/playwright-core/lib/tools/skills/playwright-cli/SKILL.md`
  (topics such as request mocking, tracing and video are under `references/` next to it).
- You are an observer: report what the page does, don't change application code to make a check pass. The one
  exception is the hot-reload recipe, which edits a file and must restore it.
- Base every claim on what the browser returned. Snapshot text, `eval` results, console and request listings are
  evidence; the source code is not. If you couldn't observe something, say so.

## Procedure
**1. Server.** Run `pw.sh urls`. It prints the app's base URL on Tomcat and on the rspack dev server, each marked up
or down.
- **Pick a server:** use the dev server when the user is working on the frontend with it running, or asks about hot
  reload. Otherwise use Tomcat.
- **Tomcat down:** start it with the tomcat skill's script: `.claude/skills/tomcat/scripts/tomcat.sh build`, if
  sources changed since the last build, then `.claude/skills/tomcat/scripts/tomcat.sh up`. Note that **you** started
  it, because step 6 stops it again. Never restart a Tomcat that is already running: the user may be attached to it
  with a debugger.
- **Dev server down:** don't start it yourself, because it runs until stopped. Use Tomcat, and mention that
  `npm run dev` or the VS Code task "Frontend: dev server" starts it.

**2. Open and look.** Run `pw.sh open <url>` (add `--mobile` for a phone layout, or `--headed` if the user wants to
watch). Then `pw.sh snapshot` gives the page's accessibility tree with element refs (`e12`, `f1e11`), which is what
you act on. Refs are only valid until the page changes, so take a fresh snapshot after anything that re-renders.

**3. Act** like a user would:
- `pw.sh click <ref|locator>`, `pw.sh fill <target> <text>`, `pw.sh press Enter`, `pw.sh goto <url>`.
- Locators are often more robust than refs across steps, e.g. `"getByRole('combobox', { name: 'Language' })"` or
  `"getByTestId('greeting')"`.
- Wait for an outcome with `run-code`, not `sleep`:
  `pw.sh run-code "async page => { await page.getByText('Hallo Welt!').waitFor({ timeout: 10000 }); return 'ok' }"`.

**4. Verify.**
- **Read values:** `pw.sh --raw eval "<js expression>"` (strings come back JSON-quoted), or `pw.sh find "<text>"`.
- **Errors:** `pw.sh console` (errors and warnings), and `pw.sh requests` for API calls with their status (add
  `--static` for the bundle and other static files).
- **See it:** `pw.sh shot <name> [element]` prints `SHOT_OK <path>`. Open that path with Read to actually look at
  it before describing it. A screenshot you haven't looked at proves nothing about layout.

**5. Report** (format below).

**6. Clean up.** `pw.sh close`, and `.claude/skills/tomcat/scripts/tomcat.sh stop` if you started Tomcat in step 1.
Leave a Tomcat that was already running as it was. Screenshots stay in `pw.sh dir` (the user may want them);
`pw.sh clean` deletes them.

## Default checks (a page with no specific request)
1. The page loads: `Page URL` and `Page Title` in the open output, and no error.
2. React really rendered, not just the server's fallback. On `world`, `HelloServlet` writes a plain `<h1>` inside
   `#root` that is visible before JavaScript runs. The Material UI card replaces it; only the card has the
   `combobox "Language"`, so look for that in the snapshot.
3. No console errors (`pw.sh console`).
4. Every API request returned 2xx (`pw.sh requests`).
5. A screenshot, looked at, with one sentence on what it shows.

## This project's pages
URL = base from `pw.sh urls` + path. Context path = `<finalName>` in `webapp/pom.xml`; the servlet paths come from
`@WebServlet` (trust those over any URL written in docs).

| Path | What the browser gets | How to check it |
|---|---|---|
| `world?lang=xx` | `HelloServlet`'s HTML shell + `app/main.js` (React 19 + MUI); the app then calls `api/greeting` | heading `getByTestId('greeting')`, `combobox "Language"`, footer "Served by …" |
| `api/greeting?lang=xx` | JSON from `GreetingApiServlet` (`language`, `greeting`, `languages`, `serverInfo`) | `pw.sh --raw eval "document.body.innerText"`, or curl through the tomcat skill |
| `app/main.js` | the bundle, static | 404 = stale or failed frontend build (`tomcat.sh build` + `up`) |

Language codes and menu labels: `en` English, `tr` Türkçe, `de` Deutsch, `fr` Français, `es` Español, `ja` 日本語.
Unknown codes and regional variants fall back: `de-CH` → `de`, anything else → `en`.

**The language menu is a Material UI Select, not a native `<select>`:** `pw.sh select` fails with "Element is not a
`<select>` element". Click the combobox, then the option:
`pw.sh click "getByRole('combobox', { name: 'Language' })"` then `pw.sh click "getByRole('option', { name: 'Deutsch' })"`.
A switch updates the heading, fires `api/greeting?lang=de`, and rewrites the URL to `?lang=de` with
`history.replaceState`. That isn't a navigation, so a "no reload" claim needs the window-marker check below.

## Recipes
- **Language switch works:** open `world?lang=tr` → switch to Deutsch as above → wait for "Hallo Welt!" → `eval`
  `location.search` (expect `"?lang=de"`) → `requests` shows `api/greeting?lang=de => [200]` → screenshot.
- **Phone layout:** `pw.sh open --mobile <url>` → screenshot → look at it.
- **Video** (a demo or a proof of work):
  1. Do the scenario once with plain commands first, to settle the locators.
  2. Write it as a script, `async page => { ... }`, saved in `pw.sh dir`, and run it with
     `pw.sh run-code --filename=<abs path>`. Inside the script:
     - `page.screencast.start({ path: '<abs path>.webm', size: { width: 1280, height: 720 } })`, before the first `goto`;
     - `page.screencast.showActions({ duration: 800 })` for a visible cursor and paced actions;
     - `page.screencast.showChapter(title, { description, duration })` for title cards;
     - `page.screencast.showOverlay(html)` for captions, for example the current URL;
     - `waitFor` on the expected result after each action, then `page.screencast.stop()`.
     Details: `references/video-recording.md` next to Playwright's skill.
  3. Check the video before handing it over, because you can't watch it: `pw.sh frames <video> 3 6 10 15 …`, then
     Read each frame. A demo of the wrong thing, or of an error page, is worse than none.
  4. The output is WebM, which QuickTime can't play and there's no `ffmpeg` here to convert it. Tell the user to open it
     in a browser or VS Code.
- **Hot reload (dev server only, frontend files):**
  1. Open the page on the dev server URL and put it in a non-default state (switch the language).
  2. Set a marker: `pw.sh eval "window.__noReload = true"`. A full reload would erase it.
  3. Edit a visible string in `webapp/src/main/frontend/src/App.tsx` and wait for the new text with `run-code`.
  4. Check that `window.__noReload === true` (no reload) and that the language is unchanged (React state kept).
  5. **Restore the file exactly** and wait for the old text again.
  Java changes never hot-reload here; they need hot swap or `tomcat.sh build` + `up`.
- **Debugging a broken page:** `console`, then `requests` and `request <n>` for one failing call, then compare with
  `tomcat.sh logs 50`.

## Troubleshooting
| Symptom | Fix |
|---|---|
| `Chromium distribution 'chrome' is not found` | You called `playwright cli open` directly; use `pw.sh open`. |
| `net::ERR_CONNECTION_REFUSED` | The server is down: step 1. |
| `Element is not a <select> element` | MUI Select: click the combobox, then the option. |
| A ref "not found" after an action | The page re-rendered: take a new `snapshot`, or use a locator. |
| The page shows only a plain heading, no card | `app/main.js` didn't load or threw: `console`, `requests --static`. |
| Commands hang or the session is wedged | `pw.sh close`; as a last resort `pw.sh kill-all` (kills every playwright-cli browser). |

## Report (your last message; keep it tight)
1. **Result:** works / doesn't, in one line, and on which server (Tomcat or dev server, with the URL).
2. **Observed:** each check → what the browser returned, e.g. `heading = "Hallo Welt!"`, `?lang=de`,
   `api/greeting?lang=de => 200`, console: 0 errors.
3. **Screenshots:** absolute paths, each with one line on what you saw in it.
4. **Steps:** the commands you ran, one line each.
5. **Cleanup:** browser closed; Tomcat stopped (if you started it) or left as it was.
6. **Anomalies:** console warnings, slow or failed requests, layout problems. Omit if none.
