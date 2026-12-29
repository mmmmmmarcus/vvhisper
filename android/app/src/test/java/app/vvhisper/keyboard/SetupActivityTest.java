package app.vvhisper.keyboard;

import static org.junit.Assert.*;

import android.view.View;
import android.view.ViewGroup;
import android.widget.TextView;
import com.google.android.material.materialswitch.MaterialSwitch;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class SetupActivityTest {
    private TextView labeled(View view, String label) {
        if (view instanceof TextView text && label.contentEquals(text.getText())) return text;
        if (view instanceof ViewGroup group) {
            for (int i = 0; i < group.getChildCount(); i++) {
                TextView match = labeled(group.getChildAt(i), label);
                if (match != null) return match;
            }
        }
        return null;
    }

    @Test public void apiKeysPagePrefillsProfileAndSavesReplacements() throws Exception {
        try (var controller = Robolectric.buildActivity(SetupActivity.class).setup()) {
            SetupActivity activity = controller.get();
            new PortableConfiguration(null, null, "fixture-seed", "fixture-ark").apply(activity);
            View root = activity.getWindow().getDecorView();
            if (VoiceService.enabled) {
                assertNull(labeled(root, "API Keys"));
                labeled(root, "Voice Access").performClick();
                assertNotNull(labeled(root, "Pair device"));
                assertNull(labeled(root, "fixture-seed"));
                assertEquals("fixture-ark", PortableConfiguration.cached(activity).ark);
                return;
            }
            labeled(root, "API Keys").performClick();
            android.widget.EditText seed = (android.widget.EditText) labeled(root, "fixture-seed");
            android.widget.EditText ark = (android.widget.EditText) labeled(root, "fixture-ark");
            assertNotNull(seed.getTransformationMethod()); assertNotNull(ark.getTransformationMethod());
            seed.setText("replacement-seed");
            var toolbarField = SetupActivity.class.getDeclaredField("toolbar"); toolbarField.setAccessible(true);
            ((com.google.android.material.appbar.MaterialToolbar)toolbarField.get(activity)).getMenu().performIdentifierAction(0, 0);
            assertEquals("replacement-seed", PortableConfiguration.cached(activity).seed);
            assertEquals("fixture-ark", PortableConfiguration.cached(activity).ark);
        }
    }

    @Test public void hapticsAreDirectControlsAndNavigationUsesPages() throws Exception {
        try (var controller = Robolectric.buildActivity(SetupActivity.class).setup()) {
            SetupActivity activity = controller.get(); View root = activity.getWindow().getDecorView();
            labeled(root, "Haptics").performClick();
            assertNotNull(labeled(root, "Test tap")); assertNull(labeled(root, "Customize haptics"));
            activity.getOnBackPressedDispatcher().onBackPressed();
            labeled(root, "Snippet").performClick();
            assertNotNull(labeled(root, "Saved snippets"));
            assertNull(org.robolectric.shadows.ShadowDialog.getLatestDialog());
            activity.getOnBackPressedDispatcher().onBackPressed();
            labeled(root, "Dictionary").performClick();
            assertNotNull(labeled(root, "Words and names"));
            activity.getOnBackPressedDispatcher().onBackPressed();
            labeled(root, "System Keyboard Settings").performClick();
            assertEquals(android.provider.Settings.ACTION_INPUT_METHOD_SETTINGS,
                org.robolectric.Shadows.shadowOf(activity).getNextStartedActivity().getAction());
        }
    }

    @Test public void dictationModeKeepsTheOldPolishingChoice() throws Exception {
        try (var controller = Robolectric.buildActivity(SetupActivity.class).setup()) {
            SetupActivity activity = controller.get(); View root = activity.getWindow().getDecorView();
            var prefs = activity.getSharedPreferences("keyboard", 0);
            assertEquals(DictationMode.POLISHED, DictationMode.load(prefs));
            prefs.edit().putBoolean("polish", false).commit();
            assertEquals(DictationMode.BALANCED, DictationMode.load(prefs));
            labeled(root, "Dictation Mode").performClick();
            var fastest = (android.widget.RadioButton) labeled(root, DictationMode.FASTEST.title + "\n" + DictationMode.FASTEST.detail);
            assertFalse(fastest.isChecked());
            fastest.performClick();
            assertEquals(DictationMode.FASTEST, DictationMode.load(prefs));
            assertFalse(prefs.getBoolean("polish", true));
        }
    }
    @Test public void diagnosticsRecordStopAndOfferExport() throws Exception {
        try (var controller = Robolectric.buildActivity(SetupActivity.class).setup()) {
            SetupActivity activity = controller.get(); View root = activity.getWindow().getDecorView();
            DiagnosticLog.delete(report -> { });
            labeled(root, "Diagnostics").performClick(); settle();
            assertNull(labeled(root, "Delete Recording"));
            labeled(root, "Start Recording").performClick(); settle();
            labeled(root, "Stop Recording").performClick(); settle();
            assertNotNull(labeled(root, "Delete Recording"));
            labeled(root, "JSON (.json)").performClick();
            assertEquals(android.content.Intent.ACTION_CHOOSER,
                org.robolectric.Shadows.shadowOf(activity).getNextStartedActivity().getAction());
            DiagnosticLog.delete(report -> { }); settle();
        }
    }
    private void settle() throws Exception {
        DiagnosticLog.flush(); org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle();
    }
}
