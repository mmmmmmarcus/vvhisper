package app.vvhisper.keyboard;

import static org.junit.Assert.*;
import android.os.Looper;
import android.view.View;
import android.view.MotionEvent;
import android.widget.TextView;
import androidx.test.core.app.ApplicationProvider;
import java.time.Duration;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;
import org.robolectric.Shadows;
import org.robolectric.util.ReflectionHelpers;

@RunWith(RobolectricTestRunner.class)
@Config(sdk=35)
public class KeyboardMotionTest {
    @Test public void translationUsesOnlySpokenTextAndSeparateInstructions() throws Exception {
        for (String speech : new String[]{"你好", "Hello"}) {
            var request = DictationPolisher.request(speech, "synthetic", java.util.List.of("private entry"), true);
            var buffer = new okio.Buffer();
            request.body().writeTo(buffer);
            var messages = new org.json.JSONObject(buffer.readUtf8()).getJSONArray("messages");
            assertEquals(2, messages.length());
            assertTrue(messages.getJSONObject(0).getString("content").contains("Translate Chinese"));
            assertEquals(speech, messages.getJSONObject(1).getString("content"));
        }
    }

    @Test public void voiceReleaseZonesAreConfinedToTheHeader() {
        for (int width : new int[]{320, 390, 800}) {
            assertEquals(0, KeyboardService.zoneAt(0,24,width,48));
            assertEquals(0, KeyboardService.zoneAt(width/2f-1,24,width,48));
            assertEquals(1, KeyboardService.zoneAt(width/2f,24,width,48));
            assertEquals(1, KeyboardService.zoneAt(width-1,24,width,48));
            assertEquals(-1, KeyboardService.zoneAt(width/2f,48,width,48));
            assertEquals(-1, KeyboardService.zoneAt(width,24,width,48));
            assertEquals(-1, KeyboardService.zoneAt(0,0,width,0));
        }
    }

    @Test public void onlyLetterAndGapDictationUseFastHold() {
        assertEquals(200, KeyboardService.holdDelayMillis("letter",false));
        assertEquals(200, KeyboardService.holdDelayMillis("Delete",true));
        assertEquals(250, KeyboardService.holdDelayMillis("Hold to dictate",false));
        for (String kind : new String[]{"Space","Delete","action","symbol"})
            assertEquals(380, KeyboardService.holdDelayMillis(kind,false));
    }

    private void touch(KeyboardBoard board, int action, long time, float... xs) {
        MotionEvent.PointerProperties[] ids = new MotionEvent.PointerProperties[xs.length];
        MotionEvent.PointerCoords[] points = new MotionEvent.PointerCoords[xs.length];
        for (int i = 0; i < xs.length; i++) {
            ids[i] = new MotionEvent.PointerProperties();
            ids[i].id = i;
            points[i] = new MotionEvent.PointerCoords();
            points[i].x = xs[i]; points[i].y = 50;
        }
        MotionEvent event = MotionEvent.obtain(0,time,action,xs.length,ids,points,0,0,1,1,0,0,0,0);
        try { board.dispatchTouchEvent(event); } finally { event.recycle(); }
    }

    @Test public void overlappingThumbsReplayOnceInDownOrderButPinchesDoNotType() {
        android.content.Context context = ApplicationProvider.getApplicationContext();
        KeyboardBoard board = new KeyboardBoard(context, mode -> {});
        board.canReplay = () -> true;
        board.setOrientation(1);
        board.addView(new View(context), 200, 0);
        KeyboardRow row = new KeyboardRow(context);
        board.addView(row, 200, 100);
        StringBuilder typed = new StringBuilder();
        for (String label : new String[]{"a","b"}) {
            Keycap key = new Keycap(context,label,0,"",0,22,true);
            key.setClickable(true);
            key.rollover = () -> typed.append(label);
            row.addView(key, new android.widget.LinearLayout.LayoutParams(0,100,1));
        }
        board.measure(View.MeasureSpec.makeMeasureSpec(200,View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(100,View.MeasureSpec.EXACTLY));
        board.layout(0,0,200,100);
        int down = MotionEvent.ACTION_POINTER_DOWN | (1 << MotionEvent.ACTION_POINTER_INDEX_SHIFT);
        int up = MotionEvent.ACTION_POINTER_UP | (1 << MotionEvent.ACTION_POINTER_INDEX_SHIFT);
        touch(board,MotionEvent.ACTION_DOWN,0,50);
        touch(board,down,30,50,150);
        touch(board,up,55,50,150);
        touch(board,down,78,50,150);
        touch(board,MotionEvent.ACTION_POINTER_UP,95,50,150);
        touch(board,MotionEvent.ACTION_UP,110,150);
        assertEquals("abb",typed.toString());
        touch(board,MotionEvent.ACTION_DOWN,0,50);
        touch(board,down,30,50,150);
        touch(board,MotionEvent.ACTION_MOVE,45,95,105);
        touch(board,up,55,95,105);
        touch(board,MotionEvent.ACTION_UP,80,95);
        assertEquals("abb",typed.toString());
    }

    @Test public void quietPhoneSpeechRemainsVisibleWithoutLightingDigitalSilence() {
        assertEquals(0f,VoiceLevel.fromRms(0),0);
        assertEquals(0f,VoiceLevel.fromRms(.0001),0);
        assertEquals(0f,VoiceLevel.fromRms(Double.NaN),0);
        // Observed speech reached only .035 on the old RMS*8 visual meter.
        assertTrue(VoiceLevel.fromRms(.035/8)>.25f);
        assertTrue(VoiceLevel.fromRms(.02)>VoiceLevel.fromRms(.035/8));
        assertEquals(1f,VoiceLevel.fromRms(1),0);
    }
    @Test public void interruptedVoiceFadeRestoresLegendsWithoutLateRevival() {
        Keycap key=new Keycap(ApplicationProvider.getApplicationContext(),"q",0,"1",0xff000000,22,true);
        key.setVoice(true,.8f);
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(60));
        key.setVoice(false,0);
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(200));
        assertEquals(1f,(float)ReflectionHelpers.getField(key,"legendAlpha"),.01f);
        assertFalse((boolean)ReflectionHelpers.getField(key,"listening"));
        assertEquals(0f,(float)ReflectionHelpers.getField(key,"amplitude"),0);
    }
    @Test public void cancelledPinchRestoresGeometryWithoutCommittingMode() {
        int[] commits={0};
        KeyboardBoard board=new KeyboardBoard(ApplicationProvider.getApplicationContext(),value->commits[0]++);
        board.setOrientation(1);
        TextView row=new TextView(board.getContext()); board.addView(row,300,50);
        board.measure(View.MeasureSpec.makeMeasureSpec(300,View.MeasureSpec.EXACTLY),View.MeasureSpec.makeMeasureSpec(240,View.MeasureSpec.EXACTLY));
        board.layout(0,0,300,240);
        ReflectionHelpers.callInstanceMethod(board,"modeProgress",ReflectionHelpers.ClassParameter.from(float.class,.5f));
        assertEquals(240,board.getMeasuredHeight()); assertEquals(1f,row.getScaleY(),0);
        assertTrue(row.getAlpha()<1);
        board.cancelModeGesture();
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(250));
        assertEquals(0,commits[0]); assertEquals(1f,row.getAlpha(),0); assertEquals(0f,row.getTranslationY(),0);
    }
}
