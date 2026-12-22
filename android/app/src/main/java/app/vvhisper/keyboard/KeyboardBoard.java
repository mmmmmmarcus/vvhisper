package app.vvhisper.keyboard;

import android.content.Context;
import android.view.MotionEvent;
import android.view.View;
import android.widget.LinearLayout;

import java.util.function.Consumer;

/** Captures each key's surrounding gutter and lets a two-finger pinch change layout. */
final class KeyboardBoard extends LinearLayout {
    private final Consumer<Boolean> compact;
    private View target;
    java.util.function.BooleanSupplier canReplay = () -> false;
    private final java.util.ArrayList<Runnable> taps = new java.util.ArrayList<>();
    private long pairedAt;
    private int firstPointer;
    private float firstX, firstY, secondX, secondY;
    private boolean rolling;
    private boolean pinching, pinchFinished;
    private float pinchDelta;
    private float span;
    private android.animation.ValueAnimator settle;
    private long lastMove;
    private float velocity;
    private boolean compactMode;

    void setCompactMode(boolean value) { compactMode = value; }
    void cancelModeGesture() {
        if (settle != null) { settle.removeAllListeners(); settle.cancel(); settle = null; }
        if (target != null) {
            MotionEvent cancel = MotionEvent.obtain(0, android.os.SystemClock.uptimeMillis(), MotionEvent.ACTION_CANCEL, 0, 0, 0);
            dispatchKey(cancel, MotionEvent.ACTION_CANCEL); cancel.recycle(); target = null;
        }
        taps.clear(); rolling = false; pinching = false; pinchDelta = 0; modeProgress(0);
    }
    private void modeProgress(float progress) {
        boolean motion = android.animation.ValueAnimator.areAnimatorsEnabled();
        for (int i=0; i<getChildCount(); i++) {
            View child=getChildAt(i);
            // Retain the measured IME canvas and unscaled legends until fingers lift.
            float travel = Math.max(0, getHeight()-getPaddingBottom()-child.getBottom());
            child.setTranslationY(motion ? progress * travel * (compactMode ? -1 : 1) : 0);
            child.setAlpha(1 - .65f * progress);
        }
    }
    private void finishPinch(boolean cancelled) {
        float density=getResources().getDisplayMetrics().density;
        float threshold=Math.max(12*density,Math.min(24*density,span*.08f));
        float directed=compactMode ? pinchDelta : -pinchDelta;
        float recentVelocity=android.os.SystemClock.uptimeMillis()-lastMove<120 ? velocity : 0;
        float projected=directed+(compactMode ? recentVelocity : -recentVelocity)*.1f;
        boolean commit=!cancelled && directed>threshold && projected>80*density*.28f;
        float start=Math.max(0,Math.min(1,directed/(80*density)));
        if (!android.animation.ValueAnimator.areAnimatorsEnabled()) {
            modeProgress(0); if (commit) compact.accept(!compactMode); return;
        }
        settle=android.animation.ValueAnimator.ofFloat(start,commit?1:0);
        settle.setDuration(commit?160:120);
        settle.setInterpolator(new android.view.animation.PathInterpolator(.23f,1f,.32f,1f));
        settle.addUpdateListener(a->modeProgress((float)a.getAnimatedValue()));
        settle.addListener(new android.animation.AnimatorListenerAdapter() {
            @Override public void onAnimationEnd(android.animation.Animator a) {
                settle=null; modeProgress(0); if (commit) compact.accept(!compactMode);
            }
        });
        settle.start();
    }
    private View previewOwner;
    private KeyPreviewDrawable preview;

    void showPreview(android.widget.TextView key, int color, int ink) {
        clearPreview();
        if (getWidth() <= 4 || key.getWidth() == 0 || key.getHeight() == 0) return;
        android.graphics.Rect bounds = new android.graphics.Rect();
        key.getDrawingRect(bounds);
        offsetDescendantRectToMyCoords(key, bounds);
        preview = new KeyPreviewDrawable(new android.graphics.RectF(bounds), getWidth(),
                getResources().getDisplayMetrics().density, key.getText().toString(), color, ink, key.getTypeface());
        preview.setBounds(0, 0, getWidth(), getHeight());
        previewOwner = key;
        getOverlay().add(preview);
    }

    void hidePreview(View owner) {
        if (previewOwner == owner) clearPreview();
    }

    void clearPreview() {
        if (preview != null) getOverlay().remove(preview);
        preview = null;
        previewOwner = null;
    }

    @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {
        if (changed) clearPreview();
        super.onLayout(changed, l, t, r, b);
    }

    @Override protected void onDetachedFromWindow() {
        cancelModeGesture(); clearPreview();
        super.onDetachedFromWindow();
    }

    KeyboardBoard(Context context, Consumer<Boolean> compact) {
        super(context);
        this.compact = compact;
    }

    private float distance(MotionEvent event) {
        return (float) Math.hypot(event.getX(1) - event.getX(), event.getY(1) - event.getY());
    }

    private View keyAt(float x, float y) {
        View nearest = null;
        for (int i = 1; i < getChildCount(); i++) {
            View child = getChildAt(i);
            if (y < child.getTop() || y >= child.getBottom()) continue;
            KeyboardRow row;
            if (child instanceof AlphabetKeys)
                row = ((AlphabetKeys) child).rowAt(y - child.getTop());
            else if (child instanceof KeyboardRow) row = (KeyboardRow) child;
            else continue;
            if (row == null) return null;
            android.graphics.Rect bounds = new android.graphics.Rect();
            float closest = Float.MAX_VALUE;
            for (int k = 0; k < row.getChildCount(); k++) {
                View key = row.getChildAt(k);
                if (!key.isClickable()) continue;
                key.getDrawingRect(bounds);
                offsetDescendantRectToMyCoords(key, bounds);
                float dx =
                        Math.max(
                                0,
                                Math.max(
                                        bounds.left - x,
                                        x - bounds.right));
                if (dx < closest) {
                    closest = dx;
                    nearest = key;
                }
            }
            break;
        }
        return nearest;
    }

    private void queueTap(View view, boolean newPress) {
        if (view instanceof Keycap key && key.rollover != null) {
            if (newPress) KeyFeedback.play(key, android.view.HapticFeedbackConstants.KEYBOARD_TAP);
            taps.add(key.rollover);
        }
    }

    private void replay() {
        // A click may rebuild the board, so snapshot both actions first.
        Runnable[] batch = taps.toArray(new Runnable[0]);
        taps.clear();
        for (Runnable tap : batch) tap.run();
    }

    @Override
    public boolean dispatchTouchEvent(MotionEvent event) {
        int action = event.getActionMasked();
        if (action == MotionEvent.ACTION_DOWN) {
            cancelModeGesture();
            target = null;
            pinching = false;
            pinchDelta = 0;
            firstX = event.getX(); firstY = event.getY();
            target = keyAt(firstX, firstY);
        }
        // A thumb may remain down across several more taps. Its action has
        // already been replayed, so only collect newly arriving pointers.
        if (rolling) {
            if (action == MotionEvent.ACTION_POINTER_DOWN)
                queueTap(keyAt(event.getX(event.getActionIndex()), event.getY(event.getActionIndex())), true);
            if (action == MotionEvent.ACTION_POINTER_UP) replay();
            if (action == MotionEvent.ACTION_CANCEL || action == MotionEvent.ACTION_UP) {
                taps.clear(); rolling = false;
            }
            return true;
        }
        if (target != null
                && action == MotionEvent.ACTION_POINTER_DOWN
                && event.getPointerCount() == 2) {
            pairedAt = event.getEventTime();
            int second = event.getActionIndex();
            secondX = event.getX(second); secondY = event.getY(second);
            firstPointer = event.getPointerId(1 - second);
            if (canReplay.getAsBoolean() && pairedAt - event.getDownTime() < 350) {
                queueTap(target, false);
                queueTap(keyAt(secondX, secondY), true);
            }
            dispatchKey(event, MotionEvent.ACTION_CANCEL);
            target = null;
            pinching = true; pinchFinished=false;
            span = distance(event); velocity=0; lastMove=event.getEventTime();
        }
        if (pinching) {
            if (pinchFinished) return true;
            if (event.getPointerCount()>2) {
                pinchFinished=true; finishPinch(true); return true;
            }
            if (event.getPointerCount() == 2) {
                float slop = 12 * getResources().getDisplayMetrics().density;
                int first = event.findPointerIndex(firstPointer);
                if (first < 0 || Math.hypot(event.getX(first)-firstX, event.getY(first)-firstY) >= slop
                        || Math.hypot(event.getX(1-first)-secondX, event.getY(1-first)-secondY) >= slop
                        || Math.abs(distance(event)-span) >= slop) taps.clear();
            }
            if (action == MotionEvent.ACTION_MOVE && event.getPointerCount() == 2) {
                float next = distance(event) - span;
                long elapsed=event.getEventTime()-lastMove;
                if (elapsed>0) velocity=(next-pinchDelta)*1000/elapsed;
                pinchDelta=next; lastMove=event.getEventTime();
                float directed=compactMode ? pinchDelta : -pinchDelta;
                modeProgress(Math.max(0,Math.min(1,directed/(80*getResources().getDisplayMetrics().density))));
            }
            if (action == MotionEvent.ACTION_POINTER_UP || action == MotionEvent.ACTION_CANCEL) {
                pinchFinished=true;
                if (action == MotionEvent.ACTION_POINTER_UP && !taps.isEmpty()
                        && event.getEventTime()-pairedAt < 350) {
                    modeProgress(0);
                    rolling = true;
                    replay();
                } else {
                    taps.clear();
                    finishPinch(action == MotionEvent.ACTION_CANCEL);
                }
                pinchDelta = 0;
            }
            return true;
        }
        if (target == null) return super.dispatchTouchEvent(event);
        dispatchKey(event, action);
        if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) target = null;
        return true;
    }

    private void dispatchKey(MotionEvent event, int action) {
        MotionEvent copy = MotionEvent.obtain(event);
        if (target.isAttachedToWindow()) {
            copy.setAction(action);
            View ancestor = target;
            while (ancestor != this) {
                copy.offsetLocation(-ancestor.getLeft(), -ancestor.getTop());
                ancestor = (View) ancestor.getParent();
            }
            target.dispatchTouchEvent(copy);
        }
        copy.recycle();
    }
}
