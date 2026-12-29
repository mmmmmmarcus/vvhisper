package app.vvhisper.keyboard;

import static org.junit.Assert.*;
import static org.robolectric.Shadows.shadowOf;
import android.os.Looper;
import androidx.test.core.app.ApplicationProvider;
import java.util.*;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class) @Config(sdk = 35)
public class PersonalBigramTest {
    @Test public void suggestsOnlyRepeatedPairsByCountThenRecency() {
        PersonalBigram model = new PersonalBigram();
        model.learn("你好", "世界");
        assertTrue(model.suggestions("你好").isEmpty());
        model.learn("你好", "世界");
        assertEquals(List.of("世界"), model.suggestions("你好"));
        for (String next : new String[]{"朋友", "朋友", "朋友", "老师", "老师", "同学", "同学"}) model.learn("你好", next);
        assertEquals(List.of("朋友", "同学", "老师"), model.suggestions("你好"));
    }
    @Test public void rejectsTextThatIsNotAHanWord() {
        for (String word : new String[]{"", "hello", "你好。", "A股", "😀", "你 好", "好".repeat(17)}) assertFalse(word, PersonalBigram.accepts(word));
        assertTrue(PersonalBigram.accepts("世界"));
    }
    @Test public void limitDropsTheOldestAndResetClearsOnce() throws Exception {
        PersonalBigram model = new PersonalBigram();
        model.learn("旧", "词"); model.learn("旧", "词");
        for (int i = 0; i < PersonalBigram.LIMIT; i++) model.learn("新", new String(Character.toChars(0x4E00 + i)));
        assertTrue(model.suggestions("旧").isEmpty());
        model.learn("你", "好"); model.learn("你", "好");
        model = PersonalBigram.decode(model.encode());
        assertEquals(List.of("好"), model.suggestions("你"));
        model.reset(1); assertTrue(model.suggestions("你").isEmpty());
        model.learn("你", "好"); model.learn("你", "好"); model.reset(1);
        assertEquals(List.of("好"), model.suggestions("你"));
    }
    @Test public void storeSurvivesRestartAndAppliesClear() throws Exception {
        PersonalBigram.Store.reload();
        var store = new PersonalBigram.Store(ApplicationProvider.getApplicationContext());
        List<List<String>> seen = new ArrayList<>();
        store.update(0, "你好", "世界", null); store.update(0, "你好", "世界", null);
        PersonalBigram.Store.reload();
        store.update(0, null, "你好", seen::add);
        store.update(1, null, null, null);
        PersonalBigram.Store.reload();
        store.update(1, null, "你好", seen::add);
        PersonalBigram.Store.reload(); shadowOf(Looper.getMainLooper()).idle();
        assertEquals(List.of(List.of("世界"), List.of()), seen);
    }
}
