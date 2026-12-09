package app.vvhisper.keyboard;

import android.content.Context;
import android.graphics.Color;
import org.json.JSONArray;
import org.json.JSONObject;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/** Bundled paint only: no geometry, text metrics, hit targets or behavior. */
final class KeyboardSkin {
    static final KeyboardSkin NATIVE = new KeyboardSkin("native", "System", null, null, 0, 0, 0);
    final String id, name;
    final JSONObject light, dark;
    final float radius, borderWidth, pillRadius;
    private KeyboardSkin(String id, String name, JSONObject light, JSONObject dark, float radius, float borderWidth, float pillRadius) {
        this.id = id; this.name = name; this.light = light; this.dark = dark; this.radius = radius; this.borderWidth = borderWidth; this.pillRadius = pillRadius;
    }
    static List<KeyboardSkin> catalog(Context context) {
        try (var input = context.getAssets().open("KeyboardSkins.json")) {
            java.io.ByteArrayOutputStream bytes = new java.io.ByteArrayOutputStream();
            byte[] buffer = new byte[4096]; int count;
            while ((count = input.read(buffer)) != -1) {
                if (bytes.size() + count > 131072) return List.of(NATIVE);
                bytes.write(buffer, 0, count);
            }
            return decode(new String(bytes.toByteArray(), StandardCharsets.UTF_8));
        } catch (Exception ignored) { return List.of(NATIVE); }
    }
    static List<KeyboardSkin> decode(String json) {
        try {
            JSONObject root = new JSONObject(json);
            int version = root.getInt("schemaVersion");
            if (version != 1 && version != 2 && version != 3) return List.of(NATIVE);
            JSONArray entries = root.getJSONArray("skins");
            if (entries.length() < 1 || entries.length() > 32) return List.of(NATIVE);
            List<KeyboardSkin> result = new ArrayList<>();
            java.util.HashSet<String> ids = new java.util.HashSet<>();
            for (int i = 0; i < entries.length(); i++) {
                JSONObject entry = entries.getJSONObject(i);
                String id = entry.getString("id"), name = entry.getString("name");
                if (!id.matches("[a-z][a-z0-9-]{0,47}") || !ids.add(id) || name.isBlank() || name.length() > 60) return List.of(NATIVE);
                if (id.equals("native")) { result.add(NATIVE); continue; }
                JSONObject light = entry.getJSONObject("light"), dark = entry.getJSONObject("dark"), surface = entry.getJSONObject("surface");
                for (JSONObject palette : List.of(light, dark)) {
                    for (String key : List.of("background", "key", "function", "action", "text", "actionText", "border")) {
                        if (!palette.getString(key).matches("#[0-9a-fA-F]{6}")) return List.of(NATIVE);
                    }
                }
                for (JSONObject palette : List.of(light, dark)) {
                    if (palette.has("finish") && (version != 3 || !validFinish(palette.getJSONObject("finish")) || !palette.has("gradients"))) return List.of(NATIVE);
                    if (palette.has("gradients")) {
                        if (version < 2) return List.of(NATIVE);
                        JSONObject gradients = palette.getJSONObject("gradients");
                        for (String role : List.of("key", "function", "action")) {
                            JSONArray stops = gradients.getJSONArray(role);
                            if (stops.length() < 2 || stops.length() > 8) return List.of(NATIVE);
                            double previous = -1;
                            for (int j = 0; j < stops.length(); j++) {
                                JSONObject stop = stops.getJSONObject(j);
                                double position = stop.getDouble("position");
                                if (!Double.isFinite(position) || position < 0 || position > 1 || position <= previous
                                    || (j == 0 && position != 0) || (j == stops.length()-1 && position != 1)
                                    || !stop.getString("color").matches("#[0-9a-fA-F]{6}")) return List.of(NATIVE);
                                previous = position;
                            }
                        }
                    }
                }
                if (version == 1 && surface.has("pillRadius")) return List.of(NATIVE);
                float radius = (float)surface.getDouble("radius"), width = (float)surface.getDouble("borderWidth");
                if (!Float.isFinite(radius) || radius < 0 || radius > 24 || !Float.isFinite(width) || width < 0 || width > 2) return List.of(NATIVE);
                float pillRadius = (float)surface.optDouble("pillRadius", radius);
                if (!Float.isFinite(pillRadius) || pillRadius < 0 || pillRadius > 24) return List.of(NATIVE);
                result.add(new KeyboardSkin(id, name, light, dark, radius, width, pillRadius));
            }
            return ids.contains("native") ? List.copyOf(result) : List.of(NATIVE);
        } catch (Exception ignored) { return List.of(NATIVE); }
    }
    static KeyboardSkin find(Context context, String id) {
        for (KeyboardSkin skin : catalog(context)) if (skin.id.equals(id)) return skin;
        return NATIVE;
    }
    int color(boolean night, String field, int fallback) {
        JSONObject palette = night ? dark : light;
        return palette == null ? fallback : Color.parseColor(palette.optString(field));
    }
    void paint(android.graphics.drawable.GradientDrawable shape, boolean night, String role, int fallback, boolean gloss) {
        if (shape instanceof SkinFinishDrawable painted) painted.configure(this, night, role, gloss);
        shape.setColors(null);
        shape.setColor(color(night, role, fallback));
        JSONObject palette = night ? dark : light;
        JSONObject gradients = palette == null ? null : palette.optJSONObject("gradients");
        JSONArray stops = gradients == null ? null : gradients.optJSONArray(role);
        if (!gloss || stops == null) return;
        int[] colors = new int[stops.length()]; float[] positions = new float[stops.length()];
        for (int i = 0; i < stops.length(); i++) {
            JSONObject stop = stops.optJSONObject(i);
            colors[i] = Color.parseColor(stop.optString("color")); positions[i] = (float)stop.optDouble("position");
        }
        shape.setOrientation(android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM);
        shape.setColors(colors, positions);
    }
    JSONObject finish(boolean night) { JSONObject palette = night ? dark : light; return palette == null ? null : palette.optJSONObject("finish"); }
    float radius(boolean night) { JSONObject finish = finish(night); return finish == null ? radius : (float)finish.optDouble("radius"); }
    boolean emphasizeReturn(boolean night) { JSONObject finish=finish(night); return finish != null && finish.optBoolean("emphasizeReturn"); }
    private static boolean range(JSONObject o, String field, double lo, double hi) { double n=o.optDouble(field,Double.NaN);return Double.isFinite(n)&&n>=lo&&n<=hi; }
    private static boolean colorField(JSONObject o) { return o.optString("color").matches("#[0-9a-fA-F]{6}"); }
    private static boolean validFinish(JSONObject f) throws Exception {
        if(!range(f,"radius",0,24)||!range(f,"borderOpacity",0,1)||!(f.get("retainWhileRecording") instanceof Boolean)||!(f.get("emphasizeReturn") instanceof Boolean))return false;
        JSONObject stripe=f.getJSONObject("stripes");
        if(!colorField(stripe)||!range(stripe,"opacity",0,1)||!range(stripe,"spacing",2,16)||!range(stripe,"width",.25,2)||stripe.getDouble("width")>=stripe.getDouble("spacing"))return false;
        for(String field:List.of("keyShadow","actionShadow","innerHighlight")){JSONObject v=f.getJSONObject(field);if(!colorField(v)||!range(v,"opacity",0,1)||!range(v,"blur",0,4)||!range(v,"y",0,4))return false;}
        JSONObject radial=f.getJSONObject("actionRadial"), shine=f.getJSONObject("actionHighlight");
        return colorField(radial)&&range(radial,"centerY",0,1)&&range(radial,"radiusX",.1,2)&&range(radial,"radiusY",.1,2)&&range(radial,"start",0,1)&&range(radial,"end",0,1)&&radial.getDouble("start")<radial.getDouble("end")&&range(shine,"opacity",0,1)&&range(shine,"inset",0,4)&&range(shine,"height",.1,1);
    }
    boolean custom() { return !id.equals("native"); }
}
