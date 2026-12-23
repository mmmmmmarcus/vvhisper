package app.vvhisper.keyboard;

import static org.junit.Assert.*;
import android.content.Context;
import android.graphics.Color;
import androidx.test.core.app.ApplicationProvider;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;

@RunWith(RobolectricTestRunner.class)
public class KeyboardSkinTest {
    @Test public void paletteIsCircularAndOnlySpaceGivesOrReceivesWidth() {
        Context context = ApplicationProvider.getApplicationContext();
        KeyboardRow row = new KeyboardRow(context);
        for (String label : new String[]{"?123", "Language", "Space", "Return"}) {
            Keycap cap = new Keycap(context, label, 0, "", Color.BLACK, 15, false);
            cap.absorbsPaletteWidth = label.equals("Space");
            var params = new android.widget.LinearLayout.LayoutParams(0, -1, cap.absorbsPaletteWidth ? 4 : 1);
            params.setMargins(3, 6, 3, 6);
            row.addView(cap, params);
        }
        Keycap mode = (Keycap) row.getChildAt(0);
        var face = new android.graphics.drawable.GradientDrawable();
        mode.setSkinFace(KeyboardSkin.find(context, "aqua"), false, "function", face, Color.WHITE);
        mode.circularPalette = true;
        for (int width : new int[]{280, 700, 350}) {
            int height = width == 700 ? 48 : 59;
            row.measure(android.view.View.MeasureSpec.makeMeasureSpec(width, android.view.View.MeasureSpec.EXACTLY),
                    android.view.View.MeasureSpec.makeMeasureSpec(height, android.view.View.MeasureSpec.EXACTLY));
            row.layout(0, 0, width, height);
            assertEquals(height - 12, mode.getWidth());
            assertEquals(mode.getWidth(), mode.getHeight());
            mode.setVoice(true, .5f);
            assertEquals(mode.getHeight()/2f, face.getCornerRadius(), 0);
            mode.setVoice(false, 0);
            assertEquals(width/7-6, row.getChildAt(1).getWidth());
            assertEquals(width/7-6, row.getChildAt(3).getWidth());
            assertEquals(width-3, row.getChildAt(3).getRight());
        }
    }

    private String fixture() {
        return """
          {"schemaVersion":1,"skins":[{"id":"native","name":"System"},
          {"id":"example","name":"Example","surface":{"radius":12,"borderWidth":1},
           "light":{"background":"#EEEEEE","key":"#FFFFFF","function":"#DDDDDD","action":"#111111","text":"#222222","actionText":"#FFFFFF","border":"#555555"},
           "dark":{"background":"#111111","key":"#333333","function":"#444444","action":"#FFFFFF","text":"#EEEEEE","actionText":"#111111","border":"#AAAAAA"}}]}
          """;
    }
    @Test public void resolvesBothHostAppearancesAndNativeFallback() {
        var skins = KeyboardSkin.decode(fixture()); assertEquals(2, skins.size());
        var skin = skins.get(1);
        assertEquals(Color.WHITE, skin.color(false, "key", Color.RED));
        assertEquals(0xff333333, skin.color(true, "key", Color.RED));
        assertEquals(12f, skin.radius, 0f);
        assertEquals(Color.RED, skins.get(0).color(false, "key", Color.RED));
        Context context = ApplicationProvider.getApplicationContext();
        assertEquals("native", KeyboardSkin.find(context, "removed").id);
    }
    @Test public void invalidCatalogsFailClosed() throws Exception {
        for (String invalid : new String[]{"{}", fixture().replace("#333333", "#broken"), fixture().replace("\"radius\":12", "\"radius\":100"), fixture().replace("\"example\"", "\"native\"")}) {
            assertEquals(1, KeyboardSkin.decode(invalid).size());
            assertEquals("native", KeyboardSkin.decode(invalid).get(0).id);
        }
    }
    @Test public void savingSkinDoesNotOverwriteTypingPreferences() {
        Context context = ApplicationProvider.getApplicationContext();
        var prefs = context.getSharedPreferences("keyboard", 0);
        prefs.edit().putBoolean("smartSpacing", false).putInt("hapticStrength", 82).commit();
        prefs.edit().putString("skinID", "example").commit();
        assertFalse(prefs.getBoolean("smartSpacing", true));
        assertEquals(82, prefs.getInt("hapticStrength", 0));
        assertEquals("example", prefs.getString("skinID", "native"));
    }
    @Test public void aquaCatalogPaintAndVoicePreserveGeometry() throws Exception {
        Context context = ApplicationProvider.getApplicationContext();
        KeyboardSkin aqua = KeyboardSkin.find(context, "aqua"); assertEquals("aqua", aqua.id);
        var face = new android.graphics.drawable.GradientDrawable();
        aqua.paint(face, false, "key", Color.RED, true);
        assertArrayEquals(new int[]{0xffdbdbdb, 0xfff0f0f0, 0xfff0f0f0}, face.getColors());
        assertEquals(24f, aqua.pillRadius, 0);
        Keycap cap = new Keycap(context, "A", 0, "", Color.BLACK, 21, true);
        cap.layout(0, 0, 80, 43); cap.setSkinFace(aqua, false, "key", face, Color.RED);
        cap.setVoice(true, .5f); assertNull(face.getColors());
        assertEquals(80, cap.getWidth()); assertEquals(43, cap.getHeight());
        cap.setVoice(false, 0); assertEquals(3, face.getColors().length);
        try (var input = context.getAssets().open("KeyboardSkins.json")) {
            String catalog = new String(input.readAllBytes(), java.nio.charset.StandardCharsets.UTF_8);
            assertEquals(1, KeyboardSkin.decode(catalog.replace("0.5435211062", "1.5")).size());
            assertEquals(1, KeyboardSkin.decode(catalog.replace("\"schemaVersion\": 3", "\"schemaVersion\": 1")).size());
        }
    }

    @org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
    @Test public void authoredFinishHasNoLayoutInsetsAndRejectsUnsafeBounds() throws Exception {
        Context context = ApplicationProvider.getApplicationContext();
        KeyboardSkin aqua = KeyboardSkin.find(context, "aqua");
        assertTrue(aqua.emphasizeReturn(false)); assertEquals(11f, aqua.radius(false), 0);
        assertEquals(aqua.light.toString(), aqua.dark.toString());
        for (boolean night : new boolean[]{false,true}) {
            var background = new SkinFinishDrawable.Background(aqua, night, 1, Color.RED);
            background.setBounds(0,0,4,8);
            var backdrop = android.graphics.Bitmap.createBitmap(4,8,android.graphics.Bitmap.Config.ARGB_8888);
            background.draw(new android.graphics.Canvas(backdrop));
            assertEquals(255, Color.alpha(backdrop.getPixel(0,0)));
            assertTrue(Color.red(backdrop.getPixel(0,0)) >= 220);
            assertTrue(Color.red(backdrop.getPixel(0,0)) < Color.red(backdrop.getPixel(0,2)));
        }
        var face = new SkinFinishDrawable(1); face.setBounds(0,0,80,43); face.setCornerRadius(21.5f);
        aqua.paint(face,false,"action",Color.BLACK,true);
        android.graphics.Rect padding = new android.graphics.Rect(); assertFalse(face.getPadding(padding)); assertTrue(padding.isEmpty());
        var bitmap=android.graphics.Bitmap.createBitmap(96,59,android.graphics.Bitmap.Config.ARGB_8888);
        android.graphics.Canvas canvas = new android.graphics.Canvas(bitmap);
        canvas.translate(8,8); face.draw(canvas); assertEquals(new android.graphics.Rect(0,0,80,43),face.getBounds());
        assertEquals(255,Color.alpha(bitmap.getPixel(48,29)));
        String evidence=System.getenv("VV_SKIN_EVIDENCE");
        if(evidence!=null){java.nio.file.Path folder=java.nio.file.Path.of(evidence);java.nio.file.Files.createDirectories(folder);try(var out=java.nio.file.Files.newOutputStream(folder.resolve("android-return.png"))){bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG,100,out);}}

        try(var input=context.getAssets().open("KeyboardSkins.json")){
            JSONObject catalog=new JSONObject(new String(input.readAllBytes(),java.nio.charset.StandardCharsets.UTF_8));
            JSONObject finish=catalog.getJSONArray("skins").getJSONObject(1).getJSONObject("light").getJSONObject("finish");
            finish.getJSONObject("stripes").put("spacing",0);
            assertEquals(1,KeyboardSkin.decode(catalog.toString()).size());
        }
    }

}
