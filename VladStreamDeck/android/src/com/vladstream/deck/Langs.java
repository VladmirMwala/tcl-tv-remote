package com.vladstream.deck;

import java.util.HashMap;
import java.util.Locale;
import java.util.Map;

/** Language codes (2-letter, ISO 639-2/T and the /B codes Matroska files use) and readable labels. */
final class Langs {
    private Langs() { }
    private static Map<String, String> toTwo;

    private static synchronized Map<String, String> map() {
        if (toTwo != null) return toTwo;
        toTwo = new HashMap<>();
        for (String two : Locale.getISOLanguages()) {
            toTwo.put(two, two);
            try { toTwo.put(new Locale(two).getISO3Language(), two); } catch (Exception ignored) { }
        }
        String[][] b = {{"fre", "fr"}, {"ger", "de"}, {"chi", "zh"}, {"dut", "nl"}, {"cze", "cs"}, {"gre", "el"}, {"per", "fa"}, {"rum", "ro"},
                {"slo", "sk"}, {"alb", "sq"}, {"arm", "hy"}, {"baq", "eu"}, {"bur", "my"}, {"geo", "ka"}, {"ice", "is"}, {"mac", "mk"},
                {"mao", "mi"}, {"may", "ms"}, {"tib", "bo"}, {"wel", "cy"}, {"iw", "he"}, {"in", "id"}, {"ji", "yi"}};
        for (String[] p : b) toTwo.put(p[0], p[1]);
        return toTwo;
    }

    /** "eng", "en", "en-US", "English" → "en"; unknown/undetermined → null. */
    static String two(String code) {
        if (code == null) return null;
        String c = code.trim().toLowerCase(Locale.US);
        int dash = c.indexOf('-'); if (dash < 0) dash = c.indexOf('_');
        if (dash > 0) c = c.substring(0, dash);
        if (c.isEmpty() || c.equals("und") || c.equals("mul") || c.equals("zxx")) return null;
        String t = map().get(c);
        if (t != null) return t;
        for (String two : Locale.getISOLanguages())
            if (new Locale(two).getDisplayLanguage(Locale.ENGLISH).equalsIgnoreCase(c)) return two;
        return null;
    }

    static boolean same(String a, String b) {
        String x = two(a), y = two(b);
        return x != null && x.equals(y);
    }

    static String name(String code) {
        String t = two(code);
        if (t == null) return null;
        String n = new Locale(t).getDisplayLanguage(Locale.getDefault());
        return n.isEmpty() ? t : Character.toUpperCase(n.charAt(0)) + n.substring(1);
    }

    static String codec(String mime) {
        if (mime == null) return "";
        String m = mime.toLowerCase(Locale.US);
        if (m.contains("eac3-joc")) return "Dolby Digital Plus Atmos";
        if (m.contains("eac3") || m.contains("e-ac3")) return "Dolby Digital Plus";
        if (m.contains("ac3")) return "Dolby Digital";
        if (m.contains("ac4")) return "Dolby AC-4";
        if (m.contains("truehd") || m.contains("true-hd")) return "Dolby TrueHD";
        if (m.contains("dts.uhd")) return "DTS:X";
        if (m.contains("profile=lbr")) return "DTS Express";
        if (m.contains("dts.hd")) return "DTS-HD";
        if (m.contains("dts")) return "DTS";
        if (m.contains("mp4a") || m.endsWith("/aac") || m.contains("aac")) return "AAC";
        if (m.contains("mpeg") && m.startsWith("audio")) return "MP3";
        if (m.contains("opus")) return "Opus";
        if (m.contains("vorbis")) return "Vorbis";
        if (m.contains("flac")) return "FLAC";
        if (m.contains("raw") || m.contains("pcm")) return "PCM";
        if (m.contains("avc")) return "H.264";
        if (m.contains("hevc")) return "H.265 / HEVC";
        if (m.contains("dolby-vision")) return "Dolby Vision";
        if (m.contains("av01") || m.endsWith("/av1")) return "AV1";
        if (m.contains("vp9")) return "VP9";
        if (m.contains("vp8")) return "VP8";
        if (m.contains("mp4v")) return "MPEG-4";
        if (m.contains("mpeg2")) return "MPEG-2";
        int s = m.indexOf('/');
        return s >= 0 ? m.substring(s + 1).toUpperCase(Locale.US) : m;
    }

    static String channels(int n) {
        switch (n) {
            case 1: return "mono";
            case 2: return "stereo";
            case 6: return "5.1";
            case 8: return "7.1";
            default: return n + " ch";
        }
    }

    static String resName(int w, int h) {
        int m = Math.max(w, h);
        if (m >= 3800) return "4K";
        if (m >= 2500) return "1440p";
        if (m >= 1900) return "1080p";
        if (m >= 1260) return "720p";
        if (m >= 700) return "SD";
        return "low resolution";
    }

    static String bytes(long b) {
        if (b >= 1L << 30) return String.format(Locale.US, "%.2f GB", b / (double) (1L << 30));
        if (b >= 1L << 20) return String.format(Locale.US, "%.0f MB", b / (double) (1L << 20));
        return String.format(Locale.US, "%.0f KB", b / 1024.0);
    }
}
