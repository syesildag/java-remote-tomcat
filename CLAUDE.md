# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A minimal multi-module Maven project, compiled to Java 25 bytecode (`maven.compiler.release` 25 in the parent, Amazon Corretto 25). No web.xml, no server-side frameworks (the page itself is a React frontend, see `webapp/`); JUnit unit tests in each module's `src/test/java`.

- `pom.xml` (root): parent/aggregator only (`packaging pom`): Java version, JUnit BOM, servlet-api version, plugin versions. No sources.
- `webapp/`: the WAR deployed to **Apache Tomcat 11** (Jakarta EE 11 / Servlet 6.1). Every Tomcat that runs it, remote included, must run on JDK 25+ (Tomcat 11 itself only needs 17).
  The `/world` page is a React 19 + TypeScript + Material UI app in `webapp/src/main/frontend/`, bundled by rspack into `webapp/target/frontend/app/main.js` (served at `app/main.js`). `HelloServlet` serves only the HTML shell (with a server-rendered fallback inside `#root`); the app fetches `/api/greeting` (`GreetingApiServlet`, JSON). The frontend-maven-plugin builds it with its own Node (`target/node`) in `prepare-package`, so `./mvnw test` skips it and `package` always rebuilds it. For frontend-only work: `cd webapp/src/main/frontend && npm run build` (type check + bundle), or `npm run dev` with Tomcat running: a dev server on :3000 (hot reload + React Fast Refresh) that serves `app/*` and proxies the rest of `/java-remote-tomcat/` to Tomcat; open `http://localhost:3000/java-remote-tomcat/world` (details in the tomcat skill). The context path is hard-coded in `rspack.config.ts` and must follow `<finalName>`.
- `batch/`: a jar of standalone jobs with `main()`, run with `java -cp batch/target/java-remote-tomcat-batch.jar com.example.batch.<Job>`. No servlet API: nothing provides it outside Tomcat. Keep `main()` a one-line `System.exit(run(args, System.out, System.err))` and test `run()` (see `HelloJob`/`HelloJobTest`); `System.exit` in tested code kills Surefire's forked JVM. `BatchReplay <Job> [args]` runs any job by reflection (its `run()`, else `main()`); the `/batch-debug` skill debugs jobs through it (JDWP on 8001, launch config "Attach to Batch"), so job and arguments never live in `launch.json`. Its probe mode runs a disposable job written outside the repo (`~/.cache/batch-debug/`), compiled against both modules' classes, to call any project code (webapp included) under the debugger; this is the only place batch and webapp classes meet, so it doesn't break the no-dependency rule.

The modules don't depend on each other. If both need the same code, extract a third jar module (e.g. `core/`) rather than having `batch` depend on the WAR.

## Commands

Maven is not installed globally — always use the wrapper (pinned Maven 3.10.2, downloaded to `~/.m2/wrapper` on first run). `JAVA_HOME` must point at JDK 25 (`/usr/libexec/java_home -v 25`).

```sh
./mvnw clean package          # all modules -> webapp/target/java-remote-tomcat.war, batch/target/java-remote-tomcat-batch.jar
./mvnw clean package -pl webapp -am   # one module (-am: plus the modules it depends on)
./mvnw -q compile             # quick compile check
```

`./mvnw test` runs the JUnit tests (JUnit 6 BOM + Surefire); one test: `./mvnw test -Dtest=ClassName#method -Dsurefire.failIfNoSpecifiedTests=false` (the flag stops the other modules, which lack that class, from failing), or one module: `./mvnw test -pl batch`. No linter is configured.

## Local Tomcat

A Tomcat 11 install lives outside the repo at `~/tomcat` (official tarball, not Homebrew), running on `JAVA_HOME`:

```sh
cp webapp/target/java-remote-tomcat.war ~/tomcat/webapps/   # the tomcat skill's deploy removes this WAR again: it would shadow its exploded dir
~/tomcat/bin/startup.sh               # port 8080 (conf/server.xml); shutdown port 8005
tail -f ~/tomcat/logs/catalina.out    # deployment errors appear here
~/tomcat/bin/shutdown.sh
```

Production deploy is manual: copy the WAR into the remote Tomcat's `webapps/` (autoDeploy unpacks it) or upload via `/manager/html`.

## How URLs are formed

Request URL = `/<context path>/<servlet mapping>`, and the two come from different files:

- **Context path** = WAR file name = `<finalName>` in `webapp/pom.xml` (currently `java-remote-tomcat`). Renaming it changes the deployed URL, and the old WAR/exploded dir in `~/tomcat/webapps/` keeps running until deleted.
- **Servlet mapping** = `urlPatterns` in the `@WebServlet` annotation (Tomcat discovers servlets by annotation scanning; there is no `web.xml`).
- Static files in `webapp/src/main/webapp/` are served at the context root; links in `index.html` are relative and must match the servlet mapping.

Treat `webapp/pom.xml` and the `@WebServlet` annotation as the source of truth — README URLs and WAR names have drifted from them before.

## Constraints

- Use `jakarta.*` imports only. `javax.servlet` won't compile (no javax API on the classpath) and doesn't run on Tomcat 10+.
- Keep `jakarta.servlet-api` at `provided` scope in `webapp/pom.xml` (version managed in the parent); Tomcat ships it, and bundling it in the WAR causes classloader conflicts. Never add it to `batch`.
- `.github/modernize/` belongs to the VS Code Java upgrade extension (its own hook scripts and a gitignore that ignores everything); it is not part of the build.
