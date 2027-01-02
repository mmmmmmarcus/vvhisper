package app.vvhisper.keyboard;

import static org.junit.Assert.*;

import android.accessibilityservice.AccessibilityServiceInfo;
import android.app.Instrumentation;
import android.app.UiAutomation;
import android.content.Intent;
import android.graphics.Rect;
import android.os.SystemClock;
import android.view.MotionEvent;
import android.view.View;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityWindowInfo;

import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.Test;

/** Runs with vvhisper selected as the IME on an unlocked device. */
public class KeyboardSmokeTest {
    final Instrumentation runner = InstrumentationRegistry.getInstrumentation();
    final UiAutomation automation = runner.getUiAutomation();

    private AccessibilityNodeInfo match(AccessibilityNodeInfo node, String label) {
        if (node == null) return null;
        if (label.contentEquals(
                        node.getContentDescription() == null ? "" : node.getContentDescription())
                || label.contentEquals(node.getText() == null ? "" : node.getText())) return node;
        for (int i = 0; i < node.getChildCount(); i++) {
            AccessibilityNodeInfo found = match(node.getChild(i), label);
            if (found != null) return found;
        }
        return null;
    }

    private AccessibilityNodeInfo find(String label) {
        for (int attempt = 0; attempt < 30; attempt++) {
            for (AccessibilityWindowInfo window : automation.getWindows()) {
                AccessibilityNodeInfo node = match(window.getRoot(), label);
                if (node != null) return node;
            }
            SystemClock.sleep(100);
        }
        throw new AssertionError("Missing keyboard or field element: " + label);
    }

    private void revealShortcuts() {
        Rect bounds = screenBounds("Show shortcuts");
        long down = SystemClock.uptimeMillis();
        for (int step=0; step<=10; step++) {
            int action = step==0 ? MotionEvent.ACTION_DOWN : step==10 ? MotionEvent.ACTION_UP : MotionEvent.ACTION_MOVE;
            MotionEvent event=MotionEvent.obtain(down,SystemClock.uptimeMillis(),action,
                    bounds.left+bounds.width()*(0.8f-step*0.06f),bounds.centerY(),0);
            event.setSource(android.view.InputDevice.SOURCE_TOUCHSCREEN);
            automation.injectInputEvent(event,true); event.recycle(); SystemClock.sleep(16);
        }
        for (AccessibilityWindowInfo window : automation.getWindows()) assertNull(match(window.getRoot(),"Snippets"));
        for (AccessibilityWindowInfo window : automation.getWindows()) assertNull(match(window.getRoot(),"Clipboard History"));
        for (AccessibilityWindowInfo window : automation.getWindows()) {
            assertNull(match(window.getRoot(),"Open 1Password"));
            assertNull(match(window.getRoot(),"Open Messages"));
        }
    }

    private void tap(String label) throws Exception {
        press(label, 0);
    }

    private void press(String label, long holdMillis) throws Exception {
        AccessibilityNodeInfo node = find(label);
        // The IME window animates its surface after a compact/full height change.
        automation.waitForIdle(180, 3000);
        node.refresh();
        Rect bounds = new Rect();
        node.getBoundsInScreen(bounds);
        long now = SystemClock.uptimeMillis();
        for (int action : new int[] {MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP}) {
            MotionEvent motion =
                    MotionEvent.obtain(
                            now,
                            SystemClock.uptimeMillis(),
                            action,
                            bounds.centerX(),
                            bounds.centerY(),
                            0);
            motion.setSource(android.view.InputDevice.SOURCE_TOUCHSCREEN);
            automation.injectInputEvent(motion, true);
            motion.recycle();
            if (action == MotionEvent.ACTION_DOWN && holdMillis > 0) SystemClock.sleep(holdMillis);
        }
        runner.waitForIdleSync();
    }

    private Rect screenBounds(String label) {
        Rect rect = new Rect();
        find(label).getBoundsInScreen(rect);
        return rect;
    }

    private void touch(long down, int action, Rect position) {
        MotionEvent event = MotionEvent.obtain(down, SystemClock.uptimeMillis(), action,
                position.centerX(), position.centerY(), 0);
        event.setSource(android.view.InputDevice.SOURCE_TOUCHSCREEN);
        automation.injectInputEvent(event, true);
        event.recycle();
    }

    private View findPopupContent(View view, String label) {
        if (label.contentEquals(view.getContentDescription() == null ? "" : view.getContentDescription())
                && !(view instanceof Keycap)) return view;
        if (view instanceof android.view.ViewGroup group) {
            for (int i = 0; i < group.getChildCount(); i++) {
                View found = findPopupContent(group.getChildAt(i), label);
                if (found != null) return found;
            }
        }
        return null;
    }

    private Rect popupBounds(String label) {
        Rect bounds = new Rect();
        runner.runOnMainSync(() -> {
            if (label.equals("Clear field")) {
                Object gesture=field(visibleKeyboard(),"activeGesture");
                if(gesture!=null && field(gesture,"clearTarget") instanceof Rect target) bounds.set(target);
                return;
            }
            for (View root : android.view.inspector.WindowInspector.getGlobalWindowViews()) {
                View content = findPopupContent(root, label);
                if (content == null || !content.isShown()) continue;
                int[] location = new int[2];
                content.getLocationOnScreen(location);
                bounds.set(location[0], location[1], location[0]+content.getWidth(), location[1]+content.getHeight());
            }
        });
        return bounds;
    }

    private void checkPreview(String label) {
        Rect key = screenBounds(label);
        long down = SystemClock.uptimeMillis();
        touch(down, MotionEvent.ACTION_DOWN, key);
        try {
            SystemClock.sleep(65);
            runner.runOnMainSync(() -> {
                try {
                    var field=KeyboardService.class.getDeclaredField("board"); field.setAccessible(true);
                    Object board=field.get(visibleKeyboard());
                    var preview=KeyboardBoard.class.getDeclaredField("preview"); preview.setAccessible(true);
                    assertNotNull("Pressed key should have an in-window preview",preview.get(board));
                    var owner=KeyboardBoard.class.getDeclaredField("previewOwner"); owner.setAccessible(true);
                    Keycap cap=(Keycap)owner.get(board);
                    int fill=((android.graphics.drawable.GradientDrawable)cap.getBackground()).getColor().getDefaultColor();
                    var resting=Keycap.class.getDeclaredField("restingFill"); resting.setAccessible(true);
                    assertEquals("A key with a preview must not change color",resting.getInt(cap),fill);
                } catch (ReflectiveOperationException e) { throw new AssertionError(e); }
            });
        } finally { touch(down, MotionEvent.ACTION_UP, key); }
    }

    private void pinchSpace(boolean inward) throws java.util.concurrent.TimeoutException {
        automation.waitForIdle(300, 3000);
        Rect space = new Rect();
        find("Space").getBoundsInScreen(space);
        long down = SystemClock.uptimeMillis();
        MotionEvent.PointerProperties[] fingers = new MotionEvent.PointerProperties[2];
        MotionEvent.PointerCoords[] positions = new MotionEvent.PointerCoords[2];
        for (int i = 0; i < 2; i++) {
            fingers[i] = new MotionEvent.PointerProperties();
            fingers[i].id = i;
            fingers[i].toolType = MotionEvent.TOOL_TYPE_FINGER;
            positions[i] = new MotionEvent.PointerCoords();
            positions[i].y = space.centerY();
            positions[i].pressure = 1;
            positions[i].size = 1;
        }
        int second = 1 << MotionEvent.ACTION_POINTER_INDEX_SHIFT;
        for (int action :
                new int[] {
                    MotionEvent.ACTION_DOWN,
                    MotionEvent.ACTION_POINTER_DOWN | second,
                    MotionEvent.ACTION_MOVE,
                    MotionEvent.ACTION_POINTER_UP | second,
                    MotionEvent.ACTION_UP
                }) {
            boolean initial =
                    action == MotionEvent.ACTION_DOWN
                            || action == (MotionEvent.ACTION_POINTER_DOWN | second);
            float spread = space.width() * (initial == inward ? .40f : .10f);
            positions[0].x = space.centerX() - spread;
            positions[1].x = space.centerX() + spread;
            int count =
                    action == MotionEvent.ACTION_DOWN || action == MotionEvent.ACTION_UP ? 1 : 2;
            MotionEvent event =
                    MotionEvent.obtain(
                            down,
                            SystemClock.uptimeMillis(),
                            action,
                            count,
                            fingers,
                            positions,
                            0,
                            0,
                            1,
                            1,
                            0,
                            0,
                            android.view.InputDevice.SOURCE_TOUCHSCREEN,
                            0);
            automation.injectInputEvent(event, true);
            event.recycle();
        }
    }

    private Rect boardBounds(String visibleKey) {
        Rect key = screenBounds(visibleKey);
        Rect bounds = new Rect();
        runner.runOnMainSync(() -> {
            for (View root : android.view.inspector.WindowInspector.getGlobalWindowViews()) {
                java.util.ArrayDeque<View> views = new java.util.ArrayDeque<>();
                views.add(root);
                while (!views.isEmpty()) {
                    View view = views.remove();
                    if (view instanceof KeyboardBoard && view.isShown()) {
                        int[] xy = new int[2];
                        view.getLocationOnScreen(xy);
                        bounds.set(xy[0], xy[1], xy[0] + view.getWidth(), xy[1] + view.getHeight());
                        return;
                    }
                    if (view instanceof android.view.ViewGroup group)
                        for (int i = 0; i < group.getChildCount(); i++) views.add(group.getChildAt(i));
                }
            }
        });
        assertTrue(bounds.contains(key.centerX(), key.centerY()));
        return bounds;
    }

    private Rect visibleEditorFrame(SetupActivity activity) throws java.util.concurrent.TimeoutException {
        automation.waitForIdle(100, 5000);
        Rect frame = new Rect();
        runner.runOnMainSync(() -> activity.getWindow().getDecorView().getWindowVisibleDisplayFrame(frame));
        return frame;
    }

    private KeyboardService visibleKeyboard() {
        java.util.ArrayDeque<View> views = new java.util.ArrayDeque<>(
                android.view.inspector.WindowInspector.getGlobalWindowViews());
        while (!views.isEmpty()) {
            View view = views.remove();
            if (view instanceof KeyboardBoard && view.isShown()) return (KeyboardService) view.getContext();
            if (view instanceof android.view.ViewGroup group)
                for (int i = 0; i < group.getChildCount(); i++) views.add(group.getChildAt(i));
        }
        throw new AssertionError("Keyboard is hidden");
    }

    @Test
    public void shortcutDragAndDeleteSwipeFollowFinger() throws Exception {
        AccessibilityServiceInfo info=automation.getServiceInfo();
        info.flags|=AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS; automation.setServiceInfo(info);
        var context=runner.getTargetContext(); var prefs=context.getSharedPreferences("keyboard",0);
        boolean chinese=prefs.getBoolean("chinese",false), mini=prefs.getBoolean("mini",false);
        prefs.edit().putBoolean("chinese",false).putBoolean("mini",false).commit();
        Intent intent=new Intent(context,SetupActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TASK);
        SetupActivity activity=(SetupActivity)runner.startActivitySync(intent);
        try {
            assertTrue(find("Keyboard Playground").performAction(AccessibilityNodeInfo.ACTION_CLICK)); tap("Type here, or hold a letter to dictate"); find("Space");
            SystemClock.sleep(500); automation.waitForIdle(200,3000);
            Rect empty=screenBounds("Show shortcuts"); long down=SystemClock.uptimeMillis();
            Rect start=new Rect(empty); start.offsetTo(empty.left+empty.width()*3/4-empty.width()/2,empty.top);
            Rect moved=new Rect(start); moved.offset(-120,0);
            touch(down,MotionEvent.ACTION_DOWN,start); SystemClock.sleep(30); touch(down,MotionEvent.ACTION_MOVE,moved); SystemClock.sleep(50);
            runner.runOnMainSync(()->{
                try {
                    var field=KeyboardService.class.getDeclaredField("strip"); field.setAccessible(true);
                    android.view.ViewGroup strip=(android.view.ViewGroup)field.get(visibleKeyboard());
                    String debug="";
                    for(String name:new String[]{"downX","downY","empty","revealed","dragging","opening"}) {
                        var state=ShortcutStrip.class.getDeclaredField(name);state.setAccessible(true);debug+=name+"="+state.get(strip)+" ";
                    }
                    assertTrue("Shortcut row must exist before release: "+debug+" bounds="+empty+" start="+start+" moved="+moved,strip.getChildCount()>0);
                    assertTrue("Shortcut row should follow the finger before release",strip.getChildAt(0).getTranslationX()>0);
                } catch (ReflectiveOperationException e) { throw new AssertionError(e); }
            });
            touch(down,MotionEvent.ACTION_CANCEL,moved); SystemClock.sleep(220); find("Show shortcuts");
            revealShortcuts();
            for (char c:"Hello world".toCharArray()) tap(c==' '?"Space":String.valueOf(c));
            Rect delete=screenBounds("Delete"), left=new Rect(delete); left.offset(-180,0);
            down=SystemClock.uptimeMillis(); touch(down,MotionEvent.ACTION_DOWN,delete); touch(down,MotionEvent.ACTION_MOVE,left);
            runner.runOnMainSync(()->assertEquals("Hello world",((android.widget.EditText)activity.getCurrentFocus()).getText().toString()));
            touch(down,MotionEvent.ACTION_CANCEL,left);
            runner.runOnMainSync(()->assertEquals("Hello world",((android.widget.EditText)activity.getCurrentFocus()).getText().toString()));
            down=SystemClock.uptimeMillis(); touch(down,MotionEvent.ACTION_DOWN,delete); touch(down,MotionEvent.ACTION_MOVE,left); touch(down,MotionEvent.ACTION_UP,left);
            runner.runOnMainSync(()->assertEquals("Hello ",((android.widget.EditText)activity.getCurrentFocus()).getText().toString()));
            runner.runOnMainSync(()->{
                android.widget.TextView q=(android.widget.TextView)findView(visibleKeyboard().getWindow().getWindow().getDecorView(),"q");
                assertNotNull(q); assertEquals(21f,q.getTextSize()/q.getResources().getDisplayMetrics().scaledDensity,.1f);
            });
            try (var out=new java.io.FileOutputStream(new java.io.File(context.getExternalFilesDir(null),"keyboard-polish.png"))) {
                automation.takeScreenshot().compress(android.graphics.Bitmap.CompressFormat.PNG,100,out);
            }
        } finally { touch(SystemClock.uptimeMillis(),MotionEvent.ACTION_CANCEL,new Rect()); runner.runOnMainSync(activity::finish); prefs.edit().putBoolean("chinese",chinese).putBoolean("mini",mini).commit(); }
    }
    private View findView(View view,String label) {
        if (label.contentEquals(view.getContentDescription()==null?"":view.getContentDescription())) return view;
        if (view instanceof android.view.ViewGroup group) for(int i=0;i<group.getChildCount();i++) { View found=findView(group.getChildAt(i),label); if(found!=null)return found; }
        return null;
    }

    @Test
    public void snippetAndClipboardPillsInsertIntoEditor() throws Exception {
        AccessibilityServiceInfo info = automation.getServiceInfo();
        info.flags |= AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS;
        automation.setServiceInfo(info);
        var context = runner.getTargetContext();
        var prefs = context.getSharedPreferences("keyboard", 0);
        boolean mini = prefs.getBoolean("mini", false);
        boolean chinese = prefs.getBoolean("chinese", java.util.Locale.getDefault().getLanguage().equals("zh"));
        prefs.edit().putBoolean("mini", false).putBoolean("chinese", false).commit();
        var store = new Snippets(context);
        String abbr = "vv" + java.util.UUID.randomUUID().toString().substring(0, 6)
                .replaceAll("[0-9]", "z");
        String body = "First line\nSecond line";
        store.save(null, abbr, body);
        Snippets.Entry fixture = store.list().stream().filter(e -> e.abbreviation().equals(abbr)).findFirst().get();
        Intent intent = new Intent(context, SetupActivity.class);
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK);
        SetupActivity activity = (SetupActivity) runner.startActivitySync(intent);
        var manager = activity.getSystemService(android.content.ClipboardManager.class);
        var history = KeyboardService.class.getDeclaredField("clipboardHistory");
        history.setAccessible(true);
        ClipboardHistory[] previousHistory = new ClipboardHistory[1];
        android.content.ClipData[] previousClip = new android.content.ClipData[1];
        KeyboardService[] keyboard = new KeyboardService[1];
        String link = "https://example.com";
        try {
            assertTrue(find("Keyboard Playground").performAction(AccessibilityNodeInfo.ACTION_CLICK)); tap("Type here, or hold a letter to dictate");
            find("Space"); SystemClock.sleep(500);
            visibleEditorFrame(activity);
            tap("Letters or symbols");
            Rect frame = visibleEditorFrame(activity);
            revealShortcuts();
            runner.runOnMainSync(() -> {
                View header=(View)field(visibleKeyboard(),"strip");
                if(header instanceof android.view.ViewGroup group && group.getChildAt(0) instanceof android.widget.HorizontalScrollView scroll)
                    scroll.scrollTo(scroll.getChildAt(0).getWidth(),0);
                else if(header instanceof android.view.ViewGroup group && group.getChildAt(0) instanceof androidx.recyclerview.widget.RecyclerView list)
                    list.scrollToPosition(list.getAdapter().getItemCount()-1);
            });
            tap("Insert snippet " + abbr);
            find(body);
            assertEquals(frame, visibleEditorFrame(activity));
            tap("@");
            runner.runOnMainSync(() -> assertEquals(body + "@",
                    ((android.widget.EditText) activity.getCurrentFocus()).getText().toString()));
            tap("Insert snippet " + abbr);
            find(body + body);
            tap("Letters or symbols");
            runner.runOnMainSync(() -> {
                keyboard[0] = visibleKeyboard();
                previousClip[0] = manager.getPrimaryClip();
                try {
                    previousHistory[0] = (ClipboardHistory) history.get(keyboard[0]);
                    history.set(keyboard[0], new ClipboardHistory(new ClipboardHistory.Storage() {
                        public String read() { return "[]"; }
                        public void write(String value) {}
                    }));
                } catch (IllegalAccessException e) { throw new AssertionError(e); }
                manager.setPrimaryClip(android.content.ClipData.newPlainText("Keyboard test", link));
            });
            revealShortcuts();
            tap("Paste link: " + link);
            find(body + body + link);
            runner.runOnMainSync(() -> manager.setPrimaryClip(android.content.ClipData.newPlainText(
                    "Keyboard test", "Your verification code is 123456")));
            tap("Paste Code");
            find(body + body + link + "123456");
            assertEquals(frame, visibleEditorFrame(activity));
        } finally {
            if (previousHistory[0] != null) {
                runner.runOnMainSync(() -> {
                    if (previousClip[0] == null) manager.clearPrimaryClip();
                    else manager.setPrimaryClip(previousClip[0]);
                });
                runner.waitForIdleSync();
                runner.runOnMainSync(() -> {
                    try { history.set(keyboard[0], previousHistory[0]); }
                    catch (IllegalAccessException e) { throw new AssertionError(e); }
                });
            }
            runner.runOnMainSync(activity::finish);
            store.delete(fixture);
            prefs.edit().putBoolean("mini", mini).putBoolean("chinese", chinese).commit();
        }
    }

    @Test public void clipboardHistoryCapturesWhileHiddenAndReloadsOlderEntries() throws Exception {
        var info=automation.getServiceInfo(); info.flags|=AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS; automation.setServiceInfo(info);
        var context=runner.getTargetContext(); var prefs=context.getSharedPreferences("keyboard",0);
        boolean mini=prefs.getBoolean("mini",false),chinese=prefs.getBoolean("chinese",false);
        prefs.edit().putBoolean("mini",false).putBoolean("chinese",false).commit();
        SetupActivity activity=(SetupActivity)runner.startActivitySync(new Intent(context,SetupActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TASK));
        var manager=context.getSystemService(android.content.ClipboardManager.class);
        var storage=new ClipboardHistory.DeviceStorage(context,"clipboard-history-verification");
        var isolated=new ClipboardHistory(storage); isolated.clear();
        ClipboardHistory[] previous={null}; android.content.ClipData[] previousClip={null}; KeyboardService[] keyboard={null};
        var history=KeyboardService.class.getDeclaredField("clipboardHistory"); history.setAccessible(true);
        try {
            assertTrue(find("Keyboard Playground").performAction(AccessibilityNodeInfo.ACTION_CLICK)); tap("Type here, or hold a letter to dictate"); find("Space"); SystemClock.sleep(500);
            runner.runOnMainSync(() -> {
                keyboard[0]=visibleKeyboard(); previousClip[0]=manager.getPrimaryClip();
                try { previous[0]=(ClipboardHistory)history.get(keyboard[0]); history.set(keyboard[0],isolated); }
                catch(IllegalAccessException e) { throw new AssertionError(e); }
                keyboard[0].requestHideSelf(0);
            });
            SystemClock.sleep(500);
            runner.runOnMainSync(() -> assertFalse(keyboard[0].isInputViewShown()));
            for(int i=0;i<9;i++) {
                String clip="clipboard verification "+i;
                runner.runOnMainSync(() -> manager.setPrimaryClip(android.content.ClipData.newPlainText("Test",clip)));
                SystemClock.sleep(120);
            }
            runner.runOnMainSync(() -> {
                var sensitive=android.content.ClipData.newPlainText("Test","sensitive fixture");
                var extras=new android.os.PersistableBundle(); extras.putBoolean("android.content.extra.IS_SENSITIVE",true);
                sensitive.getDescription().setExtras(extras); manager.setPrimaryClip(sensitive);
            });
            SystemClock.sleep(150);
            var reloaded=new ClipboardHistory(storage);
            assertEquals(9,reloaded.items().size()); assertEquals("clipboard verification 0",reloaded.items().get(8));
            byte[] encrypted=java.nio.file.Files.readAllBytes(new java.io.File(context.getNoBackupFilesDir(),"clipboard-history-verification.bin").toPath());
            assertFalse(new String(encrypted,java.nio.charset.StandardCharsets.ISO_8859_1).contains("clipboard verification"));
            runner.runOnMainSync(() -> {
                try { history.set(keyboard[0],reloaded); } catch(IllegalAccessException e) { throw new AssertionError(e); }
                activity.getSystemService(android.view.inputmethod.InputMethodManager.class).showSoftInput(activity.getCurrentFocus(),android.view.inputmethod.InputMethodManager.SHOW_IMPLICIT);
            });
            find("Space"); SystemClock.sleep(500); revealShortcuts();
            runner.runOnMainSync(() -> {
                var strip=(android.view.ViewGroup)field(keyboard[0],"strip");
                var list=(androidx.recyclerview.widget.RecyclerView)strip.getChildAt(0);
                assertTrue(list.getAdapter().getItemCount()>=9); list.scrollToPosition(8);
            });
            tap("Paste text: clipboard verification 0"); find("clipboard verification 0");
        } finally {
            if(previous[0]!=null) {
                runner.runOnMainSync(() -> { if(previousClip[0]==null)manager.clearPrimaryClip();else manager.setPrimaryClip(previousClip[0]); });
                runner.waitForIdleSync();
                runner.runOnMainSync(() -> { try { history.set(keyboard[0],previous[0]); } catch(IllegalAccessException e) { throw new AssertionError(e); } });
            }
            isolated.clear(); runner.runOnMainSync(activity::finish);
            prefs.edit().putBoolean("mini",mini).putBoolean("chinese",chinese).commit();
        }
    }

    @Test
    public void composingCandidateSpaceAndCompactRoundTrip() throws Exception {
        AccessibilityServiceInfo service = automation.getServiceInfo();
        service.flags |= AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS;
        automation.setServiceInfo(service);
        android.content.SharedPreferences prefs =
                runner.getTargetContext().getSharedPreferences("keyboard", 0);
        boolean wasChinese =
                prefs.getBoolean(
                        "chinese", java.util.Locale.getDefault().getLanguage().equals("zh"));
        boolean wasMini = prefs.getBoolean("mini", false);
        prefs.edit().putBoolean("chinese", true).putBoolean("mini", false).commit();
        Intent intent = new Intent(runner.getTargetContext(), SetupActivity.class);
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK);
        SetupActivity activity = (SetupActivity) runner.startActivitySync(intent);
        try {
            runner.runOnMainSync(
                    () ->
                            activity.getWindow()
                                    .addFlags(
                                            android.view.WindowManager.LayoutParams
                                                    .FLAG_KEEP_SCREEN_ON));
            assertTrue(find("Keyboard Playground").performAction(AccessibilityNodeInfo.ACTION_CLICK)); tap("Type here, or hold a letter to dictate");
            find("Space");
            SystemClock.sleep(400);
            Rect idleFrame = visibleEditorFrame(activity);
            for (char c : "nihao".toCharArray()) tap(Character.toString(c));
            assertNotNull(find("你好"));
            int chineseCandidateHeight=screenBounds("你好").height();
            assertEquals(Math.round(44*activity.getResources().getDisplayMetrics().density),chineseCandidateHeight);
            assertEquals(idleFrame, visibleEditorFrame(activity));
            Rect candidate = screenBounds("你好");
            Rect pulled = new Rect(candidate); pulled.offset(0, Math.round(40*activity.getResources().getDisplayMetrics().density));
            long candidateDown=SystemClock.uptimeMillis();
            touch(candidateDown,MotionEvent.ACTION_DOWN,candidate);
            touch(candidateDown,MotionEvent.ACTION_MOVE,pulled);
            touch(candidateDown,MotionEvent.ACTION_UP,pulled);
            SystemClock.sleep(220);
            runner.runOnMainSync(() -> {
                try {
                    java.lang.reflect.Field f=KeyboardService.class.getDeclaredField("expanded"); f.setAccessible(true);
                    assertTrue("A pull starting on a candidate must expand without selecting it",f.getBoolean(visibleKeyboard()));
                } catch (ReflectiveOperationException e) { throw new AssertionError(e); }
            });
            assertEquals("Candidate expansion keeps editor inset stable",idleFrame,visibleEditorFrame(activity));
            tap("你好");
            tap("n");
            tap("i");
            Rect spaceHold=screenBounds("Space");
            long spaceDown=SystemClock.uptimeMillis();
            touch(spaceDown,MotionEvent.ACTION_DOWN,spaceHold);
            SystemClock.sleep(450);
            touch(spaceDown,MotionEvent.ACTION_UP,spaceHold);
            assertNotNull(find("你好你"));
            tap("Switch typing language");
            tap("x");
            assertNotNull(find("你好你x"));
            tap("Delete");
            assertNotNull(find("你好你"));
            pinchSpace(true);
            assertNotNull(find("Hold to dictate"));
            tap("Full keyboard");
            assertNotNull(find("q"));
            automation.waitForIdle(300, 3000);
            for (AccessibilityWindowInfo window : automation.getWindows())
                assertNull(match(window.getRoot(), "Toggle compact keyboard"));
            tap("h");
            tap("e");
            assertNotNull(find("he"));
            assertEquals("Chinese and English candidates use identical row heights",chineseCandidateHeight,screenBounds("he").height());
            SystemClock.sleep(180);
            try (var out=new java.io.FileOutputStream(new java.io.File(runner.getTargetContext().getExternalFilesDir(null),"keyboard-candidate-padding.png"))) {
                automation.takeScreenshot().compress(android.graphics.Bitmap.CompressFormat.PNG,100,out);
            }
            assertEquals(idleFrame, visibleEditorFrame(activity));
            tap("he");
            assertNotNull(find("你好你he "));
            assertEquals(idleFrame, visibleEditorFrame(activity));
            for (char c : "cat".toCharArray()) tap(Character.toString(c));
            tap("🐈");
            assertNotNull(find("你好你he 🐈"));
            press("Enter, ↵", 600);
            assertNotNull(find("你好你he 🐈\n"));
            tap("Letters or symbols");
            revealShortcuts();
            tap("Letters or symbols");
            Rect letters = boardBounds("Emoji");
            tap("Emoji");
            assertEquals(idleFrame, visibleEditorFrame(activity));
            assertEquals(letters, boardBounds("Back to letters"));
            tap("Back to letters");
            assertEquals(letters, boardBounds("Emoji"));
            assertNotNull(find("Space"));
            tap("Letters or symbols");
            Rect one = screenBounds("1");
            String[] beforeCancel={""};
            runner.runOnMainSync(() -> beforeCancel[0]=((android.widget.EditText)activity.getCurrentFocus()).getText().toString());
            long cancelledSymbol=SystemClock.uptimeMillis();
            touch(cancelledSymbol,MotionEvent.ACTION_DOWN,one);
            SystemClock.sleep(450);
            Rect outside=new Rect(one); outside.offset(0,-Math.round(180*activity.getResources().getDisplayMetrics().density));
            touch(cancelledSymbol,MotionEvent.ACTION_MOVE,outside);
            touch(cancelledSymbol,MotionEvent.ACTION_UP,outside);
            runner.runOnMainSync(() -> assertEquals(beforeCancel[0],((android.widget.EditText)activity.getCurrentFocus()).getText().toString()));
            long symbolDown = SystemClock.uptimeMillis();
            touch(symbolDown, MotionEvent.ACTION_DOWN, one);
            Rect half = new Rect(one);
            try {
                SystemClock.sleep(500);
                half = popupBounds("½");
                assertTrue("Symbol panel "+half+" vs key "+one, !half.isEmpty()
                        && Math.abs(half.bottom - one.top) <= 18);
                touch(symbolDown, MotionEvent.ACTION_MOVE, half);
            } finally { touch(symbolDown, MotionEvent.ACTION_UP, half); }
            runner.runOnMainSync(() -> assertTrue(((android.widget.EditText) activity.getCurrentFocus())
                    .getText().toString().endsWith("½")));
            tap("Letters or symbols");
            for (String label : new String[]{"q","l","m"}) checkPreview(label);
            String keys = "qwertyuiopasdfghjklzxcvbnm";
            for (char key : keys.toCharArray()) tap(String.valueOf(key));
            runner.runOnMainSync(() -> assertTrue(((android.widget.EditText) activity.getCurrentFocus())
                    .getText().toString().endsWith(keys)));
            Rect delete = screenBounds("Delete");
            Rect neighbor = screenBounds("n");
            long down = SystemClock.uptimeMillis();
            touch(down, MotionEvent.ACTION_DOWN, delete);
            try {
                SystemClock.sleep(500);
                Rect broom = popupBounds("Clear field");
                try (var out=new java.io.FileOutputStream(new java.io.File(runner.getTargetContext().getExternalFilesDir(null),"keyboard-delete-expanded.png"))) {
                    automation.takeScreenshot().compress(android.graphics.Bitmap.CompressFormat.PNG,100,out);
                }
                runner.runOnMainSync(()-> {
                    Object gesture=field(visibleKeyboard(),"activeGesture");
                    DeleteExpansion expansion=(DeleteExpansion)field(gesture,"deleteExpansion");
                    assertNotNull("Delete expands inside the IME",expansion);
                    assertEquals(1f,expansion.progress(),.03f);
                    assertTrue("Expanded face covers N, M and Delete",expansion.visibleBounds().width()>delete.width()+neighbor.width());
                });
                assertTrue("Broom "+broom+" vs neighbor "+neighbor, neighbor.contains(broom.centerX(), broom.centerY())
                        && Math.abs(broom.top-neighbor.top) <= 2);
                touch(down, MotionEvent.ACTION_MOVE, broom);
            } finally { touch(down, MotionEvent.ACTION_UP, delete); }
            runner.runOnMainSync(() -> assertEquals(0, ((android.widget.EditText) activity.getCurrentFocus()).length()));

        } finally {
            runner.runOnMainSync(activity::finish);
            prefs.edit().putBoolean("chinese", wasChinese).putBoolean("mini", wasMini).commit();
        }
    }
    @Test public void repeatedChinesePairIsSuggestedOnDevice() throws Exception {
        var info=automation.getServiceInfo();info.flags|=AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS;automation.setServiceInfo(info);
        var context=runner.getTargetContext();
        var prefs=context.getSharedPreferences("keyboard",0);
        // Never touch words a person taught this keyboard: skip when any pairs exist.
        org.junit.Assume.assumeFalse(new java.io.File(context.getNoBackupFilesDir(),"word-pairs.json").exists());
        boolean mini=prefs.getBoolean("mini",false), chinese=prefs.getBoolean("chinese",false),learning=prefs.getBoolean("pinyinLearning",true);
        prefs.edit().putBoolean("mini",false).putBoolean("chinese",true).putBoolean("pinyinLearning",true).commit();
        SetupActivity activity=(SetupActivity)runner.startActivitySync(new Intent(context,SetupActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TASK));
        try {
            assertTrue(find("Keyboard Playground").performAction(AccessibilityNodeInfo.ACTION_CLICK));tap("Type here, or hold a letter to dictate");find("Space");SystemClock.sleep(600);
            for(String word:new String[]{"nihao","shijie","nihao","shijie","nihao"}) {
                for(char c:word.toCharArray())tap(String.valueOf(c));
                tap("Space");SystemClock.sleep(150);
            }
            runner.runOnMainSync(()->assertEquals("你好世界你好世界你好",((android.widget.EditText)activity.getCurrentFocus()).getText().toString()));
            tap("世界");SystemClock.sleep(150);
            runner.runOnMainSync(()->assertEquals("你好世界你好世界你好世界",((android.widget.EditText)activity.getCurrentFocus()).getText().toString()));
            tap("Space");SystemClock.sleep(150);
            runner.runOnMainSync(()->assertEquals("你好世界你好世界你好世界 ",((android.widget.EditText)activity.getCurrentFocus()).getText().toString()));
        } finally {
            runner.runOnMainSync(activity::finish);prefs.edit().putBoolean("mini",mini).putBoolean("chinese",chinese).putBoolean("pinyinLearning",learning).commit();
            new java.io.File(context.getNoBackupFilesDir(),"word-pairs.json").delete();
        }
    }
    @Test public void automaticEnglishCorrectionAndUndoOnDevice() throws Exception {
        var info=automation.getServiceInfo();info.flags|=AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS;automation.setServiceInfo(info);
        var prefs=runner.getTargetContext().getSharedPreferences("keyboard",0);
        boolean mini=prefs.getBoolean("mini",false), chinese=prefs.getBoolean("chinese",false),automatic=prefs.getBoolean("automaticCorrection",true),spacing=prefs.getBoolean("smartSpacing",true);
        prefs.edit().putBoolean("mini",false).putBoolean("chinese",false).putBoolean("automaticCorrection",true).putBoolean("smartSpacing",false).commit();
        SetupActivity activity=(SetupActivity)runner.startActivitySync(new Intent(runner.getTargetContext(),SetupActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TASK));
        try {
            assertTrue(find("Keyboard Playground").performAction(AccessibilityNodeInfo.ACTION_CLICK));tap("Type here, or hold a letter to dictate");find("Space");SystemClock.sleep(600);
            runner.runOnMainSync(()-> {var edit=(android.widget.EditText)activity.getCurrentFocus();edit.setInputType(android.text.InputType.TYPE_CLASS_TEXT|android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE);activity.getSystemService(android.view.inputmethod.InputMethodManager.class).restartInput(edit);});
            SystemClock.sleep(500);
            for(String[] pair:new String[][]{{"whats","what's"},{"vuild","build"},{"recieve","receive"}}) {
                runner.runOnMainSync(()->((android.widget.EditText)activity.getCurrentFocus()).setText(""));SystemClock.sleep(100);
                for(char c:pair[0].toCharArray())tap(String.valueOf(c));tap("Space");SystemClock.sleep(120);
                runner.runOnMainSync(()->assertEquals(pair[1]+" ",((android.widget.EditText)activity.getCurrentFocus()).getText().toString()));
                tap("Delete");runner.runOnMainSync(()->assertEquals(pair[0],((android.widget.EditText)activity.getCurrentFocus()).getText().toString()));
                tap("Space");runner.runOnMainSync(()->assertEquals(pair[0]+" ",((android.widget.EditText)activity.getCurrentFocus()).getText().toString()));
            }
            runner.runOnMainSync(()->((android.widget.EditText)activity.getCurrentFocus()).setText(""));SystemClock.sleep(100);
            for(char c:"whats".toCharArray())tap(String.valueOf(c));tap("Letters or symbols");tap("!");SystemClock.sleep(100);
            runner.runOnMainSync(()->assertEquals("what's!",((android.widget.EditText)activity.getCurrentFocus()).getText().toString()));
            prefs.edit().putBoolean("automaticCorrection",false).commit();
            runner.runOnMainSync(()->((android.widget.EditText)activity.getCurrentFocus()).setText(""));SystemClock.sleep(100);
            for(char c:"vuild".toCharArray())tap(String.valueOf(c));tap("Space");
            runner.runOnMainSync(()->assertEquals("vuild ",((android.widget.EditText)activity.getCurrentFocus()).getText().toString()));
        } finally {runner.runOnMainSync(activity::finish);prefs.edit().putBoolean("mini",mini).putBoolean("chinese",chinese).putBoolean("automaticCorrection",automatic).putBoolean("smartSpacing",spacing).commit();}
    }

    @Test public void settingsStructureMatchesIos() throws Exception {
        var info=automation.getServiceInfo();info.flags|=AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS;automation.setServiceInfo(info);
        SetupActivity activity=(SetupActivity)runner.startActivitySync(new Intent(runner.getTargetContext(),SetupActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TASK));
        try {
            runner.runOnMainSync(()-> {
                android.view.ViewGroup form=(android.view.ViewGroup)field(activity,"form");
                int groups=0;
                for(int n=0;n<form.getChildCount();n++)if(form.getChildAt(n) instanceof com.google.android.material.card.MaterialCardView)groups++;
                assertEquals("Four iOS settings groups",4,groups);
                for(String label:new String[]{"Dictation Mode","Sentence Punctuation","Dictionary","System Keyboard Settings","Typing Settings","Snippet","Haptics","Keyboard Playground","Sync","Diagnostics"})
                    assertNotNull(label,findText(form,label));
                invoke(activity,"showPage",String.class,"Sync");
                for(String label:new String[]{"Syncing States","Syncing Options","Choose Profile","Create New Profile","Sync Now"})
                    assertNotNull(label,findText(form,label));
                assertEquals(new ConfigurationTransfer(activity, null).linked(), findText(form,"Sync Now").isEnabled());
                invoke(activity,"showPage",String.class,"Snippet");
                assertNotNull(findText(form,"Saved snippets"));
                activity.onBackPressed();
                assertNotNull(findText(form,"Voice Input"));
                invoke(activity,"showPage",String.class,"Haptics");
                assertNotNull(findText(form,"Test tap"));
                assertNull(findText(form,"Customize haptics"));
            });

        } finally {runner.runOnMainSync(activity::finish);}
    }
    private View findText(View view,String text) {
        if(view instanceof android.widget.TextView label && text.contentEquals(label.getText()))return view;
        if(view instanceof android.view.ViewGroup group)for(int i=0;i<group.getChildCount();i++) {View found=findText(group.getChildAt(i),text);if(found!=null)return found;}
        return null;
    }

    @Test public void enterAndLanguageDesignMatchIosRoles() throws Exception {
        var info=automation.getServiceInfo(); info.flags|=AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS; automation.setServiceInfo(info);
        var prefs=runner.getTargetContext().getSharedPreferences("keyboard",0);
        boolean mini=prefs.getBoolean("mini",false),chinese=prefs.getBoolean("chinese",false);
        prefs.edit().putBoolean("mini",false).putBoolean("chinese",false).commit();
        SetupActivity activity=(SetupActivity)runner.startActivitySync(new Intent(runner.getTargetContext(),SetupActivity.class)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TASK));
        try {
            assertTrue(find("Keyboard Playground").performAction(AccessibilityNodeInfo.ACTION_CLICK)); tap("Type here, or hold a letter to dictate"); find("Space"); SystemClock.sleep(500);
            assertEquals("Return uses 2.5 visible letter-key widths",2.5f,(float)screenBounds("Enter, ↵").width()/screenBounds("Q").width(),.03f);
            runner.runOnMainSync(() -> {
                var keyboard=visibleKeyboard();
                Keycap language=(Keycap)field(keyboard,"languageKey");
                assertTrue((boolean)field(language,"languageLegend"));
                try { var toggle=KeyboardService.class.getDeclaredMethod("switchLanguage"); toggle.setAccessible(true); toggle.invoke(keyboard); }
                catch(ReflectiveOperationException error) { throw new AssertionError(error); }
                language=(Keycap)field(keyboard,"languageKey");
                assertTrue("Language emphasis should animate",((android.animation.ValueAnimator)field(language,"languageAnimation")).isRunning());
            });
            SystemClock.sleep(220);
            runner.runOnMainSync(() -> {
                assertEquals(1f,(float)field(field(visibleKeyboard(),"languageKey"),"chineseEmphasis"),.01f);
                var editor=(android.widget.EditText)activity.getCurrentFocus();
                editor.setSingleLine(true);
                editor.setImeOptions(android.view.inputmethod.EditorInfo.IME_ACTION_SEND);
                activity.getSystemService(android.view.inputmethod.InputMethodManager.class).restartInput(editor);
            });
            find("Enter, Send"); SystemClock.sleep(300);
            runner.runOnMainSync(() -> {
                var keyboard=visibleKeyboard(); Keycap enter=(Keycap)field(keyboard,"returnKey");
                boolean dark=(enter.getResources().getConfiguration().uiMode & android.content.res.Configuration.UI_MODE_NIGHT_MASK)==android.content.res.Configuration.UI_MODE_NIGHT_YES;
                assertEquals("Submit icon is inverted",dark?android.graphics.Color.BLACK:android.graphics.Color.WHITE,enter.getCurrentTextColor());
                var face=(android.graphics.drawable.GradientDrawable)((android.graphics.drawable.RippleDrawable)enter.getBackground()).getDrawable(0);
                assertEquals("Submit face is inverted",dark?android.graphics.Color.WHITE:android.graphics.Color.BLACK,face.getColor().getDefaultColor());
                assertEquals("Action key uses a symbol", "", enter.getText().toString());
                assertNotNull(field(enter,"icon"));
                try {
                    var compact=KeyboardService.class.getDeclaredMethod("setCompact",boolean.class); compact.setAccessible(true); compact.invoke(keyboard,true);
                } catch(ReflectiveOperationException error) { throw new AssertionError(error); }
                Keycap miniEnter=(Keycap)field(keyboard,"returnKey");
                assertEquals("",miniEnter.getText().toString());
                assertNotNull(field(miniEnter,"icon"));
            });
        } finally { runner.runOnMainSync(activity::finish); prefs.edit().putBoolean("mini",mini).putBoolean("chinese",chinese).commit(); }
    }

    @Test public void snippetCandidatesPreserveDefaultAndReplaceOnlyOwnedWord() throws Exception {
        var info=automation.getServiceInfo(); info.flags|=AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS; automation.setServiceInfo(info);
        var context=runner.getTargetContext(); var prefs=context.getSharedPreferences("keyboard",0);
        boolean mini=prefs.getBoolean("mini",false), chinese=prefs.getBoolean("chinese",false);
        prefs.edit().putBoolean("mini",false).putBoolean("chinese",false).commit();
        var store=new Snippets(context);
        String abbr="vv"+java.util.UUID.randomUUID().toString().substring(0,6).replaceAll("[0-9]","z");
        String content="fixture@example.invalid";
        store.save(null,abbr,content);
        Snippets.Entry fixture=store.list().stream().filter(e->e.abbreviation().equals(abbr)).findFirst().get();
        SetupActivity activity=(SetupActivity)runner.startActivitySync(new Intent(context,SetupActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TASK));
        try {
            assertTrue(find("Keyboard Playground").performAction(AccessibilityNodeInfo.ACTION_CLICK)); tap("Type here, or hold a letter to dictate"); find("Space");
            for (boolean zh : new boolean[]{false,true}) {
                runner.runOnMainSync(()->{
                    var editor=(android.widget.EditText)activity.getCurrentFocus(); editor.setText("lead "); editor.setSelection(editor.length());
                    prefs.edit().putBoolean("chinese",zh).commit();
                    activity.getSystemService(android.view.inputmethod.InputMethodManager.class).restartInput(editor);
                });
                find("Space"); SystemClock.sleep(250);
                for(char c:abbr.toCharArray()) tapCharacter(String.valueOf(c));
                runner.runOnMainSync(()-> {
                    var keyboard=visibleKeyboard();
                    assertEquals("Language mode",zh,(boolean)field(keyboard,"chinese"));
                    assertEquals("Typed abbreviation in "+(zh?"Chinese":"English"),abbr,(String)field(keyboard,zh?"spelling":"englishWord"));
                    assertNotNull("Loaded snippet in "+(zh?"Chinese":"English"),Snippets.match((java.util.List<Snippets.Entry>)field(keyboard,"snippetList"),abbr));
                    try {
                        var capture=KeyboardService.class.getDeclaredMethod("destination",boolean.class); capture.setAccessible(true);
                        assertNotNull("Owned destination in "+(zh?"Chinese":"English"),capture.invoke(keyboard,zh));
                    } catch(ReflectiveOperationException error) { throw new AssertionError(error); }
                });
                try { find("Insert snippet "+abbr); }
                catch(AssertionError error) { throw new AssertionError("Missing snippet candidate in "+(zh?"Chinese":"English"),error); }
                runner.runOnMainSync(()-> {
                    var keyboard=visibleKeyboard();
                    View strip=(View)field(keyboard,"strip");
                    assertNotNull("Snippet supplements normal candidates",strip);
                });
                tap("Insert snippet "+abbr);
                runner.runOnMainSync(()->assertEquals("lead "+content,((android.widget.EditText)activity.getCurrentFocus()).getText().toString()));
            }
            runner.runOnMainSync(()->{
                var editor=(android.widget.EditText)activity.getCurrentFocus(); editor.setText("lead "); editor.setSelection(editor.length());
                prefs.edit().putBoolean("chinese",false).commit();
                activity.getSystemService(android.view.inputmethod.InputMethodManager.class).restartInput(editor);
            });
            find("Space"); SystemClock.sleep(250);
            for(char c:"teh".toCharArray()) tapCharacter(String.valueOf(c));
            tap("Space");
            runner.runOnMainSync(()->assertEquals("lead teh ",((android.widget.EditText)activity.getCurrentFocus()).getText().toString()));
        } finally {
            runner.runOnMainSync(activity::finish); store.delete(fixture);
            prefs.edit().putBoolean("mini",mini).putBoolean("chinese",chinese).commit();
        }
    }

    private Keycap characterKey(View root, String label) {
        if (root instanceof Keycap key && label.contentEquals(key.getContentDescription())) return key;
        if (root instanceof android.view.ViewGroup group) for(int i=0;i<group.getChildCount();i++) {
            Keycap key=characterKey(group.getChildAt(i),label); if(key!=null) return key;
        }
        return null;
    }
    private void tapCharacter(String label) {
        Rect bounds=new Rect();
        runner.runOnMainSync(()->{
            Keycap key=characterKey(visibleKeyboard().getWindow().getWindow().getDecorView(),label);
            assertNotNull("Character key",key); int[] xy=new int[2]; key.getLocationOnScreen(xy);
            bounds.set(xy[0],xy[1],xy[0]+key.getWidth(),xy[1]+key.getHeight());
        });
        long now=SystemClock.uptimeMillis(); touch(now,MotionEvent.ACTION_DOWN,bounds); touch(now,MotionEvent.ACTION_UP,bounds);
        runner.waitForIdleSync(); SystemClock.sleep(100);
    }

    private Object field(Object object, String name) {
        try { var f=object.getClass().getDeclaredField(name); f.setAccessible(true); return f.get(object); }
        catch (ReflectiveOperationException e) { throw new AssertionError(e); }
    }

    @Test public void dictationHeaderTracksUntilReleaseAndAllLegendsFade() throws Exception {
        var info=automation.getServiceInfo();info.flags|=AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS;automation.setServiceInfo(info);
        var prefs=runner.getTargetContext().getSharedPreferences("keyboard",0);
        boolean mini=prefs.getBoolean("mini",false),chinese=prefs.getBoolean("chinese",false);
        prefs.edit().putBoolean("mini",false).putBoolean("chinese",false).commit();
        SetupActivity activity=(SetupActivity)runner.startActivitySync(new Intent(runner.getTargetContext(),SetupActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TASK));
        try {
            assertTrue(find("Keyboard Playground").performAction(AccessibilityNodeInfo.ACTION_CLICK));tap("Type here, or hold a letter to dictate");find("Space");SystemClock.sleep(600);
            for(int zone:new int[]{0,1}) {
                SystemClock.sleep(400);
                Rect source=screenBounds("Q"), target=new Rect();
                long down=SystemClock.uptimeMillis();touch(down,MotionEvent.ACTION_DOWN,source);SystemClock.sleep(80);
                final int[] calls={0};
                runner.runOnMainSync(()-> {
                    KeyboardService service=visibleKeyboard();Object gesture=field(service,"activeGesture");assertNotNull("Touch must reach a settled keyboard",gesture);
                    View key=(View)field(gesture,"key");key.removeCallbacks((Runnable)field(gesture,"holdAction"));
                    setField(gesture,"consumed",true);setField(gesture,"dictating",true);setField(gesture,"heldId",field(service,"voiceId"));
                    setField(service,"voiceReleased",false);
                    setField(service,"voice",new Dictation(){void stop(){calls[0]++;}void cancel(){calls[0]++;}});
                    invoke(service,"updateVoiceLevel",float.class,.6f);
                    try {
                        var refresh = KeyboardService.class.getDeclaredMethod("refreshStrip");
                        refresh.setAccessible(true); refresh.invoke(service);
                    } catch (ReflectiveOperationException e) { throw new AssertionError(e); }
                    View strip = (View) field(service,"strip");
                    int[] origin = new int[2]; strip.getLocationOnScreen(origin);
                    int x = origin[0] + strip.getWidth() * (2*zone+1) / 4;
                    target.set(x-1,origin[1],x+1,origin[1]+strip.getHeight());
                });
                SystemClock.sleep(180);
                runner.runOnMainSync(()-> {
                    KeyboardService service=visibleKeyboard();View board=(View)field(service,"board");
                    for(String label:new String[]{"Q","Letters or symbols","Switch typing language","Shift","Emoji"}) {
                        Keycap cap=(Keycap)findView(board,label);assertNotNull(label,cap);
                        assertEquals(label,0f,(float)field(cap,"legendAlpha"),.03f);
                    }
                    for(String role:new String[]{"deleteKey","returnKey"}) assertEquals(0f,(float)field(field(service,role),"legendAlpha"),.03f);
                });
                touch(down,MotionEvent.ACTION_MOVE,target);SystemClock.sleep(80);
                runner.runOnMainSync(()-> {
                    assertEquals(zone,(int)field(visibleKeyboard(),"activeZone"));
                    assertEquals(0,calls[0]);
                });
                touch(down,MotionEvent.ACTION_UP,target);SystemClock.sleep(80);
                runner.runOnMainSync(()-> {
                    assertEquals(-1,(int)field(visibleKeyboard(),"activeZone"));
                    assertEquals(1,calls[0]);
                    assertFalse((boolean)field(visibleKeyboard(),"sendAfter"));
                    assertEquals(zone == 0,(boolean)field(visibleKeyboard(),"translateAfter"));
                    invoke(visibleKeyboard(),"cancelVoice",boolean.class,true);
                });
            }
        } finally {
            touch(SystemClock.uptimeMillis(),MotionEvent.ACTION_CANCEL,new Rect());
            runner.runOnMainSync(activity::finish);prefs.edit().putBoolean("mini",mini).putBoolean("chinese",chinese).commit();
        }
    }
    private void setField(Object object,String name,Object value) {
        try {var f=object.getClass().getDeclaredField(name);f.setAccessible(true);f.set(object,value);}
        catch(ReflectiveOperationException e){throw new AssertionError(e);}
    }
    private void invoke(Object object,String name,Class<?> type,Object value) {
        try {var m=object.getClass().getDeclaredMethod(name,type);m.setAccessible(true);m.invoke(object,value);}
        catch(ReflectiveOperationException e){throw new AssertionError(e);}
    }

    @Test public void voiceLightingPaintsAndCancelsOnDevice() throws Exception {
        var info=automation.getServiceInfo(); info.flags |= AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS; automation.setServiceInfo(info);
        var prefs=runner.getTargetContext().getSharedPreferences("keyboard",0);
        boolean mini=prefs.getBoolean("mini",false), chinese=prefs.getBoolean("chinese",false);
        prefs.edit().putBoolean("mini",false).putBoolean("chinese",false).commit();
        SetupActivity activity=(SetupActivity)runner.startActivitySync(new Intent(runner.getTargetContext(),SetupActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TASK));
        Keycap[] key={null}; int[] resting={0}, lit={0};
        try {
            assertTrue(find("Keyboard Playground").performAction(AccessibilityNodeInfo.ACTION_CLICK)); tap("Type here, or hold a letter to dictate"); find("Space"); SystemClock.sleep(500);
            runner.runOnMainSync(() -> {
                key[0]=(Keycap)findView((View)field(visibleKeyboard(),"board"),"T"); assertNotNull(key[0]);
                resting[0]=keyPixel(key[0]); key[0].setVoice(true,.65f);
            });
            SystemClock.sleep(180);
            runner.runOnMainSync(() -> {
                assertEquals(.65f,(float)field(key[0],"amplitude"),.02f);
                assertEquals(0f,(float)field(key[0],"legendAlpha"),.02f);
                lit[0]=keyPixel(key[0]); assertNotEquals("Meter must change actual key pixels",resting[0],lit[0]);
                key[0].setVoice(true,.9f); key[0].setVoice(false,0);
            });
            SystemClock.sleep(220);
            runner.runOnMainSync(() -> {
                assertEquals(0f,(float)field(key[0],"amplitude"),0);
                assertEquals(1f,(float)field(key[0],"legendAlpha"),.02f);
                assertEquals(resting[0],keyPixel(key[0]));
            });
        } finally {
            runner.runOnMainSync(() -> { if(key[0]!=null)key[0].setVoice(false,0); activity.finish(); });
            prefs.edit().putBoolean("mini",mini).putBoolean("chinese",chinese).commit();
        }
    }
    private int keyPixel(Keycap key) {
        var bitmap=android.graphics.Bitmap.createBitmap(key.getWidth(),key.getHeight(),android.graphics.Bitmap.Config.ARGB_8888);
        key.draw(new android.graphics.Canvas(bitmap));
        int pixel=bitmap.getPixel(key.getWidth()/2,key.getHeight()/4); bitmap.recycle(); return pixel;
    }

    /** Explicit opt-in: uses the real phone mic; never generates or plays audio. */
    @Test public void liveDictationAnimationLifecycle() throws Exception {
        org.junit.Assume.assumeTrue("Requires explicit microphone test opt-in",
            "true".equals(InstrumentationRegistry.getArguments().getString("liveDictation")));
        var info=automation.getServiceInfo();
        info.flags |= AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS; automation.setServiceInfo(info);
        var prefs=runner.getTargetContext().getSharedPreferences("keyboard",0);
        boolean mini=prefs.getBoolean("mini",false), chinese=prefs.getBoolean("chinese",false);
        prefs.edit().putBoolean("mini",false).putBoolean("chinese",false).commit();
        Intent intent=new Intent(runner.getTargetContext(),SetupActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_CLEAR_TASK);
        SetupActivity activity=(SetupActivity)runner.startActivitySync(intent);
        Rect letter=new Rect(); long down=0;
        boolean[] micLive={false}, partial={false}, composing={false}; float[] maximum={0}, rawMaximum={0}; int[] samples={0}; float[] paintMaximum={0}; android.graphics.Bitmap[] frame={null};
        try {
            assertTrue(find("Keyboard Playground").performAction(AccessibilityNodeInfo.ACTION_CLICK)); tap("Type here, or hold a letter to dictate"); find("Space"); SystemClock.sleep(600);
            letter=screenBounds("Q"); down=SystemClock.uptimeMillis();
            touch(down,MotionEvent.ACTION_DOWN,letter);
            SystemClock.sleep(650);
            for (int n=0;n<Integer.parseInt(InstrumentationRegistry.getArguments().getString("liveSamples","200"));n++) {
                runner.runOnMainSync(() -> {
                    KeyboardService service=visibleKeyboard();
                    assertNotNull("Dictation must remain active during the hold; status="+field(service,"notice"),field(service,"voice"));
                    Object timing=field(service,"dictationTiming");
                    if(timing!=null) {
                        var record=(org.json.JSONObject)field(timing,"record");
                        micLive[0] |= record.has("micLive"); partial[0] |= record.has("firstText");
                    }
                    composing[0] |= ((android.widget.EditText)activity.getCurrentFocus()).length()>0;
                    rawMaximum[0]=Math.max(rawMaximum[0],(float)field(service,"voiceInputLevel"));
                    KeyboardBoard board=(KeyboardBoard)field(service,"board");
                    Keycap key=(Keycap)findView(board,"Q");
                    assertNotNull(key); assertTrue((boolean)field(key,"listening"));
                    assertEquals("Letter legends fade while recording",0f,(float)field(key,"legendAlpha"),.02f);
                    maximum[0]=Math.max(maximum[0],(float)field(service,"voiceLevel")); samples[0]++;
                    Keycap center=(Keycap)findView(board,"T");
                    float paint=(float)field(center,"amplitude");
                    if (paint>paintMaximum[0]) {
                        paintMaximum[0]=paint;
                        if(frame[0]!=null) frame[0].recycle();
                        frame[0]=android.graphics.Bitmap.createBitmap(board.getWidth(),board.getHeight(),android.graphics.Bitmap.Config.ARGB_8888);
                        android.graphics.Canvas canvas=new android.graphics.Canvas(frame[0]);
                        canvas.clipRect(0,((View)field(service,"strip")).getBottom(),board.getWidth(),board.getHeight());
                        board.draw(canvas); // Only keys, never the host editor or candidate text.
                    }
                    assertEquals("Typing geometry stays stable",1f,key.getScaleY(),0);
                });
                SystemClock.sleep(100);
            }
            touch(down,MotionEvent.ACTION_UP,letter); SystemClock.sleep(250);
            runner.runOnMainSync(() -> {
                KeyboardBoard board=(KeyboardBoard)field(visibleKeyboard(),"board");
                Keycap key=(Keycap)findView(board,"Q");
                assertNotNull(key); assertFalse((boolean)field(key,"listening"));
                assertEquals(1f,(float)field(key,"legendAlpha"),.02f);
                assertEquals(0f,(float)field(key,"amplitude"),0);
            });
            assertTrue("Real microphone delivered PCM",micLive[0]);
            if(frame[0]!=null) {
                try(var out=new java.io.FileOutputStream(new java.io.File(runner.getTargetContext().getExternalFilesDir(null),"keyboard-live-keys.png"))) {
                    frame[0].compress(android.graphics.Bitmap.CompressFormat.PNG,100,out);
                } finally { frame[0].recycle(); frame[0]=null; }
            }
            android.os.Bundle result=new android.os.Bundle();
            result.putString("stream","Live mic animation: samples="+samples[0]+", maximumNormalizedLevel="+maximum[0]+", maximumInputLevel="+rawMaximum[0]+", renderedKeyLevel="+paintMaximum[0]+", micLive="+micLive[0]+", partialReceived="+partial[0]+", editorStreaming="+composing[0]+"\n");
            runner.sendStatus(0,result);
            if ("true".equals(InstrumentationRegistry.getArguments().getString("requireSpeech"))) {
                assertTrue("Speech must illuminate a rendered center key",paintMaximum[0]>.05f);
                assertTrue("Live recognition must reach the editor before release",partial[0] && composing[0]);
            }

        } finally {
            android.os.Bundle diagnostics=new android.os.Bundle();
            diagnostics.putString("stream","Live meter diagnostics: samples="+samples[0]+", input="+rawMaximum[0]+", envelope="+maximum[0]+", paint="+paintMaximum[0]+", partial="+partial[0]+", editor="+composing[0]+"\n");
            runner.sendStatus(0,diagnostics);
            touch(down,MotionEvent.ACTION_CANCEL,letter);
            runner.runOnMainSync(() -> {
                try { var cancel=KeyboardService.class.getDeclaredMethod("cancelVoice",boolean.class); cancel.setAccessible(true); cancel.invoke(visibleKeyboard(),false); }
                catch (ReflectiveOperationException e) { throw new AssertionError(e); }
                finally { activity.finish(); }
            });
            prefs.edit().putBoolean("mini",mini).putBoolean("chinese",chinese).commit();
        }
    }

}
