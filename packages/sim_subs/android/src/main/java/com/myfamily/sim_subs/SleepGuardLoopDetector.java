package com.myfamily.sim_subs;

/**
 * Shorts SleepGuard: counts how long (and how many loops) the same short video has
 * been on screen. Pure Java, no Android classes.
 *
 * Two triggers, whichever fires first:
 *  1. Progress bar wrapped (end -> start) targetPlays-1 times on the same video.
 *  2. Time fallback: the same video stayed on screen for fallbackMs with no touch.
 *
 * Only Int hashes are kept, in memory only.
 */
final class SleepGuardLoopDetector {
    private static final float END_ZONE = 0.80f;
    private static final float START_ZONE = 0.20f;
    private static final int MISMATCH_LIMIT = 3;

    private final int targetPlays;
    private boolean hasSignature;
    private int signature;
    private int mismatches;
    private int wraps;
    private boolean sawProgress;
    private float lastProgress = -1f;
    private long sameSince;
    private long lastNow;

    SleepGuardLoopDetector(int targetPlays) {
        this.targetPlays = targetPlays;
    }

    int getWraps() {
        return wraps;
    }

    long getSecondsOnSameVideo() {
        return hasSignature ? (lastNow - sameSince) / 1000 : 0;
    }

    /** progress < 0 means "not readable". Returns true when the screen should be locked. */
    boolean onSnapshot(int sig, float progress, long nowMs, long fallbackMs) {
        lastNow = nowMs;
        if (!hasSignature) {
            start(sig, nowMs);
        } else if (sig != signature) {
            // Tolerate a few flapping reads (a caption or "x days ago" text changing).
            if (++mismatches >= MISMATCH_LIMIT) start(sig, nowMs);
        } else {
            mismatches = 0;
        }

        if (progress >= 0f) {
            sawProgress = true;
            if (lastProgress >= END_ZONE && progress <= START_ZONE) wraps++;
            lastProgress = progress;
        }
        if (wraps >= targetPlays - 1) return true;
        return hasSignature && nowMs - sameSince >= fallbackMs;
    }

    boolean sawProgress() {
        return sawProgress;
    }

    /** User tapped / scrolled -> they are awake, start over. */
    void reset() {
        hasSignature = false;
        mismatches = 0;
        wraps = 0;
        lastProgress = -1f;
        sawProgress = false;
        sameSince = 0L;
    }

    private void start(int sig, long nowMs) {
        reset();
        hasSignature = true;
        signature = sig;
        sameSince = nowMs;
    }
}
