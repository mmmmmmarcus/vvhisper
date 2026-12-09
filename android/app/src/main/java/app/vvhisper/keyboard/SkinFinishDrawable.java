package app.vvhisper.keyboard;

import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.util.LruCache;
import org.json.JSONArray;
import org.json.JSONObject;

/** Cached Figma surface paint; no padding, sizing, touch or typography changes. */
final class SkinFinishDrawable extends GradientDrawable {
    private static final LruCache<String, Bitmap> CACHE = new LruCache<>(24 * 1024 * 1024) {
        @Override protected int sizeOf(String key, Bitmap bitmap) { return bitmap.getAllocationByteCount(); }
    };
    private final float density;
    private KeyboardSkin skin;
    private boolean night, gloss;
    private String role;
    SkinFinishDrawable(float density) { this.density = density; }
    void configure(KeyboardSkin skin, boolean night, String role, boolean gloss) {
        this.skin = skin; this.night = night; this.role = role; this.gloss = gloss; invalidateSelf();
    }
    @Override public void draw(Canvas canvas) {
        JSONObject finish = skin == null ? null : skin.finish(night);
        if (finish == null || (!gloss && !finish.optBoolean("retainWhileRecording")) || getBounds().isEmpty()) { super.draw(canvas); return; }
        Rect bounds = getBounds();
        String key = skin.id + "/" + night + "/" + role + "/" + bounds.width() + "/" + bounds.height() + "/" + getCornerRadius() + "/" + density + "/" + finish;
        Bitmap bitmap = CACHE.get(key);
        float margin = 8 * density;
        if (bitmap == null) {
            bitmap = Bitmap.createBitmap(bounds.width() + Math.round(2 * margin), bounds.height() + Math.round(2 * margin), Bitmap.Config.ARGB_8888);
            render(new Canvas(bitmap), new RectF(margin, margin, margin + bounds.width(), margin + bounds.height()), finish);
            CACHE.put(key, bitmap);
        }
        canvas.drawBitmap(bitmap, bounds.left - margin, bounds.top - margin, new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG));
    }
    private void render(Canvas canvas, RectF rect, JSONObject finish) {
        boolean action = "action".equals(role);
        float radius = Math.min(getCornerRadius(), Math.min(rect.width(), rect.height()) / 2);
        Path path = new Path(); path.addRoundRect(rect, radius, radius, Path.Direction.CW);
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        JSONObject shadow = finish.optJSONObject(action ? "actionShadow" : "keyShadow");
        paint.setColor(skin.color(night, action ? "action" : "function".equals(role) ? "function" : "key", Color.WHITE));
        paint.setShadowLayer(f(shadow, "blur") * density, 0, f(shadow, "y") * density, color(shadow));
        canvas.drawPath(path, paint); paint.clearShadowLayer();
        int saved = canvas.save(); canvas.clipPath(path);
        if (action) {
            JSONObject radial = finish.optJSONObject("actionRadial");
            Shader shader = new RadialGradient(0, 0, 1, new int[]{Color.parseColor(radial.optString("color")), skin.color(night, "action", Color.BLACK)}, new float[]{f(radial,"start"),f(radial,"end")}, Shader.TileMode.CLAMP);
            Matrix transform = new Matrix(); transform.setScale(rect.width()*f(radial,"radiusX"), rect.height()*f(radial,"radiusY")); transform.postTranslate(rect.centerX(),rect.top+rect.height()*f(radial,"centerY")); shader.setLocalMatrix(transform);
            paint.setShader(shader); canvas.drawRect(rect,paint); paint.setShader(null);
            JSONObject shine = finish.optJSONObject("actionHighlight");
            float inset = f(shine,"inset")*density;
            RectF highlight = new RectF(rect.left+inset,rect.top+inset,rect.right-inset,rect.top+inset+rect.height()*f(shine,"height"));
            if (highlight.width()>0 && highlight.height()>0) {
                paint.setShader(new LinearGradient(0,highlight.top,0,highlight.bottom,new int[]{Color.argb(Math.round(255*f(shine,"opacity")),255,255,255),0x00ffffff},null,Shader.TileMode.CLAMP));
                float rounding=Math.min(highlight.width(),highlight.height())/2;
                canvas.drawRoundRect(highlight,rounding,rounding,paint); paint.setShader(null);
            }
        } else {
            JSONObject palette=night?skin.dark:skin.light;
            JSONArray stops=palette.optJSONObject("gradients").optJSONArray("function".equals(role) ? "function" : "key");
            int[] colors=new int[stops.length()]; float[] positions=new float[stops.length()];
            for(int i=0;i<stops.length();i++){JSONObject stop=stops.optJSONObject(i);colors[i]=Color.parseColor(stop.optString("color"));positions[i]=f(stop,"position");}
            paint.setShader(new LinearGradient(0,rect.top,0,rect.bottom,colors,positions,Shader.TileMode.CLAMP));canvas.drawRect(rect,paint);paint.setShader(null);
        }
        float border=skin.borderWidth*density;
        if(border>0){
            RectF outline=new RectF(rect);outline.inset(border/2,border/2);
            int borderColor=skin.color(night,"border",Color.BLACK);
            paint.setColor((borderColor&0xffffff)|(Math.round(255*f(finish,"borderOpacity"))<<24));paint.setStrokeWidth(border);paint.setStyle(Paint.Style.STROKE);
            canvas.drawRoundRect(outline,Math.max(0,radius-border/2),Math.max(0,radius-border/2),paint);paint.setStyle(Paint.Style.FILL);
        }
        if(!action){
            JSONObject inner=finish.optJSONObject("innerHighlight");
            Path ring=new Path();ring.setFillType(Path.FillType.EVEN_ODD);RectF outside=new RectF(rect);outside.inset(-20*density,-20*density);ring.addRect(outside,Path.Direction.CW);ring.addPath(path);
            paint.setColor(Color.parseColor(inner.optString("color")));paint.setShadowLayer(f(inner,"blur")*density,0,f(inner,"y")*density,color(inner));canvas.drawPath(ring,paint);
        }
        canvas.restoreToCount(saved);
    }
    static float f(JSONObject o,String key){return (float)o.optDouble(key);}
    static int color(JSONObject o){return (Color.parseColor(o.optString("color"))&0xffffff)|(Math.round(255*f(o,"opacity"))<<24);}

    static final class Background extends GradientDrawable {
        private final JSONObject stripes;
        private final float density;
        Background(KeyboardSkin skin,boolean night,float density,int fallback){this.density=density;JSONObject finish=skin.finish(night);stripes=finish==null?null:finish.optJSONObject("stripes");setColor(skin.color(night,"background",fallback));}
        @Override public void draw(Canvas canvas){
            super.draw(canvas);if(stripes==null)return;
            RectF rect=new RectF(getBounds());Path clip=new Path();clip.addRoundRect(rect,getCornerRadius(),getCornerRadius(),Path.Direction.CW);
            int saved=canvas.save();canvas.clipPath(clip);Paint paint=new Paint();paint.setColor(color(stripes));
            float step=f(stripes,"spacing")*density, width=f(stripes,"width")*density;
            for(float y=rect.top;y<rect.bottom;y+=step)canvas.drawRect(rect.left,y,rect.right,Math.min(y+width,rect.bottom),paint);
            canvas.restoreToCount(saved);
        }
    }
}
