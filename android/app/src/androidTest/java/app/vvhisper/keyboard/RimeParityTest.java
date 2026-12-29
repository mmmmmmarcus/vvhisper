package app.vvhisper.keyboard;

import static org.junit.Assert.*;
import android.content.Context;
import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.Test;
import java.io.*;
import java.util.*;

public class RimeParityTest {
    /** Fixture order must not depend on words an earlier test chose. */
    @org.junit.Before public void staticTyping() {
        var prefs=InstrumentationRegistry.getInstrumentation().getTargetContext().getSharedPreferences("keyboard",0);
        savedLearning=prefs.getBoolean("pinyinLearning",true); savedFuzzy=prefs.getBoolean("fuzzyPinyin",false);
        savedGrammar=prefs.getBoolean("sentencePrediction",true);
        configure(false, false); grammar(true);
    }
    private boolean savedLearning, savedFuzzy, savedGrammar;
    @org.junit.After public void restoreTyping() { configure(savedLearning, savedFuzzy); grammar(savedGrammar); }
    private static void grammar(boolean on) {
        InstrumentationRegistry.getInstrumentation().getTargetContext().getSharedPreferences("keyboard",0).edit()
                .putBoolean("sentencePrediction",on).commit();
    }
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
    @Test public void sentencePredictionRanksByContextAndTurnsOff() throws Exception {
        RimeEngine engine=new RimeEngine(); engine.open(InstrumentationRegistry.getInstrumentation().getTargetContext());
        try {
            for(String[] pair:new String[][]{{"chengdukejiguan","成都科技馆"},{"woyounengshuohuale","我又能说话了"},{"dangnongduguogaoshi","当浓度过高时"}}) {
                engine.reset(); assertEquals(pair[0],pair[1],engine.lookup(pair[0]).get(0));
            }
            engine.reset(); grammar(false);
            assertNotEquals("成都科技馆",engine.lookup("chengdukejiguan").get(0));
            engine.reset(); grammar(true);
            assertEquals("成都科技馆",engine.lookup("chengdukejiguan").get(0));
        } finally { engine.close(); }
    }
    @Test public void previousCommitIsContextOnlyWhenStillBeforeCaret() throws Exception {
        RimeEngine engine=new RimeEngine(); engine.open(InstrumentationRegistry.getInstrumentation().getTargetContext());
        try {
            String fresh=engine.lookup("nage").get(0); assertNotEquals("哪个",fresh);
            for(String before:new String[]{"我想请你推荐","别处的文字",""}) {
                engine.reset(); assertEquals("推荐",engine.lookup("tuijian").get(0));
                assertEquals("推荐",engine.choose("tuijian","推荐").committed());
                String next=null;
                for(int i=1;i<=4;i++) next=engine.lookup("nage".substring(0,i),()->before).get(0);
                assertEquals(before,before.endsWith("推荐")?"哪个":fresh,next);
            }
        } finally { engine.close(); }
    }
    /** Key-by-key timing on this device, as typed. Reported, with a loose bound for hangs. */
    @Test public void typingLatencyWithGrammarModel() throws Exception {
        RimeEngine engine=new RimeEngine();
        long opened=System.nanoTime(); engine.open(InstrumentationRegistry.getInstrumentation().getTargetContext());
        opened=System.nanoTime()-opened;
        try {
            for(boolean on:new boolean[]{true,false,true}) {
                engine.reset(); grammar(on);
                ArrayList<Long> times=new ArrayList<>();
                for(String text:new String[]{"woxiangbazhegewenjianfageini","mingtianxiawusandiankaihui","zhegegongnengyijingzuohaole","womenkeyishiyixia","tashuodehuawotingbudong"}) {
                    engine.reset();
                    for(int i=1;i<=text.length();i++) { long t=System.nanoTime(); engine.lookup(text.substring(0,i)); times.add(System.nanoTime()-t); }
                }
                Collections.sort(times);
                android.os.Debug.MemoryInfo memory=new android.os.Debug.MemoryInfo(); android.os.Debug.getMemoryInfo(memory);
                android.util.Log.i("VvhisperRimeTest","grammar="+on+" openMs="+opened/1_000_000+" keys="+times.size()+" medianMs="+times.get(times.size()/2)/1e6
                        +" p95Ms="+times.get(times.size()*95/100)/1e6+" maxMs="+times.get(times.size()-1)/1e6+" "+memory.getMemoryStats());
                assertTrue(times.get(times.size()*95/100)<1_000_000_000L);
            }
        } finally { engine.close(); }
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
            assertEquals(32,count);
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
