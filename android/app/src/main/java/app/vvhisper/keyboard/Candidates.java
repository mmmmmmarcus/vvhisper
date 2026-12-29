package app.vvhisper.keyboard;

import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;

import java.io.*;
import java.util.*;

/** Shared Rime Chinese engine, with auxiliary English and emoji lookups. */
final class Candidates {
    private volatile SQLiteDatabase db;
    private volatile RimeEngine rime;
    private final Set<String> english = new HashSet<>();

    void open(Context context) throws IOException {
        openAuxiliaryLexicon(context);
        try {
            RimeEngine engine = new RimeEngine();
            engine.open(context);
            rime = engine;
            engine.setPersonalized(personalized); // The field may have changed while loading.
        } catch (Exception | LinkageError error) {
            throw new IOException("Pinyin engine unavailable", error);
        }
    }

    void openAuxiliaryLexicon(Context context) throws IOException {
        try(var stream=context.getAssets().open("EnglishFrequencies.json")) {
            var bytes=new ByteArrayOutputStream();byte[] block=new byte[4096];for(int n;(n=stream.read(block))!=-1;)bytes.write(block,0,n);
            var json=new org.json.JSONObject(new String(bytes.toByteArray(),java.nio.charset.StandardCharsets.UTF_8));
            Map<String,Integer> loaded=new HashMap<>();for(var it=json.keys();it.hasNext();){String word=it.next();loaded.put(word,json.getInt(word));}
            frequencies=Map.copyOf(loaded);
        } catch(org.json.JSONException error) {throw new IOException("English lexicon unavailable",error);}

        File dir = context.getNoBackupFilesDir();
        File file =
                new File(
                        dir, "pinyin-" + context.getApplicationInfo().sourceDir.hashCode() + ".db");
        if (!file.exists()) {
            File tmp = File.createTempFile("dict", ".tmp", dir);
            try (InputStream in = context.getAssets().open("pinyin.db");
                    OutputStream out = new FileOutputStream(tmp)) {
                byte[] block = new byte[65536];
                for (int n; (n = in.read(block)) != -1; ) out.write(block, 0, n);
            }
            if (!tmp.renameTo(file)) throw new IOException("Installing keyboard dictionary");
        }
        try (BufferedReader reader =
                new BufferedReader(
                        new InputStreamReader(context.getAssets().open("EnglishWords.txt")))) {
            for (String line; (line = reader.readLine()) != null; )
                if (!line.startsWith("#")) english.add(line.trim());
        }
        db =
                SQLiteDatabase.openDatabase(
                        file.getPath(),
                        null,
                        SQLiteDatabase.OPEN_READONLY | SQLiteDatabase.NO_LOCALIZED_COLLATORS);
        File[] old =
                dir.listFiles(
                        (d, n) ->
                                n.startsWith("pinyin-")
                                        && n.endsWith(".db")
                                        && !n.equals(file.getName()));
        if (old != null) for (File stale : old) stale.delete();
    }

    private List<String> exact(String spelling, int limit) {
        List<String> result = new ArrayList<>();
        try (Cursor c =
                db.rawQuery(
                        "SELECT word FROM words WHERE spelling=? ORDER BY weight DESC LIMIT ?",
                        new String[] {spelling, Integer.toString(limit)})) {
            while (c.moveToNext()) result.add(c.getString(0));
        }
        return result;
    }

    List<String> emojiSuggestions(List<String> queries) {
        if (db == null) return Collections.emptyList();
        Set<String> result = new LinkedHashSet<>();
        for (String query : queries.subList(0, Math.min(6, queries.size()))) {
            if (query.length() > 80) continue;
            try (Cursor c = db.rawQuery("SELECT glyph FROM emoji WHERE keyword=? ORDER BY rank",
                    new String[]{query.toLowerCase(Locale.ROOT).trim()})) {
                while (c.moveToNext() && result.size() < 3) result.add(c.getString(0));
            }
            if (result.size() == 3) break;
        }
        return new ArrayList<>(result);
    }

    private Map<String,Integer> frequencies = Map.of();
    String automaticCorrection(String word,String prefix) { return EnglishAutocorrection.replacement(word,prefix,frequencies); }
    boolean isEnglish(String text) { return english.contains(text.toLowerCase(Locale.ROOT)); }
    String correctEnglish(String original) {
        String automatic=automaticCorrection(original, "");if(automatic!=null)return automatic;
        String lower = original.toLowerCase(Locale.ROOT);
        Map<String, String> contractions = Map.of("im", "I'm", "ive", "I've", "ill", "I'll", "id", "I'd", "dont", "don't", "cant", "can't", "wont", "won't", "isnt", "isn't", "youre", "you're", "thats", "that's");
        if (contractions.containsKey(lower)) return contractions.get(lower);
        if (original.length() < 4 || original.length() > 32 || !original.matches("[a-zA-Z]+") || isEnglish(lower)
                || original.equals(original.toUpperCase(Locale.ROOT)) || db == null || !exact(lower, 1).isEmpty()) return original;
        String match = null;
        for (String word : english) if (oneSlip(lower, word)) {
            if (match != null) return original;
            match = word;
        }
        if (match == null) return original;
        return Character.isUpperCase(original.charAt(0)) ? Character.toUpperCase(match.charAt(0)) + match.substring(1) : match;
    }
    static boolean oneSlip(String a, String b) {
        if (Math.abs(a.length() - b.length()) > 1 || a.equals(b)) return false;
        for (int i = 0; i < a.length(); i++) {
            if ((a.substring(0, i) + a.substring(i + 1)).equals(b)) return true;
            if (i + 1 < a.length() && (a.substring(0, i) + a.charAt(i + 1) + a.charAt(i) + a.substring(i + 2)).equals(b)) return true;
        }
        if (a.length() < b.length()) return oneSlip(b, a);
        if (a.length() != b.length()) return false;
        int differences = 0;
        for (int i = 0; i < a.length(); i++) if (a.charAt(i) != b.charAt(i)) differences++;
        return differences == 1;
    }
    List<String> lookup(String spelling, java.util.function.Supplier<String> before) {
        RimeEngine engine = rime;
        return engine == null ? Collections.singletonList(spelling) : engine.lookup(spelling, before);
    }
    String preedit(String fallback) {
        RimeEngine engine = rime;
        return engine == null || engine.preedit().isEmpty() ? fallback : engine.preedit();
    }
    RimeEngine.Selection choose(String spelling, String word) {
        RimeEngine engine = rime;
        return engine == null ? new RimeEngine.Selection(word, "", "") : engine.choose(spelling, word);
    }
    List<String> morePinyin() { return rime == null ? List.of() : rime.more(); }
    private volatile boolean personalized = true;
    /** False in fields that ask keyboards not to learn, such as private browsing. */
    void setPersonalized(boolean allowed) {
        personalized = allowed;
        RimeEngine engine = rime;
        if (engine != null) engine.setPersonalized(allowed);
    }
    void resetPinyin() { if (rime != null) rime.reset(); }

    List<String> completions(String prefix) {
        if (db == null) return Collections.emptyList();
        String lower = prefix.toLowerCase(Locale.ROOT);
        ArrayList<String> matches = new ArrayList<>();
        for (String word : english)
            if (word.startsWith(lower) && !word.equals(lower)) matches.add(word);
        matches.sort(
                Comparator.comparingInt(String::length).thenComparing(Comparator.naturalOrder()));
        return matches.subList(0, Math.min(2, matches.size()));
    }

    void close() {
        if (rime != null) { rime.close(); rime = null; }
        if (db != null) db.close();
    }
}
