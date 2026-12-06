package com.example.batch;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.io.ByteArrayOutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import org.junit.jupiter.api.Test;

class BatchReplayTest {

    private final ByteArrayOutputStream out = new ByteArrayOutputStream();
    private final ByteArrayOutputStream err = new ByteArrayOutputStream();

    private int run(String... args) {
        return BatchReplay.run(args,
                new PrintStream(out, true, StandardCharsets.UTF_8),
                new PrintStream(err, true, StandardCharsets.UTF_8));
    }

    private String out() {
        return out.toString(StandardCharsets.UTF_8).strip();
    }

    private String err() {
        return err.toString(StandardCharsets.UTF_8);
    }

    @Test
    void replaysAJobBySimpleNameWithItsArguments() {
        assertEquals(0, run("HelloJob", "Tomcat"));
        assertEquals("Hello, Tomcat!", out());
    }

    @Test
    void replaysAJobByFullyQualifiedName() {
        assertEquals(0, run("com.example.batch.HelloJob"));
        assertEquals("Hello, World!", out());
    }

    @Test
    void propagatesTheJobsExitCode() {
        assertEquals(2, run("HelloJob", "a", "b"));
        assertTrue(err().contains("usage: HelloJob"));
    }

    @Test
    void rejectsMissingJobName() {
        assertEquals(2, run());
        assertTrue(err().contains("usage: BatchReplay"));
    }

    @Test
    void rejectsUnknownJob() {
        assertEquals(2, run("NoSuchJob"));
        assertTrue(err().contains("unknown job NoSuchJob"));
    }

    @Test
    void refusesToReplayItself() {
        assertEquals(2, run("BatchReplay", "HelloJob"));
    }
}
