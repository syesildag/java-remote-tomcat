package com.example.batch;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.io.ByteArrayOutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import org.junit.jupiter.api.Test;

class HelloJobTest {

    private final ByteArrayOutputStream out = new ByteArrayOutputStream();
    private final ByteArrayOutputStream err = new ByteArrayOutputStream();

    private int run(String... args) {
        return HelloJob.run(args,
                new PrintStream(out, true, StandardCharsets.UTF_8),
                new PrintStream(err, true, StandardCharsets.UTF_8));
    }

    @Test
    void greetsWorldWithoutArguments() {
        assertEquals(0, run());
        assertEquals("Hello, World!", out.toString(StandardCharsets.UTF_8).strip());
    }

    @Test
    void greetsTheGivenName() {
        assertEquals(0, run("Tomcat"));
        assertEquals("Hello, Tomcat!", out.toString(StandardCharsets.UTF_8).strip());
    }

    @Test
    void rejectsExtraArgumentsWithUsageExitCode() {
        assertEquals(2, run("a", "b"));
        assertTrue(err.toString(StandardCharsets.UTF_8).contains("usage"));
        assertEquals("", out.toString(StandardCharsets.UTF_8));
    }
}
