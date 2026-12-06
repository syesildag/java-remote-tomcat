# java-remote-tomcat

Minimal multi-module Maven project (Java 25):

| Module | Packaging | What it is |
|---|---|---|
| [`webapp/`](webapp) | WAR | Servlets for **Apache Tomcat 11** (Servlet 6.1 / `jakarta.servlet`) |
| [`batch/`](batch) | jar | Standalone jobs with `main()`, run with plain `java` (no servlet API) |

The root `pom.xml` is only the parent: shared Java version, JUnit BOM and plugin versions.

## Prerequisites

The WAR is compiled to Java 25 bytecode, so the Tomcat that runs it must run on **JDK 25 or newer**
(Tomcat 11 itself accepts 17+, but older JDKs fail with `UnsupportedClassVersionError`).
Only a JDK is required to build — Maven is provided by the Maven Wrapper (`./mvnw`), which
downloads a pinned, checksum-verified Maven 3.10.2 into `~/.m2/wrapper` on first use.

```sh
brew install --cask corretto@25
echo 'export JAVA_HOME=$(/usr/libexec/java_home -v 25)' >> ~/.zshrc   # then open a new terminal
```

## Build

```sh
./mvnw clean package                 # both modules + all tests   (Windows: mvnw.cmd clean package)
                                     #   -> webapp/target/java-remote-tomcat.war
                                     #   -> batch/target/java-remote-tomcat-batch.jar
./mvnw clean package -pl webapp -am  # only the WAR
./mvnw test -pl batch                # only the batch tests
```

## Batch jobs

Each job is a class with `main()` in `batch/src/main/java/com/example/batch/`:

```sh
java -cp batch/target/java-remote-tomcat-batch.jar com.example.batch.HelloJob Serkan   # exit code 0
```

`main()` only wires `System.out`/`System.err` and calls `System.exit(run(...))`; the logic lives in a
`static int run(String[] args, PrintStream out, PrintStream err)` that the JUnit tests call directly (see
`HelloJobTest`). Never call `System.exit` from code a test reaches: it kills Surefire's forked JVM.

## Local testing

A local Tomcat 11 lives in `~/tomcat` (official tarball, runs on `JAVA_HOME`):

```sh
cp webapp/target/java-remote-tomcat.war ~/tomcat/webapps/
~/tomcat/bin/startup.sh                  # http://localhost:8080/java-remote-tomcat/world
tail -f ~/tomcat/logs/catalina.out       # deploy errors show up here
~/tomcat/bin/shutdown.sh
```

Copying a new WAR or classes into a running Tomcat does not reload them (no `reloadable`, no
`web.xml`): restart Tomcat. For method-body changes without a restart, start Tomcat with JDWP
(`JPDA_ADDRESS=localhost:8000 ~/tomcat/bin/catalina.sh jpda start`), attach VS Code's **Attach to Tomcat**
configuration and save: the Java debugger's Hot Code Replace swaps the class into the running JVM.

## Deploy (manual)

Copy the WAR into the remote Tomcat's `webapps/` directory. With `autoDeploy="true"`
(the default) Tomcat unpacks and starts it automatically:

```sh
scp webapp/target/java-remote-tomcat.war user@your-server:/opt/tomcat/webapps/
```

Alternatively, upload `webapp/target/java-remote-tomcat.war` through the Manager web UI (`/manager/html`).

## URLs

- `http://your-server:8080/java-remote-tomcat/`               — index page
- `http://your-server:8080/java-remote-tomcat/world`          — Hello World page (React + Material UI; language selector)
- `http://your-server:8080/java-remote-tomcat/world?lang=tr`  — the same page, starting in en, tr, de, fr, es or ja
- `http://your-server:8080/java-remote-tomcat/api/greeting?lang=tr` — the JSON the page loads

`/java-remote-tomcat` is the context path (from the WAR file name, `<finalName>` in `webapp/pom.xml`);
`/world` is the servlet mapping (`@WebServlet(urlPatterns = "/world")`).
