package app.vvhisper.keyboard;

import static org.junit.Assert.*;
import android.content.Context;
import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.Test;
import java.io.*;
import java.util.*;

public class RimeParityTest {
    /** Fixture order must not depend on words an earlier test chose. */
    @org.junit.Before public void staticTyping() { configure(false, false); }
    private static void configure(boolean learning, boolean fuzzy) {
        InstrumentationRegistry.getInstrumentation().getTargetContext().getSharedPreferences("keyboard",0).edit()
                .putBoolean("pinyinLearning",learning).putBoolean("fuzzyPinyin",fuzzy).commit();
    }
    private static void requestClear() {
        var prefs=InstrumentationRegistry.getInstrumentation().getTargetContext().getSharedPreferences("typing-learning",0);
        prefs.edit().putInt("pinyinLearningReset",prefs.getInt("pinyinLearningReset",0)+1).commit();
    }
    /** Build a word one character at a time, as a user teaching the keyboard a name. */
    private static String compose(RimeEngine engine,String spelling,String word) {
        engine.reset(); String remaining=spelling, committed="";
        for(int i=0;i<word.length();i++) {
            engine.lookup(remaining);
            String character=word.substring(i,i+1);
            List<String> choices=engine.more();
            assertTrue(character,choices.contains(character));
            RimeEngine.Selection step=engine.choose(remaining,character);
            committed+=step.committed(); remaining=step.remaining();
        }
        assertEquals("",remaining); engine.reset();
        return committed;
    }
    @Test public void learningMixedWordsFuzzyAndClear() throws Exception {
        String name="费浩霖", spelling="feihaolin";
        requestClear(); configure(true,false);
        RimeEngine engine=new RimeEngine(); engine.open(InstrumentationRegistry.getInstrumentation().getTargetContext());
        try {
            assertNotEquals(name,engine.lookup(spelling).get(0));
            assertEquals(name,compose(engine,spelling,name));
            assertEquals(name,engine.lookup(spelling).get(0));
            // Off ignores learned words without deleting them; settings apply between words.
            engine.reset(); configure(false,false);
            assertNotEquals(name,engine.lookup(spelling).get(0));
            assertEquals(name,compose(engine,spelling,name));
            assertNotEquals(name,engine.lookup(spelling).get(0));
            engine.reset(); configure(true,false);
            assertEquals(name,engine.lookup(spelling).get(0));
            engine.reset(); requestClear();
            assertNotEquals(name,engine.lookup(spelling).get(0));

            engine.reset(); assertEquals("T恤",engine.lookup("txu").get(0));
            engine.reset(); assertTrue(engine.lookup("agu").contains("A股"));
            engine.reset(); assertEquals("氛围编程",engine.lookup("fenweibiancheng").get(0));
            engine.reset(); assertFalse(engine.lookup("zisi").contains("只是"));
            engine.reset(); configure(false,true);
            assertTrue(engine.lookup("zisi").contains("只是"));
        } finally { engine.close(); requestClear(); configure(false,false); }
    }
    @Test public void candidateOrderMatchesActualIosLibrary() throws Exception {
        Context app=InstrumentationRegistry.getInstrumentation().getTargetContext();
        RimeEngine engine=new RimeEngine(); engine.open(app);
        long worst=0;
        try(BufferedReader reader=new BufferedReader(new InputStreamReader(
                InstrumentationRegistry.getInstrumentation().getContext().getAssets().open("rime-ios-candidates.tsv"),java.nio.charset.StandardCharsets.UTF_8))) {
            int count=0;
            for(String line;(line=reader.readLine())!=null;) {
                String[] fields=line.split("\t"); engine.reset();
                long start=System.nanoTime(); engine.lookup(fields[0]); worst=Math.max(worst,System.nanoTime()-start);
                List<String> expected=Arrays.asList(fields).subList(1,fields.length);
                assertEquals(fields[0],expected,engine.nativeCandidates().subList(0,expected.size())); count++;
            }
            assertEquals(24,count);
        } finally { engine.close(); }
        android.util.Log.i("VvhisperRimeTest","worstFixtureMilliseconds="+worst/1_000_000);
    }
    @Test public void multiErrorSuggestionsMatchIosWithoutReplacingDefault() throws Exception {
        RimeEngine engine=new RimeEngine(); engine.open(InstrumentationRegistry.getInstrumentation().getTargetContext());
        try {
            for(String[] fixture:new String[][]{{"woxhfiaole","我知道了"},{"meiyouwrnit","没有问题"},{"xirxirni","谢谢你"},{"drngyixoa","等一下"},{"meiyowentti","没有问题"}}) {
                engine.reset(); List<String> choices=engine.lookup(fixture[0]);
                assertTrue(fixture[0],choices.subList(0,Math.min(5,choices.size())).contains(fixture[1]));
                assertNotEquals(fixture[0],fixture[1],choices.get(0));
                RimeEngine.Selection chosen=engine.choose(fixture[0],fixture[1]);
                assertEquals(fixture[1],chosen.committed()); assertEquals("",chosen.remaining());
            }
        } finally { engine.close(); }
    }
    @Test public void correctionSelectionPagingAndReset() throws Exception {
        RimeEngine engine=new RimeEngine(); engine.open(InstrumentationRegistry.getInstrumentation().getTargetContext());
        try {
            for(String[] fixture:new String[][]{{"zhdiao","知道"},{"wozhdiao","我知道"},{"nihoa","你好"},{"huanyaun","还原"}}) {
                engine.reset(); List<String> words=engine.lookup(fixture[0]);
                assertEquals(fixture[0],fixture[1],words.get(0));
                RimeEngine.Selection result=engine.choose(fixture[0],words.get(0));
                assertEquals(fixture[1],result.committed()); assertEquals("",result.remaining());
            }
            engine.reset(); assertEquals("我知道了",engine.lookup("wozhidaole").get(0));
            engine.reset(); assertTrue(engine.lookup("zoucha").contains("走查"));
            engine.reset(); engine.lookup("shi");
            List<String> choices=engine.more(); assertTrue(choices.size()>32);
            RimeEngine.Selection distant=engine.choose("shi",choices.get(36));
            assertEquals(choices.get(36),distant.committed()); assertEquals("",distant.remaining());
            engine.reset(); engine.lookup("nihao");
            assertTrue(engine.nativeCandidates().contains("你"));
            RimeEngine.Selection prefix=engine.choose("nihao","你");
            assertEquals("",prefix.committed()); assertFalse(prefix.remaining().isEmpty());
            engine.lookup(prefix.remaining());
            assertTrue(engine.preedit().startsWith("你"));
            RimeEngine.Selection rest=engine.choose(prefix.remaining(),engine.nativeCandidates().get(0));
            assertTrue(rest.committed().startsWith("你")); assertEquals("",rest.remaining());
            engine.reset(); assertEquals("你好",engine.lookup("nihao").get(0));
            String sentence = "nihao".repeat(15);
            String first = engine.lookup(sentence).get(0);
            assertEquals("你好".repeat(15), first);
            assertEquals(first, engine.choose(sentence, first).committed());
            engine.reset();
            assertEquals("v你好你好你好你好", engine.lookup("v" + "nihao".repeat(4)).get(0));
        } finally { engine.close(); }
    }
}
