package app.vvhisper.keyboard;

import static org.junit.Assert.*;
import java.nio.charset.StandardCharsets;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import androidx.test.core.app.ApplicationProvider;

@RunWith(RobolectricTestRunner.class)
public class PortableConfigurationTest {
    @Test public void freshInstallHasNoBundledProviderCredentials() throws Exception {
        android.content.Context context = ApplicationProvider.getApplicationContext();
        java.io.File file = PortableConfiguration.file(context);
        byte[] saved = file.exists() ? java.nio.file.Files.readAllBytes(file.toPath()) : null;
        try {
            file.delete();
            assertTrue(ProviderKey.SEED.read(context).isEmpty());
            assertTrue(ProviderKey.ARK.read(context).isEmpty());
            assertFalse(java.util.Arrays.asList(context.getAssets().list("")).contains("credentials.json"));
            assertFalse(file.exists());
        } finally {
            if (saved != null) java.nio.file.Files.write(file.toPath(), saved);
        }
    }

    @Test public void keyEntryCreatesProfilePreservesExtrasAndRejectsStaleEdits() throws Exception {
        android.content.Context context = ApplicationProvider.getApplicationContext();
        PortableConfiguration.file(context).delete();
        PortableConfiguration.saveKeys(context, null, null, "new-seed", "");
        assertEquals("new-seed", ProviderKey.SEED.read(context));
        var config = PortableConfiguration.capture(context, true);
        config.credentials.put("openAI", "other-key");
        config.profile.put("dictionary", new org.json.JSONArray().put("vvhisper")); config.apply(context);
        PortableConfiguration.saveKeys(context, "new-seed", null, "updated-seed", "new-ark");
        var saved = PortableConfiguration.cached(context);
        assertEquals("new-ark", saved.ark); assertEquals("other-key", saved.credentials.getString("openAI"));
        assertEquals("vvhisper", saved.profile.getJSONArray("dictionary").getString(0));
        assertThrows(java.util.ConcurrentModificationException.class,
                () -> PortableConfiguration.saveKeys(context, "new-seed", null, "stale", "stale"));
        assertThrows(IllegalArgumentException.class,
                () -> PortableConfiguration.saveKeys(context, "updated-seed", "new-ark", "bad key", "new-ark"));
        assertEquals("updated-seed", PortableConfiguration.cached(context).seed);
    }

    @Test public void roundTripAndSettingsOnlyPreserveOmittedValues() throws Exception {
        var value = new PortableConfiguration(false, true, "test-asr", "test-polish");
        var restored = PortableConfiguration.decode(value.encode());
        assertEquals(value.seed, restored.seed); assertEquals(value.ark, restored.ark);
        assertEquals(value.polish, restored.polish); assertEquals(value.punctuation, restored.punctuation);
        android.content.Context context = ApplicationProvider.getApplicationContext();
        context.getSharedPreferences("keyboard", 0).edit().putBoolean("polish", true).putBoolean("sentencePunctuation", false).commit();
        new PortableConfiguration(false, null, null, null).apply(context);
        assertFalse(context.getSharedPreferences("keyboard", 0).getBoolean("polish", true));
        assertFalse(context.getSharedPreferences("keyboard", 0).getBoolean("sentencePunctuation", true));
        assertNull(PortableConfiguration.capture(context, false).seed);
    }
    @Test public void profileImportsKeysWithoutTouchingLegacyCredentials() throws Exception {
        android.content.Context context = ApplicationProvider.getApplicationContext();
        context.getSharedPreferences("seed", 0).edit().putString("value", "legacy-sentinel").commit();
        context.getSharedPreferences("ark", 0).edit().putString("value", "legacy-sentinel").commit();
        new PortableConfiguration(false, true, "imported-seed", "imported-ark").apply(context);
        assertEquals("legacy-sentinel", context.getSharedPreferences("seed", 0).getString("value", ""));
        assertEquals("legacy-sentinel", context.getSharedPreferences("ark", 0).getString("value", ""));
        assertEquals("imported-seed", ProviderKey.SEED.read(context));
        assertEquals("imported-ark", ProviderKey.ARK.read(context));
    }
    @Test public void preservesOtherPlatformsAndDictionaryAndRejectsInvalidWords() throws Exception {
        android.content.Context context = ApplicationProvider.getApplicationContext();
        var profile = new PortableConfiguration(true, false, "seed-fixture", "ark-fixture");
        profile.profile.put("dictionary", new org.json.JSONArray().put("vvhisper").put("Nothing"));
        profile.profile.put("macos", new org.json.JSONObject().put("dictationLanguage", "en"));
        profile.apply(context);
        var exported = PortableConfiguration.capture(context, true);
        assertEquals("en", exported.profile.getJSONObject("macos").getString("dictationLanguage"));
        assertEquals(2, exported.profile.getJSONArray("dictionary").length());
        new PortableConfiguration(null, true, null, null).apply(context);
        assertEquals("seed-fixture", ProviderKey.SEED.read(context));
        profile.profile.put("dictionary", new org.json.JSONArray().put(42));
        assertThrows(Exception.class, () -> profile.apply(context));
        assertEquals("seed-fixture", ProviderKey.SEED.read(context));
    }
    @Test public void rejectsInvalidDocumentsBeforeApplying() {
        for (String text : new String[]{
            "{\"format\":\"vvhisper\",\"version\":99,\"settings\":{}}",
            "{\"format\":\"vvhisper\",\"version\":1,\"settings\":{\"polishDictation\":\"true\"}}",
            "{\"format\":\"vvhisper\",\"version\":1,\"settings\":{},\"credentials\":{\"seedASR\":\"\"}}",
            "{\"format\":\"vvhisper\",\"version\":1,\"settings\":{},\"credentials\":{\"polishing\":\"a b\"}}"
        }) assertThrows(Exception.class, () -> PortableConfiguration.decode(text.getBytes(StandardCharsets.UTF_8)));
        assertThrows(Exception.class, () -> PortableConfiguration.decode(new byte[65537]));
    }
}
