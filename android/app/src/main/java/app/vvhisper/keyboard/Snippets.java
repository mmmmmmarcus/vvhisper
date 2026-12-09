package app.vvhisper.keyboard;

import android.content.Context;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import org.json.JSONArray;
import org.json.JSONObject;

/** Both settings and the IME run in the same process. Lock each read/validate/replace transaction. */
final class Snippets {
    record Entry(String id, String revision, String abbreviation, String content) {}
    private final ClipboardHistory.Storage storage;
    private static final Object lock = new Object();
    Snippets(Context context) { storage = new ClipboardHistory.DeviceStorage(context, "snippets"); }
    List<Entry> list() {
        synchronized (lock) {
            try {
                JSONArray rows = new JSONArray(storage.read());
                List<Entry> result = new ArrayList<>();
                for (int i=0; i<rows.length(); i++) {
                    JSONObject row = rows.getJSONObject(i);
                    result.add(new Entry(row.getString("id"), row.getString("revision"), row.getString("abbreviation"), row.getString("content")));
                }
                return result;
            } catch (Exception e) { throw new IllegalStateException("Could not read snippets."); }
        }
    }
    static Entry match(List<Entry> entries, String token) {
        if (!token.matches("[A-Za-z0-9_]+")) return null;
        for (Entry entry : entries) if (entry.abbreviation().equalsIgnoreCase(token)) return entry;
        return null;
    }
    void save(Entry original, String abbreviation, String content) {
        if (!abbreviation.matches("[A-Za-z0-9_]+")) throw new IllegalArgumentException("Use letters, digits or underscores, without @.");
        if (content.trim().isEmpty()) throw new IllegalArgumentException("Enter snippet content.");
        synchronized (lock) {
            List<Entry> rows = list();
            for (Entry other : rows) if (!other.equals(original) && other.abbreviation.equalsIgnoreCase(abbreviation))
                throw new IllegalArgumentException("That abbreviation is already used.");
            String revision = UUID.randomUUID().toString();
            Entry entry = new Entry(original == null ? revision : original.id, revision, abbreviation, content);
            if (original == null) rows.add(entry);
            else rows.set(index(rows, original), entry);
            write(rows);
        }
    }
    void delete(Entry entry) {
        synchronized (lock) {
            List<Entry> rows = list();
            rows.remove(index(rows, entry));
            write(rows);
        }
    }
    org.json.JSONArray exportProfile() throws Exception {
        synchronized (lock) { return new org.json.JSONArray(storage.read()); }
    }
    void importProfile(org.json.JSONArray values) throws Exception {
        java.util.HashSet<String> ids = new java.util.HashSet<>(), names = new java.util.HashSet<>();
        List<Entry> rows = new ArrayList<>();
        for (int i = 0; i < values.length(); i++) {
            var row = values.getJSONObject(i);
            String id = row.getString("id"), revision = row.getString("revision"), name = row.getString("abbreviation"), content = row.getString("content");
            UUID.fromString(id); UUID.fromString(revision);
            if (!name.matches("[A-Za-z0-9_]+") || content.trim().isEmpty() || !ids.add(id) || !names.add(name.toLowerCase(java.util.Locale.ROOT))) throw new IllegalArgumentException();
            rows.add(new Entry(id, revision, name, content));
        }
        synchronized (lock) { write(rows); }
    }
    private int index(List<Entry> rows, Entry entry) {
        int index = rows.indexOf(entry);
        if (index < 0) throw new IllegalStateException("Snippet changed. Reopen it to edit.");
        return index;
    }
    private void write(List<Entry> rows) {
        try {
            JSONArray encoded = new JSONArray();
            for (Entry e : rows) encoded.put(new JSONObject().put("id",e.id).put("revision",e.revision)
                    .put("abbreviation",e.abbreviation).put("content",e.content));
            storage.write(encoded.toString());
        } catch (Exception e) { throw new IllegalStateException("Could not save snippets."); }
    }
}
