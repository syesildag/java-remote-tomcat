package com.example.batch;

import java.io.PrintStream;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.Arrays;

/**
 * Generic launcher for every batch job:
 * java -cp batch/target/java-remote-tomcat-batch.jar com.example.batch.BatchReplay &lt;Job&gt; [job args...]
 *
 * <p>&lt;Job&gt; is a simple class name in this package (HelloJob) or a fully qualified one. Every debug scenario is then the
 * same main class with different program arguments, so a new scenario is a new launch configuration, not new code.
 */
public final class BatchReplay {

    static final String DEFAULT_PACKAGE = BatchReplay.class.getPackageName();

    private BatchReplay() {
    }

    public static void main(String[] args) {
        System.exit(run(args, System.out, System.err));
    }

    /** @return the job's exit code, 1 if the job threw, 2 for a usage error (no job, unknown job, no entry point). */
    static int run(String[] args, PrintStream out, PrintStream err) {
        if (args.length == 0) {
            err.println("usage: BatchReplay <Job|fully.qualified.Job> [job args...]");
            return 2;
        }
        Class<?> job;
        try {
            job = resolveJob(args[0]);
        } catch (ClassNotFoundException e) {
            err.println("BatchReplay: unknown job " + args[0]);
            return 2;
        }
        if (job == BatchReplay.class) {
            err.println("BatchReplay: refusing to replay itself");
            return 2;
        }
        String[] jobArgs = Arrays.copyOfRange(args, 1, args.length);
        try {
            return invoke(job, jobArgs, out, err);
        } catch (InvocationTargetException e) {
            // The job itself threw: show its stack trace, not the reflection wrapper's.
            e.getCause().printStackTrace(err);
            return 1;
        } catch (ReflectiveOperationException e) {
            err.println("BatchReplay: " + job.getName() + " has no usable entry point (" + e + ")");
            return 2;
        }
    }

    static Class<?> resolveJob(String name) throws ClassNotFoundException {
        String className = name.contains(".") ? name : DEFAULT_PACKAGE + "." + name;
        return Class.forName(className, true, BatchReplay.class.getClassLoader());
    }

    /** {@code static int run(String[], PrintStream, PrintStream)}, or null if the job doesn't follow the convention. */
    static Method findRun(Class<?> job) {
        try {
            Method m = job.getDeclaredMethod("run", String[].class, PrintStream.class, PrintStream.class);
            boolean usable = Modifier.isStatic(m.getModifiers()) && m.getReturnType() == int.class;
            return usable ? m : null;
        } catch (NoSuchMethodException e) {
            return null;
        }
    }

    /**
     * Calls the job's entry point and returns its exit code.
     *
     * <p>Prefers {@code run(String[], PrintStream, PrintStream)} (the HelloJob convention): the exit code comes back here and
     * the JVM stays alive until the job is done. Falls back to {@code main(String[])}, which returns 0 unless the job calls
     * System.exit itself. Non-public entry points are allowed (setAccessible); main gets {@code (Object) jobArgs} so the
     * array is passed as one argument, not spread as varargs.
     */
    static int invoke(Class<?> job, String[] jobArgs, PrintStream out, PrintStream err)
            throws ReflectiveOperationException {
        Method run = findRun(job);
        if (run != null) {
            run.setAccessible(true);
            return (int) run.invoke(null, jobArgs, out, err);
        }
        // No run(): replay main() as-is. If it calls System.exit, that code ends the JVM here, which is still faithful.
        Method main = job.getDeclaredMethod("main", String[].class);
        if (!Modifier.isStatic(main.getModifiers())) {
            throw new NoSuchMethodException(job.getName() + ".main(String[]) is not static");
        }
        main.setAccessible(true);
        main.invoke(null, (Object) jobArgs);
        return 0;
    }
}
