package com.example;

import jakarta.servlet.annotation.WebServlet;
import jakarta.servlet.http.HttpServlet;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;

import java.io.IOException;
import java.io.PrintWriter;
import java.util.stream.Collectors;

/**
 * JSON for the React frontend: GET api/greeting?lang=xx ->
 * {"language":"tr","greeting":"Merhaba Dünya!","serverInfo":"...","languages":["en","tr",...]}.
 * Same language rules as {@link HelloServlet}; the raw lang value never reaches the output.
 */
@WebServlet(name = "GreetingApiServlet", urlPatterns = "/api/greeting")
public class GreetingApiServlet extends HttpServlet {

    @Override
    protected void doGet(HttpServletRequest req, HttpServletResponse resp) throws IOException {
        String language = HelloServlet.language(req.getParameter("lang"));
        resp.setContentType("application/json;charset=UTF-8");
        resp.setHeader("Content-Language", language);
        try (PrintWriter out = resp.getWriter()) {
            out.print(json(language, req.getServletContext().getServerInfo()));
        }
    }

    static String json(String language, String serverInfo) {
        return "{\"language\":" + jsonString(language)
                + ",\"greeting\":" + jsonString(HelloServlet.greeting(language))
                + ",\"serverInfo\":" + jsonString(serverInfo)
                + ",\"languages\":" + HelloServlet.LANGUAGES.stream()
                        .map(GreetingApiServlet::jsonString).collect(Collectors.joining(",", "[", "]"))
                + "}";
    }

    /**
     * A JSON string literal (RFC 8259). Also escapes {@code < > &}, so the output stays inert even if it is ever
     * inlined into an HTML {@code <script>} block. Non-ASCII text is kept as is (the response is UTF-8).
     */
    static String jsonString(String s) {
        if (s == null) {
            return "null";
        }
        StringBuilder b = new StringBuilder(s.length() + 2).append('"');
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            switch (c) {
                case '"' -> b.append("\\\"");
                case '\\' -> b.append("\\\\");
                case '\n' -> b.append("\\n");
                case '\r' -> b.append("\\r");
                case '\t' -> b.append("\\t");
                case '<', '>', '&' -> b.append(String.format("\\u%04x", (int) c));
                default -> {
                    if (c < 0x20) {
                        b.append(String.format("\\u%04x", (int) c));
                    } else {
                        b.append(c);
                    }
                }
            }
        }
        return b.append('"').toString();
    }
}
