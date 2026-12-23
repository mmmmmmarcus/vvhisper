package app.vvhisper.keyboard;

import static org.junit.Assert.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.security.spec.ECGenParameterSpec;
import java.util.Base64;
import okhttp3.*;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class VoiceServiceTest {
    @Test public void localProofCoversExactBytesAndIsFreshForEachAttempt() throws Exception {
        KeyPairGenerator generator = KeyPairGenerator.getInstance("EC");
        generator.initialize(new ECGenParameterSpec("secp256r1"));
        KeyPair pair = generator.generateKeyPair();
        String session = "a".repeat(43);
        for (String path : new String[]{"/v1/asr/live", "/v1/asr/refined", "/v1/polish"}) {
            boolean edit = path.endsWith("polish");
            Request.Builder builder = new Request.Builder().url("https://example.invalid" + path);
            if (edit) builder.post(RequestBody.create("abc", MediaType.get("application/json")));
            Request request = builder.build();
            String[] parts = VoiceService.sign(request, session, pair.getPrivate()).split("\\.");
            assertEquals(5, parts.length);
            assertEquals("v2", parts[0]);
            assertEquals(session, parts[1]);
            assertTrue(parts[3].matches("[a-f0-9]{32}"));
            assertNotEquals(parts[3], VoiceService.sign(request, session, pair.getPrivate()).split("\\.")[3]);
            String hash = edit ? "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" : "";
            String message = String.join("\n", "vvhisper-request-v2", session, parts[2], parts[3],
                    edit ? "POST" : "GET", path, hash);
            Signature verifier = Signature.getInstance("SHA256withECDSA");
            verifier.initVerify(pair.getPublic());
            verifier.update(message.getBytes(StandardCharsets.UTF_8));
            assertTrue(verifier.verify(Base64.getDecoder().decode(parts[4])));
        }
    }
}
