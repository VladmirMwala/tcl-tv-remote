package com.vladstream.deck;

import android.content.Context;
import android.os.Build;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;

/** Small HTTP helpers for talking to the VladStream Deck server on the PC. */
final class Net {
    private Net() { }

    static String version(Context c) {
        try { return c.getPackageManager().getPackageInfo(c.getPackageName(), 0).versionName; } catch (Exception e) { return "1.0"; }
    }

    /** Identifies the TV to the server (its manager shows the model and what is playing). */
    static String userAgent(Context c) {
        return "VladStreamDeck/" + version(c) + " (" + Build.MANUFACTURER + " " + Build.MODEL + ")";
    }

    static String get(Context c, String url, int timeoutMs) throws IOException {
        HttpURLConnection conn = (HttpURLConnection) new URL(url).openConnection();
        conn.setConnectTimeout(timeoutMs);
        conn.setReadTimeout(timeoutMs);
        conn.setRequestProperty("User-Agent", userAgent(c));
        try {
            int code = conn.getResponseCode();
            InputStream in = code < 400 ? conn.getInputStream() : conn.getErrorStream();
            String body = read(in);
            if (code >= 400) throw new IOException("HTTP " + code + ": " + body);
            return body;
        } finally { conn.disconnect(); }
    }

    static String post(Context c, String url, String json, int timeoutMs) throws IOException {
        HttpURLConnection conn = (HttpURLConnection) new URL(url).openConnection();
        conn.setConnectTimeout(timeoutMs);
        conn.setReadTimeout(timeoutMs);
        conn.setDoOutput(true);
        conn.setRequestMethod("POST");
        conn.setRequestProperty("Content-Type", "application/json");
        conn.setRequestProperty("User-Agent", userAgent(c));
        try {
            OutputStream out = conn.getOutputStream();
            out.write(json.getBytes(StandardCharsets.UTF_8));
            out.close();
            int code = conn.getResponseCode();
            return read(code < 400 ? conn.getInputStream() : conn.getErrorStream());
        } finally { conn.disconnect(); }
    }

    /** Fire-and-forget POST on a background thread (progress, preferences). */
    static void postAsync(final Context c, final String url, final String json) {
        new Thread(() -> { try { post(c, url, json, 6000); } catch (Exception ignored) { } }, "post").start();
    }

    private static String read(InputStream in) throws IOException {
        if (in == null) return "";
        ByteArrayOutputStream buf = new ByteArrayOutputStream();
        byte[] b = new byte[16384];
        int n;
        while ((n = in.read(b)) > 0) buf.write(b, 0, n);
        in.close();
        return new String(buf.toByteArray(), StandardCharsets.UTF_8);
    }
}
