package com.myfamily.sim_subs;

import android.accessibilityservice.AccessibilityService;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.accessibility.AccessibilityEvent;
import android.view.accessibility.AccessibilityNodeInfo;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * Shorts SleepGuard: locks the screen when the same YouTube / Instagram / Facebook /
 * Snapchat short video loops 5 times (or stays on screen for the configured seconds)
 * with no touch from the user.
 *
 * Detection runs on a 1-second timer, because a playing video produces almost no
 * accessibility events. Reads only view ids, on-screen text (hashed immediately) and
 * the progress-bar value. Nothing is logged or sent anywhere; numbers-only status goes
 * to private preferences so the app screen can show what the service sees.
 */
public class SleepGuardService extends AccessibilityService {
    static final String PREFS = "sleepguard";
    static final String KEY_PKG = "pkg";
    static final String KEY_SHORT = "short";
    static final String KEY_PROGRESS = "progress";
    static final String KEY_WRAPS = "wraps";
    static final String KEY_SECONDS = "seconds";
    static final String KEY_UPDATED = "updated";
    static final String KEY_FALLBACK_SEC = "fallback_sec";
    static final int DEFAULT_FALLBACK_SEC = 120;

    private static final long POLL_MS = 1000L;
    private static final int MAX_NODES = 400;
    private static final int MAX_DEPTH = 30;

    private static final Set<String> WATCHED = new HashSet<>(Arrays.asList(
            "com.google.android.youtube",
            "com.instagram.android",
            "com.facebook.katana",
            "com.snapchat.android"));

    // Resource-id fragments that appear on short-video screens (ids vary by app version).
    private static final String[] SHORT_ID_HINTS =
            {"reel", "shorts", "clips", "spotlight", "story_viewer"};

    // Texts that change while the same video plays: like/comment counts ("1.2K"),
    // times ("0:15", "2 min") and "x days ago".
    private static final Pattern VOLATILE = Pattern.compile(
            "^[\\d.,:\\s]+([KkMmBb]|sec|secs|min|mins|hr|hrs|days?|ago)?.*$|.*\\bago\\b.*",
            Pattern.CASE_INSENSITIVE | Pattern.DOTALL);

    private final SleepGuardLoopDetector detector = new SleepGuardLoopDetector(5);
    private final Handler handler = new Handler(Looper.getMainLooper());
    private String lastPackage;
    private boolean running;

    private final Runnable tick = new Runnable() {
        @Override
        public void run() {
            if (!running) return;
            try {
                poll();
            } catch (Exception ignored) {
                // never crash the service
            }
            handler.postDelayed(this, POLL_MS);
        }
    };

    @Override
    protected void onServiceConnected() {
        super.onServiceConnected();
        running = true;
        handler.post(tick);
    }

    @Override
    public boolean onUnbind(Intent intent) {
        running = false;
        handler.removeCallbacksAndMessages(null);
        return super.onUnbind(intent);
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent event) {
        if (event == null) return;
        switch (event.getEventType()) {
            case AccessibilityEvent.TYPE_VIEW_CLICKED:
            case AccessibilityEvent.TYPE_VIEW_LONG_CLICKED:
            case AccessibilityEvent.TYPE_VIEW_SCROLLED:
                detector.reset(); // user is awake
                break;
            default:
                break;
        }
    }

    @Override
    public void onInterrupt() {
        detector.reset();
    }

    @SuppressWarnings("deprecation")
    private void poll() {
        AccessibilityNodeInfo root = getRootInActiveWindow();
        if (root == null) {
            detector.reset();
            saveStatus(null, false, false);
            return;
        }
        try {
            CharSequence p = root.getPackageName();
            String pkg = p == null ? null : p.toString();
            if (pkg == null || !pkg.equals(lastPackage)) {
                detector.reset();
                lastPackage = pkg;
            }
            if (pkg == null || !WATCHED.contains(pkg)) {
                saveStatus(pkg, false, false);
                return;
            }

            Scan scan = scan(root);
            if (!scan.isShortScreen || !scan.hasText) {
                detector.reset();
                saveStatus(pkg, scan.isShortScreen, false);
                return;
            }

            long fallbackMs = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                    .getInt(KEY_FALLBACK_SEC, DEFAULT_FALLBACK_SEC) * 1000L;
            boolean lock = detector.onSnapshot(
                    scan.signature, scan.progress, SystemClock.elapsedRealtime(), fallbackMs);
            saveStatus(pkg, true, scan.progress >= 0f);
            if (lock) {
                detector.reset();
                performGlobalAction(GLOBAL_ACTION_LOCK_SCREEN); // API 28+
            }
        } finally {
            if (Build.VERSION.SDK_INT < 33) root.recycle();
        }
    }

    private void saveStatus(String pkg, boolean shortScreen, boolean progressReadable) {
        getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putString(KEY_PKG, pkg == null ? "" : pkg)
                .putBoolean(KEY_SHORT, shortScreen)
                .putBoolean(KEY_PROGRESS, progressReadable)
                .putInt(KEY_WRAPS, detector.getWraps())
                .putLong(KEY_SECONDS, detector.getSecondsOnSameVideo())
                .putLong(KEY_UPDATED, System.currentTimeMillis())
                .apply();
    }

    private static final class Scan {
        int signature;
        boolean hasText;
        float progress = -1f;
        boolean isShortScreen;
        int visited;
        final List<String> texts = new ArrayList<>();
    }

    private Scan scan(AccessibilityNodeInfo root) {
        Scan s = new Scan();
        walk(root, 0, s);
        // Only an Int hash survives; the raw text is dropped when this method returns.
        if (!s.texts.isEmpty()) {
            s.hasText = true;
            StringBuilder sb = new StringBuilder();
            for (String t : s.texts) sb.append(t).append('|');
            s.signature = sb.toString().hashCode();
        }
        return s;
    }

    @SuppressWarnings("deprecation")
    private void walk(AccessibilityNodeInfo node, int depth, Scan s) {
        if (s.visited++ >= MAX_NODES || depth > MAX_DEPTH) return;

        String id = node.getViewIdResourceName();
        if (id != null) {
            String low = id.toLowerCase();
            for (String hint : SHORT_ID_HINTS) {
                if (low.contains(hint)) {
                    s.isShortScreen = true;
                    break;
                }
            }
        }

        AccessibilityNodeInfo.RangeInfo ri = node.getRangeInfo();
        if (ri != null && s.progress < 0f && ri.getMax() > ri.getMin()) {
            float v = (ri.getCurrent() - ri.getMin()) / (ri.getMax() - ri.getMin());
            s.progress = Math.max(0f, Math.min(1f, v));
        }

        CharSequence cs = node.getText() != null ? node.getText() : node.getContentDescription();
        if (cs != null) {
            String t = cs.toString();
            if (t.length() >= 4 && !VOLATILE.matcher(t).matches()) s.texts.add(t);
        }

        for (int i = 0; i < node.getChildCount(); i++) {
            AccessibilityNodeInfo child = node.getChild(i);
            if (child == null) continue;
            walk(child, depth + 1, s);
            if (Build.VERSION.SDK_INT < 33) child.recycle();
        }
    }
}
