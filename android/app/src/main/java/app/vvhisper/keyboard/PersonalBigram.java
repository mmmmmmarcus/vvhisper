package app.vvhisper.keyboard;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.*;
import java.util.concurrent.*;
import java.util.function.Consumer;
import org.json.*;

/**
 * Whole Pinyin commits, not words harvested from the surrounding document.
 * Entries are in recency order, which also breaks ties between equal counts.
 */
final class PersonalBigram {
    static final int LIMIT = 1024;
    private record Pair(String first, String next, int count) {}
    private final ArrayList<Pair> pairs = new ArrayList<>();
    private int resetToken;
    int resetToken() { return resetToken; }

    static boolean accepts(String word) {
        return word != null && !word.isEmpty() && word.getBytes(StandardCharsets.UTF_8).length <= 48
                && word.codePoints().allMatch(c -> c >= 0x3400 && c <= 0x4DBF || c >= 0x4E00 && c <= 0x9FFF
                        || c >= 0x20000 && c <= 0x2FA1F);
    }
    void reset(int token) {
        if (token <= resetToken) return;
        pairs.clear(); resetToken = token;
    }
    void learn(String first, String next) {
        if (!accepts(first) || !accepts(next)) return;
        int count = 0;
        for (int i = 0; i < pairs.size(); i++) {
            Pair pair = pairs.get(i);
            if (pair.first.equals(first) && pair.next.equals(next)) { count = pair.count; pairs.remove(i); break; }
        }
        pairs.add(0, new Pair(first, next, Math.min(255, count + 1)));
        if (pairs.size() > LIMIT) pairs.remove(pairs.size() - 1);
    }
    /** A pair chosen once may be an accident; suggest it from the second time. */
    List<String> suggestions(String word) {
        return pairs.stream().filter(pair -> pair.first.equals(word) && pair.count >= 2)
                .sorted(Comparator.comparingInt(Pair::count).reversed()).limit(3).map(Pair::next).collect(java.util.stream.Collectors.toList());
    }

    byte[] encode() throws JSONException {
        JSONArray rows = new JSONArray();
        for (Pair pair : pairs) rows.put(new JSONArray().put(pair.first).put(pair.next).put(pair.count));
        return new JSONObject().put("resetToken", resetToken).put("pairs", rows).toString().getBytes(StandardCharsets.UTF_8);
    }
    static PersonalBigram decode(byte[] data) throws JSONException {
        JSONObject root = new JSONObject(new String(data, StandardCharsets.UTF_8));
        PersonalBigram value = new PersonalBigram();
        value.resetToken = root.getInt("resetToken");
        JSONArray rows = root.getJSONArray("pairs");
        for (int i = 0; i < Math.min(LIMIT, rows.length()); i++) {
            JSONArray row = rows.getJSONArray(i);
            if (accepts(row.getString(0)) && accepts(row.getString(1)))
                value.pairs.add(new Pair(row.getString(0), row.getString(1), Math.max(1, Math.min(255, row.getInt(2)))));
        }
        return value;
    }

    /** One file in no-backup storage. A single thread orders reads, clears and updates. */
    static final class Store {
        private static final ExecutorService IO = Executors.newSingleThreadExecutor();
        private static PersonalBigram model;
        private final File file;
        Store(Context context) { file = new File(context.getNoBackupFilesDir(), "word-pairs.json"); }

        /** Learns previous → word when both are given, then reports what usually follows word. */
        void update(int token, String previous, String word, Consumer<List<String>> done) {
            Handler main = new Handler(Looper.getMainLooper());
            IO.execute(() -> {
                List<String> choices = process(token, previous, word);
                if (done != null) main.post(() -> done.accept(choices));
            });
        }
        private List<String> process(int token, String previous, String word) {
            try {
                if (model == null) {
                    try { model = file.exists() ? decode(Files.readAllBytes(file.toPath())) : new PersonalBigram(); }
                    catch (JSONException damaged) { model = new PersonalBigram(); }
                }
                boolean clearing = token > model.resetToken;
                model.reset(token);
                boolean learning = previous != null && word != null && !clearing;
                if (learning) model.learn(previous, word);
                if (clearing || learning) write(model.encode());
                return word == null ? List.of() : model.suggestions(word);
            } catch (IOException | JSONException unavailable) {
                model = null; // Unreadable is not empty. Load again next time.
                return List.of();
            }
        }
        private void write(byte[] data) throws IOException {
            android.util.AtomicFile atomic = new android.util.AtomicFile(file);
            FileOutputStream stream = atomic.startWrite();
            try { stream.write(data); atomic.finishWrite(stream); }
            catch (IOException error) { atomic.failWrite(stream); throw error; }
        }
        /** Tests only: forget the process-wide copy and wait for queued work. */
        static void reload() throws Exception { IO.submit(() -> model = null).get(); }
    }
}
