package app.vvhisper.keyboard;

import java.io.IOException;
import java.net.*;
import java.util.Locale;

/** Coarse classes only: provider bodies, identifiers and transcripts never leave the session. */
enum DictationFailure {
    OFFLINE, AUTH, QUOTA, TIMEOUT, OTHER;

    /** An HTTP refusal from the voice service. Carries the status, never the body. */
    static final class Refused extends IOException {
        final int status;
        Refused(int status) { super("Voice service refused the request"); this.status = status; }
    }

    /** A rejected key or exhausted quota will fail again; do not spend a retry on it. */
    boolean retryable() { return this != AUTH && this != QUOTA; }

    String message() {
        return switch (this) {
            case OFFLINE -> "No connection. Check your network and try again.";
            case AUTH -> VoiceService.enabled ? "Voice access was rejected. Open vvhisper → Voice Access."
                    : "The speech key was rejected. Check API Keys in vvhisper.";
            case QUOTA -> "The speech service is out of quota. Try again later.";
            case TIMEOUT -> "Recognition timed out. Try again.";
            case OTHER -> "Recognition unavailable. Check your connection or try again later.";
        };
    }

    static DictationFailure status(int code) {
        return switch (code) {
            case 401, 403 -> AUTH;
            case 429 -> QUOTA;
            default -> OTHER;
        };
    }

    /** status is the handshake reply, or 0 when the server never answered. */
    static DictationFailure classify(Throwable error, int status) {
        if (error instanceof Refused refused) return status(refused.status);
        if (status == 401 || status == 403 || status == 429) return status(status);
        if (error instanceof java.io.InterruptedIOException) return TIMEOUT;
        if (error instanceof UnknownHostException || error instanceof ConnectException
                || error instanceof NoRouteToHostException || error instanceof SocketException) return OFFLINE;
        return OTHER;
    }

    /** Seed error frames. The text is inspected for classification and then dropped. */
    static DictationFailure seed(int code, String text, boolean relayed) {
        // The voice service replaces every provider error with one generic frame,
        // so its code says nothing about quota.
        if (relayed) return OTHER;
        if (code == 45000081) return TIMEOUT;
        if (code == 55000031) return QUOTA;
        String lower = text.toLowerCase(Locale.ROOT);
        for (String word : new String[]{"quota", "rate limit", "ratelimit", "too many", "concurrency"})
            if (lower.contains(word)) return QUOTA;
        for (String word : new String[]{"unauthor", "authentic", "access key", "api key", "permission", "forbidden"})
            if (lower.contains(word)) return AUTH;
        return OTHER;
    }
}
