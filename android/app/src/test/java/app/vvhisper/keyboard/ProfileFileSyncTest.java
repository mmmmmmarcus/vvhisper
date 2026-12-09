package app.vvhisper.keyboard;

import static org.junit.Assert.*;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.Shadows;
import org.robolectric.annotation.Config;
import android.os.Looper;
import android.content.Intent;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class ProfileFileSyncTest {
    @Test public void unlinkedSyncDoesNothingAndChooseUsesNativePicker() {
        try (var controller = Robolectric.buildActivity(SetupActivity.class).setup()) {
            var activity = controller.get(); var transfer = new ConfigurationTransfer(activity, null);
            assertFalse(transfer.linked()); transfer.syncNow();
            assertNull(Shadows.shadowOf(activity).getNextStartedActivity());
            transfer.importFile();
            assertEquals(Intent.ACTION_OPEN_DOCUMENT, Shadows.shadowOf(activity).getNextStartedActivity().getAction());
            transfer.exportFile(true);
            assertEquals(Intent.ACTION_CREATE_DOCUMENT, Shadows.shadowOf(activity).getNextStartedActivity().getAction());
        }
    }
    @Test public void linkedFileImportsRemoteChangesAndExportsLocalChanges() throws Exception {
        try (var controller = Robolectric.buildActivity(SetupActivity.class).setup()) {
            var activity = controller.get();
            java.io.File file = new java.io.File(activity.getCacheDir(), "sync-fixture.json");
            var uri = android.net.Uri.fromFile(file);
            var initial = new PortableConfiguration(true, true, "fixture-seed", "fixture-ark"); initial.apply(activity);
            java.nio.file.Files.write(file.toPath(), initial.encode());
            var transfer = new ConfigurationTransfer(activity, null);
            var remember = ConfigurationTransfer.class.getDeclaredMethod("remember", android.net.Uri.class, byte[].class);
            remember.setAccessible(true); remember.invoke(transfer, uri, initial.encode());
            assertTrue(transfer.linked());
            var remote = new PortableConfiguration(false, true, "remote-seed", "fixture-ark");
            java.nio.file.Files.write(file.toPath(), remote.encode()); transfer.syncNow();
            await(() -> "remote-seed".equals(PortableConfiguration.cached(activity).seed));
            // Wait until the new baseline is stored before the next edit.
            await(() -> activity.getSharedPreferences("profile-file", 0).getString("fileHash", "").equals(hash(remote.encode())));
            PortableConfiguration.saveKeys(activity, "remote-seed", "fixture-ark", "local-seed", "fixture-ark");
            transfer.syncNow();
            await(() -> "local-seed".equals(PortableConfiguration.decode(java.nio.file.Files.readAllBytes(file.toPath())).seed));
        }
    }
    private static String hash(byte[] data) throws Exception {
        return android.util.Base64.encodeToString(java.security.MessageDigest.getInstance("SHA-256").digest(data), android.util.Base64.NO_WRAP);
    }
    interface Check { boolean done() throws Exception; }
    private void await(Check check) throws Exception {
        long until = System.currentTimeMillis() + 5000;
        while (System.currentTimeMillis() < until) { if (check.done()) return; Thread.sleep(20); }
        fail("Profile sync did not complete");
    }
}
