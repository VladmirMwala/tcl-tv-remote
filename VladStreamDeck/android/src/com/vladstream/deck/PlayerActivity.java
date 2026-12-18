package com.vladstream.deck;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.res.ColorStateList;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.StateListDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.Html;
import android.text.SpannableStringBuilder;
import android.text.Spanned;
import android.text.TextUtils;
import android.text.style.AbsoluteSizeSpan;
import android.text.style.RelativeSizeSpan;
import android.view.Display;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.SurfaceView;
import android.view.View;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.TextView;

import androidx.media3.common.AudioAttributes;
import androidx.media3.common.C;
import androidx.media3.common.ColorInfo;
import androidx.media3.common.Format;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.Player;
import androidx.media3.common.TrackGroup;
import androidx.media3.common.TrackSelectionOverride;
import androidx.media3.common.TrackSelectionParameters;
import androidx.media3.common.Tracks;
import androidx.media3.common.VideoSize;
import androidx.media3.common.text.Cue;
import androidx.media3.common.text.CueGroup;
import androidx.media3.common.util.Util;
import androidx.media3.datasource.DefaultHttpDataSource;
import androidx.media3.exoplayer.DecoderCounters;
import androidx.media3.exoplayer.DecoderReuseEvaluation;
import androidx.media3.exoplayer.DefaultLoadControl;
import androidx.media3.exoplayer.DefaultRenderersFactory;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.analytics.AnalyticsListener;
import androidx.media3.exoplayer.audio.AudioSink;
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory;
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector;
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter;
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy;
import androidx.media3.extractor.DefaultExtractorsFactory;

import org.json.JSONArray;
import org.json.JSONObject;

import java.net.URLEncoder;
import java.text.DateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.function.IntConsumer;

/**
 * Full-screen video player built on Media3 (ExoPlayer). Plays straight from the PC over HTTP with
 * the TV's hardware decoders: 4K HEVC / AV1 / VP9, HDR10, HLG, HDR10+ and Dolby Vision on a
 * SurfaceView so the HDR metadata reaches the panel, and Dolby Digital Plus / Atmos sent to the
 * TV's audio system untouched when it accepts it. On top of that: exact resume (saved on the TV
 * and on the PC, survives the TV being switched off), audio and subtitle tracks remembered per
 * video and as defaults, embedded text and picture (PGS) subtitles, subtitle files with timing
 * adjustment, speed, picture size, smooth (tunneled) mode, previous/next with an "up next"
 * countdown, a sleep timer, an info panel and a live stats overlay.
 */
public class PlayerActivity extends Activity {
    private static final String TAG = "VladStream";
    private static final int ACCENT = 0xFFA78BFA, ACCENT2 = 0xFFF472B6, PANEL = 0xF0141220, TEXT = 0xFFF4F2FB, MUTED = 0xFFA7A2BD;
    private static final float[] SPEEDS = {0.5f, 0.75f, 1f, 1.25f, 1.5f, 1.75f, 2f};
    private static final String[] ASPECTS = {"fit", "fill", "stretch", "zoom"};
    private static final String[] ASPECT_NAMES = {"Fit to screen", "Fill screen (crop)", "Stretch", "Zoom"};
    private static final int[] SLEEP_MIN = {0, 15, 30, 45, 60, 90, 120, -1};

    private final Handler ui = new Handler(Looper.getMainLooper());
    private final ExecutorService bg = Executors.newSingleThreadExecutor();
    private SharedPreferences local;

    // what is playing
    private String server, lib, path;
    private boolean fromStart;
    private JSONObject item, itemPrefs = new JSONObject(), global = new JSONObject();
    private JSONArray playlist = new JSONArray(), extSubs = new JSONArray();
    private int playlistIndex = -1;

    // player state
    private ExoPlayer exo;
    private DefaultTrackSelector selector;
    private DefaultBandwidthMeter meter;
    private boolean prepared, resumeDecided, startedOnce, completed, reopenOnStart, playWhenReady = true, tracksApplied, tunnel;
    private long startPos, lastPos, durMs, pendingSeek = -1;
    private int videoW, videoH, ioRetries;
    private float par = 1f, speed = 1f;
    private String aspect = "fit";
    private long lastServerSave, lastLocalSave;

    // what the TV is actually doing (for the info panel and live stats)
    private Format videoFormat, audioFormat;
    private String videoDecoder = "", audioDecoder = "";
    private int audioOutEncoding = C.ENCODING_INVALID;
    private boolean audioPassthrough, tunneled;
    private long droppedFrames, bandwidth;
    private int underruns, statsTick;
    private boolean statsOn;

    // tracks
    private static final class TrackRef {
        final TrackGroup group; final int index; final Format f; final boolean supported;
        TrackRef(TrackGroup g, int i, Format f, boolean s) { group = g; index = i; this.f = f; supported = s; }
    }
    private final List<TrackRef> audioTracks = new ArrayList<>(), textTracks = new ArrayList<>();
    private int audioSel = -1;            // index into audioTracks
    private String subSel = "off";        // "off" | "ext:<n>" | "emb:<n>"
    private Subtitles extCues;
    private long subDelayMs;
    private String subSize = "m";
    private boolean subBg = true, subTop;
    private int subLoadToken;

    // sleep timer
    private long sleepAt;                 // wall-clock ms, 0 = off
    private boolean sleepEndOfVideo;

    // views
    private FrameLayout root, osd, panelWrap, dialogWrap, cueLayer;
    private SurfaceView surface;
    private TextView subtitleView, title, subtitle, badges, clock, timeLeft, timeRight, toastView, pausedPill, statsView;
    private ProgressBar spinner;
    private SeekBarView bar;
    private LinearLayout buttons, panel, dialog;
    private TextView playBtn, prevBtn, nextBtn;
    private int screenH = 1080;
    private Runnable dialogTick;

    // ------------------------------------------------------------------ lifecycle
    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
        local = getSharedPreferences("progress", MODE_PRIVATE);
        screenH = getResources().getDisplayMetrics().heightPixels;
        statsOn = local.getBoolean("_stats", false);
        buildUi();
        Intent in = getIntent();
        server = trimSlash(in.getStringExtra("server"));
        load(in.getStringExtra("lib"), in.getStringExtra("path"), in.getBooleanExtra("fromStart", false));
        ui.post(tick);
    }

    @Override
    protected void onStart() {
        super.onStart();
        if (reopenOnStart && item != null) {   // back from the home screen or the TV waking up
            reopenOnStart = false;
            resumeDecided = true;
            startPos = lastPos;
            playWhenReady = false;               // come back paused, showing where you are
            openPlayer();
        }
    }

    @Override
    protected void onStop() {
        super.onStop();
        if (item != null && exo != null) {
            savePosition(true);
            releasePlayer();
            reopenOnStart = !isFinishing();
        }
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        ui.removeCallbacksAndMessages(null);
        releasePlayer();
        bg.shutdown();
    }

    // ------------------------------------------------------------------ loading
    private void load(String lib, String path, boolean fromStart) {
        this.lib = lib; this.path = path; this.fromStart = fromStart;
        releasePlayer();
        hideDialog(); hidePanel();
        completed = false; startedOnce = false; prepared = false; tracksApplied = false; resumeDecided = false; playWhenReady = true;
        extCues = null; subtitleView.setVisibility(View.GONE); pendingSeek = -1; lastPos = 0; durMs = 0;
        videoFormat = null; audioFormat = null; badges.setText("");
        spinner.setVisibility(View.VISIBLE);
        title.setText(baseName(path));
        bg.execute(() -> {
            try {
                String q = server + "/api/play?lib=" + enc(lib) + "&path=" + enc(path);
                JSONObject info = new JSONObject(Net.get(this, q, 15000));
                ui.post(() -> onInfo(info));
            } catch (Exception e) {
                ui.post(() -> showError("Can't reach your PC", "VladStream Deck on the PC didn't answer (" + e.getMessage() + "). Make sure the PC is on and VladStream Deck is running.", false));
            }
        });
    }

    private void onInfo(JSONObject info) {
        item = info.optJSONObject("item");
        if (item == null) { showError("Video not found", "It may have been moved or deleted on the PC.", false); return; }
        itemPrefs = info.optJSONObject("prefs") != null ? info.optJSONObject("prefs") : new JSONObject();
        global = info.optJSONObject("global") != null ? info.optJSONObject("global") : new JSONObject();
        playlist = info.optJSONArray("playlist") != null ? info.optJSONArray("playlist") : new JSONArray();
        extSubs = info.optJSONArray("subtitles") != null ? info.optJSONArray("subtitles") : new JSONArray();
        playlistIndex = -1;
        for (int i = 0; i < playlist.length(); i++) if (path.equals(playlist.optJSONObject(i).optString("path"))) playlistIndex = i;
        prevBtn.setVisibility(playlistIndex > 0 ? View.VISIBLE : View.GONE);
        nextBtn.setVisibility(playlistIndex >= 0 && playlistIndex < playlist.length() - 1 ? View.VISIBLE : View.GONE);

        title.setText(item.optString("name", baseName(path)));
        StringBuilder sub = new StringBuilder(item.optString("libName", ""));
        if (playlist.length() > 1 && playlistIndex >= 0) sub.append("  ·  ").append(playlistIndex + 1).append(" of ").append(playlist.length());
        subtitle.setText(sub);

        subSize = global.optString("subSize", "m");
        subBg = global.optBoolean("subBg", true);
        aspect = global.optString("aspect", "fit");
        tunnel = global.optBoolean("tunnel", false);
        subDelayMs = itemPrefs.optLong("subDelay", 0);
        styleSubtitles();
        updateBadges();

        // Exact resume: whichever is newer, the position saved on this TV or the one on the PC.
        double serverPos = info.optDouble("resume", 0);
        long serverAt = info.optLong("resumeAt", 0);
        long pos = (long) (serverPos * 1000);
        String saved = local.getString(key(), null);
        if (saved != null) {
            String[] p = saved.split("\\|");
            try {
                long lpos = Long.parseLong(p[0]), ldur = Long.parseLong(p[1]), lat = Long.parseLong(p[2]);
                if (lat > serverAt) pos = resumable(lpos, ldur) ? lpos : 0;
            } catch (Exception ignored) { }
        }
        if (fromStart) pos = 0;
        startPos = pos;
        if (pos > 0 && !"auto".equals(global.optString("resumeMode"))) {
            resumeDecided = false;
            showDialog("Resume watching?", item.optString("name"), new String[]{"Resume from " + fmt(pos), "Start from the beginning"}, 0, which -> {
                if (which == 1) startPos = 0;
                resumeDecided = true;
                maybeStart();
            });
        } else {
            resumeDecided = true;
            if (pos > 0) toast("Resuming from " + fmt(pos));
        }
        openPlayer();   // loads in the background while the resume question is up
    }

    private static boolean resumable(long pos, long dur) {
        return pos > 15000 && (dur <= 0 || (dur - pos > 90000 && pos < dur * 0.92));
    }

    private void openPlayer() {
        releasePlayer();
        prepared = false; tracksApplied = false; ioRetries = 0;
        videoDecoder = ""; audioDecoder = ""; audioOutEncoding = C.ENCODING_INVALID; audioPassthrough = false; tunneled = false;
        droppedFrames = 0; underruns = 0;
        spinner.setVisibility(View.VISIBLE);

        // Buffer: up to 3 minutes ahead, capped by memory so a 4K remux can't exhaust the heap.
        long heap = Runtime.getRuntime().maxMemory();
        int targetBytes = (int) Math.max(32L << 20, Math.min(160L << 20, heap * 4 / 10));
        DefaultLoadControl load = new DefaultLoadControl.Builder()
                .setBufferDurationsMs(50000, 180000, 2500, 5000)
                .setTargetBufferBytes(targetBytes)
                .setPrioritizeTimeOverSizeThresholds(false)
                .setBackBuffer(10000, false)
                .build();

        DefaultHttpDataSource.Factory http = new DefaultHttpDataSource.Factory()
                .setUserAgent(Net.userAgent(this))
                .setConnectTimeoutMs(8000)
                .setReadTimeoutMs(20000)
                .setAllowCrossProtocolRedirects(true);
        DefaultMediaSourceFactory sources = new DefaultMediaSourceFactory(http, new DefaultExtractorsFactory().setConstantBitrateSeekingEnabled(true))
                .setLoadErrorHandlingPolicy(new DefaultLoadErrorHandlingPolicy(6));

        selector = new DefaultTrackSelector(this);
        DefaultTrackSelector.Parameters.Builder p = selector.buildUponParameters()
                .setTunnelingEnabled(tunnel)
                .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true);   // subtitles stay off until we've picked them
        String gl = global.optString("audioLang", "");
        if (!gl.isEmpty()) p.setPreferredAudioLanguage(gl);
        selector.setParameters(p);

        meter = new DefaultBandwidthMeter.Builder(this).build();
        DefaultRenderersFactory renderers = new DefaultRenderersFactory(this).setEnableDecoderFallback(true);

        exo = new ExoPlayer.Builder(this, renderers)
                .setTrackSelector(selector)
                .setLoadControl(load)
                .setMediaSourceFactory(sources)
                .setBandwidthMeter(meter)
                .setAudioAttributes(new AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), true)
                .setHandleAudioBecomingNoisy(true)
                .build();
        exo.setVideoChangeFrameRateStrategy(C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_ONLY_IF_SEAMLESS);
        exo.setVideoSurfaceView(surface);
        exo.addListener(listener);
        exo.addAnalyticsListener(analytics);
        exo.setMediaItem(new MediaItem.Builder().setUri(mediaUrl()).build(), Math.max(0, startPos));
        exo.setPlayWhenReady(false);
        exo.prepare();
    }

    private final Player.Listener listener = new Player.Listener() {
        @Override public void onPlaybackStateChanged(int state) {
            if (exo == null) return;
            if (state == Player.STATE_BUFFERING) spinner.setVisibility(View.VISIBLE);
            else if (state == Player.STATE_READY) {
                spinner.setVisibility(View.GONE);
                ioRetries = 0;
                durMs = Math.max(0, exo.getDuration());
                if (!prepared) { prepared = true; maybeStart(); }
            } else if (state == Player.STATE_ENDED) onCompleted();
            updatePlayButton();
        }
        @Override public void onIsPlayingChanged(boolean playing) { updatePlayButton(); }
        @Override public void onPlayWhenReadyChanged(boolean pwr, int reason) { updatePlayButton(); }
        @Override public void onPlayerError(PlaybackException e) { onPlayError(e); }
        @Override public void onVideoSizeChanged(VideoSize v) {
            if (v.width > 0 && v.height > 0) { videoW = v.width; videoH = v.height; par = v.pixelWidthHeightRatio > 0 ? v.pixelWidthHeightRatio : 1f; layoutSurface(); }
        }
        @Override public void onTracksChanged(Tracks t) { readTracks(t); }
        @Override public void onCues(CueGroup g) { renderCues(g.cues); }
        @Override public void onRenderedFirstFrame() { spinner.setVisibility(View.GONE); }
    };

    private final AnalyticsListener analytics = new AnalyticsListener() {
        @Override public void onVideoDecoderInitialized(EventTime t, String name, long at, long took) { videoDecoder = name; Log("video decoder " + name); }
        @Override public void onAudioDecoderInitialized(EventTime t, String name, long at, long took) { audioDecoder = name; Log("audio decoder " + name); }
        @Override public void onAudioDecoderReleased(EventTime t, String name) { audioDecoder = ""; }
        @Override public void onVideoInputFormatChanged(EventTime t, Format f, DecoderReuseEvaluation r) { videoFormat = f; updateBadges(); }
        @Override public void onAudioInputFormatChanged(EventTime t, Format f, DecoderReuseEvaluation r) { audioFormat = f; updateBadges(); }
        @Override public void onAudioTrackInitialized(EventTime t, AudioSink.AudioTrackConfig c) {
            audioOutEncoding = c.encoding;
            audioPassthrough = !Util.isEncodingLinearPcm(c.encoding);
            tunneled = c.tunneling;
            Log("audio out encoding=" + c.encoding + " rate=" + c.sampleRate + " passthrough=" + audioPassthrough + " tunneling=" + c.tunneling);
            updateBadges();
        }
        @Override public void onDroppedVideoFrames(EventTime t, int count, long ms) { droppedFrames += count; }
        @Override public void onAudioUnderrun(EventTime t, int size, long ms, long since) { underruns++; }
        @Override public void onBandwidthEstimate(EventTime t, int loadMs, long bytes, long bitrate) { bandwidth = bitrate; }
    };

    private static void Log(String s) { android.util.Log.i(TAG, s); }

    private void maybeStart() {
        if (!prepared || !resumeDecided || exo == null) return;
        spinner.setVisibility(View.GONE);
        if (Math.abs(exo.getCurrentPosition() - startPos) > 1500) exo.seekTo(startPos);
        lastPos = startPos;
        startPos = 0;
        if (playWhenReady) {
            applySpeed(false);
            exo.play();
            hideOsdSoon();
        } else {
            showOsd(playBtn);
        }
        playWhenReady = true;
        updatePlayButton();
        if (!startedOnce) { startedOnce = true; postProgress(false, true); }
    }

    private void releasePlayer() {
        if (exo != null) {
            try { if (prepared) lastPos = exo.getCurrentPosition(); } catch (Exception ignored) { }
            try { exo.removeListener(listener); exo.release(); } catch (Exception ignored) { }
            exo = null;
        }
        prepared = false;
        if (cueLayer != null) cueLayer.removeAllViews();
    }

    // ------------------------------------------------------------------ picture size
    private void layoutSurface() {
        int W = root.getWidth(), H = root.getHeight();
        if (W == 0 || H == 0) { root.post(this::layoutSurface); return; }
        int w = W, h = H;
        float vw = videoW * par;
        if (videoW > 0 && videoH > 0 && !"stretch".equals(aspect)) {
            float fit = Math.min(W / vw, (float) H / videoH), fill = Math.max(W / vw, (float) H / videoH);
            float s = "fill".equals(aspect) ? fill : "zoom".equals(aspect) ? Math.min(fill, fit * 1.33f) : fit;
            w = Math.round(vw * s); h = Math.round(videoH * s);
        }
        surface.setLayoutParams(new FrameLayout.LayoutParams(w, h, Gravity.CENTER));
        cueLayer.setLayoutParams(new FrameLayout.LayoutParams(Math.min(w, W), Math.min(h, H), Gravity.CENTER));
    }

    // ------------------------------------------------------------------ playback control
    /** True while the video is meant to be playing (including a moment of buffering). */
    private boolean isPlaying() {
        return exo != null && prepared && exo.getPlayWhenReady() && exo.getPlaybackState() != Player.STATE_ENDED && exo.getPlaybackState() != Player.STATE_IDLE;
    }
    private long position() {
        if (pendingSeek >= 0) return pendingSeek;
        try { if (exo != null && prepared) lastPos = exo.getCurrentPosition(); } catch (Exception ignored) { }
        return lastPos;
    }

    private void togglePlay() {
        if (exo == null || !prepared) return;
        if (completed) { completed = false; seekExact(0); }
        if (isPlaying()) { exo.pause(); savePosition(false); showOsd(null); }
        else { exo.play(); hideOsdSoon(); }
        updatePlayButton();
    }

    private void updatePlayButton() {
        boolean playing = isPlaying();
        playBtn.setText(playing ? "Pause" : "Play");
        pausedPill.setVisibility(playing || exo == null || !prepared || completed ? View.GONE : View.VISIBLE);
        if (playing) getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        else getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    }

    private void seekExact(long ms) {
        if (exo == null || !prepared) return;
        ms = Math.max(0, Math.min(ms, durMs > 0 ? durMs - 500 : ms));
        exo.seekTo(ms);
        lastPos = ms;
    }

    /** Left/right: 10 s per press, speeding up the longer the button is held. Seeks once you let go. */
    private void seekBy(int dir, int repeat) {
        if (exo == null || !prepared || durMs <= 0) return;
        long step = repeat < 3 ? 10000 : repeat < 10 ? 30000 : repeat < 25 ? 60000 : 180000;
        long base = pendingSeek >= 0 ? pendingSeek : position();
        pendingSeek = Math.max(0, Math.min(durMs - 1000, base + dir * step));
        showOsd(bar);
        updateOsd();
        ui.removeCallbacks(commitSeek);
        ui.postDelayed(commitSeek, 700);
    }

    private final Runnable commitSeek = () -> {
        if (pendingSeek < 0) return;
        long t = pendingSeek;
        pendingSeek = -1;
        completed = false;
        seekExact(t);
        savePosition(false);
        if (isPlaying()) hideOsdSoon();
    };

    private void applySpeed(boolean tell) {
        if (exo == null) return;
        exo.setPlaybackSpeed(speed);
        if (tell && speed != 1f && (audioPassthrough || tunneled))
            toast("Dolby sound sent straight to the TV plays at normal speed only");
    }

    private void onCompleted() {
        if (completed) return;
        completed = true;
        lastPos = durMs;
        savePosition(true);
        updatePlayButton();
        if (sleepEndOfVideo) { sleepNow(); return; }
        boolean hasNext = playlistIndex >= 0 && playlistIndex < playlist.length() - 1;
        if (hasNext && global.optBoolean("autoNext", true)) upNext();
        else finish();
    }

    private void upNext() {
        final JSONObject next = playlist.optJSONObject(playlistIndex + 1);
        final int[] left = {10};
        showDialog("Up next", next.optString("name") + "\nStarting in " + left[0] + " seconds", new String[]{"Play now", "Cancel"}, 0, which -> {
            if (which == 0) playAt(playlistIndex + 1); else finish();
        });
        dialogTick = new Runnable() {
            @Override public void run() {
                if (dialogWrap.getVisibility() != View.VISIBLE || dialogTick != this) return;
                left[0]--;
                if (left[0] <= 0) { hideDialog(); playAt(playlistIndex + 1); return; }
                ((TextView) dialog.getChildAt(1)).setText(next.optString("name") + "\nStarting in " + left[0] + " second" + (left[0] == 1 ? "" : "s"));
                ui.postDelayed(this, 1000);
            }
        };
        ui.postDelayed(dialogTick, 1000);
    }

    private void playAt(int i) {
        if (i < 0 || i >= playlist.length()) return;
        if (!completed && exo != null) savePosition(true);
        JSONObject n = playlist.optJSONObject(i);
        load(n.optString("lib"), n.optString("path"), false);
    }

    private void onPlayError(PlaybackException e) {
        android.util.Log.w(TAG, "playback error " + e.getErrorCodeName(), e);
        int code = e.errorCode;
        boolean io = code >= 2000 && code < 3000;
        // Wi-Fi hiccup or the PC busy for a moment: pick up where it was, quietly, a few times.
        if (io && ioRetries < 4 && exo != null && item != null) {
            ioRetries++;
            toast("Connection hiccup, reconnecting…");
            ui.postDelayed(() -> { if (exo != null) exo.prepare(); }, 1500L * ioRetries);
            return;
        }
        if (prepared) savePosition(false);
        releasePlayer();
        spinner.setVisibility(View.GONE);
        String why = " (" + e.getErrorCodeName().replace("ERROR_CODE_", "").toLowerCase(Locale.US).replace('_', ' ') + ")";
        if (io) showError("Lost the connection to your PC", "The video stopped coming through" + why + ". Check that the PC is on and VladStream Deck is running, then try again: you'll continue where you were.", false);
        else if (code >= 3000 && code < 4000) showError("This file can't be read", "It looks damaged or incomplete, maybe still downloading" + why + ". You can try it in another player app.", true);
        else if (code >= 4000 && code < 5000) showError("The TV can't decode this video", "Its picture format isn't supported by this TV's hardware" + why + ". You can open it in another player app instead.", true);
        else if (code >= 5000 && code < 6000) showError("The TV can't play this sound", "Try another audio track from the Audio menu" + why + ".", true);
        else showError("This video won't play", "Something went wrong" + why + ".", true);
    }

    private void showError(String head, String msg, boolean offerOther) {
        spinner.setVisibility(View.GONE);
        List<String> opts = new ArrayList<>();
        final List<Runnable> acts = new ArrayList<>();
        if (offerOther) { opts.add("Open in another player"); acts.add(this::openExternally); }
        else { opts.add("Try again"); acts.add(() -> load(lib, path, fromStart)); }
        if (playlistIndex >= 0 && playlistIndex < playlist.length() - 1) { opts.add("Next video"); acts.add(() -> playAt(playlistIndex + 1)); }
        opts.add("Back"); acts.add(this::finish);
        showDialog(head, msg, opts.toArray(new String[0]), 0, which -> acts.get(which).run());
    }

    private void openExternally() {
        if (item == null) { finish(); return; }
        Intent i = new Intent(Intent.ACTION_VIEW).setDataAndType(Uri.parse(mediaUrl()), "video/*");
        i.putExtra("title", item.optString("name", baseName(path)));
        if (lastPos > 0) i.putExtra("position", (int) lastPos);
        try { startActivity(Intent.createChooser(i, "Open with")); }
        catch (ActivityNotFoundException e) { toast("No other video player is installed on this TV"); finish(); }
    }

    // ------------------------------------------------------------------ resume / progress
    private String key() { return lib + "|" + path; }

    private void savePosition(boolean stopped) {
        if (item == null) return;
        long pos = completed ? durMs : position();
        if (pos <= 0 && durMs <= 0) return;
        long now = System.currentTimeMillis();
        local.edit().putString(key(), pos + "|" + durMs + "|" + now).apply();
        lastLocalSave = now;
        postProgress(stopped, false);
    }

    private void postProgress(boolean stopped, boolean started) {
        try {
            long pos = completed ? durMs : position();
            JSONObject o = new JSONObject().put("lib", lib).put("path", path).put("pos", pos / 1000.0).put("dur", durMs / 1000.0)
                    .put("at", System.currentTimeMillis()).put("stopped", stopped).put("started", started);
            Net.postAsync(this, server + "/api/progress", o.toString());
            lastServerSave = System.currentTimeMillis();
        } catch (Exception ignored) { }
    }

    private void savePrefs(JSONObject itemPatch, JSONObject globalPatch) {
        try {
            JSONObject o = new JSONObject().put("lib", lib).put("path", path);
            if (itemPatch != null) { o.put("item", itemPatch); for (java.util.Iterator<String> k = itemPatch.keys(); k.hasNext(); ) { String n = k.next(); itemPrefs.put(n, itemPatch.get(n)); } }
            if (globalPatch != null) { o.put("global", globalPatch); for (java.util.Iterator<String> k = globalPatch.keys(); k.hasNext(); ) { String n = k.next(); global.put(n, globalPatch.get(n)); } }
            Net.postAsync(this, server + "/api/prefs", o.toString());
        } catch (Exception ignored) { }
    }

    // ------------------------------------------------------------------ tracks
    private void readTracks(Tracks t) {
        audioTracks.clear(); textTracks.clear(); audioSel = -1;
        Format video = null;
        for (Tracks.Group g : t.getGroups()) {
            int type = g.getType();
            for (int i = 0; i < g.length; i++) {
                Format f = g.getTrackFormat(i);
                if (type == C.TRACK_TYPE_VIDEO) { if (video == null || g.isTrackSelected(i)) video = f; }
                else if (type == C.TRACK_TYPE_AUDIO) {
                    if (g.isTrackSelected(i)) audioSel = audioTracks.size();
                    audioTracks.add(new TrackRef(g.getMediaTrackGroup(), i, f, g.isTrackSupported(i)));
                } else if (type == C.TRACK_TYPE_TEXT) textTracks.add(new TrackRef(g.getMediaTrackGroup(), i, f, g.isTrackSupported(i)));
            }
        }
        if (video != null && videoFormat == null) videoFormat = video;
        if (audioSel >= 0) audioFormat = audioTracks.get(audioSel).f;
        if (!tracksApplied) {
            StringBuilder s = new StringBuilder("tracks: video=" + (video == null ? "none" : video.sampleMimeType + " " + video.codecs + " " + video.width + "x" + video.height + " color=" + video.colorInfo));
            for (TrackRef r : audioTracks) s.append("\n  audio ").append(r.f.sampleMimeType).append(' ').append(r.f.language).append(' ').append(r.f.channelCount).append("ch ").append(r.f.label).append(r.supported ? "" : " UNSUPPORTED");
            for (TrackRef r : textTracks) s.append("\n  text ").append(r.f.sampleMimeType).append(' ').append(r.f.language).append(' ').append(r.f.label).append((r.f.selectionFlags & C.SELECTION_FLAG_FORCED) != 0 ? " forced" : "");
            Log(s.toString());
        }
        updateBadges();
        if (!tracksApplied && (video != null || !audioTracks.isEmpty())) { tracksApplied = true; applyRememberedTracks(); }
    }

    private String trackLang(TrackRef r) { return r == null ? null : r.f.language; }

    private String audioLabel(int n) {
        TrackRef r = audioTracks.get(n);
        String l = Langs.name(r.f.language);
        StringBuilder s = new StringBuilder(l != null ? l : "Track " + (n + 1));
        s.append("  ·  ").append(Langs.codec(r.f.sampleMimeType));
        if (r.f.channelCount > 0) s.append(" ").append(Langs.channels(r.f.channelCount));
        if (r.f.label != null && !r.f.label.trim().isEmpty() && !r.f.label.equalsIgnoreCase(l)) s.append("  ·  ").append(r.f.label.trim());
        if (!r.supported) s.append("  ·  not playable on this TV");
        return s.toString();
    }

    /** Picks audio and subtitles: this video's remembered choice first, then your defaults. */
    private void applyRememberedTracks() {
        // audio
        JSONObject a = itemPrefs.optJSONObject("audio");
        int want = -1;
        if (a != null) {
            int n = a.optInt("n", -1);
            String l = a.optString("lang", "");
            if (n >= 0 && n < audioTracks.size() && audioTracks.get(n).supported && (l.isEmpty() || Langs.same(l, trackLang(audioTracks.get(n))))) want = n;
            else for (int i = 0; i < audioTracks.size() && want < 0; i++) if (audioTracks.get(i).supported && Langs.same(l, trackLang(audioTracks.get(i)))) want = i;
        }
        String gl = global.optString("audioLang", "");
        if (want < 0 && !gl.isEmpty() && audioTracks.size() > 1)
            for (int i = 0; i < audioTracks.size() && want < 0; i++) if (audioTracks.get(i).supported && Langs.same(gl, trackLang(audioTracks.get(i)))) want = i;
        if (want >= 0 && want != audioSel) selectAudio(want, false);

        // subtitles
        String s = itemPrefs.optString("sub", "");
        if (s.startsWith("ext:")) {
            String label = s.substring(4);
            for (int i = 0; i < extSubs.length(); i++) if (label.equals(extSubs.optJSONObject(i).optString("label"))) { selectSub("ext:" + i, false); return; }
            s = "";   // that file is gone: fall back to the language
        } else if (s.startsWith("emb:")) {
            int n = parseInt(s.substring(4));
            if (n >= 0 && n < textTracks.size()) { selectSub(s, false); return; }
            s = "";
        } else if ("off".equals(s)) { selectSub("off", false); return; }

        String lang = itemPrefs.optString("subLang", "");
        if (lang.isEmpty() && global.optBoolean("subsOn", true)) lang = global.optString("subLang", "");
        if (lang.isEmpty()) { selectSub("off", false); return; }
        for (int i = 0; i < extSubs.length(); i++) {
            JSONObject e = extSubs.optJSONObject(i);
            if (Langs.same(lang, e.optString("lang")) && !e.optBoolean("forced")) { selectSub("ext:" + i, false); return; }
        }
        for (int i = 0; i < textTracks.size(); i++) if (Langs.same(lang, trackLang(textTracks.get(i))) && !isForced(textTracks.get(i))) { selectSub("emb:" + i, false); return; }
        for (int i = 0; i < textTracks.size(); i++) if (Langs.same(lang, trackLang(textTracks.get(i)))) { selectSub("emb:" + i, false); return; }
        for (int i = 0; i < extSubs.length(); i++) if (Langs.same(lang, extSubs.optJSONObject(i).optString("lang"))) { selectSub("ext:" + i, false); return; }
        selectSub("off", false);
    }

    private static boolean isForced(TrackRef r) {
        return (r.f.selectionFlags & C.SELECTION_FLAG_FORCED) != 0 || (r.f.label != null && r.f.label.toLowerCase(Locale.US).contains("forced"));
    }

    private void selectAudio(int n, boolean remember) {
        if (exo == null || n < 0 || n >= audioTracks.size()) return;
        TrackRef r = audioTracks.get(n);
        if (!r.supported) { toast("This TV can't play " + Langs.codec(r.f.sampleMimeType) + " sound. Pick another track."); return; }
        exo.setTrackSelectionParameters(exo.getTrackSelectionParameters().buildUpon()
                .setOverrideForType(new TrackSelectionOverride(r.group, r.index)).build());
        audioSel = n;
        if ("off".equals(subSel)) selectSub("off", false);   // the forced track follows the audio language
        if (remember) {
            String l = trackLang(r);
            try {
                savePrefs(new JSONObject().put("audio", new JSONObject().put("n", n).put("lang", l == null ? "" : l)),
                        Langs.two(l) != null ? new JSONObject().put("audioLang", Langs.two(l)) : null);
            } catch (Exception ignored) { }
            toast("Audio: " + audioLabel(n));
        }
    }

    /** With subtitles off, a "forced" track in the audio's language still shows foreign-language lines. */
    private int forcedTrack() {
        String al = audioSel >= 0 && audioSel < audioTracks.size() ? trackLang(audioTracks.get(audioSel)) : null;
        for (int i = 0; i < textTracks.size(); i++) {
            TrackRef r = textTracks.get(i);
            if (isForced(r) && (al == null || Langs.two(al) == null || Langs.same(al, r.f.language))) return i;
        }
        return -1;
    }

    private void selectSub(String sel, boolean remember) {
        extCues = null;
        shownSub = null;
        setSubText(null);
        cueLayer.removeAllViews();
        subSel = sel;
        String lang = "", name = "Off";
        TrackSelectionParameters.Builder b = exo != null ? exo.getTrackSelectionParameters().buildUpon().clearOverridesOfType(C.TRACK_TYPE_TEXT) : null;
        if (sel.startsWith("ext:")) {
            JSONObject e = extSubs.optJSONObject(parseInt(sel.substring(4)));
            if (e == null) { subSel = "off"; sel = "off"; }
            else {
                lang = e.optString("lang", ""); name = e.optString("label");
                loadExternalSubs(server + e.optString("url"));
                if (b != null) b.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true);
            }
        } else if (sel.startsWith("emb:")) {
            int n = parseInt(sel.substring(4));
            if (n < 0 || n >= textTracks.size()) { subSel = "off"; sel = "off"; }
            else {
                TrackRef r = textTracks.get(n);
                if (b != null) b.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false).setOverrideForType(new TrackSelectionOverride(r.group, r.index));
                String l = trackLang(r);
                lang = Langs.two(l) != null ? Langs.two(l) : ""; name = embeddedLabel(n);
            }
        }
        if ("off".equals(sel) && b != null) {
            int f = forcedTrack();
            if (f >= 0) b.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false).setOverrideForType(new TrackSelectionOverride(textTracks.get(f).group, textTracks.get(f).index));
            else b.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true);
        }
        if (b != null) exo.setTrackSelectionParameters(b.build());
        if (remember) {
            try {
                JSONObject ip = new JSONObject().put("sub", sel.startsWith("ext:") ? "ext:" + name : sel).put("subLang", lang);
                JSONObject gp = new JSONObject().put("subsOn", !"off".equals(sel));
                if (!lang.isEmpty()) gp.put("subLang", lang);
                savePrefs(ip, gp);
            } catch (Exception ignored) { }
            toast("Subtitles: " + name);
        }
    }

    private String embeddedLabel(int n) {
        TrackRef r = textTracks.get(n);
        String l = Langs.name(trackLang(r));
        StringBuilder s = new StringBuilder(l != null ? l : "Track " + (n + 1));
        if (r.f.label != null && !r.f.label.trim().isEmpty() && !r.f.label.equalsIgnoreCase(l)) s.append("  ·  ").append(r.f.label.trim());
        else if (isForced(r)) s.append("  ·  forced");
        String m = r.f.sampleMimeType == null ? "" : r.f.sampleMimeType;
        if (r.f.codecs != null && !r.f.codecs.isEmpty() && MimeTypes.APPLICATION_MEDIA3_CUES.equals(m)) m = r.f.codecs;   // parsed during extraction
        if (m.contains("pgs")) s.append("  ·  picture");
        else if (m.contains("ssa") || m.contains("ass")) s.append("  ·  styled");
        s.append("  ·  in the video");
        return s.toString();
    }

    private void loadExternalSubs(final String url) {
        final int token = ++subLoadToken;
        bg.execute(() -> {
            try {
                Subtitles s = Subtitles.parse(Net.get(this, url, 15000));
                ui.post(() -> { if (token == subLoadToken) extCues = s; });
            } catch (Exception e) {
                ui.post(() -> toast("Couldn't load the subtitle file"));
            }
        });
    }

    /** Embedded subtitles from Media3: text cues go to the subtitle line, picture (PGS) cues are placed over the video. */
    private void renderCues(List<Cue> cues) {
        if (subSel.startsWith("ext:")) return;
        SpannableStringBuilder text = new SpannableStringBuilder();
        boolean top = false;
        cueLayer.removeAllViews();
        int W = cueLayer.getWidth(), H = cueLayer.getHeight();
        for (Cue c : cues) {
            if (c.bitmap != null) {
                if (W == 0 || H == 0) continue;
                float w = c.size != Cue.DIMEN_UNSET ? c.size * W : c.bitmap.getWidth();
                float h = c.bitmapHeight != Cue.DIMEN_UNSET ? c.bitmapHeight * H : w * c.bitmap.getHeight() / Math.max(1, c.bitmap.getWidth());
                float x = c.position != Cue.DIMEN_UNSET ? c.position * W : (W - w) / 2;
                if (c.positionAnchor == Cue.ANCHOR_TYPE_MIDDLE) x -= w / 2; else if (c.positionAnchor == Cue.ANCHOR_TYPE_END) x -= w;
                float y = c.line != Cue.DIMEN_UNSET && c.lineType == Cue.LINE_TYPE_FRACTION ? c.line * H : H * 0.92f - h;
                if (c.lineAnchor == Cue.ANCHOR_TYPE_MIDDLE) y -= h / 2; else if (c.lineAnchor == Cue.ANCHOR_TYPE_END) y -= h;
                ImageView iv = new ImageView(this);
                iv.setImageBitmap(c.bitmap);
                iv.setScaleType(ImageView.ScaleType.FIT_XY);
                FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(Math.round(w), Math.round(h), Gravity.TOP | Gravity.START);
                lp.leftMargin = Math.round(x); lp.topMargin = Math.round(y);
                cueLayer.addView(iv, lp);
            } else if (c.text != null && c.text.length() > 0) {
                if (text.length() > 0) text.append('\n');
                text.append(stripSizes(c.text));
                if (c.lineType == Cue.LINE_TYPE_FRACTION && c.line != Cue.DIMEN_UNSET && c.line < 0.3f) top = true;
            }
        }
        setSubTop(top);
        shownSub = null;
        setSubText(text.length() > 0 ? text : null);
    }

    private static CharSequence stripSizes(CharSequence cs) {
        if (!(cs instanceof Spanned)) return cs;
        SpannableStringBuilder b = new SpannableStringBuilder(cs);
        for (Object s : b.getSpans(0, b.length(), Object.class))
            if (s instanceof AbsoluteSizeSpan || s instanceof RelativeSizeSpan) b.removeSpan(s);
        return b;
    }

    private String shownSub;
    /** Subtitle files: HTML from the parser, only redrawn when it changes. */
    private void showSubtitle(String html) {
        if (TextUtils.equals(html, shownSub)) return;
        shownSub = html;
        setSubTop(false);
        setSubText(html == null ? null : Html.fromHtml(html, Html.FROM_HTML_MODE_LEGACY));
    }

    private void setSubText(CharSequence cs) {
        if (cs == null || cs.length() == 0) { subtitleView.setVisibility(View.GONE); return; }
        subtitleView.setText(cs);
        subtitleView.setVisibility(View.VISIBLE);
    }

    private void setSubTop(boolean top) {
        if (top == subTop) return;
        subTop = top;
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) subtitleView.getLayoutParams();
        lp.gravity = (top ? Gravity.TOP : Gravity.BOTTOM) | Gravity.CENTER_HORIZONTAL;
        lp.topMargin = top ? (int) (screenH * 0.07f) : 0;
        lp.bottomMargin = top ? 0 : (int) (screenH * 0.07f);
        subtitleView.setLayoutParams(lp);
    }

    private void styleSubtitles() {
        float f = "s".equals(subSize) ? 0.038f : "l".equals(subSize) ? 0.058f : "xl".equals(subSize) ? 0.07f : 0.047f;
        subtitleView.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, screenH * f);
        if (subBg) {
            GradientDrawable g = new GradientDrawable(); g.setColor(0xA6000000); g.setCornerRadius(screenH * 0.008f);
            subtitleView.setBackground(g);
        } else subtitleView.setBackground(null);
        int ph = (int) (screenH * 0.012f);
        subtitleView.setPadding(ph * 2, ph / 2, ph * 2, ph / 2);
    }

    // ------------------------------------------------------------------ quality: badges, info, live stats
    private static boolean isDolbyVision(Format f) {
        if (f == null) return false;
        if (MimeTypes.VIDEO_DOLBY_VISION.equals(f.sampleMimeType)) return true;
        String c = f.codecs == null ? "" : f.codecs;
        return c.startsWith("dvh") || c.startsWith("dva") || c.startsWith("dav1");
    }

    /** "Dolby Vision (profile 8)", "HDR10", "HLG" or "SDR". */
    private String hdrName(Format f) {
        String hint = item != null ? item.optString("hdr", "") : "";
        if (isDolbyVision(f)) {
            String p = "";
            if (f.codecs != null) { String[] parts = f.codecs.split("\\."); if (parts.length > 1) p = " (profile " + parseInt(parts[1]) + ")"; }
            return "Dolby Vision" + p;
        }
        ColorInfo c = f == null ? null : f.colorInfo;
        if (c != null && c.colorTransfer == C.COLOR_TRANSFER_ST2084) return hint.toUpperCase(Locale.US).contains("HDR10+") ? "HDR10+" : "HDR10";
        if (c != null && c.colorTransfer == C.COLOR_TRANSFER_HLG) return "HLG";
        return hint.isEmpty() ? "SDR" : hint;
    }

    /** Atmos: E-AC-3 JOC, a track named "Atmos", or (Matroska doesn't flag it) the PC's reading of the file. */
    private boolean isAtmos(Format f) {
        if (f == null) return false;
        String m = f.sampleMimeType == null ? "" : f.sampleMimeType;
        if (m.equals(MimeTypes.AUDIO_E_AC3_JOC) || (f.label != null && f.label.toLowerCase(Locale.US).contains("atmos"))) return true;
        JSONObject q = item != null ? item.optJSONObject("q") : null;
        return q != null && q.optBoolean("atmos") && (m.equals(MimeTypes.AUDIO_E_AC3) || m.equals(MimeTypes.AUDIO_TRUEHD));
    }

    private void updateBadges() {
        List<String> b = new ArrayList<>();
        Format v = videoFormat;
        if (v != null && v.width > 0) b.add(Langs.resName(v.width, v.height));
        if (v != null) { String h = hdrName(v); if (!"SDR".equals(h)) b.add(h.replaceAll(" \\(.*\\)", "")); }
        Format a = audioFormat;
        if (a != null) {
            if (isAtmos(a)) b.add("Dolby Atmos");
            else if (a.sampleMimeType != null) b.add(Langs.codec(a.sampleMimeType));
            if (a.channelCount > 2) b.add(Langs.channels(a.channelCount));
        }
        badges.setText(TextUtils.join("   ·   ", b));
        badges.setVisibility(b.isEmpty() ? View.GONE : View.VISIBLE);
    }

    private String videoLine(Format v) {
        if (v == null) return "—";
        String c0 = v.codecs == null ? "" : v.codecs;
        // Dolby Vision rides on a base codec: name that, the HDR part follows below.
        String codec = !isDolbyVision(v) ? Langs.codec(v.sampleMimeType) : c0.startsWith("dav1") ? "AV1" : c0.startsWith("dva") ? "H.264" : "H.265 / HEVC";
        StringBuilder s = new StringBuilder(codec);
        if (v.codecs != null) s.append(" [").append(v.codecs).append(']');
        if (v.width > 0) s.append(" · ").append(v.width).append('×').append(v.height);
        if (v.frameRate > 0) s.append(" · ").append(String.format(Locale.US, "%.3f", v.frameRate).replaceAll("0+$", "").replaceAll("\\.$", "")).append(" fps");
        s.append(" · ").append(hdrName(v));
        ColorInfo c = v.colorInfo;
        if (c != null && c.colorSpace == C.COLOR_SPACE_BT2020) s.append(" · BT.2020");
        if (c != null && c.lumaBitdepth > 0) s.append(" · ").append(c.lumaBitdepth).append("-bit");
        return s.toString();
    }

    private String audioLine() {
        Format a = audioFormat;
        if (a == null) return "—";
        StringBuilder s = new StringBuilder(isAtmos(a) ? "Dolby Digital Plus Atmos" : Langs.codec(a.sampleMimeType));
        if (a.channelCount > 0) s.append(' ').append(Langs.channels(a.channelCount));
        if (a.sampleRate > 0) s.append(" · ").append(a.sampleRate / 1000).append(" kHz");
        if (a.bitrate > 0) s.append(" · ").append(a.bitrate / 1000).append(" kb/s");
        if (audioPassthrough) s.append(" · sent untouched to the TV's audio (bitstream)");
        else if (!audioDecoder.isEmpty()) s.append(" · decoded by ").append(audioDecoder);
        return s.toString();
    }

    private String displayLine() {
        StringBuilder s = new StringBuilder();
        try {
            Display d = getWindowManager().getDefaultDisplay();
            Display.Mode m = d.getMode();
            s.append(m.getPhysicalWidth()).append('×').append(m.getPhysicalHeight()).append(" @ ").append(Math.round(m.getRefreshRate())).append(" Hz");
            Display.HdrCapabilities hc = d.getHdrCapabilities();
            if (hc != null && hc.getSupportedHdrTypes().length > 0) {
                List<String> t = new ArrayList<>();
                for (int x : hc.getSupportedHdrTypes())
                    t.add(x == Display.HdrCapabilities.HDR_TYPE_DOLBY_VISION ? "Dolby Vision" : x == Display.HdrCapabilities.HDR_TYPE_HDR10 ? "HDR10"
                            : x == Display.HdrCapabilities.HDR_TYPE_HLG ? "HLG" : x == 4 ? "HDR10+" : "type " + x);
                s.append(" · ").append(TextUtils.join(", ", t));
                if (hc.getDesiredMaxLuminance() > 0) s.append(" · ").append(Math.round(hc.getDesiredMaxLuminance())).append(" nits");
            }
        } catch (Exception ignored) { }
        return s.toString();
    }

    private long fileBitrate() {
        long size = item != null ? item.optLong("size") : 0;
        return size > 0 && durMs > 0 ? size * 8000 / durMs : 0;
    }

    private String statsText() {
        StringBuilder s = new StringBuilder();
        s.append("VIDEO   ").append(videoLine(videoFormat)).append('\n');
        s.append("DECODER ").append(videoDecoder.isEmpty() ? "—" : videoDecoder).append(tunneled ? " · tunneled" : "").append('\n');
        s.append("AUDIO   ").append(audioLine()).append('\n');
        long fb = fileBitrate();
        s.append("BITRATE ").append(fb > 0 ? String.format(Locale.US, "%.1f Mb/s average", fb / 1e6) : "—");
        if (bandwidth > 0) s.append(String.format(Locale.US, " · network %.0f Mb/s", bandwidth / 1e6));
        s.append('\n');
        if (exo != null) {
            long ahead = exo.getTotalBufferedDuration();
            s.append("BUFFER  ").append(String.format(Locale.US, "%.1f s ahead", ahead / 1000.0));
            if (fb > 0) s.append(String.format(Locale.US, " (~%d MB)", fb * ahead / 8000 / (1 << 20)));
            s.append('\n');
            DecoderCounters dc = exo.getVideoDecoderCounters();
            if (dc != null) {
                dc.ensureUpdated();
                s.append("FRAMES  ").append(dc.renderedOutputBufferCount).append(" shown · ").append(dc.droppedBufferCount).append(" dropped");
                if (underruns > 0) s.append(" · ").append(underruns).append(" audio underruns");
                s.append('\n');
            }
        }
        s.append("SCREEN  ").append(displayLine());
        return s.toString();
    }

    private void setStats(boolean on) {
        statsOn = on;
        local.edit().putBoolean("_stats", on).apply();
        statsView.setVisibility(on ? View.VISIBLE : View.GONE);
        if (on) statsView.setText(statsText());
    }

    // ------------------------------------------------------------------ the 5 Hz tick
    private final Runnable tick = new Runnable() {
        @Override public void run() {
            ui.postDelayed(this, 200);
            if (statsOn && ++statsTick % 5 == 0) statsView.setText(statsText());
            if (exo == null || !prepared) return;
            long pos = position();
            if (extCues != null && subSel.startsWith("ext:")) showSubtitle(extCues.at(pos - subDelayMs));
            if (osd.getVisibility() == View.VISIBLE) updateOsd();
            long now = System.currentTimeMillis();
            if (isPlaying()) {
                if (now - lastLocalSave > 5000) { local.edit().putString(key(), pos + "|" + durMs + "|" + now).apply(); lastLocalSave = now; }
                if (now - lastServerSave > 10000) postProgress(false, false);
            }
            if (sleepAt > 0 && now >= sleepAt) sleepNow();
        }
    };

    private void sleepNow() {
        sleepAt = 0; sleepEndOfVideo = false;
        if (isPlaying()) exo.pause();
        savePosition(true);
        updatePlayButton();   // lets the TV's own screen saver / sleep take over
        showDialog("Sleep timer", "Playback paused. Your place is saved.", new String[]{"Keep watching", "Exit"}, 0, which -> { if (which == 0) togglePlay(); else finish(); });
    }

    // ------------------------------------------------------------------ keys
    @Override
    public boolean dispatchKeyEvent(KeyEvent e) {
        int code = e.getKeyCode();
        boolean down = e.getAction() == KeyEvent.ACTION_DOWN;
        int rep = e.getRepeatCount();

        if (handleMediaKey(code, down, rep)) return true;

        if (code == KeyEvent.KEYCODE_BACK || code == KeyEvent.KEYCODE_ESCAPE) {
            if (down && rep == 0) {
                if (dialogWrap.getVisibility() == View.VISIBLE) { if (!resumeDecided || completed || exo == null) finish(); else hideDialog(); }
                else if (panelWrap.getVisibility() == View.VISIBLE) hidePanel();
                else if (osd.getVisibility() == View.VISIBLE && isPlaying()) hideOsd();
                else { savePosition(true); finish(); }
            }
            return true;
        }
        if (dialogWrap.getVisibility() == View.VISIBLE || panelWrap.getVisibility() == View.VISIBLE) {
            if (panelWrap.getVisibility() == View.VISIBLE) hideOsdSoon();
            return super.dispatchKeyEvent(e);
        }
        if (osd.getVisibility() != View.VISIBLE) {
            if (!down) return true;
            switch (code) {
                case KeyEvent.KEYCODE_DPAD_CENTER: case KeyEvent.KEYCODE_ENTER: case KeyEvent.KEYCODE_NUMPAD_ENTER:
                    if (rep == 0) { togglePlay(); showOsd(playBtn); } return true;
                case KeyEvent.KEYCODE_DPAD_LEFT: seekBy(-1, rep); return true;
                case KeyEvent.KEYCODE_DPAD_RIGHT: seekBy(1, rep); return true;
                case KeyEvent.KEYCODE_DPAD_UP: case KeyEvent.KEYCODE_DPAD_DOWN: case KeyEvent.KEYCODE_MENU:
                    showOsd(code == KeyEvent.KEYCODE_DPAD_UP ? bar : playBtn); return true;
                default: return super.dispatchKeyEvent(e);
            }
        }
        // controls visible
        hideOsdSoon();
        if (bar.hasFocus() && down) {
            if (code == KeyEvent.KEYCODE_DPAD_LEFT) { seekBy(-1, rep); return true; }
            if (code == KeyEvent.KEYCODE_DPAD_RIGHT) { seekBy(1, rep); return true; }
            if (code == KeyEvent.KEYCODE_DPAD_CENTER || code == KeyEvent.KEYCODE_ENTER) { if (rep == 0) { if (pendingSeek >= 0) { ui.removeCallbacks(commitSeek); commitSeek.run(); } else togglePlay(); } return true; }
            if (code == KeyEvent.KEYCODE_DPAD_UP) { hideOsd(); return true; }
        }
        return super.dispatchKeyEvent(e);
    }

    private boolean handleMediaKey(int code, boolean down, int rep) {
        switch (code) {
            case KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE: case KeyEvent.KEYCODE_SPACE:
                if (down && rep == 0) { togglePlay(); if (!isPlaying()) showOsd(playBtn); } return true;
            case KeyEvent.KEYCODE_MEDIA_PLAY:
                if (down && rep == 0 && !isPlaying()) togglePlay(); return true;
            case KeyEvent.KEYCODE_MEDIA_PAUSE:
                if (down && rep == 0 && isPlaying()) togglePlay(); return true;
            case KeyEvent.KEYCODE_MEDIA_STOP:
                if (down && rep == 0) { savePosition(true); finish(); } return true;
            case KeyEvent.KEYCODE_MEDIA_FAST_FORWARD:
                if (down) seekBy(1, Math.max(rep, 3)); return true;
            case KeyEvent.KEYCODE_MEDIA_REWIND:
                if (down) seekBy(-1, Math.max(rep, 3)); return true;
            case KeyEvent.KEYCODE_MEDIA_NEXT: case KeyEvent.KEYCODE_CHANNEL_UP:
                if (down && rep == 0 && playlistIndex >= 0 && playlistIndex < playlist.length() - 1) playAt(playlistIndex + 1); return true;
            case KeyEvent.KEYCODE_MEDIA_PREVIOUS: case KeyEvent.KEYCODE_CHANNEL_DOWN:
                if (down && rep == 0) previous(); return true;
            case KeyEvent.KEYCODE_CAPTIONS:
                if (down && rep == 0) cycleSubtitles(); return true;
            case KeyEvent.KEYCODE_MEDIA_AUDIO_TRACK:
                if (down && rep == 0) cycleAudio(); return true;
            case KeyEvent.KEYCODE_INFO: case KeyEvent.KEYCODE_GUIDE:
                if (down && rep == 0) showInfo(); return true;
            default: return false;
        }
    }

    private void previous() {
        if (position() > 8000 || playlistIndex <= 0) { seekExact(0); toast("Back to the start"); }
        else playAt(playlistIndex - 1);
    }

    private void cycleAudio() {
        int n = audioTracks.size();
        for (int k = 1; k < n; k++) {
            int i = (Math.max(0, audioSel) + k) % n;
            if (audioTracks.get(i).supported) { selectAudio(i, true); return; }
        }
        toast(n == 0 ? "No audio tracks" : "This video has only one audio track");
    }

    private void cycleSubtitles() {
        List<String> all = new ArrayList<>();
        all.add("off");
        for (int i = 0; i < extSubs.length(); i++) all.add("ext:" + i);
        for (int i = 0; i < textTracks.size(); i++) all.add("emb:" + i);
        if (all.size() == 1) { toast("This video has no subtitles"); return; }
        selectSub(all.get((all.indexOf(subSel) + 1) % all.size()), true);
    }

    // ------------------------------------------------------------------ menus
    private void showAudioMenu() {
        if (audioTracks.isEmpty()) { toast("No audio tracks to choose from"); return; }
        String[] labels = new String[audioTracks.size()];
        for (int i = 0; i < labels.length; i++) labels[i] = audioLabel(i);
        showPanel("Audio", labels, audioSel, Math.max(0, audioSel), i -> selectAudio(i, true));
    }

    private void showSubtitleMenu(int focus) {
        final List<String> labels = new ArrayList<>(), ids = new ArrayList<>();
        int forced = forcedTrack();
        labels.add(forced >= 0 ? "Off  ·  forced lines only" : "Off"); ids.add("off");
        for (int i = 0; i < extSubs.length(); i++) { labels.add(extSubs.optJSONObject(i).optString("label") + "  ·  file"); ids.add("ext:" + i); }
        for (int i = 0; i < textTracks.size(); i++) { labels.add(embeddedLabel(i)); ids.add("emb:" + i); }
        final int tracks = labels.size();
        labels.add("Size: " + sizeName(subSize) + "  ›");
        labels.add("Background: " + (subBg ? "Shaded box" : "Outline only") + "  ›");
        labels.add("Timing: " + delayName() + "  ›");
        int sel = ids.indexOf(subSel);
        showPanel("Subtitles", labels.toArray(new String[0]), sel, focus >= 0 ? focus : Math.max(0, sel), i -> {
            if (i < tracks) { selectSub(ids.get(i), true); return; }
            try {
                if (i == tracks) {
                    String[] order = {"s", "m", "l", "xl"};
                    int c = 0; for (int k = 0; k < 4; k++) if (order[k].equals(subSize)) c = k;
                    subSize = order[(c + 1) % 4]; styleSubtitles(); savePrefs(null, new JSONObject().put("subSize", subSize));
                    showSubtitleMenu(i);
                } else if (i == tracks + 1) {
                    subBg = !subBg; styleSubtitles(); savePrefs(null, new JSONObject().put("subBg", subBg));
                    showSubtitleMenu(i);
                } else showTimingMenu(1);
            } catch (Exception ignored) { }
        });
    }

    private void showTimingMenu(int focus) {
        if (subSel.startsWith("emb:")) { toast("Timing can only be adjusted for subtitle files"); }
        String[] labels = {"Show earlier  (−0.25 s)", "Show later  (+0.25 s)", "Show earlier  (−2 s)", "Show later  (+2 s)", "Reset to 0"};
        showPanel("Timing: " + delayName(), labels, -1, focus, i -> {
            long[] d = {-250, 250, -2000, 2000, 0};
            subDelayMs = i == 4 ? 0 : subDelayMs + d[i];
            // a positive delay shows text later; stored per video because it belongs to that file
            try { savePrefs(new JSONObject().put("subDelay", subDelayMs), null); } catch (Exception ignored) { }
            shownSub = "\u0000";
            showTimingMenu(i);
        });
    }

    private String delayName() {
        if (subDelayMs == 0) return "in sync";
        return String.format(Locale.US, "%s%.2f s", subDelayMs > 0 ? "+" : "−", Math.abs(subDelayMs) / 1000.0);
    }

    private static String sizeName(String s) { return "s".equals(s) ? "Small" : "l".equals(s) ? "Large" : "xl".equals(s) ? "Extra large" : "Medium"; }

    private void showSpeedMenu() {
        String[] labels = new String[SPEEDS.length];
        int sel = 2;
        for (int i = 0; i < SPEEDS.length; i++) { labels[i] = SPEEDS[i] == 1f ? "Normal" : (trimNum(SPEEDS[i]) + "×"); if (SPEEDS[i] == speed) sel = i; }
        showPanel("Playback speed", labels, sel, sel, i -> {
            speed = SPEEDS[i];
            applySpeed(true);
            toast("Speed: " + (speed == 1f ? "Normal" : trimNum(speed) + "×"));
        });
    }

    private void showPictureMenu(int focus) {
        int sel = 0;
        for (int i = 0; i < ASPECTS.length; i++) if (ASPECTS[i].equals(aspect)) sel = i;
        String[] labels = new String[ASPECTS.length + 1];
        System.arraycopy(ASPECT_NAMES, 0, labels, 0, ASPECTS.length);
        labels[ASPECTS.length] = "Smooth mode (tunneled): " + (tunnel ? "On" : "Off") + "  ›";
        showPanel("Picture", labels, sel, focus >= 0 ? focus : sel, i -> {
            if (i < ASPECTS.length) {
                aspect = ASPECTS[i];
                layoutSurface();
                try { savePrefs(null, new JSONObject().put("aspect", aspect)); } catch (Exception ignored) { }
                return;
            }
            // Tunneled playback: the TV's video hardware syncs picture and sound itself. Smoothest for
            // 4K, but speed changes are not possible while it's on.
            tunnel = !tunnel;
            try { savePrefs(null, new JSONObject().put("tunnel", tunnel)); } catch (Exception ignored) { }
            if (selector != null) selector.setParameters(selector.buildUponParameters().setTunnelingEnabled(tunnel));
            if (tunnel && speed != 1f) { speed = 1f; applySpeed(false); }
            toast(tunnel ? "Smooth mode on" : "Smooth mode off");
            showPictureMenu(ASPECTS.length);
        });
    }

    private void showSleepMenu() {
        String[] labels = new String[SLEEP_MIN.length];
        int sel = 0;
        for (int i = 0; i < SLEEP_MIN.length; i++)
            labels[i] = SLEEP_MIN[i] == 0 ? "Off" : SLEEP_MIN[i] < 0 ? "At the end of this video" : SLEEP_MIN[i] + " minutes";
        if (sleepEndOfVideo) sel = SLEEP_MIN.length - 1;
        String head = "Sleep timer";
        if (sleepAt > 0) head += "  ·  " + fmt(sleepAt - System.currentTimeMillis()) + " left";
        showPanel(head, labels, sleepAt > 0 ? -1 : sel, sel, i -> {
            sleepEndOfVideo = SLEEP_MIN[i] < 0;
            sleepAt = SLEEP_MIN[i] > 0 ? System.currentTimeMillis() + SLEEP_MIN[i] * 60000L : 0;
            toast(SLEEP_MIN[i] == 0 ? "Sleep timer off" : "Sleep timer: " + labels[i].toLowerCase(Locale.US));
        });
    }

    private void showInfo() {
        List<String> l = new ArrayList<>();
        l.add(statsOn ? "Hide live stats" : "Show live stats on screen");
        if (item != null) {
            l.add(item.optString("name"));
            l.add("File: " + item.optString("file", baseName(path)) + (item.optLong("size") > 0 ? "  ·  " + Langs.bytes(item.optLong("size")) : ""));
        }
        if (durMs > 0) l.add("Length: " + fmt(durMs) + "   ·   Ends at " + DateFormat.getTimeInstance(DateFormat.SHORT).format(new Date(System.currentTimeMillis() + Math.max(0, durMs - position()))));
        l.add("Video: " + videoLine(videoFormat));
        if (!videoDecoder.isEmpty()) l.add("Decoder: " + videoDecoder + (tunneled ? "  ·  tunneled" : ""));
        for (int i = 0; i < audioTracks.size(); i++) l.add((i == audioSel ? "Audio ● " : "Audio   ") + audioLabel(i));
        l.add("Sound out: " + audioLine());
        l.add("Subtitles: " + extSubs.length() + " file" + (extSubs.length() == 1 ? "" : "s") + ", " + textTracks.size() + " in the video");
        long fb = fileBitrate();
        l.add("Speed " + trimNum(speed) + "×" + (fb > 0 ? String.format(Locale.US, "   ·   %.1f Mb/s average", fb / 1e6) : "") + (exo != null ? String.format(Locale.US, "   ·   %.0f s buffered", exo.getTotalBufferedDuration() / 1000.0) : ""));
        l.add("Screen: " + displayLine());
        l.add("From " + server.replaceFirst("^https?://", ""));
        showPanel("Info", l.toArray(new String[0]), -1, 0, i -> { if (i == 0) setStats(!statsOn); });
    }

    // ------------------------------------------------------------------ OSD
    private final Runnable hideOsdTask = this::hideOsd;

    private void showOsd(View focus) {
        boolean wasHidden = osd.getVisibility() != View.VISIBLE;
        osd.setVisibility(View.VISIBLE);
        if (!subTop) subtitleView.setTranslationY(-screenH * 0.2f);
        statsView.setTranslationY(screenH * 0.2f);    // below the title bar
        updateOsd();
        if (focus != null && (wasHidden || !osd.hasFocus())) focus.requestFocus();
        else if (wasHidden) playBtn.requestFocus();
        hideOsdSoon();
    }

    private void hideOsdSoon() {
        ui.removeCallbacks(hideOsdTask);
        if (isPlaying() && panelWrap.getVisibility() != View.VISIBLE) ui.postDelayed(hideOsdTask, 5000);
    }

    private void hideOsd() {
        ui.removeCallbacks(hideOsdTask);
        if (pendingSeek >= 0 || panelWrap.getVisibility() == View.VISIBLE) return;
        osd.setVisibility(View.GONE);
        subtitleView.setTranslationY(0);
        statsView.setTranslationY(0);
        root.requestFocus();
    }

    private void updateOsd() {
        long pos = position();
        clock.setText(DateFormat.getTimeInstance(DateFormat.SHORT).format(new Date()));
        timeLeft.setText(fmt(pos));
        if (durMs > 0) {
            long ends = System.currentTimeMillis() + (long) ((durMs - pos) / Math.max(0.25f, speed));
            timeRight.setText("−" + fmt(durMs - pos) + "   ·   ends " + DateFormat.getTimeInstance(DateFormat.SHORT).format(new Date(ends)));
        } else timeRight.setText("");
        int buffered = exo != null ? exo.getBufferedPercentage() : 0;
        bar.set(durMs > 0 ? (float) pos / durMs : 0, buffered / 100f, pendingSeek >= 0);
    }

    // ------------------------------------------------------------------ panel (side menu) and dialog
    private View panelOpener;   // the control button that opened the menu, focused again when it closes

    private void showPanel(String head, String[] labels, int selected, int focus, IntConsumer onPick) {
        View cur = getCurrentFocus();
        if (cur != null && cur.getParent() == buttons) panelOpener = cur;
        panel.removeAllViews();
        TextView h = text(head, 0.036f, TEXT, true);
        h.setPadding(0, 0, 0, (int) (screenH * 0.02f));
        panel.addView(h);
        ScrollView sv = new ScrollView(this);
        sv.setFillViewport(false);
        LinearLayout list = new LinearLayout(this);
        list.setOrientation(LinearLayout.VERTICAL);
        sv.addView(list);
        panel.addView(sv, new LinearLayout.LayoutParams(-1, 0, 1f));
        TextView toFocus = null;
        for (int i = 0; i < labels.length; i++) {
            final int idx = i;
            TextView row = button((i == selected ? "✓  " : "     ") + labels[i], true);
            row.setGravity(Gravity.CENTER_VERTICAL | Gravity.START);
            row.setSingleLine(false);
            row.setOnClickListener(v -> { hidePanel(); onPick.accept(idx); });
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
            lp.bottomMargin = (int) (screenH * 0.008f);
            list.addView(row, lp);
            if (i == focus || toFocus == null) toFocus = row;
        }
        panelWrap.setVisibility(View.VISIBLE);
        ui.removeCallbacks(hideOsdTask);
        final TextView f = toFocus;
        if (f != null) f.post(f::requestFocus);
    }

    private void hidePanel() {
        if (panelWrap.getVisibility() != View.VISIBLE) return;
        panelWrap.setVisibility(View.GONE);
        if (osd.getVisibility() == View.VISIBLE) {
            View back = panelOpener != null && panelOpener.getVisibility() == View.VISIBLE ? panelOpener : playBtn;
            back.requestFocus();
            hideOsdSoon();
        }
    }

    private void showDialog(String head, String msg, String[] opts, int def, IntConsumer onPick) {
        dialogTick = null;
        dialog.removeAllViews();
        dialog.addView(text(head, 0.045f, TEXT, true));
        TextView m = text(msg, 0.03f, MUTED, false);
        m.setPadding(0, (int) (screenH * 0.015f), 0, (int) (screenH * 0.03f));
        dialog.addView(m);
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER);
        TextView first = null;
        for (int i = 0; i < opts.length; i++) {
            final int idx = i;
            TextView b = button(opts[i], false);
            b.setOnClickListener(v -> { hideDialog(); onPick.accept(idx); });
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
            lp.leftMargin = lp.rightMargin = (int) (screenH * 0.01f);
            row.addView(b, lp);
            if (i == def) first = b;
        }
        dialog.addView(row);
        dialogWrap.setVisibility(View.VISIBLE);
        hidePanel();
        final TextView f = first;
        if (f != null) f.post(f::requestFocus);
    }

    private void hideDialog() {
        dialogTick = null;
        dialogWrap.setVisibility(View.GONE);
        if (osd.getVisibility() == View.VISIBLE) playBtn.requestFocus(); else root.requestFocus();
    }

    private final Runnable hideToast = () -> toastView.animate().alpha(0f).setDuration(300);
    private void toast(String s) {
        toastView.setText(s);
        toastView.animate().cancel();
        toastView.setAlpha(1f);
        ui.removeCallbacks(hideToast);
        ui.postDelayed(hideToast, 2500);
    }

    // ------------------------------------------------------------------ UI construction
    private void buildUi() {
        root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);
        root.setFocusable(true);
        root.setFocusableInTouchMode(true);

        // A SurfaceView (not a TextureView): the decoded picture goes straight to the TV's video
        // plane at full 4K with its HDR / Dolby Vision metadata, independent of the 1080p UI.
        surface = new SurfaceView(this);
        root.addView(surface, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));

        cueLayer = new FrameLayout(this);
        root.addView(cueLayer, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));

        subtitleView = new TextView(this);
        subtitleView.setTextColor(Color.WHITE);
        subtitleView.setGravity(Gravity.CENTER);
        subtitleView.setShadowLayer(screenH * 0.006f, 0, screenH * 0.0015f, Color.BLACK);
        subtitleView.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        subtitleView.setMaxWidth((int) (getResources().getDisplayMetrics().widthPixels * 0.84f));
        subtitleView.setVisibility(View.GONE);
        FrameLayout.LayoutParams slp = new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        slp.bottomMargin = (int) (screenH * 0.07f);
        root.addView(subtitleView, slp);

        spinner = new ProgressBar(this);
        spinner.setIndeterminateTintList(ColorStateList.valueOf(ACCENT));
        int sp = (int) (screenH * 0.08f);
        root.addView(spinner, new FrameLayout.LayoutParams(sp, sp, Gravity.CENTER));

        // --- live stats overlay
        statsView = text("", 0.019f, 0xFFE8E6F0, false);
        statsView.setTypeface(Typeface.MONOSPACE);
        GradientDrawable sg = new GradientDrawable(); sg.setColor(0xB3000000); sg.setCornerRadius(screenH * 0.01f);
        statsView.setBackground(sg);
        int spd = (int) (screenH * 0.015f);
        statsView.setPadding(spd, spd, spd, spd);
        statsView.setVisibility(statsOn ? View.VISIBLE : View.GONE);
        FrameLayout.LayoutParams stl = new FrameLayout.LayoutParams((int) (getResources().getDisplayMetrics().widthPixels * 0.62f), -2, Gravity.TOP | Gravity.START);
        stl.leftMargin = stl.topMargin = (int) (screenH * 0.04f);
        root.addView(statsView, stl);

        // --- on-screen controls
        osd = new FrameLayout(this);
        osd.setVisibility(View.GONE);
        int pad = (int) (screenH * 0.05f);

        LinearLayout top = new LinearLayout(this);
        top.setOrientation(LinearLayout.HORIZONTAL);
        top.setPadding(pad * 2, pad, pad * 2, pad * 2);
        top.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[]{0xD9000000, 0x00000000}));
        LinearLayout titles = new LinearLayout(this);
        titles.setOrientation(LinearLayout.VERTICAL);
        LinearLayout titleRow = new LinearLayout(this);
        titleRow.setGravity(Gravity.CENTER_VERTICAL);
        title = text("", 0.05f, TEXT, true);
        title.setSingleLine(true);
        title.setEllipsize(TextUtils.TruncateAt.END);
        titleRow.addView(title, new LinearLayout.LayoutParams(-2, -2, 0f));
        pausedPill = text("PAUSED", 0.022f, Color.BLACK, true);
        GradientDrawable pill = new GradientDrawable(); pill.setColor(ACCENT); pill.setCornerRadius(screenH);
        pausedPill.setBackground(pill);
        pausedPill.setPadding((int) (screenH * 0.012f), (int) (screenH * 0.004f), (int) (screenH * 0.012f), (int) (screenH * 0.004f));
        LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(-2, -2);
        plp.leftMargin = (int) (screenH * 0.02f);
        titleRow.addView(pausedPill, plp);
        titles.addView(titleRow);
        subtitle = text("", 0.028f, MUTED, false);
        titles.addView(subtitle);
        badges = text("", 0.024f, ACCENT, true);
        badges.setLetterSpacing(0.04f);
        badges.setPadding(0, (int) (screenH * 0.008f), 0, 0);
        titles.addView(badges);
        top.addView(titles, new LinearLayout.LayoutParams(0, -2, 1f));
        clock = text("", 0.04f, TEXT, false);
        top.addView(clock);
        osd.addView(top, new FrameLayout.LayoutParams(-1, -2, Gravity.TOP));

        LinearLayout bottom = new LinearLayout(this);
        bottom.setOrientation(LinearLayout.VERTICAL);
        bottom.setPadding(pad * 2, pad * 2, pad * 2, pad);
        bottom.setBackground(new GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP, new int[]{0xE6000000, 0x00000000}));
        bar = new SeekBarView(this);
        bar.setFocusable(true);
        bottom.addView(bar, new LinearLayout.LayoutParams(-1, (int) (screenH * 0.04f)));
        LinearLayout times = new LinearLayout(this);
        timeLeft = text("0:00", 0.028f, TEXT, true);
        timeRight = text("", 0.028f, MUTED, false);
        timeRight.setGravity(Gravity.END);
        times.addView(timeLeft, new LinearLayout.LayoutParams(0, -2, 1f));
        times.addView(timeRight, new LinearLayout.LayoutParams(0, -2, 1f));
        bottom.addView(times);

        buttons = new LinearLayout(this);
        buttons.setOrientation(LinearLayout.HORIZONTAL);
        buttons.setGravity(Gravity.CENTER);
        buttons.setPadding(0, (int) (screenH * 0.025f), 0, 0);
        prevBtn = addButton("Previous", this::previous);
        addButton("−10s", () -> { seekBy(-1, 0); ui.removeCallbacks(commitSeek); commitSeek.run(); });
        playBtn = addButton("Pause", this::togglePlay);
        addButton("+10s", () -> { seekBy(1, 0); ui.removeCallbacks(commitSeek); commitSeek.run(); });
        nextBtn = addButton("Next", () -> playAt(playlistIndex + 1));
        addButton("Audio", this::showAudioMenu);
        addButton("Subtitles", () -> showSubtitleMenu(-1));
        addButton("Speed", this::showSpeedMenu);
        addButton("Picture", () -> showPictureMenu(-1));
        addButton("Sleep", this::showSleepMenu);
        addButton("Info", this::showInfo);
        bottom.addView(buttons);
        osd.addView(bottom, new FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM));
        root.addView(osd, new FrameLayout.LayoutParams(-1, -1));

        // --- side panel
        panelWrap = new FrameLayout(this);
        panelWrap.setVisibility(View.GONE);
        panel = new LinearLayout(this);
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setPadding(pad, pad, pad, pad);
        GradientDrawable pg = new GradientDrawable(); pg.setColor(PANEL); pg.setCornerRadius(screenH * 0.02f);
        panel.setBackground(pg);
        FrameLayout.LayoutParams pl = new FrameLayout.LayoutParams((int) (getResources().getDisplayMetrics().widthPixels * 0.4f), -1, Gravity.END);
        pl.setMargins(pad, pad, pad, pad);
        panelWrap.addView(panel, pl);
        root.addView(panelWrap, new FrameLayout.LayoutParams(-1, -1));

        // --- centre dialog
        dialogWrap = new FrameLayout(this);
        dialogWrap.setVisibility(View.GONE);
        dialogWrap.setBackgroundColor(0x99000000);
        dialog = new LinearLayout(this);
        dialog.setOrientation(LinearLayout.VERTICAL);
        dialog.setGravity(Gravity.CENTER_HORIZONTAL);
        dialog.setPadding(pad * 2, pad * 3 / 2, pad * 2, pad * 3 / 2);
        GradientDrawable dg = new GradientDrawable(); dg.setColor(PANEL); dg.setCornerRadius(screenH * 0.025f); dg.setStroke(2, 0x33FFFFFF);
        dialog.setBackground(dg);
        FrameLayout.LayoutParams dl = new FrameLayout.LayoutParams((int) (getResources().getDisplayMetrics().widthPixels * 0.55f), -2, Gravity.CENTER);
        dialogWrap.addView(dialog, dl);
        root.addView(dialogWrap, new FrameLayout.LayoutParams(-1, -1));

        toastView = text("", 0.03f, TEXT, true);
        GradientDrawable tg = new GradientDrawable(); tg.setColor(0xE6141220); tg.setCornerRadius(screenH);
        toastView.setBackground(tg);
        toastView.setPadding((int) (screenH * 0.03f), (int) (screenH * 0.012f), (int) (screenH * 0.03f), (int) (screenH * 0.012f));
        toastView.setAlpha(0f);
        FrameLayout.LayoutParams tl = new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.CENTER_HORIZONTAL);
        tl.topMargin = (int) (screenH * 0.06f);
        root.addView(toastView, tl);

        setContentView(root);
        root.requestFocus();
    }

    private TextView addButton(String label, Runnable r) {
        TextView b = button(label, false);
        b.setOnClickListener(v -> { r.run(); hideOsdSoon(); });
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
        lp.leftMargin = lp.rightMargin = (int) (screenH * 0.006f);
        buttons.addView(b, lp);
        return b;
    }

    private TextView text(String s, float sizeOfHeight, int color, boolean bold) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextColor(color);
        t.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, screenH * sizeOfHeight);
        if (bold) t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        return t;
    }

    private TextView button(String label, boolean wide) {
        TextView b = text(label, wide ? 0.03f : 0.027f, TEXT, true);
        b.setFocusable(true);
        b.setClickable(true);
        b.setGravity(Gravity.CENTER);
        float r = screenH * 0.012f;
        GradientDrawable on = new GradientDrawable(); on.setColor(Color.WHITE); on.setCornerRadius(r);
        GradientDrawable off = new GradientDrawable(); off.setColor(wide ? 0x00000000 : 0x26FFFFFF); off.setCornerRadius(r);
        StateListDrawable s = new StateListDrawable();
        s.addState(new int[]{android.R.attr.state_focused}, on);
        s.addState(new int[]{}, off);
        b.setBackground(s);
        b.setTextColor(new ColorStateList(new int[][]{{android.R.attr.state_focused}, {}}, new int[]{0xFF111018, TEXT}));
        int ph = (int) (screenH * (wide ? 0.022f : 0.02f)), pv = (int) (screenH * 0.012f);
        b.setPadding(ph, pv, ph, pv);
        return b;
    }

    /** Progress bar: played part in the accent gradient, buffered part lighter, a knob when focused. */
    private final class SeekBarView extends View {
        private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        private float played, buffered;
        private boolean seeking;
        SeekBarView(Context c) { super(c); }
        void set(float played, float buffered, boolean seeking) { this.played = played; this.buffered = buffered; this.seeking = seeking; invalidate(); }
        @Override protected void onDraw(Canvas c) {
            float h = getHeight(), w = getWidth(), th = hasFocus() ? h * 0.32f : h * 0.18f, y = h / 2, r = th / 2;
            p.setShader(null);
            p.setColor(0x40FFFFFF);
            c.drawRoundRect(new RectF(0, y - r, w, y + r), r, r, p);
            p.setColor(0x59FFFFFF);
            c.drawRoundRect(new RectF(0, y - r, w * Math.max(played, buffered), y + r), r, r, p);
            p.setShader(new android.graphics.LinearGradient(0, 0, w, 0, ACCENT, ACCENT2, android.graphics.Shader.TileMode.CLAMP));
            c.drawRoundRect(new RectF(0, y - r, Math.max(th, w * played), y + r), r, r, p);
            p.setShader(null);
            if (hasFocus() || seeking) { p.setColor(Color.WHITE); c.drawCircle(w * played, y, h * 0.42f, p); }
        }
        @Override protected void onFocusChanged(boolean f, int d, android.graphics.Rect r) { super.onFocusChanged(f, d, r); invalidate(); }
    }

    // ------------------------------------------------------------------ helpers
    private String mediaUrl() { return server + item.optString("url"); }
    private static String trimSlash(String s) { return s == null ? "" : s.replaceAll("/+$", ""); }
    private static String baseName(String p) { if (p == null) return ""; int i = p.lastIndexOf('/'); return i >= 0 ? p.substring(i + 1) : p; }
    private static int parseInt(String s) { try { return Integer.parseInt(s); } catch (Exception e) { return -1; } }
    private static String trimNum(float f) { return f == (int) f ? String.valueOf((int) f) : String.valueOf(f); }
    private static String enc(String s) { try { return URLEncoder.encode(s == null ? "" : s, "UTF-8"); } catch (Exception e) { return ""; } }
    static String fmt(long ms) {
        long s = Math.max(0, ms / 1000), h = s / 3600, m = (s % 3600) / 60, sec = s % 60;
        return h > 0 ? String.format(Locale.US, "%d:%02d:%02d", h, m, sec) : String.format(Locale.US, "%d:%02d", m, sec);
    }
}
