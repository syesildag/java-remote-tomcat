package com.example.batch;

import java.io.PrintStream;

/**
 * Template batch job: java -cp batch/target/java-remote-tomcat-batch.jar com.example.batch.HelloJob [name]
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
        if (args.length > 1) {
            err.println("usage: HelloJob [name]");
            return 2;
        }
        String name = args.length == 1 ? args[0] : "World";
        out.println("Hello, " + name + "!");
        return 0;
    }
}
