package app.vvhisper.keyboard;

import android.os.*;

import okhttp3.*;

import okio.ByteString;

import org.json.*;

import java.io.*;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import java.util.zip.GZIPInputStream;

/**
 * Streams one hold's PCM to the live session and, outside Fastest, a parallel accurate session.
 * The hold's audio stays in memory so a dropped live session can be reopened once while
 * recording, and the whole utterance can be resent once after release.
 * Results and all decisions run on main; audio arrives on the capture thread.
 */
final class SeedStreams {
    enum Kind { LIVE, REFINED, RETRY }

    static final int MAX_AUDIO = 3_840_000; // 120 s of 16 kHz mono PCM16, the service's own limit.
    static final long REFINEMENT_MS = 1500, RECOGNITION_MS = 5000, CONNECTING_MS = 12000, RETRY_MS = 6000;
    static final long RECONNECT_DELAY_MS = 250;
    private static final int SIGNAL_BYTES = 3200; // 100 ms above approximately -50 dBFS.

    private final class Leg extends WebSocketListener {
        final Kind kind;
        WebSocket socket;
        boolean opened, done, dead;
        String latest = "";
        Leg(Kind kind) { this.kind = kind; }

        @Override public void onOpen(WebSocket ws, Response response) { main.post(() -> opened = true); }
        @Override public void onMessage(WebSocket ws, ByteString message) {
            try { response(this, message.toByteArray()); }
            catch (Exception e) { failed(this, DictationFailure.OTHER, 0); }
        }
        @Override public void onFailure(WebSocket ws, Throwable error, Response r) {
            int status = r == null ? 0 : r.code();
            failed(this, DictationFailure.classify(error, status), status);
        }
        // OkHttp reports onClosed only after both sides close, so a server-side close
        // must be handled here or it would look like silence until the deadline.
        @Override public void onClosing(WebSocket ws, int code, String reason) { failed(this, DictationFailure.OTHER, 0); }
        @Override public void onClosed(WebSocket ws, int code, String reason) { failed(this, DictationFailure.OTHER, 0); }
    }

    private final Dictation.Listener listener;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final WebSocket.Factory client;
    private final String key, context;

    /** Guards the buffer and the set of sockets audio is sent to. */
    private final Object audioLock = new Object();
    private final List<Leg> sending = new ArrayList<>();
    private final List<byte[]> buffer = new ArrayList<>();
    private int bufferedBytes, signalBytes;
    private boolean overflow, ended;

    private volatile boolean closed;
    // Main thread only.
    private Leg live, refined, retry;
    private boolean released, delivered, reconnected, retried, refinementExpired, recognitionExpired;
    private DictationFailure failure;
    /** Length already on screen when the live session was reopened. */
    private int catchUp;

    private final Runnable refinementDeadline = () -> { refinementExpired = true; resolve(); };
    private final Runnable recognitionDeadline = () -> {
        recognitionExpired = true;
        if (retry != null) giveUp(DictationFailure.TIMEOUT); else resolve();
    };
    private final Runnable reconnect = this::reconnectLive;

    SeedStreams(WebSocket.Factory client, String key, Dictation.Listener listener) {
        this(client, key, listener, null, true);
    }
    SeedStreams(WebSocket.Factory client, String key, Dictation.Listener listener, String context, boolean accurate) {
        this.client = client; this.key = key; this.listener = listener; this.context = context;
        live = open(Kind.LIVE, true);
        if (accurate) refined = open(Kind.REFINED, true);
    }

    /** Opens a session and replays everything recorded so far, so its results cover the whole hold. */
    private Leg open(Kind kind, boolean removeFillers) {
        boolean accurate = kind != Kind.LIVE;
        Request.Builder request = new Request.Builder();
        if (VoiceService.enabled) request = DirectVoice.speech(accurate).newBuilder();
        else request.url("wss://openspeech.bytedance.com/api/v3/sauc/" + (accurate ? "bigmodel_nostream" : "bigmodel_async"))
                .header("X-Api-Key", key)
                .header("X-Api-Resource-Id", "volc.bigasr.sauc.duration")
                .header("X-Api-Connect-Id", UUID.randomUUID().toString());
        DiagnosticLog.record(switch (kind) {
            case LIVE -> DiagnosticLog.Event.liveConnecting;
            case REFINED -> DiagnosticLog.Event.refinedConnecting;
            case RETRY -> DiagnosticLog.Event.retryStarted;
        });
        Leg leg = new Leg(kind);
        synchronized (audioLock) {
            leg.socket = client.newWebSocket(request.build(), leg);
            leg.socket.send(frame(0x10, 0x10, hello(removeFillers)));
            for (int i = 0; i < buffer.size(); i++)
                leg.socket.send(frame(ended && i == buffer.size() - 1 ? 0x22 : 0x20, 0, buffer.get(i)));
            sending.add(leg);
        }
        return leg;
    }

    private byte[] hello(boolean removeFillers) {
        try {
            JSONObject request = new JSONObject().put("model_name", "bigmodel").put("enable_ddc", removeFillers)
                    .put("enable_itn", true).put("enable_punc", true).put("show_utterances", true).put("result_type", "full");
            if (context != null) request.put("corpus", new JSONObject().put("context", context));
            return new JSONObject().put("user", new JSONObject().put("uid", "vvhisper"))
                    .put("audio", new JSONObject().put("format", "pcm").put("codec", "raw").put("rate", 16000)
                            .put("bits", 16).put("channel", 1))
                    .put("request", request).toString().getBytes(StandardCharsets.UTF_8);
        } catch (JSONException impossible) { throw new IllegalStateException(impossible); }
    }

    private static ByteString frame(int kind, int serialization, byte[] payload) {
        ByteBuffer bytes = ByteBuffer.allocate(8 + payload.length);
        bytes.put((byte) 0x11).put((byte) kind).put((byte) serialization).put((byte) 0)
                .putInt(payload.length).put(payload);
        return ByteString.of(bytes.array());
    }

    /** Capture thread. A failed socket never stops recording: the buffer covers it. */
    void audio(byte[] pcm, boolean last) {
        synchronized (audioLock) {
            if (closed || ended) return;
            ended = last;
            if (signalBytes < SIGNAL_BYTES && rms(pcm) >= 0.0032) {
                signalBytes += pcm.length;
                if (signalBytes >= SIGNAL_BYTES) DiagnosticLog.record(DiagnosticLog.Event.signalDetected);
            }
            if (!overflow) {
                if (bufferedBytes + pcm.length <= MAX_AUDIO) { buffer.add(pcm); bufferedBytes += pcm.length; }
                else { overflow = true; buffer.clear(); }
            }
            ByteString packet = frame(last ? 0x22 : 0x20, 0, pcm);
            for (Leg leg : sending) leg.socket.send(packet);
        }
        if (last) released();
    }
    private static double rms(byte[] pcm) {
        double sum = 0;
        for (int i = 0; i + 1 < pcm.length; i += 2) {
            double sample = (short) ((pcm[i] & 255) | (pcm[i + 1] << 8)) / 32768.0;
            sum += sample * sample;
        }
        return Math.sqrt(sum / Math.max(1, pcm.length / 2));
    }

    void released() {
        main.post(() -> {
            if (closed || released) return;
            released = true;
            main.removeCallbacks(reconnect);
            main.postDelayed(refinementDeadline, REFINEMENT_MS);
            // A cold start may still be renewing access. Its audio is queued; let it finish.
            boolean connecting = waiting(live) || waiting(refined);
            if (connecting) DiagnosticLog.record(DiagnosticLog.Event.waitingForKeys);
            main.postDelayed(recognitionDeadline, connecting ? CONNECTING_MS : RECOGNITION_MS);
            resolve();
        });
    }
    private static boolean waiting(Leg leg) { return leg != null && !leg.dead && !leg.opened; }
    private static boolean alive(Leg leg) { return leg != null && !leg.dead; }
    private static boolean done(Leg leg) { return leg != null && leg.done; }
    private static String text(Leg leg) { return leg == null ? "" : leg.latest; }

    /** Chooses the recognized text after release. */
    private void resolve() {
        if (closed || delivered || !released || retry != null) return;
        // An empty final ends its own session only. The other may still have text in flight.
        if (done(refined) && !refined.latest.isEmpty()) { deliver(refined.latest, "refined"); return; }
        if (done(refined) || !alive(refined)) {
            if (done(live) && !live.latest.isEmpty()) { deliver(live.latest, "live"); return; }
            if (done(live) || !alive(live) && done(refined)) {
                if (!best().isEmpty()) deliver(best(), "partial");
                else if (failure != null) giveUp(failure);
                // Successful but blank finals bypass the transport failure path.
                else if (heardSignal() && !retried) recover(true);
                else deliver("", "live");
                return;
            }
        }
        boolean allDead = !alive(live) && !alive(refined);
        if (!allDead && !refinementExpired) return;
        if (done(live) && !live.latest.isEmpty()) { deliver(live.latest, "live"); return; }
        if (alive(live) && !live.latest.isEmpty()) { deliver(live.latest, "partial"); return; }
        if (!allDead && !recognitionExpired) return;
        // Resend everything rather than keep text cut off where the connection dropped.
        recover(false);
    }
    private boolean heardSignal() { synchronized (audioLock) { return signalBytes >= SIGNAL_BYTES && !overflow; } }
    private boolean replayable() { synchronized (audioLock) { return !overflow && !buffer.isEmpty(); } }
    private String best() {
        for (Leg leg : new Leg[]{refined, live, retry}) if (!text(leg).isEmpty()) return leg.latest;
        return "";
    }

    private void reconnectLive() {
        if (closed || delivered || released || alive(live) || !replayable()) return;
        String shown = live.latest;
        live = open(Kind.LIVE, true);
        live.latest = shown;
        catchUp = shown.length();
        if (refined == null) failure = null;
    }

    private void recover(boolean emptyFinals) {
        DictationFailure kind = failure == null ? DictationFailure.TIMEOUT : failure;
        if (retried || !kind.retryable() || !replayable()) { giveUp(kind); return; }
        retried = true;
        drop(live); drop(refined);
        main.removeCallbacks(refinementDeadline); main.removeCallbacks(recognitionDeadline);
        main.postDelayed(recognitionDeadline, RETRY_MS);
        retry = open(Kind.RETRY, !emptyFinals);
    }

    private void drop(Leg leg) {
        if (leg == null) return;
        synchronized (audioLock) { sending.remove(leg); }
        leg.dead = true;
        leg.socket.cancel();
    }

    private void giveUp(DictationFailure kind) {
        if (closed || delivered) return;
        String text = best();
        if (!text.isEmpty()) { deliver(text, "partial"); return; }
        delivered = true;
        DictationFailure reason = failure == null || failure == DictationFailure.OTHER ? kind : failure;
        cancel();
        DiagnosticLog.record(DiagnosticLog.Event.failed, reason, null, 0);
        listener.error(reason.message());
    }

    private void deliver(String text, String path) {
        if (delivered || closed) return;
        delivered = true;
        cancel();
        DiagnosticLog.record(text.isEmpty() ? DiagnosticLog.Event.noSpeech : DiagnosticLog.Event.textReady, null, path, 0);
        listener.route(path);
        listener.text(text, true);
    }

    private void failed(Leg leg, DictationFailure kind, int status) {
        main.post(() -> {
            // A session that already answered is allowed to close.
            if (closed || delivered || leg.dead || leg.done) return;
            drop(leg);
            DiagnosticLog.record(switch (leg.kind) {
                case LIVE -> DiagnosticLog.Event.liveFailed;
                case REFINED -> DiagnosticLog.Event.refinedFailed;
                case RETRY -> DiagnosticLog.Event.retryFailed;
            }, kind, null, status);
            // Keep the most specific class; transport noise must not hide a key or quota error.
            if (failure == null || failure == DictationFailure.OTHER) failure = kind;
            if (leg.kind == Kind.RETRY) { giveUp(kind); return; }
            if (released) { resolve(); return; }
            if (!alive(live) && !alive(refined) && !failure.retryable()) { giveUp(failure); return; }
            // Otherwise keep recording. What is missed now is resent after release.
            if (leg.kind == Kind.LIVE && !reconnected && kind.retryable()) {
                reconnected = true;
                main.postDelayed(reconnect, RECONNECT_DELAY_MS);
            }
        });
    }

    /** Microphone failure: nothing more can be recorded in this hold. */
    void fail(String reason) {
        main.post(() -> {
            if (closed || delivered) return;
            DiagnosticLog.record(DiagnosticLog.Event.captureFailed);
            listener.error(reason);
        });
    }

    private void response(Leg leg, byte[] data) throws Exception {
        ByteBuffer in = ByteBuffer.wrap(data);
        int header = in.get() & 255, type = in.get() & 255, codec = in.get() & 255;
        in.position((header & 15) * 4);
        if ((type >> 4) == 15) {
            int code = in.getInt();
            String message = new String(payload(data, in, codec), StandardCharsets.UTF_8);
            failed(leg, DictationFailure.seed(code, message, VoiceService.enabled), 0);
            return;
        }
        if ((type >> 4) != 9) throw new IOException();
        if ((type & 1) != 0) in.getInt();
        byte[] body = payload(data, in, codec);
        Object result = body.length == 0 ? null : new JSONObject(new String(body, StandardCharsets.UTF_8)).opt("result");
        if (result instanceof JSONArray) result = ((JSONArray) result).opt(0);
        String text = result instanceof JSONObject ? ((JSONObject) result).optString("text", "").trim() : "";
        boolean last = (type & 2) != 0;
        main.post(() -> received(leg, text, last));
    }

    private static byte[] payload(byte[] data, ByteBuffer in, int codec) throws IOException {
        int size = in.getInt();
        if (size != in.remaining()) throw new IOException();
        InputStream input = new ByteArrayInputStream(data, in.position(), size);
        if ((codec & 15) == 1) input = new GZIPInputStream(input);
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] chunk = new byte[4096];
        for (int n; (n = input.read(chunk)) != -1; ) {
            if (out.size() + n > 4000000) throw new IOException();
            out.write(chunk, 0, n);
        }
        return out.toByteArray();
    }

    private void received(Leg leg, String text, boolean last) {
        if (closed || delivered || leg.dead) return;
        leg.opened = true;
        // A reopened session starts over; keep the longer text until it catches up.
        if (leg.kind == Kind.LIVE && !last && text.length() < catchUp) return;
        if (leg.kind == Kind.LIVE) catchUp = 0;
        if (leg.kind == Kind.LIVE && leg.latest.isEmpty() && !text.isEmpty())
            DiagnosticLog.record(DiagnosticLog.Event.liveFirstText);
        if (!text.isEmpty()) leg.latest = text;
        boolean empty = leg.latest.isEmpty();
        if (last) {
            leg.done = true;
            DiagnosticLog.record(switch (leg.kind) {
                case LIVE -> empty ? DiagnosticLog.Event.liveEmpty : DiagnosticLog.Event.liveFinal;
                case REFINED -> empty ? DiagnosticLog.Event.refinedEmpty : DiagnosticLog.Event.refinedFinal;
                case RETRY -> empty ? DiagnosticLog.Event.retryEmpty : DiagnosticLog.Event.retryFinal;
            });
        }
        switch (leg.kind) {
            case LIVE -> {
                if (last) { listener.timing("liveFinal"); listener.liveFinal(leg.latest); }
                listener.text(leg.latest, false);
                resolve();
            }
            case REFINED -> {
                if (last) { listener.timing("refinedFinal"); resolve(); }
            }
            case RETRY -> {
                if (last) deliver(empty ? best() : leg.latest, "retry");
            }
        }
    }

    void cancel() {
        closed = true;
        main.removeCallbacks(refinementDeadline); main.removeCallbacks(recognitionDeadline); main.removeCallbacks(reconnect);
        synchronized (audioLock) {
            for (Leg leg : sending) leg.socket.cancel();
            sending.clear(); buffer.clear();
        }
    }
}
