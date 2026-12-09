package app.vvhisper.keyboard;

import static org.junit.Assert.*;
import android.content.Context;
import android.view.*;
import android.view.inputmethod.*;
import android.widget.*;
import androidx.test.core.app.ApplicationProvider;
import org.json.*;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class) @Config(sdk=35)
public class MobileParityTest {
    @Test public void miniHasOneRowAndSymbolShortcutsRequireReveal() throws Exception {
        var controller = org.robolectric.Robolectric.buildService(KeyboardService.class).create();
        KeyboardService service = controller.get();
        try {
            service.getSharedPreferences("keyboard",0).edit().putBoolean("mini",false).commit();
            LinearLayout board = (LinearLayout) service.onCreateInputView();
            board.measure(View.MeasureSpec.makeMeasureSpec(1080,View.MeasureSpec.EXACTLY),View.MeasureSpec.makeMeasureSpec(0,View.MeasureSpec.UNSPECIFIED));
            board.layout(0,0,1080,board.getMeasuredHeight());
            org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle();
            LinearLayout strip = (LinearLayout) board.getChildAt(0);
            assertEquals(0, strip.getChildCount());
            var symbols = KeyboardService.class.getDeclaredField("symbols");
            symbols.setAccessible(true);
            symbols.setBoolean(service, true);
            board = (LinearLayout) service.onCreateInputView();
            strip = (LinearLayout) board.getChildAt(0);
            assertFalse(hasLabel(strip,"Clipboard History"));
            assertEquals("Show shortcuts", strip.getContentDescription());
            ClipboardHistory clips=new ClipboardHistory(new ClipboardHistory.Storage() {
                public String read(){return "[]";} public void write(String value){}
            });
            clips.record("one"); clips.record("two");
            var history=KeyboardService.class.getDeclaredField("clipboardHistory"); history.setAccessible(true); history.set(service,clips);
            strip.performClick();
            assertFalse(hasLabel(strip,"Clipboard History"));
            assertFalse(hasLabel(strip,"Snippets"));
            assertTrue(strip.getChildAt(0) instanceof androidx.recyclerview.widget.RecyclerView);
            assertEquals(2,((androidx.recyclerview.widget.RecyclerView)strip.getChildAt(0)).getAdapter().getItemCount());
            assertFalse(hasLabel(strip,"Open 1Password"));
            assertFalse(hasLabel(strip,"Open Messages"));
            symbols.setBoolean(service, false);
            board = (LinearLayout) service.onCreateInputView();
            java.lang.reflect.Method compact = KeyboardService.class.getDeclaredMethod("setCompact",boolean.class); compact.setAccessible(true); compact.invoke(service,true);
            assertEquals(View.GONE,board.getChildAt(0).getVisibility());
            assertEquals(2,board.getChildCount());
            LinearLayout keys = (LinearLayout) board.getChildAt(1);
            assertEquals(4,keys.getChildCount()); assertEquals("Full keyboard",keys.getChildAt(0).getContentDescription()); assertEquals("Hold to dictate",keys.getChildAt(1).getContentDescription());
        } finally { controller.destroy(); }
    }
    private boolean hasLabel(View view,String text) {
        if (text.contentEquals(view.getContentDescription() == null ? "" : view.getContentDescription())) return true;
        if (view instanceof android.view.ViewGroup) { android.view.ViewGroup group=(android.view.ViewGroup)view; for(int i=0;i<group.getChildCount();i++) if(hasLabel(group.getChildAt(i),text)) return true; }
        return false;
    }
    @Test public void partialSpeechOnlyExtendsConfirmedText() {
        assertEquals("", StableVoicePreview.grow("", "", "hello"));
        assertEquals("hello", StableVoicePreview.grow("", "hello", "hello world"));
        assertEquals("Hello world today", StableVoicePreview.grow("Hello world", "Hello, world today", "Hello, world today!"));
        assertEquals("cats", StableVoicePreview.grow("cats", "dogs", "dogs run"));
        assertEquals("", StableVoicePreview.grow("", "🐈", "🐈‍⬛"));
    }

    @Test public void chinesePunctuationAndAlternativesPreservePeriod() {
        assertEquals("。", MobileSymbols.chinese("."));
        assertEquals("，", MobileSymbols.chinese(","));
        assertEquals("「", MobileSymbols.chinese("\""));
        assertTrue(MobileSymbols.alternatives("。").contains("."));
        assertTrue(MobileSymbols.alternatives("。").contains("…"));
        assertEquals("。", MobileSymbols.alternatives("。").get(0));
    }
    @Test public void auxiliaryDictionaryKeepsEmojiAndEnglishRepairs() throws Exception {
        Candidates candidates = new Candidates(); candidates.openAuxiliaryLexicon(ApplicationProvider.getApplicationContext());
        try {
            assertFalse(candidates.emojiSuggestions(java.util.Arrays.asList("cat", "猫")).isEmpty());
            assertTrue(candidates.emojiSuggestions(java.util.Arrays.asList("cat", "猫")).size() <= 3);
            assertEquals("I'm", candidates.correctEnglish("im"));
            assertEquals("don't", candidates.correctEnglish("dont"));
            assertEquals("DESIGN", candidates.correctEnglish("DESIGN"));
            assertTrue(Candidates.oneSlip("teh", "the"));
            assertFalse(Candidates.oneSlip("test", "word"));
        } finally { candidates.close(); }
    }
    @Test public void emojiPanelLoadsLocalCatalogAndClosesWithoutSwitchingIme() {
        Context context = ApplicationProvider.getApplicationContext(); boolean[] closed = {false};
        NativeEmojiPanel panel = new NativeEmojiPanel(context, 0xff000000, () -> {}, text -> {}, () -> closed[0] = true);
        GridView grid = (GridView) panel.getChildAt(1);
        assertTrue(grid.getAdapter().getCount() > 100);
        LinearLayout categories = (LinearLayout) ((HorizontalScrollView)panel.getChildAt(0)).getChildAt(0);
        categories.getChildAt(0).performClick(); assertTrue(closed[0]);
    }
    @Test public void polishingPreservesOriginalLanguage() throws Exception {
        var request = DictationPolisher.request("你好", "test-key");
        okio.Buffer buffer = new okio.Buffer(); request.body().writeTo(buffer);
        JSONObject body = new JSONObject(buffer.readUtf8());
        assertFalse(body.has("tools"));
        assertEquals("你好", body.getJSONArray("messages").getJSONObject(1).getString("content"));
        assertTrue(body.getJSONArray("messages").getJSONObject(0).getString("content").contains("original or mixed languages"));
        assertEquals("disabled", body.getJSONObject("thinking").getString("type"));
    }
    @Test public void polishingOnlyReplacesOwnedDraftAndClearsUnderline() {
        EditText field = new EditText(ApplicationProvider.getApplicationContext());
        InputConnection connection = field.onCreateInputConnection(new EditorInfo());
        connection.setComposingText("draft", 1);
        PendingDictation pending = new PendingDictation(connection, 0, "draft");
        assertTrue(pending.complete(connection, "Final."));
        assertEquals("Final.", field.getText().toString());
        assertEquals(-1, BaseInputConnection.getComposingSpanStart(field.getText()));
        connection.setComposingText(" next", 1);
        PendingDictation late = new PendingDictation(connection, 6, " next");
        field.setSelection(0); assertFalse(late.complete(connection, "wrong"));
    }
}
