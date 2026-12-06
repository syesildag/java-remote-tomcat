package com.example;

import jakarta.servlet.ServletContext;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.junit.jupiter.api.Test;

import java.io.PrintWriter;
import java.io.StringWriter;
import java.lang.reflect.Proxy;
import java.util.HashMap;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class HelloServletTest {

    // ---- servlet level ----------------------------------------------------------------------

    @Test
    void plainGetServesTheReactShellWithAServerRenderedFallback() throws Exception {
        FakeResponse resp = new FakeResponse();
        new HelloServlet().doGet(request(Map.of()), resp.proxy());

        String body = resp.body();
        assertTrue(body.startsWith("<!DOCTYPE html>"), body);
        assertTrue(body.contains("<html lang=\"en\">"), body);
        // React mounts on #root and replaces the fallback; without JavaScript the fallback is the page.
        assertTrue(body.contains("<div id=\"root\" data-lang=\"en\" data-languages=\"en,tr,de,fr,es,ja\">"
                + "<h1>Hello World!</h1><p>Served by Apache Tomcat/test</p></div>"), body);
        // Relative to /<context>/world, so it resolves to /<context>/app/main.js under any context path.
        assertTrue(body.contains("<script src=\"app/main.js\" defer></script>"), body);
        assertEquals("text/html;charset=UTF-8", resp.contentType);
        assertEquals("en", resp.headers.get("Content-Language"));
    }

    @Test
    void shellHandsTheNormalisedLanguageToReact() throws Exception {
        FakeResponse resp = new FakeResponse();
        new HelloServlet().doGet(request(Map.of("lang", "de-CH")), resp.proxy());

        assertTrue(resp.body().contains("<html lang=\"de\">"), resp.body());
        assertTrue(resp.body().contains("<div id=\"root\" data-lang=\"de\" data-languages="), resp.body());
    }

    @Test
    void shellHandsTheSupportedLanguagesToReactSoTheMenuWorksWithoutTheApi() {
        // The React app starts from this list (and the <h1> greeting), so a failed api/greeting call
        // still leaves every language selectable, which is the way to retry.
        String page = HelloServlet.page("tr", "Tomcat");
        assertTrue(page.contains("data-lang=\"tr\" data-languages=\"en,tr,de,fr,es,ja\""), page);
    }

    @Test
    void everyAdvertisedLanguageIsActuallySupported() {
        // A code in data-languages that language() maps elsewhere would show a menu entry that silently
        // falls back to English.
        for (String code : HelloServlet.LANGUAGES) {
            assertEquals(code, HelloServlet.language(code), code);
        }
        assertEquals(String.join(",", HelloServlet.LANGUAGES), HelloServlet.languagesAttribute());
    }

    @Test
    void serverInfoIsHtmlEscapedInTheFallback() {
        String page = HelloServlet.page("en", "Tomcat <b>&</b>");
        assertTrue(page.contains("<p>Served by Tomcat &lt;b&gt;&amp;&lt;/b&gt;</p>"), page);
    }

    @Test
    void langParameterTranslatesGreeting() throws Exception {
        Map<String, String[]> cases = Map.of(
                "tr", new String[]{"tr", "Merhaba Dünya!"},
                "de", new String[]{"de", "Hallo Welt!"},
                "fr", new String[]{"fr", "Bonjour le monde !"},
                "es", new String[]{"es", "¡Hola Mundo!"},
                "ja", new String[]{"ja", "こんにちは世界！"},
                "TR", new String[]{"tr", "Merhaba Dünya!"},
                "de-CH", new String[]{"de", "Hallo Welt!"});
        for (var c : cases.entrySet()) {
            FakeResponse resp = new FakeResponse();
            new HelloServlet().doGet(request(Map.of("lang", c.getKey())), resp.proxy());

            assertTrue(resp.body().contains("<h1>" + c.getValue()[1] + "</h1>"), c.getKey() + ": " + resp.body());
            assertEquals(c.getValue()[0], resp.headers.get("Content-Language"), c.getKey());
            assertEquals("text/html;charset=UTF-8", resp.contentType, c.getKey());
        }
    }

    @Test
    void unknownOrBlankLangFallsBackToEnglish() throws Exception {
        for (String lang : new String[]{"xx", "", "   ", "en", "EN-us"}) {
            FakeResponse resp = new FakeResponse();
            new HelloServlet().doGet(request(Map.of("lang", lang)), resp.proxy());

            assertTrue(resp.body().contains("<h1>Hello World!</h1>"), "'" + lang + "': " + resp.body());
            assertEquals("en", resp.headers.get("Content-Language"), "'" + lang + "'");
        }
    }

    // ---- pure part ------------------------------------------------------------------------

    @Test
    void languageNormalisesToSupportedCode() {
        assertEquals("tr", HelloServlet.language("tr"));
        assertEquals("tr", HelloServlet.language("TR"));
        assertEquals("de", HelloServlet.language(" de-CH "));
        assertEquals("es", HelloServlet.language("es_MX"));
        assertEquals("ja", HelloServlet.language("Ja"));
        assertEquals("fr", HelloServlet.language("fr"));
    }

    @Test
    void languageDefaultsToEnglish() {
        assertEquals("en", HelloServlet.language(null));
        assertEquals("en", HelloServlet.language(""));
        assertEquals("en", HelloServlet.language("  "));
        assertEquals("en", HelloServlet.language("xx"));
        assertEquals("en", HelloServlet.language("-"));
        assertEquals("en", HelloServlet.language("<script>alert(1)</script>"));
    }

    @Test
    void greetingPerLanguage() {
        assertEquals("Hello World!", HelloServlet.greeting("en"));
        assertEquals("Merhaba Dünya!", HelloServlet.greeting("tr"));
        assertEquals("Hallo Welt!", HelloServlet.greeting("de"));
        assertEquals("Bonjour le monde !", HelloServlet.greeting("fr"));
        assertEquals("¡Hola Mundo!", HelloServlet.greeting("es"));
        assertEquals("こんにちは世界！", HelloServlet.greeting("ja"));
        assertEquals("Hello World!", HelloServlet.greeting("xx"));
        assertEquals("Hello World!", HelloServlet.greeting(null));
    }

    @Test
    void hostileLangParameterIsNeverEchoed() throws Exception {
        FakeResponse resp = new FakeResponse();
        new HelloServlet().doGet(request(Map.of("lang", "<script>alert(1)</script>")), resp.proxy());

        assertFalse(resp.body().contains("<script>"), resp.body());
        assertTrue(resp.body().contains("<h1>Hello World!</h1>"), resp.body());
        assertEquals("en", resp.headers.get("Content-Language"));
    }

    // ---- Servlet API fakes (JDK proxies, no Mockito) ----------------------------------------

    static HttpServletRequest request(Map<String, String> params) {
        ServletContext ctx = (ServletContext) Proxy.newProxyInstance(ServletContext.class.getClassLoader(),
                new Class<?>[]{ServletContext.class},
                (p, m, a) -> m.getName().equals("getServerInfo") ? "Apache Tomcat/test" : null);
        return (HttpServletRequest) Proxy.newProxyInstance(HttpServletRequest.class.getClassLoader(),
                new Class<?>[]{HttpServletRequest.class}, (p, m, a) -> switch (m.getName()) {
                    case "getParameter" -> params.get((String) a[0]);
                    case "getServletContext" -> ctx;
                    default -> m.getReturnType() == boolean.class ? false
                            : m.getReturnType() == int.class ? 0 : null;
                });
    }

    static final class FakeResponse {
        final StringWriter buffer = new StringWriter();
        final PrintWriter writer = new PrintWriter(buffer);
        final Map<String, String> headers = new HashMap<>();
        String contentType;

        String body() {
            writer.flush();
            return buffer.toString();
        }

        HttpServletResponse proxy() {
            return (HttpServletResponse) Proxy.newProxyInstance(HttpServletResponse.class.getClassLoader(),
                    new Class<?>[]{HttpServletResponse.class}, (p, m, a) -> switch (m.getName()) {
                        case "getWriter" -> writer;
                        case "setContentType" -> { contentType = (String) a[0]; yield null; }
                        case "setHeader" -> { headers.put((String) a[0], (String) a[1]); yield null; }
                        default -> m.getReturnType() == boolean.class ? false
                                : m.getReturnType() == int.class ? 0 : null;
                    });
        }
    }
}
