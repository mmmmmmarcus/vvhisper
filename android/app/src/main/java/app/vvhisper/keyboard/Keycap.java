package app.vvhisper.keyboard;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.drawable.Drawable;
import android.view.Gravity;
import android.widget.TextView;

/** Centers functional icons independently of the optional top-row number legend. */
// The IME uses its own framework theme, independent of the settings activity.
@android.annotation.SuppressLint("AppCompatCustomView")
final class Keycap extends TextView {
    Runnable rollover;
    boolean circularPalette;
    boolean absorbsPaletteWidth;
    private final Paint legendPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Drawable icon;
    private final int iconWidth, iconHeight;
    private final String legend;
    private final float density;
    int recordingFill;
    private boolean listening;
    private android.graphics.drawable.GradientDrawable face;
    private int restingFill, pressedFill;
    /** Character keys on the letter and symbol pages pop up instead of changing color. */
    boolean showsPreview;
    void setFace(android.graphics.drawable.GradientDrawable face, int color) {
        this.face = face;
        restingFill = color;
        pressedFill = pressedColor(color);
    }
    /** Moves the fill toward its contrasting extreme, so black and white keys both show a press. */
    static int pressedColor(int color) {
        int r = android.graphics.Color.red(color), g = android.graphics.Color.green(color), b = android.graphics.Color.blue(color);
        int target = r * 299 + g * 587 + b * 114 > 127_500 ? 0 : 255;
        return android.graphics.Color.argb(android.graphics.Color.alpha(color),
                r + (target - r) * 16 / 100, g + (target - g) * 16 / 100, b + (target - b) * 16 / 100);
    }
    private void paintFace() {
        if (face != null) face.setColor(listening ? recordingFill
                : isPressed() && !showsPreview ? pressedFill : restingFill);
    }
    // Swap the fill in the touch-down frame. A ripple or state fade would make keys feel slower.
    @Override protected void drawableStateChanged() {
        super.drawableStateChanged();
        paintFace();
    }
    private float faceRadius;
    void setFaceRadius(float radius) { faceRadius=radius; invalidate(); }
    @Override protected void onSizeChanged(int w, int h, int oldWidth, int oldHeight) {
        super.onSizeChanged(w, h, oldWidth, oldHeight);
        if (circularPalette) {
            setFaceRadius(Math.min(w, h) / 2f);
            if (face != null) face.setCornerRadius(faceRadius);
        }
    }
    private float amplitude;
    private float legendAlpha = 1;
    private android.animation.ValueAnimator legendAnimation, levelAnimation;
    private float levelTarget;
    private final Paint light = new Paint(Paint.ANTI_ALIAS_FLAG);
    void setVoice(boolean active, float level) {
        if (listening != active) {
            if (legendAnimation != null) legendAnimation.cancel();
            float end = active ? 0 : 1;
            if (android.animation.ValueAnimator.areAnimatorsEnabled()) {
                legendAnimation = android.animation.ValueAnimator.ofFloat(legendAlpha, end);
                legendAnimation.setDuration(120);
                legendAnimation.addUpdateListener(a -> { legendAlpha = (float)a.getAnimatedValue(); invalidate(); });
                legendAnimation.start();
            } else legendAlpha = end;
        }
        listening = active;
        paintFace();
        float target = active && Float.isFinite(level) ? Math.max(0,Math.min(1,level)) : 0;
        if (levelTarget != target || !active) {
            levelTarget=target;
            if (levelAnimation!=null) levelAnimation.cancel();
            if (active && android.animation.ValueAnimator.areAnimatorsEnabled()) {
                levelAnimation=android.animation.ValueAnimator.ofFloat(amplitude,target);
                levelAnimation.setDuration(target>amplitude ? 35 : 140);
                levelAnimation.addUpdateListener(a -> { amplitude=(float)a.getAnimatedValue(); invalidate(); });
                levelAnimation.start();
            } else amplitude=target;
        }
        invalidate();
    }

    private boolean languageLegend;
    private float chineseEmphasis;
    private android.animation.ValueAnimator languageAnimation;
    private final Paint languagePaint=new Paint(Paint.ANTI_ALIAS_FLAG);
    void setLanguage(boolean chinese, boolean animated) {
        languageLegend=true; setText("");
        if(languageAnimation!=null) languageAnimation.cancel();
        float end=chinese?1:0;
        chineseEmphasis=animated?1-end:end;
        if(animated && android.animation.ValueAnimator.areAnimatorsEnabled()) {
            languageAnimation=android.animation.ValueAnimator.ofFloat(chineseEmphasis,end);
            languageAnimation.setDuration(120);
            languageAnimation.setInterpolator(new android.view.animation.AccelerateDecelerateInterpolator());
            languageAnimation.addUpdateListener(a->{chineseEmphasis=(float)a.getAnimatedValue();invalidate();});
            languageAnimation.start();
        } else chineseEmphasis=end;
        invalidate();
    }
    private void drawLanguage(Canvas canvas) {
        int saved = canvas.save();
        canvas.clipRect(0, 0, getWidth(), getHeight());
        float gap = 14 * 1.65f * density;
        drawLanguageGlyph(canvas, "中", getWidth()/2f + gap*(1-chineseEmphasis), chineseEmphasis);
        drawLanguageGlyph(canvas, "EN", getWidth()/2f - gap*chineseEmphasis, 1-chineseEmphasis);
        canvas.restoreToCount(saved);
    }
    private void drawLanguageGlyph(Canvas canvas, String text, float x, float active) {
        languagePaint.setTextSize(14*density);
        languagePaint.setColor(getCurrentTextColor());
        languagePaint.setTextAlign(Paint.Align.CENTER);
        languagePaint.setTypeface(android.graphics.Typeface.create(getTypeface(), android.graphics.Typeface.NORMAL));
        languagePaint.setAlpha(Math.round(255*(.45f+.55f*active)*legendAlpha));
        canvas.drawText(text, x, getHeight()/2f-(languagePaint.ascent()+languagePaint.descent())/2, languagePaint);
    }

    Keycap(Context context, String label, int iconId, String legend, int ink, int sp, boolean hidesText) {
        super(context);
        density = getResources().getDisplayMetrics().density;
        faceRadius=7*density;
        this.legend = legend;
        icon = iconId == 0 ? null : context.getDrawable(iconId).mutate();
        if (icon != null) icon.setTint(ink);
        float w = 24, h = 24;
        iconWidth = Math.round(w * density);
        iconHeight = Math.round(h * density);
        setGravity(Gravity.CENTER);
        setIncludeFontPadding(false);
        setMaxLines(label.contains("\n") ? 2 : 1);
        setTypeface(getResources().getFont(R.font.keyboard_sans));
        setTextSize(sp);
        setTextColor(ink);
        setText(icon == null ? label : "");
        legendPaint.setTextAlign(Paint.Align.RIGHT);
        legendPaint.setTypeface(getTypeface());
        legendPaint.setColor(ink);
        legendPaint.setTextSize(10 * density);
    }

    @Override protected void onDetachedFromWindow() {
        if (legendAnimation != null) legendAnimation.cancel();
        if (languageAnimation != null) languageAnimation.cancel();
        if (levelAnimation != null) levelAnimation.cancel();
        legendAnimation = levelAnimation = null; listening = false; legendAlpha = 1; amplitude = levelTarget = 0;
        super.onDetachedFromWindow();
    }

    @Override
    protected void onDraw(Canvas c) {
        if (listening && amplitude > 0) {
            boolean dark = (getResources().getConfiguration().uiMode & android.content.res.Configuration.UI_MODE_NIGHT_MASK) == android.content.res.Configuration.UI_MODE_NIGHT_YES;
            light.setColor(android.graphics.Color.WHITE); light.setAlpha(Math.round(amplitude * (dark ? 82 : 220)));
            c.drawRoundRect(0, 0, getWidth(), getHeight(), faceRadius, faceRadius, light);
        }
        if (languageLegend && !listening) drawLanguage(c);
        int textPosition = c.save();
        c.translate(0, -Math.round(density / 3));
        int textLayer = c.saveLayerAlpha(0, 0, getWidth(), getHeight(), Math.round(255 * legendAlpha));
        super.onDraw(c);
        c.restoreToCount(textLayer);
        c.restoreToCount(textPosition);
        int save = c.save();
        c.translate(getScrollX(), getScrollY());
        if (icon != null) {
            icon.setTint(getCurrentTextColor());
            icon.setAlpha(Math.round(255 * legendAlpha));
            int x = getWidth() / 2, y = getHeight() / 2;
            int left = x - iconWidth / 2, top = y - iconHeight / 2;
            icon.setBounds(left, top, left + iconWidth, top + iconHeight);
            icon.draw(c);
        }
        legendPaint.setAlpha(Math.round(255 * legendAlpha));
        if (!legend.isEmpty())
            c.drawText(legend, getWidth() - 2 * density, 12 * density, legendPaint);
        c.restoreToCount(save);
    }
}
