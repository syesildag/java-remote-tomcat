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

    // --- --shout ---

    @Test
    void greetingIsUnchangedWithoutShout() {
        assertEquals("Hello, Ada!", HelloJob.greeting("Ada", false));
    }

    @Test
    void greetingShoutsInUpperCase() {
        assertEquals("HELLO, ADA!", HelloJob.greeting("Ada", true));
    }

    @Test
    void shoutUsesRootLocaleNotTheDefault() {
        // Under a Turkish default locale, "i".toUpperCase() is the dotted "İ"; shouting must not depend on it.
        java.util.Locale saved = java.util.Locale.getDefault();
        try {
            java.util.Locale.setDefault(java.util.Locale.forLanguageTag("tr"));
            assertEquals("HELLO, LINUS!", HelloJob.greeting("Linus", true));
        } finally {
            java.util.Locale.setDefault(saved);
        }
    }

    @Test
    void shoutsTheGivenNameWithFlagFirst() {
        assertEquals(0, run("--shout", "Tomcat"));
        assertEquals("HELLO, TOMCAT!", out.toString(StandardCharsets.UTF_8).strip());
    }

    @Test
    void shoutsTheGivenNameWithFlagLast() {
        assertEquals(0, run("Tomcat", "--shout"));
        assertEquals("HELLO, TOMCAT!", out.toString(StandardCharsets.UTF_8).strip());
    }

    @Test
    void shoutsWorldWithoutAName() {
        assertEquals(0, run("--shout"));
        assertEquals("HELLO, WORLD!", out.toString(StandardCharsets.UTF_8).strip());
    }

    @Test
    void rejectsUnknownOptionWithUsageExitCode() {
        assertEquals(2, run("--whisper", "Tomcat"));
        assertTrue(err.toString(StandardCharsets.UTF_8).contains("usage: HelloJob [--shout] [name]"));
        assertEquals("", out.toString(StandardCharsets.UTF_8));
    }

    @Test
    void stillRejectsTwoNamesWhenShouting() {
        assertEquals(2, run("--shout", "a", "b"));
        assertEquals("", out.toString(StandardCharsets.UTF_8));
    }
}
