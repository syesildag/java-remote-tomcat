# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A minimal Maven WAR project deployed to **Apache Tomcat 11** (Jakarta EE 11 / Servlet 6.1), compiled to Java 25 bytecode (`maven.compiler.release` 25, Amazon Corretto 25), so every Tomcat that runs the WAR, remote included, must run on JDK 25+ (Tomcat 11 itself only needs 17). No web.xml, no frameworks; JUnit unit tests under `src/test/java`.

## Commands

Maven is not installed globally — always use the wrapper (pinned Maven 3.10.2, downloaded to `~/.m2/wrapper` on first run). `JAVA_HOME` must point at JDK 25 (`/usr/libexec/java_home -v 25`).

```sh
./mvnw clean package          # -> target/java-remote-tomcat.war
./mvnw -q compile             # quick compile check
```

`./mvnw test` runs the JUnit tests (JUnit 6 BOM + Surefire); one test: `./mvnw test -Dtest=ClassName#method`. No linter is configured.

## Local Tomcat

A Tomcat 11 install lives outside the repo at `~/tomcat` (official tarball, not Homebrew), running on `JAVA_HOME`:

```sh
cp target/java-remote-tomcat.war ~/tomcat/webapps/   # the tomcat skill's deploy removes this WAR again: it would shadow its exploded dir
~/tomcat/bin/startup.sh               # port 8080 (conf/server.xml); shutdown port 8005
tail -f ~/tomcat/logs/catalina.out    # deployment errors appear here
~/tomcat/bin/shutdown.sh
```

Production deploy is manual: copy the WAR into the remote Tomcat's `webapps/` (autoDeploy unpacks it) or upload via `/manager/html`.

## How URLs are formed

Request URL = `/<context path>/<servlet mapping>`, and the two come from different files:

- **Context path** = WAR file name = `<finalName>` in `pom.xml` (currently `java-remote-tomcat`). Renaming it changes the deployed URL, and the old WAR/exploded dir in `~/tomcat/webapps/` keeps running until deleted.
- **Servlet mapping** = `urlPatterns` in the `@WebServlet` annotation (Tomcat discovers servlets by annotation scanning; there is no `web.xml`).
- Static files in `src/main/webapp/` are served at the context root; links in `index.html` are relative and must match the servlet mapping.

Treat `pom.xml` and the `@WebServlet` annotation as the source of truth — README URLs and WAR names have drifted from them before.

## Constraints

- Use `jakarta.*` imports only. `javax.servlet` won't compile (no javax API on the classpath) and doesn't run on Tomcat 10+.
- Keep `jakarta.servlet-api` at `provided` scope; Tomcat ships it, and bundling it in the WAR causes classloader conflicts.
- `.github/modernize/` belongs to the VS Code Java upgrade extension (its own hook scripts and a gitignore that ignores everything); it is not part of the build.
