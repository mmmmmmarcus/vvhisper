package app.vvhisper.keyboard;

import static org.junit.Assert.*;
import android.os.Looper;
import android.view.View;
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
