# java-remote-tomcat

Minimal Maven WAR project for **Apache Tomcat 11** (Servlet 6.1 / `jakarta.servlet`, Java 25).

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
./mvnw clean package     # -> target/java-remote-tomcat.war   (Windows: mvnw.cmd clean package)
```

## Local testing

A local Tomcat 11 lives in `~/tomcat` (official tarball, runs on `JAVA_HOME`):

```sh
cp target/java-remote-tomcat.war ~/tomcat/webapps/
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
scp target/java-remote-tomcat.war user@your-server:/opt/tomcat/webapps/
```

Alternatively, upload `target/java-remote-tomcat.war` through the Manager web UI (`/manager/html`).

## URLs

- `http://your-server:8080/java-remote-tomcat/`               — index page
- `http://your-server:8080/java-remote-tomcat/world`          — Hello World servlet
- `http://your-server:8080/java-remote-tomcat/world?lang=tr`  — greeting in en, tr, de, fr, es or ja

`/java-remote-tomcat` is the context path (from the WAR file name, `<finalName>` in `pom.xml`);
`/world` is the servlet mapping (`@WebServlet(urlPatterns = "/world")`).
