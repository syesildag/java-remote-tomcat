package com.example;

import jakarta.servlet.annotation.WebServlet;
import jakarta.servlet.http.HttpServlet;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;

import java.io.IOException;
import java.io.PrintWriter;
import java.util.Locale;
import java.util.Map;

@WebServlet(name = "HelloServlet", urlPatterns = "/world")
public class HelloServlet extends HttpServlet {

    static final String DEFAULT_LANGUAGE = "en";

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
            out.println("<!DOCTYPE html>");
            out.println("<html><head><title>Hello</title></head><body>");
            out.println("<h1>" + greeting(language) + "</h1>");
            out.println("<p>Served by " + req.getServletContext().getServerInfo() + "</p>");
            out.println("</body></html>");
        }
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
}
