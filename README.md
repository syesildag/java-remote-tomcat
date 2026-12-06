# java-remote-tomcat

Minimal Maven WAR project for **Apache Tomcat 11** (Servlet 6.1 / `jakarta.servlet`, Java 25).

## Prerequisites

Only a JDK is required — Maven is provided by the Maven Wrapper (`./mvnw`), which
downloads a pinned, checksum-verified Maven 3.10.2 into `~/.m2/wrapper` on first use.

```sh
brew install --cask corretto@25
echo 'export JAVA_HOME=$(/usr/libexec/java_home -v 25)' >> ~/.zshrc   # then open a new terminal
```

## Build

```sh
./mvnw clean package     # -> target/hello.war   (Windows: mvnw.cmd clean package)
```

## Local testing

A local Tomcat 11 lives in `~/tomcat` (official tarball, runs on `JAVA_HOME`):

```sh
cp target/hello.war ~/tomcat/webapps/
~/tomcat/bin/startup.sh                  # http://localhost:8080/hello/hello
tail -f ~/tomcat/logs/catalina.out       # deploy errors show up here
~/tomcat/bin/shutdown.sh
```

## Deploy (manual)

Copy the WAR into the remote Tomcat's `webapps/` directory. With `autoDeploy="true"`
(the default) Tomcat unpacks and starts it automatically:

```sh
scp target/hello.war user@your-server:/opt/tomcat/webapps/
```

Alternatively, upload `target/hello.war` through the Manager web UI (`/manager/html`).

## URLs

- `http://your-server:8080/hello/`       — index page
- `http://your-server:8080/hello/hello`  — Hello World servlet

The first `/hello` is the context path (from the WAR file name), the second is the
servlet mapping (`@WebServlet("/hello")`).
