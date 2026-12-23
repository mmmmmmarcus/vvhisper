package app.vvhisper.keyboard;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import java.io.IOException;
import java.security.*;
import java.security.spec.ECGenParameterSpec;
import java.util.concurrent.TimeUnit;
import okhttp3.*;
import okio.Buffer;
import org.json.JSONObject;

/** The device signing key stays in Android Keystore. Session IDs alone cannot authorize requests. */
final class VoiceService {
    static final String origin = BuildConfig.VOICE_ORIGIN;
    static final boolean enabled = !origin.isEmpty();
    private static final String alias = "vvhisper.voice.v2." + origin;
    private static volatile SharedPreferences sessions;
    static void initialize(Context context) {
        sessions = context.getSharedPreferences("voice-signed-v2", Context.MODE_PRIVATE);
    }
    private static String token;
    private static long expiresAt;
    private static final OkHttpClient transport = new OkHttpClient.Builder()
            .followRedirects(false).retryOnConnectionFailure(false).callTimeout(8, TimeUnit.SECONDS).build();

    private static String encode(byte[] bytes) { return Base64.encodeToString(bytes, Base64.NO_WRAP); }
    private static KeyStore store() throws Exception {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        return store;
    }
    static boolean enrolled() {
        try { return store().containsAlias(alias); } catch (Exception ignored) { return false; }
    }
    private static JSONObject post(String path, JSONObject body) throws Exception {
        Request.Builder request = new Request.Builder().url(origin + path)
                .post(RequestBody.create(body.toString(), MediaType.get("application/json")));
        try (Response reply = transport.newCall(request.build()).execute()) {
            if (reply.code() != 200 || reply.body() == null) throw new IOException("Voice authorization unavailable");
            return new JSONObject(reply.peekBody(16384).string());
        }
    }
    private static void save(JSONObject grant) throws Exception {
        String value = grant.getString("token");
        long expiry = grant.getLong("expiresAt"), now = System.currentTimeMillis()/1000;
        if (!grant.getBoolean("signed") || value.length() != 43 || expiry <= now || expiry > now + 86520) throw new IOException();
        sessions.edit().putString(alias, value).putLong(alias + ".expiry", expiry).apply();
        expiresAt = expiry;
        token = value;
    }
    static synchronized void pair(String code) throws Exception {
        if (!enabled || !code.matches("[a-f0-9]{32}") || enrolled()) throw new IOException();
        KeyPairGenerator generator = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore");
        generator.initialize(new KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
                .setAlgorithmParameterSpec(new ECGenParameterSpec("secp256r1"))
                .setDigests(KeyProperties.DIGEST_SHA256).build());
        KeyPair pair = generator.generateKeyPair();
        try {
            save(post("/v1/android/enroll", new JSONObject().put("mode","signed").put("code",code)
                    .put("publicKey",encode(pair.getPublic().getEncoded()))));
        } catch (Exception failure) {
            store().deleteEntry(alias);
            throw failure;
        }
    }
    private static synchronized String grant(KeyStore keys, PrivateKey key) throws Exception {
        if (token == null) {
            token = sessions.getString(alias, null);
            expiresAt = sessions.getLong(alias + ".expiry", 0);
        }
        if (token != null && expiresAt > System.currentTimeMillis()/1000 + 30) return token;
        String challenge = post("/v1/challenge",new JSONObject()).getString("challenge");
        Signature proof = Signature.getInstance("SHA256withECDSA");
        proof.initSign(key);
        proof.update(("vvhisper-renew-v2:" + challenge).getBytes(java.nio.charset.StandardCharsets.UTF_8));
        save(post("/v1/session/renew",new JSONObject().put("mode","signed").put("challenge",challenge)
                .put("publicKey",encode(keys.getCertificate(alias).getPublicKey().getEncoded()))
                .put("signature",encode(proof.sign()))));
        return token;
    }
    static String sign(Request request, String session, PrivateKey key) throws Exception {
        String path = request.url().encodedPath();
        Buffer bytes = new Buffer();
        if (request.body() != null) request.body().writeTo(bytes);
        String hash = request.body() == null ? "" : bytes.snapshot().sha256().hex();
        long timestamp = System.currentTimeMillis() / 1000;
        String nonce = java.util.UUID.randomUUID().toString().replace("-", "");
        String payload = "vvhisper-request-v2\n" + session + "\n" + timestamp + "\n" + nonce
                + "\n" + request.method() + "\n" + path + "\n" + hash;
        Signature proof = Signature.getInstance("SHA256withECDSA");
        proof.initSign(key);
        proof.update(payload.getBytes(java.nio.charset.StandardCharsets.UTF_8));
        return "v2." + session + "." + timestamp + "." + nonce + "." + encode(proof.sign());
    }
    // Application interceptors run on OkHttp's dispatch threads, including WebSocket handshakes.
    static final OkHttpClient client = transport.newBuilder().addInterceptor(chain -> {
        Request request = chain.request();
        String authorization;
        try {
            String path = request.url().encodedPath();
            if (!enabled || !request.url().toString().equals(origin + path)) throw new IOException();
            KeyStore keys = store();
            PrivateKey key = (PrivateKey) keys.getKey(alias, null);
            if (key == null) throw new IOException();
            authorization = sign(request, grant(keys, key), key);
        } catch (Exception error) { throw new IOException("Voice authorization unavailable"); }
        if (chain.call().isCanceled()) throw new IOException("Cancelled");
        return chain.proceed(request.newBuilder().header("Authorization","Bearer " + authorization).build());
    }).build();
}
