package app.vvhisper.keyboard;

import java.io.IOException;
import java.util.UUID;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import okhttp3.*;
import org.json.*;

/** Only the signed lease request goes to the Worker. Provider keys live in process memory. */
final class DirectVoice {
    private static final String ROOT = "https://openspeech.bytedance.com/api/v3/sauc/";
    private static final String ARK = "https://ark.cn-beijing.volces.com/api/v3/chat/completions";
    static final long PERIOD = 43200;
    static long slot(long now) { return now - now % PERIOD; }
    private static long now() { return System.currentTimeMillis() / 1000; }

    static final class Lease {
        final String seed, ark;
        final long expiry, window;
        Lease(JSONObject json, long requestedSlot, long time) throws JSONException, IOException {
            seed = json.getString("seedKey");
            ark = json.getString("arkKey");
            expiry = json.getLong("expiresAt");
            window = requestedSlot;
            if (!usable(time) || !seed.matches("[!-~]{1,4096}") || !ark.matches("[!-~]{1,4096}"))
                throw new IOException("Invalid voice lease");
        }
        boolean usable(long time) { return expiry > time + 150 && expiry <= time + PERIOD + 30; }
    }

    private static volatile Lease cached;
    private static final AtomicBoolean warming = new AtomicBoolean();
    private static volatile long nextWarmup;
    static void warmUp() {
        if (!VoiceService.enabled || now() < nextWarmup || !warming.compareAndSet(false, true)) return;
        new Thread(() -> {
            try {
                nextWarmup = Math.min(now() + 30, slot(now()) + PERIOD);
                if (VoiceService.enrolled()) load(true);
            } catch (IOException ignored) { /* An explicit hold can try again immediately. */ }
            finally { warming.set(false); }
        }, "vvhisper-lease").start();
    }

    private static synchronized Lease load(boolean proactive) throws IOException {
        long time = now(), window = slot(time);
        if (cached != null && cached.usable(time) && (!proactive || cached.window == window)) return cached;
        Request request = new Request.Builder().url(VoiceService.origin + "/v1/direct-keys")
                .post(RequestBody.create("{\"slot\":" + window + "}", MediaType.get("application/json"))).build();
        try (Response reply = VoiceService.client.newCall(request).execute()) {
            if (reply.code() != 200 || reply.body() == null) throw new IOException("Voice access unavailable");
            cached = new Lease(new JSONObject(reply.peekBody(16384).string()), window, now());
            return cached;
        } catch (JSONException error) { throw new IOException("Invalid voice lease"); }
    }

    static Request speech(boolean refined) {
        return new Request.Builder().url(ROOT + (refined ? "bigmodel_nostream" : "bigmodel_async"))
                .header("X-Api-Resource-Id", "volc.seedasr.sauc.duration")
                .header("X-Api-Connect-Id", UUID.randomUUID().toString()).build();
    }

    static Request authorize(Request request, Lease lease) throws IOException {
        String url = request.url().toString();
        if (request.method().equals("POST") && url.equals(ARK))
            return request.newBuilder().header("Authorization", "Bearer " + lease.ark).build();
        if (request.method().equals("GET") && (url.equals(ROOT + "bigmodel_async") || url.equals(ROOT + "bigmodel_nostream")))
            return request.newBuilder().header("X-Api-Key", lease.seed).build();
        throw new IOException("Unexpected voice destination");
    }

    // OkHttp queues audio frames during the handshake, including a short hold's final frame.
    static final OkHttpClient client = new OkHttpClient.Builder().followRedirects(false)
            .retryOnConnectionFailure(false).callTimeout(15, TimeUnit.SECONDS).addInterceptor(chain -> {
                Lease lease = cached;
                if (lease == null || !lease.usable(now())) lease = load(false);
                if (chain.call().isCanceled()) throw new IOException("Cancelled");
                Response reply = chain.proceed(authorize(chain.request(), lease));
                if (reply.code() == 401 || reply.code() == 403) {
                    synchronized (DirectVoice.class) { if (cached == lease) cached = null; }
                }
                return reply;
            }).build();
}
