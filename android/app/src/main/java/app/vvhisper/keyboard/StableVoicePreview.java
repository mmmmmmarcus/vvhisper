package app.vvhisper.keyboard;

import android.icu.text.BreakIterator;
import java.util.Locale;

/** Only display text agreed by consecutive partials. Final recognition can revise it. */
final class StableVoicePreview {
    static String grow(String shown, String previous, String latest) {
        BreakIterator boundaries = BreakIterator.getCharacterInstance(Locale.ROOT);
        boundaries.setText(latest);
        int agreed = 0;
        for (int end = boundaries.next(); end != BreakIterator.DONE; end = boundaries.next()) {
            if (end > previous.length() || !previous.regionMatches(agreed, latest, agreed, end - agreed)) break;
            agreed = end;
        }
        String prefix = latest.substring(0, agreed);
        if (prefix.startsWith(shown)) return prefix;
        // Align punctuation-only revisions without changing text already shown.
        int i = 0, j = 0;
        while (i < shown.length() && j < agreed) {
            int a = shown.codePointAt(i), b = prefix.codePointAt(j);
            if (Character.toLowerCase(a) == Character.toLowerCase(b)) {
                i += Character.charCount(a); j += Character.charCount(b);
            } else if (!Character.isLetterOrDigit(a)) i += Character.charCount(a);
            else if (!Character.isLetterOrDigit(b)) j += Character.charCount(b);
            else return shown;
        }
        return i == shown.length() ? shown + prefix.substring(j) : shown;
    }
}
