package com.vladstream.deck;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.StateListDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.webkit.JavascriptInterface;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;

import org.json.JSONObject;

import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetAddress;
import java.net.InterfaceAddress;
import java.net.NetworkInterface;
import java.net.SocketTimeoutException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Finds VladStream Deck on the PC (saved address, then a LAN broadcast, then manual entry) and shows its
 * TV interface in a WebView. Videos open in the native {@link PlayerActivity}.
 */
public class MainActivity extends Activity {
    static final int DISCOVERY_PORT = 8891;
    private static final int ACCENT = 0xFFA78BFA, TEXT = 0xFFF4F2FB, MUTED = 0xFFA7A2BD;

    private final Handler ui = new Handler(Looper.getMainLooper());
    private SharedPreferences prefs;
    private WebView web;
    private FrameLayout root;
    private LinearLayout setup;
    private String server;
    private boolean pageOk, openedPlayer;
    private Intent pendingPlay;   // "play this video" sent from the PC (adb or the manager)
    private int screenH;

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
        prefs = getSharedPreferences("vladstream", MODE_PRIVATE);
        screenH = getResources().getDisplayMetrics().heightPixels;
        root = new FrameLayout(this);
        root.setBackgroundColor(0xFF07060C);
        buildWebView();
        setContentView(root);
        String fromIntent = getIntent().getStringExtra("server");
        if (fromIntent != null && !fromIntent.isEmpty()) prefs.edit().putString("server", clean(fromIntent)).apply();
        if (getIntent().hasExtra("play_path")) pendingPlay = getIntent();
        connect(prefs.getString("server", null), true);
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        if (intent.hasExtra("play_path")) { pendingPlay = intent; if (pageOk && server != null) startPending(); }
        String s = intent.getStringExtra("server");
        if (s != null && !s.isEmpty() && !clean(s).equals(server)) { prefs.edit().putString("server", clean(s)).apply(); connect(clean(s), true); }
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (openedPlayer && pageOk) { openedPlayer = false; web.evaluateJavascript("window.hsOnResume && hsOnResume()", null); }
    }

    // ------------------------------------------------------------------ connecting
    /** Checks a saved address; if it doesn't answer (the PC's IP can change), searches the network. */
    private void connect(final String saved, final boolean searchIfFails) {
        status("Connecting to your PC…", null, true);
        new Thread(() -> {
            String ok = null;
            if (saved != null && ping(saved)) ok = saved;
            if (ok == null && searchIfFails) {
                ui.post(() -> status("Looking for VladStream Deck on your network…", null, true));
                Map<String, String> found = discover(2500);
                if (found.size() == 1) ok = found.values().iterator().next();
                else if (found.size() > 1) { ui.post(() -> chooseFrom(found)); return; }
            }
            final String url = ok;
            ui.post(() -> { if (url != null) open(url); else notFound(); });
        }, "connect").start();
    }

    private boolean ping(String base) {
        try { return new JSONObject(Net.get(this, base + "/api/info", 3000)).has("name"); } catch (Exception e) { return false; }
    }

    /** Broadcasts VLADSTREAM_DISCOVER on every network; each PC running VladStream Deck answers with its address. */
    static Map<String, String> discover(int waitMs) {
        Map<String, String> found = new LinkedHashMap<>();
        DatagramSocket s = null;
        try {
            s = new DatagramSocket();
            s.setBroadcast(true);
            s.setSoTimeout(400);
            byte[] msg = "VLADSTREAM_DISCOVER".getBytes(StandardCharsets.UTF_8);
            List<InetAddress> targets = new ArrayList<>();
            targets.add(InetAddress.getByName("255.255.255.255"));
            for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (!ni.isUp() || ni.isLoopback()) continue;
                for (InterfaceAddress ia : ni.getInterfaceAddresses()) if (ia.getBroadcast() != null) targets.add(ia.getBroadcast());
            }
            long end = System.currentTimeMillis() + waitMs, nextSend = 0;
            byte[] buf = new byte[2048];
            while (System.currentTimeMillis() < end) {
                if (System.currentTimeMillis() >= nextSend) {
                    for (InetAddress t : targets) { try { s.send(new DatagramPacket(msg, msg.length, t, DISCOVERY_PORT)); } catch (Exception ignored) { } }
                    nextSend = System.currentTimeMillis() + 800;
                }
                try {
                    DatagramPacket p = new DatagramPacket(buf, buf.length);
                    s.receive(p);
                    JSONObject o = new JSONObject(new String(p.getData(), 0, p.getLength(), StandardCharsets.UTF_8));
                    if ("VladStreamDeck".equals(o.optString("app")) && o.has("url")) found.put(o.optString("name", o.optString("url")), clean(o.optString("url")));
                } catch (SocketTimeoutException ignored) { }
            }
        } catch (Exception ignored) {
        } finally { if (s != null) s.close(); }
        return found;
    }

    @SuppressLint("SetJavaScriptEnabled")
    private void buildWebView() {
        web = new WebView(this);
        web.setBackgroundColor(0xFF07060C);
        WebSettings ws = web.getSettings();
        ws.setJavaScriptEnabled(true);
        ws.setDomStorageEnabled(true);
        ws.setMediaPlaybackRequiresUserGesture(false);
        ws.setCacheMode(WebSettings.LOAD_DEFAULT);
        ws.setUserAgentString(ws.getUserAgentString() + " " + Net.userAgent(this));
        web.addJavascriptInterface(new Bridge(), "VladStream");
        web.setWebChromeClient(new WebChromeClient() {
            @Override public boolean onConsoleMessage(android.webkit.ConsoleMessage m) {
                android.util.Log.i("VladStreamJS", m.message() + " (" + m.sourceId() + ":" + m.lineNumber() + ")");
                return true;
            }
        });
        web.setWebViewClient(new WebViewClient() {
            @Override public void onPageFinished(WebView v, String url) { if (pageOk) { hideSetup(); web.requestFocus(); } }
            @Override public void onReceivedError(WebView v, WebResourceRequest r, WebResourceError e) {
                if (r.isForMainFrame()) { pageOk = false; connect(server, true); }
            }
            @Override public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) {
                return !r.getUrl().toString().startsWith(server);   // stay inside VladStream Deck
            }
        });
        web.setVisibility(View.INVISIBLE);
        root.addView(web, new FrameLayout.LayoutParams(-1, -1));
    }

    private void open(String url) {
        server = clean(url);
        prefs.edit().putString("server", server).apply();
        pageOk = true;
        web.setVisibility(View.VISIBLE);
        web.loadUrl(server + "/tv/");
        startPending();
    }

    private void startPending() {
        if (pendingPlay == null) return;
        Intent p = pendingPlay; pendingPlay = null;
        openedPlayer = true;
        startActivity(new Intent(this, PlayerActivity.class).putExtra("server", server)
                .putExtra("lib", p.getStringExtra("play_lib")).putExtra("path", p.getStringExtra("play_path"))
                .putExtra("fromStart", p.getBooleanExtra("play_from_start", false)));
    }

    // ------------------------------------------------------------------ JS bridge
    private final class Bridge {
        @JavascriptInterface public void play(String json) {
            android.util.Log.i("VladStream", "play " + json);
            try {
                JSONObject o = new JSONObject(json);
                Intent i = new Intent(MainActivity.this, PlayerActivity.class)
                        .putExtra("server", server)
                        .putExtra("lib", o.optString("lib"))
                        .putExtra("path", o.optString("path"))
                        .putExtra("fromStart", o.optBoolean("fromStart"));
                openedPlayer = true;
                startActivity(i);
            } catch (Exception ignored) { }
        }
        @JavascriptInterface public void exit() { ui.post(MainActivity.this::finish); }
        @JavascriptInterface public void chooseServer() { ui.post(() -> { pageOk = false; web.setVisibility(View.INVISIBLE); searchAgain(); }); }
        @JavascriptInterface public String version() { return Net.version(MainActivity.this); }
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent e) {
        int code = e.getKeyCode();
        if ((code == KeyEvent.KEYCODE_BACK) && setup == null && pageOk) {
            if (e.getAction() == KeyEvent.ACTION_DOWN && e.getRepeatCount() == 0)
                web.evaluateJavascript("(window.hsBack ? hsBack() : false)", v -> { if ("false".equals(v)) finish(); });
            return true;
        }
        return super.dispatchKeyEvent(e);
    }

    // ------------------------------------------------------------------ setup screens
    private void searchAgain() {
        status("Looking for VladStream Deck on your network…", null, true);
        new Thread(() -> {
            Map<String, String> found = discover(3000);
            ui.post(() -> { if (found.isEmpty()) notFound(); else chooseFrom(found); });
        }, "discover").start();
    }

    private void chooseFrom(Map<String, String> found) {
        List<String> labels = new ArrayList<>();
        List<Runnable> acts = new ArrayList<>();
        for (Map.Entry<String, String> en : found.entrySet()) {
            labels.add(en.getKey() + "   ·   " + en.getValue().replaceFirst("^https?://", ""));
            final String u = en.getValue();
            acts.add(() -> open(u));
        }
        labels.add("Enter the address myself"); acts.add(this::manual);
        status("Choose your PC", "VladStream Deck is running on more than one computer.", false);
        addButtons(labels, acts);
    }

    private void notFound() {
        web.setVisibility(View.INVISIBLE);
        status("Can't find VladStream Deck", "Make sure the PC is on, VladStream Deck is running on it, and the TV and the PC are on the same network. "
                + "If Windows asked about the firewall, allow Node.js on private networks.", false);
        List<String> l = new ArrayList<>(); List<Runnable> a = new ArrayList<>();
        l.add("Try again"); a.add(() -> connect(prefs.getString("server", null), true));
        l.add("Enter the PC's address"); a.add(this::manual);
        addButtons(l, a);
    }

    private void manual() {
        status("Enter your PC's address", "It is shown on the PC in VladStream Deck, under \"Server addresses\" (for example 192.168.1.20:8890).", false);
        final EditText ed = new EditText(this);
        String cur = server != null ? server : prefs.getString("server", "");
        ed.setText(cur == null ? "" : cur.replaceFirst("^https?://", ""));
        ed.setSelectAllOnFocus(false);
        ed.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        ed.setImeOptions(EditorInfo.IME_ACTION_GO);
        ed.setTextColor(TEXT);
        ed.setTextSize(TypedValue.COMPLEX_UNIT_PX, screenH * 0.035f);
        ed.setSingleLine(true);
        GradientDrawable g = new GradientDrawable(); g.setColor(0x1FFFFFFF); g.setCornerRadius(screenH * 0.012f); g.setStroke(3, ACCENT);
        ed.setBackground(g);
        int p = (int) (screenH * 0.018f);
        ed.setPadding(p * 2, p, p * 2, p);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams((int) (getResources().getDisplayMetrics().widthPixels * 0.4f), -2);
        lp.bottomMargin = (int) (screenH * 0.025f);
        setup.addView(ed, lp);
        Runnable go = () -> {
            String t = ed.getText().toString().trim();
            if (t.isEmpty()) return;
            if (!t.startsWith("http")) t = "http://" + t;
            if (!t.matches("^https?://[^/]+:\\d+.*")) t = t.replaceFirst("/*$", "") + ":8890";
            connect(clean(t), false);
        };
        ed.setOnEditorActionListener((v, id, ev) -> { go.run(); return true; });
        List<String> l = new ArrayList<>(); List<Runnable> a = new ArrayList<>();
        l.add("Connect"); a.add(go);
        l.add("Search again"); a.add(this::searchAgain);
        addButtons(l, a);
        ed.requestFocus();
    }

    private void status(String head, String msg, boolean busy) {
        if (setup != null) root.removeView(setup);
        setup = new LinearLayout(this);
        setup.setOrientation(LinearLayout.VERTICAL);
        setup.setGravity(Gravity.CENTER);
        setup.setBackgroundColor(0xFF07060C);
        TextView logo = text("VladStream Deck", 0.075f, TEXT, true);
        logo.setTextColor(ACCENT);
        setup.addView(logo);
        TextView h = text(head, 0.042f, TEXT, true);
        h.setPadding(0, (int) (screenH * 0.03f), 0, (int) (screenH * 0.015f));
        setup.addView(h);
        if (msg != null) {
            TextView m = text(msg, 0.028f, MUTED, false);
            m.setGravity(Gravity.CENTER);
            m.setMaxWidth((int) (getResources().getDisplayMetrics().widthPixels * 0.6f));
            m.setPadding(0, 0, 0, (int) (screenH * 0.035f));
            setup.addView(m);
        }
        if (busy) {
            ProgressBar pb = new ProgressBar(this);
            pb.setIndeterminateTintList(ColorStateList.valueOf(ACCENT));
            int s = (int) (screenH * 0.07f);
            setup.addView(pb, new LinearLayout.LayoutParams(s, s));
        }
        root.addView(setup, new FrameLayout.LayoutParams(-1, -1));
    }

    private void hideSetup() { if (setup != null) { root.removeView(setup); setup = null; } }

    private void addButtons(List<String> labels, List<Runnable> acts) {
        View first = null;
        for (int i = 0; i < labels.size(); i++) {
            TextView b = text(labels.get(i), 0.03f, TEXT, true);
            b.setFocusable(true); b.setClickable(true); b.setGravity(Gravity.CENTER);
            float r = screenH * 0.012f;
            GradientDrawable on = new GradientDrawable(); on.setColor(Color.WHITE); on.setCornerRadius(r);
            GradientDrawable off = new GradientDrawable(); off.setColor(0x26FFFFFF); off.setCornerRadius(r);
            StateListDrawable st = new StateListDrawable();
            st.addState(new int[]{android.R.attr.state_focused}, on); st.addState(new int[]{}, off);
            b.setBackground(st);
            b.setTextColor(new ColorStateList(new int[][]{{android.R.attr.state_focused}, {}}, new int[]{0xFF111018, TEXT}));
            int ph = (int) (screenH * 0.03f), pv = (int) (screenH * 0.014f);
            b.setPadding(ph, pv, ph, pv);
            final Runnable act = acts.get(i);
            b.setOnClickListener(v -> act.run());
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams((int) (getResources().getDisplayMetrics().widthPixels * 0.4f), -2);
            lp.bottomMargin = (int) (screenH * 0.012f);
            setup.addView(b, lp);
            if (first == null) first = b;
        }
        if (first != null) first.requestFocus();
    }

    private TextView text(String s, float size, int color, boolean bold) {
        TextView t = new TextView(this);
        t.setText(s); t.setTextColor(color);
        t.setTextSize(TypedValue.COMPLEX_UNIT_PX, screenH * size);
        if (bold) t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        return t;
    }

    static String clean(String url) { return url == null ? null : url.trim().replaceAll("/+$", ""); }
}
