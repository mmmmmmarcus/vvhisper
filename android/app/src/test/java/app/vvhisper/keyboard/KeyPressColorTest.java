package app.vvhisper.keyboard;

import static org.junit.Assert.*;
import android.graphics.drawable.GradientDrawable;
import android.inputmethodservice.InputMethodService;
import android.os.SystemClock;
import android.text.InputType;
import android.view.*;
import android.view.inputmethod.*;
import android.widget.EditText;
import androidx.test.core.app.ApplicationProvider;
import org.junit.*;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;
import org.robolectric.util.ReflectionHelpers;

/** Touches real keys: a key either pops up or changes color, in the touch-down frame. */
@RunWith(RobolectricTestRunner.class) @Config(sdk = 35)
public class KeyPressColorTest {
    private org.robolectric.android.controller.ServiceController<KeyboardService> controller;
    private KeyboardService service;
    private KeyboardBoard board;

    private void open(int inputType, String page) {
        controller = Robolectric.buildService(KeyboardService.class).create();
        service = controller.get();
        service.getSharedPreferences("keyboard", 0).edit().putBoolean("chinese", false).putBoolean("mini", false).commit();
        EditText field = new EditText(ApplicationProvider.getApplicationContext());
        field.setInputType(inputType);
        EditorInfo info = new EditorInfo();
        InputConnection connection = field.onCreateInputConnection(info);
        info.inputType = inputType;
        ReflectionHelpers.setField(InputMethodService.class, service, "mStartedInputConnection", connection);
        ReflectionHelpers.setField(InputMethodService.class, service, "mInputEditorInfo", info);
        service.onStartInput(info, false);
        service.onCreateInputView();
        if (page != null) {
            ReflectionHelpers.setField(service, page, true);
            ReflectionHelpers.callInstanceMethod(service, "render");
        }
        board = ReflectionHelpers.getField(service, "board");
        board.measure(View.MeasureSpec.makeMeasureSpec(1080, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(900, View.MeasureSpec.AT_MOST));
        board.layout(0, 0, board.getMeasuredWidth(), board.getMeasuredHeight());
    }
    @After public void tearDown() { if (controller != null) controller.destroy(); }

    private static Keycap key(View root, String description) {
        if (root instanceof Keycap cap && description.contentEquals(cap.getContentDescription())) return cap;
        if (root instanceof ViewGroup group)
            for (int i = 0; i < group.getChildCount(); i++) {
                Keycap found = key(group.getChildAt(i), description);
                if (found != null) return found;
            }
        return null;
    }
    private static int fill(Keycap key) { return ((GradientDrawable) key.getBackground()).getColor().getDefaultColor(); }

    private void check(String description, boolean pops) {
        Keycap key = key(board, description);
        assertNotNull("Missing " + description, key);
        int resting = fill(key);
        long now = SystemClock.uptimeMillis();
        MotionEvent event = MotionEvent.obtain(now, now, MotionEvent.ACTION_DOWN, key.getWidth() / 2f, key.getHeight() / 2f, 0);
        key.dispatchTouchEvent(event);
        // No looper time passes: the change may not depend on an animation frame.
        assertEquals(description, pops, ReflectionHelpers.getField(board, "preview") != null);
        assertEquals(description, pops ? resting : Keycap.pressedColor(resting), fill(key));
        event.setAction(MotionEvent.ACTION_CANCEL);
        key.dispatchTouchEvent(event);
        event.recycle();
        assertEquals(description, resting, fill(key));
        assertNull(ReflectionHelpers.getField(board, "preview"));
    }

    @Test public void lettersPopAndFunctionKeysChangeColor() {
        open(InputType.TYPE_CLASS_TEXT, null);
        check("q", true); check("Space", false); check("Delete", false); check("Shift", false);
    }
    @Test public void symbolPageStillPops() {
        open(InputType.TYPE_CLASS_TEXT, "symbols");
        check("1", true); check("Numeric keypad", false);
    }
    @Test public void numberPagesNeverPop() {
        open(InputType.TYPE_CLASS_TEXT, "numericPage");
        for (String label : new String[] {"1", "9", "0", "=", ".", "Delete"}) check(label, false);
    }
    @Test public void numberFieldNeverPops() {
        open(InputType.TYPE_CLASS_NUMBER, null);
        check("1", false); check("0", false); check("-", false);
    }
    @Test public void phoneFieldNeverPops() {
        open(InputType.TYPE_CLASS_PHONE, null);
        check("1", false); check("#", false);
    }
    @Test public void pressIsVisibleOnBlackAndWhite() {
        assertEquals(0xffd7d7d7, Keycap.pressedColor(0xffffffff));
        assertEquals(0xff282828, Keycap.pressedColor(0xff000000));
    }
}
