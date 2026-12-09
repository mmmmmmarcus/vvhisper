package app.vvhisper.keyboard;
import static org.junit.Assert.*;
import org.junit.Test;
import java.util.*;
import java.nio.file.*;
import org.json.JSONObject;

@org.junit.runner.RunWith(org.robolectric.RobolectricTestRunner.class)
@org.robolectric.annotation.Config(sdk=35)
public class EnglishAutocorrectionTest {
    private Map<String,Integer> words() throws Exception {
        var json=new JSONObject(new String(Files.readAllBytes(java.nio.file.Paths.get("../../ios/Shared/EnglishFrequencies.json")),java.nio.charset.StandardCharsets.UTF_8));
        Map<String,Integer> result=new HashMap<>();for(var it=json.keys();it.hasNext();){String key=it.next();result.put(key,json.getInt(key));}return result;
    }
    @Test public void sharedCorpusCorrectsCommonSlipsAndProtectsRealWords() throws Exception {
        var lexicon=words();
        assertEquals("what's",EnglishAutocorrection.replacement("whats","",lexicon));
        assertEquals("build",EnglishAutocorrection.replacement("vuild","",lexicon));
        assertEquals("Build",EnglishAutocorrection.replacement("Vuild","",lexicon));
        assertEquals("receive",EnglishAutocorrection.replacement("recieve","",lexicon));
        for(String word:List.of("build","guild","nooks","cant","ill","id","were","well","VUILD","vvhisper","xqzpt"))assertNull(word,EnglishAutocorrection.replacement(word,"",lexicon));
        assertNull(EnglishAutocorrection.replacement("Vuild","contact ",lexicon));
        assertNull(EnglishAutocorrection.replacement("vuild","你好 ",lexicon));
    }
    @Test public void ambiguityRequiresClearFrequencyMargin() {
        assertNull(EnglishAutocorrection.replacement("vuild","",Map.of("build",4000,"guild",3000)));
        assertEquals("build",EnglishAutocorrection.replacement("vuild","",Map.of("build",20000,"guild",3000)));
    }
}
