package app.vvhisper.keyboard;

import static org.junit.Assert.*;
import static org.robolectric.Shadows.shadowOf;
import android.inputmethodservice.InputMethodService;
import android.os.Looper;
import android.text.InputType;
import android.view.inputmethod.*;
import android.widget.EditText;
import androidx.test.core.app.ApplicationProvider;
import java.util.List;
import org.junit.*;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/** Drives real service methods against a real editor. Candidates are chosen by name because Rime is device-only. */
@RunWith(RobolectricTestRunner.class) @Config(sdk = 35)
public class NextWordTest {
    private org.robolectric.android.controller.ServiceController<KeyboardService> controller;
    private KeyboardService service;
    private EditText field;
    private InputConnection connection;

    @Before public void setUp() throws Exception {
        PersonalBigram.Store.reload();
        controller = Robolectric.buildService(KeyboardService.class).create();
        service = controller.get();
        service.getSharedPreferences("keyboard", 0).edit().putBoolean("chinese", true).putBoolean("mini", false).commit();
        attach(0);
        service.onCreateInputView();
    }
    @After public void tearDown() { controller.destroy(); }

    private void attach(int options) {
        field = new EditText(ApplicationProvider.getApplicationContext());
        field.setInputType(InputType.TYPE_CLASS_TEXT);
        EditorInfo info = new EditorInfo();
        connection = field.onCreateInputConnection(info);
        info.inputType = InputType.TYPE_CLASS_TEXT; info.imeOptions = options;
        ReflectionHelpers.setField(InputMethodService.class, service, "mStartedInputConnection", connection);
        ReflectionHelpers.setField(InputMethodService.class, service, "mInputEditorInfo", info);
        service.onStartInput(info, false);
    }
    private void choose(String word) throws Exception {
        ReflectionHelpers.callInstanceMethod(service, "type", ClassParameter.from(String.class, "n"), ClassParameter.from(boolean.class, true));
        ReflectionHelpers.callInstanceMethod(service, "accept", ClassParameter.from(String.class, word));
        settle();
    }
    private void settle() throws Exception {
        PersonalBigram.Store.reload(); shadowOf(Looper.getMainLooper()).idle();
    }
    private List<String> offered() { return ReflectionHelpers.getField(service, "nextWords"); }

    @Test public void repeatedPairIsOfferedAndTappingItContinues() throws Exception {
        choose("你好"); choose("世界"); choose("你好"); assertTrue(offered().isEmpty());
        choose("世界"); choose("你好");
        assertEquals("你好世界你好世界你好", field.getText().toString());
        assertEquals(List.of("世界"), offered());
        ReflectionHelpers.callInstanceMethod(service, "acceptNextWord", ClassParameter.from(String.class, "世界")); settle();
        assertEquals("你好世界你好世界你好世界", field.getText().toString());
        assertEquals(List.of("你好"), offered()); // 世界 → 你好 was also chosen twice.
    }
    @Test public void changedTextNeverFormsAPairOrAcceptsAStaleSuggestion() throws Exception {
        choose("天气"); connection.commitText("，", 1); choose("不错");
        choose("天气"); connection.commitText("，", 1); choose("不错"); choose("天气");
        assertTrue(offered().isEmpty());
        choose("真好"); choose("天气"); choose("真好"); choose("天气");
        assertEquals(List.of("真好"), offered());
        connection.commitText("！", 1);
        String before = field.getText().toString();
        ReflectionHelpers.callInstanceMethod(service, "acceptNextWord", ClassParameter.from(String.class, "真好"));
        assertEquals(before, field.getText().toString());
        assertTrue(offered().isEmpty());
    }
    @Test public void privateFieldsAndDisabledLearningStoreNothing() throws Exception {
        attach(EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        for (int i = 0; i < 3; i++) { choose("秘密"); choose("内容"); }
        attach(0);
        choose("秘密"); assertTrue(offered().isEmpty());
        service.getSharedPreferences("keyboard", 0).edit().putBoolean("pinyinLearning", false).commit();
        for (int i = 0; i < 3; i++) { choose("关闭"); choose("学习"); }
        service.getSharedPreferences("keyboard", 0).edit().putBoolean("pinyinLearning", true).commit();
        choose("关闭"); assertTrue(offered().isEmpty());
    }
}
