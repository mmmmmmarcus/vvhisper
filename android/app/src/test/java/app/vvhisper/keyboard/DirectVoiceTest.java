package app.vvhisper.keyboard;

import static org.junit.Assert.*;
import java.io.IOException;
import okhttp3.Request;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class DirectVoiceTest {
    @Test public void windowAndHoldMargin() throws Exception {
        JSONObject body = new JSONObject().put("seedKey","speech").put("arkKey","edit").put("expiresAt",86400);
        DirectVoice.Lease lease = new DirectVoice.Lease(body, 43200, 43200);
        assertEquals(43200, DirectVoice.slot(86399));
        assertEquals(86400, DirectVoice.slot(86400));
        assertTrue(lease.usable(86249));
        assertFalse(lease.usable(86250));
        assertThrows(IOException.class, () -> new DirectVoice.Lease(body,0,0));
        assertThrows(IOException.class, () -> new DirectVoice.Lease(body.put("seedKey","bad\nkey"),43200,43200));
    }
    @Test public void keysStayOnTheirExactProviderRoutes() throws Exception {
        DirectVoice.Lease lease = new DirectVoice.Lease(new JSONObject().put("seedKey","speech")
                .put("arkKey","edit").put("expiresAt",86400),43200,43200);
        for (boolean refined : new boolean[]{true,false}) {
            Request r = DirectVoice.authorize(DirectVoice.speech(refined),lease);
            assertEquals("speech",r.header("X-Api-Key"));
            assertEquals("volc.seedasr.sauc.duration",r.header("X-Api-Resource-Id"));
            assertNull(r.header("Authorization"));
            assertThrows(IOException.class, () -> DirectVoice.authorize(r.newBuilder().url("https://example.org/").build(), lease));
        }
        Request r = DirectVoice.authorize(DictationPolisher.request("fixture",""), lease);
        assertEquals("Bearer edit",r.header("Authorization"));
        assertNull(r.header("X-Api-Key"));
    }
}
