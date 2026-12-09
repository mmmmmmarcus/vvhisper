package app.vvhisper.keyboard;

import android.icu.text.BreakIterator;
import java.util.Locale;

final class ClipPill {
    static String title(String value, int limit) {
        String text=value.replaceAll("\\s+", " ").trim();
        BreakIterator it=BreakIterator.getCharacterInstance(Locale.ROOT);
        it.setText(text);
        int end=it.next(limit-1);
        return end!=BreakIterator.DONE && it.next()!=BreakIterator.DONE && it.next()!=BreakIterator.DONE
                ? text.substring(0,end)+"…" : text;
    }
    static String kind(String original) {
        String value = original.trim();
        if (value.length() > 4096) return "text";
        if (value.matches("(?i)(?!mailto:)[a-z][a-z0-9+.-]*://\\S+|www\\.\\S+")
                || !value.contains("@") && value.matches(
                        "(?i)([a-z0-9](?:[a-z0-9-]*[a-z0-9])?\\.)+[a-z]{2,}(:[0-9]{1,5})?([/?#]\\S*)?")) {
            return "link";
        }
        if (android.util.Patterns.EMAIL_ADDRESS.matcher(value.replaceFirst("(?i)^mailto:", "")).matches())
            return "email";
        String phone = value.replaceFirst("(?i)^tel:", "");
        int digits = phone.replaceAll("[^0-9]", "").length();
        if (digits >= 7 && digits <= 15 && phone.matches("\\+?[0-9()][0-9 ().-]*[0-9]")
                && (!phone.equals(value) || phone.startsWith("+") || phone.contains("(")
                    || !phone.matches("[0-9]{4}[-.][0-9]{1,2}[-.][0-9]{1,2}|[0-9]+\\.[0-9]+")
                        && (!phone.matches("[0-9]+") || phone.matches("1[0-9]{10}")))) return "phone";
        if (value.matches("[0-9]+([ -][0-9]+)*")) return "number";
        String code = CopiedCode.extract(value);
        return code != null && code.matches("[0-9]+") ? "number" : "text";
    }
}
