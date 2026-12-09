package app.vvhisper.keyboard;

import android.animation.ValueAnimator;
import android.content.Context;
import android.view.MotionEvent;
import android.view.View;
import android.view.animation.PathInterpolator;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;

/** Owns only empty-header reveals and leading-edge dismissal; candidates keep their gestures. */
final class ShortcutStrip extends LinearLayout {
    private boolean empty, revealed, dragging, opening, leading, internal, aborted;
    private float downX, downY, offset;
    private final float density;
    private Runnable reveal, hide;
    private ValueAnimator settling;
    ShortcutStrip(Context context) { super(context); density=getResources().getDisplayMetrics().density; setClipChildren(true); }
    boolean isUserDragging() { return dragging && !internal; }
    void configure(boolean empty, boolean revealed, Runnable reveal, Runnable hide) {
        if (!internal) cancelMotion();
        this.empty=empty; this.revealed=revealed; this.reveal=reveal; this.hide=hide;
    }
    private void change(Runnable action) {
        internal=true;
        try { if (action!=null) action.run(); } finally { internal=false; }
    }
    private void move(float x) {
        offset=x;
        for (int i=0;i<getChildCount();i++) getChildAt(i).setTranslationX(ValueAnimator.areAnimatorsEnabled()?x:0);
    }
    private void cancelMotion() {
        if (settling!=null) { settling.removeAllListeners(); settling.cancel(); settling=null; }
        dragging=false; move(0);
    }
    @Override public boolean onInterceptTouchEvent(MotionEvent e) {
        if (e.getActionMasked()==MotionEvent.ACTION_DOWN) {
            if (settling!=null) cancelMotion();
            aborted=false; downX=e.getX(); downY=e.getY(); opening=empty;
            leading=getChildCount()==0 || !getChildAt(0).canScrollHorizontally(-1);
            dragging=false;
        }
        if (e.getPointerCount()>1) { finish(false); aborted=true; }
        if (aborted) return true;
        if (e.getActionMasked()==MotionEvent.ACTION_MOVE && !dragging && (empty || revealed && leading)) {
            float dx=e.getX()-downX, dy=e.getY()-downY;
            if ((opening?-dx:dx)>8*density && Math.abs(dx)>Math.abs(dy)*1.5f) {
                dragging=true;
                if (opening) { change(reveal); move(getWidth()); }
                getParent().requestDisallowInterceptTouchEvent(true);
                return true;
            }
        }
        return dragging || empty;
    }
    @Override public boolean onTouchEvent(MotionEvent e) {
        if (aborted) return true;
        if (e.getActionMasked()==MotionEvent.ACTION_MOVE && !dragging) onInterceptTouchEvent(e);
        if (e.getActionMasked()==MotionEvent.ACTION_POINTER_DOWN) { finish(false); aborted=true; return true; }
        if (e.getActionMasked()==MotionEvent.ACTION_MOVE && dragging) {
            float distance=opening?downX-e.getX():e.getX()-downX;
            move(opening?Math.max(0,getWidth()-Math.max(0,distance)):Math.max(0,Math.min(getWidth(),distance)));
        }
        if (e.getActionMasked()==MotionEvent.ACTION_UP || e.getActionMasked()==MotionEvent.ACTION_CANCEL) {
            float distance=opening?downX-e.getX():e.getX()-downX;
            if (dragging) finish(e.getActionMasked()==MotionEvent.ACTION_UP && distance>=24*density);
        }
        return true;
    }
    private void finish(boolean commit) {
        if (!dragging) return;
        dragging=false;
        boolean show=opening?commit:!commit;
        float end=show?0:getWidth();
        if (!ValueAnimator.areAnimatorsEnabled()) { move(0); if (!show) change(hide); return; }
        settling=ValueAnimator.ofFloat(offset,end);
        settling.setDuration(show?180:140);
        settling.setInterpolator(new PathInterpolator(.23f,1f,.32f,1f));
        settling.addUpdateListener(a->move((float)a.getAnimatedValue()));
        settling.addListener(new android.animation.AnimatorListenerAdapter() {
            @Override public void onAnimationEnd(android.animation.Animator a) { settling=null; if (!show) change(hide); move(0); }
        });
        settling.start();
    }
    @Override protected void onDetachedFromWindow() { cancelMotion(); super.onDetachedFromWindow(); }
}
