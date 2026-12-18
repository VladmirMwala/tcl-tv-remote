package com.vladstream.deck;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** SRT / WebVTT parser with fast lookup of the cue(s) showing at a given time. */
final class Subtitles {
    static final class Cue {
        final long start, end;
        final String html;
        Cue(long start, long end, String html) { this.start = start; this.end = end; this.html = html; }
    }

    private static final Pattern TIME = Pattern.compile("(?:(\\d+):)?(\\d{1,2}):(\\d{2})[,.](\\d{1,3})\\s*-->\\s*(?:(\\d+):)?(\\d{1,2}):(\\d{2})[,.](\\d{1,3})");
    final List<Cue> cues = new ArrayList<>();

    static Subtitles parse(String text) {
        Subtitles s = new Subtitles();
        String[] lines = text.replace("\r\n", "\n").replace('\r', '\n').split("\n");
        for (int i = 0; i < lines.length; i++) {
            Matcher m = TIME.matcher(lines[i]);
            if (!m.find()) continue;
            long start = ms(m.group(1), m.group(2), m.group(3), m.group(4));
            long end = ms(m.group(5), m.group(6), m.group(7), m.group(8));
            StringBuilder body = new StringBuilder();
            while (i + 1 < lines.length && !lines[i + 1].trim().isEmpty()) {
                if (TIME.matcher(lines[i + 1]).find()) break;
                if (body.length() > 0) body.append("<br>");
                body.append(clean(lines[++i]));
            }
            if (body.length() > 0 && end > start) s.cues.add(new Cue(start, end, body.toString()));
        }
        Collections.sort(s.cues, (a, b) -> Long.compare(a.start, b.start));
        return s;
    }

    private static long ms(String h, String m, String sec, String frac) {
        String f = (frac + "00").substring(0, 3);
        return ((h == null ? 0 : Long.parseLong(h)) * 3600 + Long.parseLong(m) * 60 + Long.parseLong(sec)) * 1000 + Long.parseLong(f);
    }

    /** Keeps the simple formatting tags (italic, bold, underline, colour) and drops the rest. */
    private static String clean(String line) {
        String t = line.replaceAll("\\{\\\\[^}]*\\}", "")                 // ASS-style overrides left in SRT files
                .replaceAll("<(?!/?(i|b|u|font)\\b)[^>]*>", "")
                .replace("&nbsp;", " ");
        return t;
    }

    /** HTML of the cue(s) on screen at {@code timeMs}, or null. */
    String at(long timeMs) {
        int lo = 0, hi = cues.size() - 1, idx = -1;
        while (lo <= hi) {
            int mid = (lo + hi) >>> 1;
            if (cues.get(mid).start <= timeMs) { idx = mid; lo = mid + 1; } else hi = mid - 1;
        }
        if (idx < 0) return null;
        StringBuilder out = null;
        // Overlapping cues (two speakers): look back a few cues for any still showing.
        for (int i = Math.max(0, idx - 4); i <= idx; i++) {
            Cue c = cues.get(i);
            if (c.start <= timeMs && c.end >= timeMs) {
                if (out == null) out = new StringBuilder(c.html); else out.append("<br>").append(c.html);
            }
        }
        return out == null ? null : out.toString();
    }
}
