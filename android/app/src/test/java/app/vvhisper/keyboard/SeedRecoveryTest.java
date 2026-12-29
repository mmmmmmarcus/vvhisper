package app.vvhisper.keyboard;

import static org.junit.Assert.*;
import static org.robolectric.Shadows.shadowOf;
import android.os.Looper;
import java.io.IOException;
import java.net.UnknownHostException;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.*;
import okhttp3.*;
import okio.ByteString;
import org.junit.*;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class) @Config(sdk = 35)
public class SeedRecoveryTest {
    private final List<DictationLatencyTest.Socket> sockets = new ArrayList<>();
    private final List<String> events = new ArrayList<>();
    private SeedStreams streams;

    private void open(boolean accurate) {
        streams = new SeedStreams((request, listener) -> {
            var socket = new DictationLatencyTest.Socket(request, listener);
            sockets.add(socket);
            return socket;
        }, "synthetic", new Dictation.Listener() {
            public void text(String text, boolean done) { events.add((done ? "final " : "partial ") + text); }
            public void error(String error) { events.add("error " + error); }
        }, null, accurate);
    }
    @After public void close() { streams.cancel(); }
    private void idle() { shadowOf(Looper.getMainLooper()).idle(); }
    private void advance(long ms) { shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(ms)); }
    private static byte[] speech(int value) {
        byte[] pcm = new byte[3200];
        for (int i = 0; i < pcm.length; i += 2) { pcm[i] = (byte) value; pcm[i + 1] = 8; }
        return pcm;
    }
    private void drop(int index, Throwable error, int status) {
        var socket = sockets.get(index);
        Response response = status == 0 ? null : new Response.Builder().request(socket.request).protocol(Protocol.HTTP_1_1)
                .code(status).message("").build();
        socket.receiver.onFailure(socket, error, response);
        idle();
    }
    private boolean refinedPath(int index) {
        String url = sockets.get(index).request.url().toString();
        return url.endsWith("refined") || url.endsWith("nostream");
    }

    @Test public void fastestOpensOnlyTheLiveSessionAndUsesItsFinal() {
        open(false);
        assertEquals(1, sockets.size()); assertFalse(refinedPath(0));
        streams.audio(speech(1), true); idle();
        sockets.get(0).result("live words", true); idle();
        assertEquals("final live words", events.get(events.size() - 1));
    }

    @Test public void liveReconnectsOnceAndReplaysTheWholeHold() {
        open(true);
        streams.audio(speech(1), false); streams.audio(speech(2), false);
        sockets.get(0).result("one two", false); idle();
        drop(0, new IOException(), 0);
        streams.audio(speech(3), false); // Spoken while disconnected.
        assertEquals(2, sockets.size());
        advance(SeedStreams.RECONNECT_DELAY_MS);
        assertEquals(3, sockets.size()); assertFalse(refinedPath(2));
        streams.audio(speech(4), false);
        assertEquals(sockets.get(1).frames, sockets.get(2).frames); // Hello and all four packets.
        sockets.get(2).result("one", false); idle();
        assertEquals(List.of("partial one two"), events); // Never shrinks while catching up.
        sockets.get(0).result("stale socket", false); idle();
        assertEquals(1, events.size());
        sockets.get(2).result("one two three", false); idle();
        assertEquals("partial one two three", events.get(1));
        drop(2, new IOException(), 0); advance(5000);
        assertEquals(3, sockets.size()); // Once per hold.
    }

    @Test public void bothDroppedResendsOnceAfterReleaseIncludingTheLastPacket() {
        open(true);
        streams.audio(speech(1), false);
        sockets.get(0).result("cut off", false); idle();
        drop(1, new IOException(), 0);
        drop(0, new IOException(), 0);
        streams.released(); idle(); // Before the reconnect delay, and before the capture thread's last packet.
        assertEquals(3, sockets.size()); assertTrue(refinedPath(2));
        streams.audio(speech(2), true); idle();
        var frames = sockets.get(2).frames;
        assertEquals(3, frames.size());
        assertEquals(0x20, frames.get(1).getByte(1)); assertEquals(0x22, frames.get(2).getByte(1));
        assertEquals(List.of("partial cut off"), events);
        sockets.get(2).result("the whole sentence", true); idle();
        assertEquals("final the whole sentence", events.get(1));
        advance(20000);
        assertEquals(2, events.size()); assertEquals(3, sockets.size());
    }

    @Test public void failedResendKeepsTheBestText() {
        open(true);
        streams.audio(speech(1), false);
        sockets.get(0).result("cut off", false); idle();
        drop(0, new IOException(), 0); drop(1, new IOException(), 0);
        streams.audio(speech(2), true); idle();
        drop(2, new IOException(), 0);
        assertEquals("final cut off", events.get(events.size() - 1));
    }

    @Test public void stalledResendStopsAtItsBudget() {
        open(true);
        streams.audio(speech(1), true); idle();
        drop(0, new UnknownHostException(), 0); drop(1, new UnknownHostException(), 0);
        assertEquals(3, sockets.size());
        advance(SeedStreams.RETRY_MS);
        assertEquals(List.of("error " + DictationFailure.OFFLINE.message()), events);
    }

    @Test public void refusedAccessStopsWithoutRetrying() {
        open(true);
        streams.audio(speech(1), false);
        drop(0, new IOException(), 401);
        assertTrue(events.isEmpty()); // The accurate session may still work.
        drop(1, new IOException(), 401);
        advance(20000);
        assertEquals(2, sockets.size());
        assertEquals(List.of("error " + DictationFailure.AUTH.message()), events);
    }

    @Test public void serverCloseIsAFailureButClosingAfterTheFinalIsNot() {
        open(true);
        streams.audio(speech(1), false);
        sockets.get(0).receiver.onClosing(sockets.get(0), 1000, ""); advance(SeedStreams.RECONNECT_DELAY_MS);
        assertEquals(3, sockets.size());
        streams.audio(speech(2), true); idle();
        sockets.get(2).result("done", true); idle();
        sockets.get(2).receiver.onClosing(sockets.get(2), 1000, ""); idle();
        advance(SeedStreams.REFINEMENT_MS);
        assertEquals("final done", events.get(events.size() - 1));
        assertEquals(3, sockets.size());
    }

    @Test public void blankFinalsWithSpeechResendOnceAndSilenceDoesNot() {
        open(true);
        streams.audio(speech(1), true); idle();
        sockets.get(0).result("", true); sockets.get(1).result("", true); idle();
        assertEquals(3, sockets.size());
        assertTrue(sockets.get(2).frames.get(0).utf8().contains("\"enable_ddc\":false"));
        sockets.get(2).result("quiet words", true); idle();
        assertEquals("final quiet words", events.get(events.size() - 1));
        streams.cancel(); sockets.clear(); events.clear();
        open(true);
        streams.audio(new byte[3200], true); idle();
        sockets.get(0).result("", true); sockets.get(1).result("", true); idle();
        assertEquals(2, sockets.size());
        assertEquals("final ", events.get(events.size() - 1));
    }

    @Test public void coldConnectionGetsLongerAndCancelStopsEverything() {
        open(true);
        streams.audio(speech(1), true); advance(SeedStreams.RECOGNITION_MS + 1000);
        assertEquals(2, sockets.size()); assertTrue(events.isEmpty());
        streams.cancel(); advance(30000);
        assertEquals(2, sockets.size()); assertTrue(events.isEmpty());
    }

    @Test public void providerErrorFramesAreClassifiedWithoutTheirText() {
        assertEquals(DictationFailure.QUOTA, DictationFailure.seed(55000031, "", false));
        assertEquals(DictationFailure.TIMEOUT, DictationFailure.seed(45000081, "", false));
        assertEquals(DictationFailure.AUTH, DictationFailure.seed(1, "Invalid API key", false));
        assertEquals(DictationFailure.OTHER, DictationFailure.seed(55000031, "Service unavailable", true));
        assertEquals(DictationFailure.QUOTA, DictationFailure.classify(new DictationFailure.Refused(429), 0));
        byte[] text = "too many requests".getBytes(StandardCharsets.UTF_8);
        open(false);
        streams.audio(speech(1), false);
        var frame = ByteBuffer.allocate(12 + text.length).put(new byte[]{0x11, (byte) 0xf0, 0, 0}).putInt(7).putInt(text.length).put(text);
        sockets.get(0).receiver.onMessage(sockets.get(0), ByteString.of(frame.array())); idle();
        if (!VoiceService.enabled) assertEquals(List.of("error " + DictationFailure.QUOTA.message()), events);
    }
}
