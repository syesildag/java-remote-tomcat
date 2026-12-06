package com.example.batch;

import java.io.PrintStream;
import java.util.Locale;

/**
 * Template batch job: java -cp batch/target/java-remote-tomcat-batch.jar com.example.batch.HelloJob [--shout] [name]
 *
 * <p>main() only wires the real streams and the exit code; all behaviour lives in {@link #run}, which tests call
 * directly. System.exit stays out of run(): in a test it would kill Surefire's forked JVM.
 */
public final class HelloJob {

    private HelloJob() {
    }

    public static void main(String[] args) {
        System.exit(run(args, System.out, System.err));
    }

    /** @return the process exit code: 0 = success, 2 = usage error. */
    static int run(String[] args, PrintStream out, PrintStream err) {
        boolean shout = false;
        String name = null;
        for (String arg : args) {
            if (arg.equals("--shout")) {
                shout = true;
            } else if (arg.startsWith("--") || name != null) {
                err.println("usage: HelloJob [--shout] [name]");
                return 2;
            } else {
                name = arg;
            }
        }
        out.println(greeting(name == null ? "World" : name, shout));
        return 0;
    }

    /** "Hello, Ada!", or "HELLO, ADA!" when shouting (Locale.ROOT: a Turkish default locale would turn i into İ). */
    static String greeting(String name, boolean shout) {
        String greeting = "Hello, " + name + "!";
        return shout ? greeting.toUpperCase(Locale.ROOT) : greeting;
    }
}
