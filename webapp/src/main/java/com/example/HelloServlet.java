package com.example;

import jakarta.servlet.annotation.WebServlet;
import jakarta.servlet.http.HttpServlet;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;

import java.io.IOException;
import java.io.PrintWriter;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/**
 * The page shell of the React frontend (webapp/src/main/frontend, bundled by rspack into app/main.js).
 *
 * <p>The greeting is rendered on the server inside {@code #root}, so the page works without JavaScript; React then
 * mounts on {@code #root}, replaces it, and switches languages through {@link GreetingApiServlet} without reloading.
 */
@WebServlet(name = "HelloServlet", urlPatterns = "/world")
public class HelloServlet extends HttpServlet {

    static final String DEFAULT_LANGUAGE = "en";

    /** Supported language codes in display order (the frontend's selector shows them in this order). */
    static final List<String> LANGUAGES = List.of("en", "tr", "de", "fr", "es", "ja");

    private static final Map<String, String> GREETINGS = Map.of(
            "en", "Hello World!",
            "tr", "Merhaba Dünya!",
            "de", "Hallo Welt!",
            "fr", "Bonjour le monde !",
            "es", "¡Hola Mundo!",
            "ja", "こんにちは世界！");

    @Override
    protected void doGet(HttpServletRequest req, HttpServletResponse resp) throws IOException {
        String language = language(req.getParameter("lang"));
        resp.setContentType("text/html;charset=UTF-8");
        resp.setHeader("Content-Language", language);
        try (PrintWriter out = resp.getWriter()) {
            out.print(page(language, req.getServletContext().getServerInfo()));
        }
    }

    /**
     * The HTML shell. {@code language} must be a supported code (from {@link #language}): it is written into
     * attributes unescaped, which is safe only because it is one of the fixed codes.
     */
    static String page(String language, String serverInfo) {
        return "<!DOCTYPE html>\n"
                + "<html lang=\"" + language + "\">\n"
                + "<head><meta charset=\"UTF-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
                + "<title>Hello</title></head>\n"
                + "<body>\n"
                + "<div id=\"root\" data-lang=\"" + language + "\" data-languages=\"" + languagesAttribute() + "\">"
                + "<h1>" + greeting(language) + "</h1>"
                + "<p>Served by " + html(serverInfo) + "</p></div>\n"
                + "<script src=\"app/main.js\" defer></script>\n"
                + "</body>\n"
                + "</html>\n";
    }

    /**
     * The supported codes for the shell's {@code data-languages} attribute, comma-separated in display order. React
     * starts its language menu from it, so the menu works even if the first {@code api/greeting} call fails.
     * Fixed codes only, so it needs no escaping.
     */
    static String languagesAttribute() {
        return String.join(",", LANGUAGES);
    }

    /**
     * Maps a raw {@code lang} value to a supported language code: primary subtag only
     * ({@code de-CH} -> {@code de}), case-insensitive; anything else falls back to English.
     * Only fixed codes are returned, so the raw value never reaches the output.
     */
    static String language(String raw) {
        if (raw == null) {
            return DEFAULT_LANGUAGE;
        }
        String primary = raw.strip().split("[-_]", 2)[0].toLowerCase(Locale.ROOT);
        return GREETINGS.containsKey(primary) ? primary : DEFAULT_LANGUAGE;
    }

    /** Greeting for a supported language code; English for anything unknown. */
    static String greeting(String language) {
        return language == null ? GREETINGS.get(DEFAULT_LANGUAGE)
                : GREETINGS.getOrDefault(language, GREETINGS.get(DEFAULT_LANGUAGE));
    }

    static String html(String s) {
        if (s == null) {
            return "";
        }
        return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;");
    }
}
