package app.vvhisper.keyboard;

import android.content.Context;
import android.view.MotionEvent;
import android.widget.HorizontalScrollView;

/** Vertical candidate pulls cancel the touched word; horizontal scrolling stays native. */
final class CandidateScroll extends HorizontalScrollView {
    private final Runnable expand;
    private float x, y;
    private boolean pulling, aborted;
    CandidateScroll(Context context, Runnable expand) { super(context); this.expand=expand; }
    @Override public boolean onInterceptTouchEvent(MotionEvent e) {
        if (e.getActionMasked()==MotionEvent.ACTION_DOWN) {
            x=e.getX(); y=e.getY(); pulling=aborted=false;
        }
        if (e.getPointerCount()>1) aborted=true;
        float dx=e.getX()-x, dy=e.getY()-y;
        if (!aborted && e.getActionMasked()==MotionEvent.ACTION_MOVE && dy>28*getResources().getDisplayMetrics().density && dy>Math.abs(dx)*1.25f) {
            pulling=true;
            // Let dispatch cancel the word first, then rebuild the candidate panel.
            post(() -> { if (pulling && isAttachedToWindow()) expand.run(); });
            return true;
        }
        return pulling || super.onInterceptTouchEvent(e);
    }
    @Override public boolean onTouchEvent(MotionEvent e) {
        if (pulling) {
            if (e.getActionMasked()==MotionEvent.ACTION_CANCEL) pulling=false;
            return true;
        }
        return super.onTouchEvent(e);
    }
}
