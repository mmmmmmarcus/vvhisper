package app.vvhisper.keyboard;

import android.content.SharedPreferences;

/** One choice stored as the two preferences older builds and profiles already understand. */
enum DictationMode {
    FASTEST("Fastest", "See words as you speak. Uses the live result when you release."),
    BALANCED("Balanced", "See words as you speak. A second, more accurate pass checks the audio when you release."),
    POLISHED("Slower, polished", "After the second pass, Seed 2.0 Mini improves phrasing and applies your dictionary. Short phrases skip polishing unless you have dictionary entries.");

    final String title, detail;
    DictationMode(String title, String detail) { this.title = title; this.detail = detail; }

    /** The old Off setting becomes Balanced. */
    static DictationMode load(SharedPreferences prefs) {
        if (prefs.getBoolean("polish", true)) return POLISHED;
        return prefs.getBoolean("dictationFastest", false) ? FASTEST : BALANCED;
    }
    void save(SharedPreferences prefs) {
        prefs.edit().putBoolean("polish", this == POLISHED).putBoolean("dictationFastest", this == FASTEST).apply();
    }
}
