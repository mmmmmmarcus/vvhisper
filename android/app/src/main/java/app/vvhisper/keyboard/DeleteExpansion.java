package app.vvhisper.keyboard;

import android.animation.ValueAnimator;
import android.graphics.*;
import android.graphics.drawable.Drawable;
import android.view.View;

/** One continuous Delete cap painted in the IME overlay, never a separate popup window. */
final class DeleteExpansion extends Drawable {
    private final RectF closed, expanded;
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Drawable trash, delete;
    private final float density, trashCenter;
    private final int fill, ink;
    private float progress;
    private boolean cleared;
    private ValueAnimator animator;
    DeleteExpansion(View host, Rect closed, Rect neighbor, int fill, int ink) {
        this.closed = new RectF(closed);
        expanded = new RectF(Math.min(closed.left, neighbor.left), closed.top, closed.right, closed.bottom);
        trashCenter = neighbor.centerX();
        this.fill = fill; this.ink = ink;
        density = host.getResources().getDisplayMetrics().density;
        trash = host.getContext().getDrawable(R.drawable.delete_all).mutate();
        delete = host.getContext().getDrawable(R.drawable.backspace).mutate();
        setBounds(0, 0, host.getWidth(), host.getHeight());
    }
    RectF visibleBounds() { return new RectF(closed.left+(expanded.left-closed.left)*progress, closed.top, closed.right, closed.bottom); }
    float progress() { return progress; }
    void reveal() { animate(1, null); }
    void dismiss(Runnable removed) { animate(0, removed); }
    void cancel() { if (animator != null) { animator.removeAllListeners(); animator.cancel(); animator=null; } }
    void confirmClear() { cleared=true; invalidateSelf(); }
    private void animate(float end, Runnable completion) {
        cancel();
        if (!ValueAnimator.areAnimatorsEnabled()) { progress=end; invalidateSelf(); if(completion!=null)completion.run(); return; }
        animator=ValueAnimator.ofFloat(progress,end); animator.setDuration(end==1?180:120);
        animator.setInterpolator(new android.view.animation.PathInterpolator(.23f,1f,.32f,1f));
        animator.addUpdateListener(a->{progress=(float)a.getAnimatedValue();invalidateSelf();});
        animator.addListener(new android.animation.AnimatorListenerAdapter() {
            @Override public void onAnimationEnd(android.animation.Animator a) { animator=null; if(completion!=null)completion.run(); }
        }); animator.start();
    }
    @Override public void draw(Canvas canvas) {
        RectF face=visibleBounds(); int save=canvas.save();
        canvas.clipRect(face); paint.setColor(cleared?0xffc62828:fill);
        canvas.drawRoundRect(face,7*density,7*density,paint);
        drawIcon(canvas,delete,closed.centerX(),1);
        drawIcon(canvas,trash,trashCenter,progress);
        canvas.restoreToCount(save);
    }
    private void drawIcon(Canvas canvas,Drawable icon,float center,float alpha) {
        int half=Math.round(12*density), x=Math.round(center), y=Math.round(closed.centerY());
        icon.setTint(cleared?Color.WHITE:ink);icon.setAlpha(Math.round(255*alpha));
        icon.setBounds(x-half,y-half,x+half,y+half);icon.draw(canvas);
    }
    @Override public void setAlpha(int alpha) { }
    @Override public void setColorFilter(ColorFilter filter) { }
    @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
}
