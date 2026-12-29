package app.vvhisper.keyboard;

import static org.junit.Assert.*;
import static org.robolectric.Shadows.shadowOf;
import android.content.Context;
import android.os.Looper;
import androidx.test.core.app.ApplicationProvider;
import java.io.File;
import java.nio.file.*;
import org.json.JSONObject;
import org.junit.*;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class) @Config(sdk = 35)
public class DiagnosticLogTest {
    private final Context context = ApplicationProvider.getApplicationContext();
    private DiagnosticLog.Report report;
    private void settle() throws Exception { DiagnosticLog.flush(); shadowOf(Looper.getMainLooper()).idle(); }
    @Before public void setUp() throws Exception { DiagnosticLog.initialize(context); DiagnosticLog.delete(r -> report = r); settle(); }
    @After public void tearDown() throws Exception { DiagnosticLog.delete(r -> { }); settle(); }

    @Test public void recordsNothingUntilStartedAndExportsAfterStop() throws Exception {
        DiagnosticLog.record(DiagnosticLog.Event.hold);
        DiagnosticLog.load(r -> report = r); settle();
        assertNull(report);
        DiagnosticLog.start(r -> report = r); settle();
        assertTrue(report.recording());
        DiagnosticLog.record(DiagnosticLog.Event.liveFailed, DictationFailure.AUTH, null, 401);
        DiagnosticLog.record(DiagnosticLog.Event.textReady, null, "retry", 0);
        DiagnosticLog.stop(r -> report = r); settle();
        DiagnosticLog.record(DiagnosticLog.Event.hold); settle();
        assertFalse(report.recording());
        assertEquals(4, report.entries.size());
        JSONObject json = new JSONObject(report.export(DiagnosticLog.Format.json));
        assertEquals("auth", json.getJSONArray("entries").getJSONObject(1).getString("failure"));
        assertTrue(report.export(DiagnosticLog.Format.md).contains("| keyboard | liveFailed | auth | - | 401 |"));
        assertTrue(report.export(DiagnosticLog.Format.txt).contains("\ttextReady\t-\tretry\t-"));
    }
    @Test public void keepsTheNewestEventsAndSkipsATornLine() throws Exception {
        DiagnosticLog.start(r -> report = r); settle();
        for (int i = 0; i < DiagnosticLog.LIMIT * 2 + 10; i++) DiagnosticLog.record(DiagnosticLog.Event.hold);
        DiagnosticLog.stop(r -> report = r); settle();
        assertEquals(DiagnosticLog.LIMIT, report.entries.size());
        assertEquals(DiagnosticLog.LIMIT + 12, report.dropped);
        Files.write(new File(context.getNoBackupFilesDir(), "diagnostics.jsonl").toPath(), "{\"id\":".getBytes(), StandardOpenOption.APPEND);
        DiagnosticLog.load(r -> report = r); settle();
        assertEquals(DiagnosticLog.LIMIT, report.entries.size());
    }
}
