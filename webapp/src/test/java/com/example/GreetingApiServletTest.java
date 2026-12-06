package com.example;

import org.junit.jupiter.api.Test;

import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;

class GreetingApiServletTest {

    private static final String LANGUAGES = "\"languages\":[\"en\",\"tr\",\"de\",\"fr\",\"es\",\"ja\"]";

    // ---- servlet level ----------------------------------------------------------------------

    @Test
    void returnsTheGreetingAsJsonForTheRequestedLanguage() throws Exception {
        HelloServletTest.FakeResponse resp = new HelloServletTest.FakeResponse();
        new GreetingApiServlet().doGet(HelloServletTest.request(Map.of("lang", "TR")), resp.proxy());

        assertEquals("{\"language\":\"tr\",\"greeting\":\"Merhaba Dünya!\",\"serverInfo\":\"Apache Tomcat/test\","
                + LANGUAGES + "}", resp.body());
        assertEquals("application/json;charset=UTF-8", resp.contentType);
        assertEquals("tr", resp.headers.get("Content-Language"));
    }

    @Test
    void defaultsToEnglishWithoutLang() throws Exception {
        HelloServletTest.FakeResponse resp = new HelloServletTest.FakeResponse();
        new GreetingApiServlet().doGet(HelloServletTest.request(Map.of()), resp.proxy());

        assertEquals("{\"language\":\"en\",\"greeting\":\"Hello World!\",\"serverInfo\":\"Apache Tomcat/test\","
                + LANGUAGES + "}", resp.body());
    }

    @Test
    void hostileLangIsNeverEchoed() throws Exception {
        HelloServletTest.FakeResponse resp = new HelloServletTest.FakeResponse();
        new GreetingApiServlet().doGet(HelloServletTest.request(Map.of("lang", "\"}<script>")), resp.proxy());

        assertFalse(resp.body().contains("script"), resp.body());
        assertEquals("en", resp.headers.get("Content-Language"));
    }

    // ---- pure part ------------------------------------------------------------------------

    @Test
    void languagesAreListedInDisplayOrder() {
        assertEquals(List.of("en", "tr", "de", "fr", "es", "ja"), HelloServlet.LANGUAGES);
    }

    @Test
    void jsonStringEscapesQuotesBackslashesAndControlCharacters() {
        assertEquals("\"a\\\"b\\\\c\\nd\\te\\u0001\"", GreetingApiServlet.jsonString("a\"b\\c\nd\te\u0001"));
    }

    @Test
    void jsonStringEscapesAngleBracketsAndAmpersand() {
        // Safe even if the JSON is ever inlined into a <script> block: "</script>" can't close it.
        assertEquals("\"\\u003c/script\\u003e \\u0026\"", GreetingApiServlet.jsonString("</script> &"));
    }

    @Test
    void jsonStringKeepsUnicodeAsIs() {
        assertEquals("\"こんにちは世界！ ¡Hola!\"", GreetingApiServlet.jsonString("こんにちは世界！ ¡Hola!"));
    }

    @Test
    void jsonStringOfNullIsJsonNull() {
        assertEquals("null", GreetingApiServlet.jsonString(null));
    }
}
