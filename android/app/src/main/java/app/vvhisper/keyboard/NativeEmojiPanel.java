package app.vvhisper.keyboard;

import android.content.Context;
import android.view.*;
import android.widget.*;
import java.util.*;
import java.util.function.Consumer;
import org.json.*;

/** Offline Unicode catalog; no history, network or automatic learning. */
final class NativeEmojiPanel extends LinearLayout {
    private final List<JSONObject> all = new ArrayList<>(), base = new ArrayList<>();
    private final Map<String, List<JSONObject>> variants = new HashMap<>();
    private final List<String> categories = new ArrayList<>();
    private final GridView grid;
    private final int ink;
    NativeEmojiPanel(Context context, int ink, Runnable press, Consumer<String> insert, Runnable close) {
        super(context); this.ink = ink; setOrientation(VERTICAL);
        try (java.io.InputStream in = context.getAssets().open("EmojiCatalog.json")) {
            java.io.ByteArrayOutputStream bytes = new java.io.ByteArrayOutputStream();
            byte[] block = new byte[8192]; for (int count; (count = in.read(block)) != -1;) bytes.write(block, 0, count);
            JSONArray data = new JSONArray(bytes.toString("UTF-8"));
            for (int i = 0; i < data.length(); i++) {
                JSONObject item = data.getJSONObject(i); all.add(item);
                variants.computeIfAbsent(identity(item.getString("glyph")), key -> new ArrayList<>()).add(item);
                if (item.getString("glyph").codePoints().noneMatch(c -> c >= 0x1F3FB && c <= 0x1F3FF)) {
                    base.add(item); String group = item.getString("category"); if (!categories.contains(group)) categories.add(group);
                }
            }
        } catch (Exception ignored) { }
        HorizontalScrollView scroll = new HorizontalScrollView(context); LinearLayout groups = new LinearLayout(context); scroll.addView(groups); addView(scroll, -1, dp(44));
        String[] icons = {"☺", "☝", "🐻", "🍎", "🚗", "⚽", "💡", "♥", "🏳"};
        for (int i = 0; i < categories.size(); i++) {
            String name = categories.get(i); TextView button = tile(icons[i], name);
            groups.addView(button, dp(44), -1); button.setOnClickListener(v -> show(name));
        }
        grid = new GridView(context); grid.setNumColumns(GridView.AUTO_FIT); grid.setColumnWidth(dp(48)); grid.setStretchMode(GridView.STRETCH_COLUMN_WIDTH);
        addView(grid, new LayoutParams(-1, 0, 1));
        grid.setOnTouchListener((v,e) -> { if (e.getActionMasked() == MotionEvent.ACTION_DOWN) press.run(); return false; });
        grid.setOnItemClickListener((p,v,pos,id) -> { JSONObject item = (JSONObject) p.getItemAtPosition(pos); insert.accept(item.optString("glyph")); });
        TextView back = new Keycap(context,"",R.drawable.back_key,"",ink,14,false); back.setContentDescription("Back to letters");
        groups.addView(back, 0, new LinearLayout.LayoutParams(dp(48), -1));
        back.setOnClickListener(v -> { KeyFeedback.play(v, HapticFeedbackConstants.KEYBOARD_TAP); close.run(); });
        grid.setOnItemLongClickListener((parent, anchor, position, id) -> {
            JSONObject item = (JSONObject) parent.getItemAtPosition(position);
            List<JSONObject> tones = variants.get(identity(item.optString("glyph")));
            if (tones == null || tones.size() < 2) return false;
            PopupMenu menu = new PopupMenu(context, anchor);
            for (int i = 0; i < tones.size(); i++) menu.getMenu().add(0, i, i, tones.get(i).optString("glyph"));
            menu.setOnMenuItemClickListener(choice -> {
                insert.accept(tones.get(choice.getItemId()).optString("glyph"));
                return true;
            });
            menu.show();
            return true;
        });
        if (!categories.isEmpty()) show(categories.get(0));
    }
    private int dp(float value) { return Math.round(value * getResources().getDisplayMetrics().density); }
    private TextView tile(String text, String label) { TextView v = new TextView(getContext()); v.setGravity(Gravity.CENTER); v.setText(text); v.setTextColor(ink); v.setTextSize(24); v.setContentDescription(label); return v; }
    private static String identity(String text) { StringBuilder out = new StringBuilder(); text.codePoints().filter(c -> c != 0xFE0F && !(c >= 0x1F3FB && c <= 0x1F3FF)).forEach(out::appendCodePoint); return out.toString(); }
    private void show(String group) {
        List<JSONObject> items = new ArrayList<>();
        for (JSONObject item : base) if (item.optString("category").equals(group)) {
            items.add(item);
        }
        grid.setAdapter(new BaseAdapter() {
            public int getCount() { return items.size(); }
            public Object getItem(int i) { return items.get(i); }
            public long getItemId(int i) { return i; }
            public View getView(int i, View recycled, ViewGroup parent) {
                JSONObject item = items.get(i); TextView v = tile(item.optString("glyph"), item.optString("name"));
                v.setLayoutParams(new AbsListView.LayoutParams(-1, dp(48))); return v;
            }
        });
    }
}
