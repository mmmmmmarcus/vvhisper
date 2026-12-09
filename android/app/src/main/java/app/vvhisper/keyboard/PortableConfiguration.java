package app.vvhisper.keyboard;

import android.content.Context;
import org.json.JSONObject;

/** Shared with the Apple apps: only explicit, validated portable values are applied. */
final class PortableConfiguration {
    static final int MAX_BYTES = 4194304;
    final Boolean polish, punctuation;
    final String seed, ark;
    JSONObject profile = new JSONObject(), credentials = new JSONObject();
    PortableConfiguration(Boolean polish, Boolean punctuation, String seed, String ark) {
        this.polish = polish; this.punctuation = punctuation; this.seed = seed; this.ark = ark;
    }
    static PortableConfiguration decode(byte[] data) throws Exception {
        if (data.length > MAX_BYTES) throw new IllegalArgumentException();
        JSONObject root = new JSONObject(new String(data, java.nio.charset.StandardCharsets.UTF_8));
        if (!"vvhisper".equals(root.opt("format")) || !(root.opt("version") instanceof Number)
                || (((Number)root.get("version")).doubleValue() != 1 && ((Number)root.get("version")).doubleValue() != 2)) throw new IllegalArgumentException();
        JSONObject settings = root.getJSONObject("settings");
        JSONObject keys = root.has("credentials") && !root.isNull("credentials") ? root.getJSONObject("credentials") : new JSONObject();
        PortableConfiguration value = new PortableConfiguration(bool(settings, "polishDictation"), bool(settings, "sentencePunctuation"),
                key(keys, "seedASR"), key(keys, "polishing"));
        key(keys, "openAI"); key(keys, "computerUse");
        value.credentials = keys;
        if (root.has("profile")) value.profile = root.getJSONObject("profile");
        if (value.profile.has("dictionary")) {
            var words = value.profile.getJSONArray("dictionary");
            if (words.length() > 10000) throw new IllegalArgumentException();
            for (int i = 0; i < words.length(); i++) if (!(words.get(i) instanceof String) || words.getString(i).length() > 1024) throw new IllegalArgumentException();
        }
        return value;
    }
    private static Boolean bool(JSONObject object, String name) throws Exception {
        if (!object.has(name) || object.isNull(name)) return null;
        Object value = object.get(name); if (!(value instanceof Boolean)) throw new IllegalArgumentException();
        return (Boolean)value;
    }
    private static String key(JSONObject object, String name) throws Exception {
        if (!object.has(name) || object.isNull(name)) return null;
        Object value = object.get(name); if (!(value instanceof String)) throw new IllegalArgumentException();
        String key = (String)value;
        if (key.isEmpty() || key.getBytes(java.nio.charset.StandardCharsets.UTF_8).length > 8192
                || key.codePoints().anyMatch(c -> Character.isWhitespace(c) || Character.isSpaceChar(c))) throw new IllegalArgumentException();
        return key;
    }
    static PortableConfiguration capture(Context context, boolean keys) throws Exception {
        var prefs = context.getSharedPreferences("keyboard", 0);
        PortableConfiguration cached = cached(context);
        PortableConfiguration value = new PortableConfiguration(prefs.getBoolean("polish", true), prefs.getBoolean("sentencePunctuation", true),
                keys ? cached.seed : null, keys ? cached.ark : null);
        value.credentials = keys ? cached.credentials : new JSONObject();
        value.profile = cached.profile;
        JSONObject local = new JSONObject();
        for (var entry : prefs.getAll().entrySet()) if (allowed(entry.getKey())) local.put(entry.getKey(), entry.getValue());
        value.profile.put("android", local);
        value.profile.put("snippets", new Snippets(context).exportProfile());
        return value;
    }

    byte[] encode() throws Exception {
        JSONObject settings = new JSONObject();
        if (polish != null) settings.put("polishDictation", polish);
        if (punctuation != null) settings.put("sentencePunctuation", punctuation);
        JSONObject root = new JSONObject().put("format", "vvhisper").put("version", 2).put("settings", settings).put("profile", profile);
        if (seed != null || ark != null || credentials.length() > 0) {
            JSONObject keys = new JSONObject(credentials.toString()); if (seed != null) keys.put("seedASR", seed); if (ark != null) keys.put("polishing", ark);
            root.put("credentials", keys);
        }
        byte[] data = root.toString(2).getBytes(java.nio.charset.StandardCharsets.UTF_8); decode(data); return data;
    }
    static java.io.File file(Context context) { return new java.io.File(context.getNoBackupFilesDir(), "user-profile.json"); }
    static PortableConfiguration cached(Context context) throws Exception {
        var file = file(context);
        if (!file.exists()) return new PortableConfiguration(null, null, null, null);
        if (file.length() > MAX_BYTES) throw new IllegalArgumentException();
        return decode(java.nio.file.Files.readAllBytes(file.toPath()));
    }
    static void saveKeys(Context context, String expectedSeed, String expectedArk, String seed, String ark) throws Exception {
        PortableConfiguration current = capture(context, true);
        if (!java.util.Objects.equals(current.seed, expectedSeed) || !java.util.Objects.equals(current.ark, expectedArk))
            throw new java.util.ConcurrentModificationException();
        if ((seed.isEmpty() && current.seed != null) || (ark.isEmpty() && current.ark != null)) throw new IllegalArgumentException();
        PortableConfiguration updated = new PortableConfiguration(current.polish, current.punctuation,
                seed.isEmpty() ? null : seed, ark.isEmpty() ? null : ark);
        updated.credentials = current.credentials; updated.profile = current.profile;
        updated.apply(context);
    }

    static boolean allowed(String key) {
        return !key.equals("polish") && !key.equals("sentencePunctuation")
            && !key.toLowerCase(java.util.Locale.ROOT).matches(".*(history|timing|permission|migration|credential|password|token|bookmark).* ".trim());
    }
    void apply(Context context) throws Exception {
        decode(encode());
        var old = cached(context);
        JSONObject mergedKeys = new JSONObject(old.credentials.toString());
        for (String name : new String[]{"seedASR", "polishing", "openAI", "computerUse"}) {
            String value = key(credentials, name);
            if (name.equals("seedASR") && seed != null) value = seed;
            if (name.equals("polishing") && ark != null) value = ark;
            if (value != null) mergedKeys.put(name, value);
        }
        JSONObject mergedProfile = new JSONObject(old.profile.toString());
        for (var iterator = profile.keys(); iterator.hasNext();) { String key = iterator.next(); mergedProfile.put(key, profile.get(key)); }
        PortableConfiguration merged = new PortableConfiguration(polish, punctuation, key(mergedKeys, "seedASR"), key(mergedKeys, "polishing"));
        merged.credentials = mergedKeys; merged.profile = mergedProfile;
        byte[] data = merged.encode();
        var prefs = context.getSharedPreferences("keyboard", 0);
        var editor = prefs.edit();
        JSONObject local = profile.optJSONObject("android");
        if (local != null) for (var iterator = local.keys(); iterator.hasNext();) {
            String name = iterator.next(); if (!allowed(name)) continue;
            Object value = local.get(name);
            if (value instanceof Boolean) editor.putBoolean(name, (Boolean)value);
            else if (value instanceof Integer) editor.putInt(name, (Integer)value);
            else if (value instanceof Long) editor.putLong(name, (Long)value);
            else if (value instanceof Number) editor.putFloat(name, ((Number)value).floatValue());
            else if (value instanceof String) editor.putString(name, (String)value);
            else throw new IllegalArgumentException();
        }
        if (polish != null) editor.putBoolean("polish", polish);
        if (punctuation != null) editor.putBoolean("sentencePunctuation", punctuation);
        android.util.AtomicFile atomic = new android.util.AtomicFile(file(context));
        java.io.FileOutputStream stream = null;
        try {
            stream = atomic.startWrite(); stream.write(data);
            if (profile.has("snippets")) new Snippets(context).importProfile(profile.getJSONArray("snippets"));
            if (!editor.commit()) throw new java.io.IOException();
            atomic.finishWrite(stream);
        } catch (Exception error) { if (stream != null) atomic.failWrite(stream); throw error; }
    }
}
