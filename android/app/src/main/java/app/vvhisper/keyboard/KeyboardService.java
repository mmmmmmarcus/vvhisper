package app.vvhisper.keyboard;

import android.Manifest;
import android.content.*;
import android.content.pm.PackageManager;
import android.content.res.*;
import android.graphics.Typeface;
import android.graphics.Color;
import android.graphics.drawable.*;
import android.inputmethodservice.InputMethodService;
import android.os.*;
import android.text.InputType;
import android.view.*;
import android.view.inputmethod.*;
import android.widget.*;

import androidx.recyclerview.widget.LinearLayoutManager;
import androidx.recyclerview.widget.RecyclerView;

import java.util.*;
import java.util.concurrent.*;

public final class KeyboardService extends InputMethodService {
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Candidates dictionary = new Candidates();
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private KeyboardBoard board;
    private LinearLayout row;
    private ShortcutStrip strip;
    // The empty-shortcuts hint is a notice, not a destination: it leaves by itself.
    private final Runnable emptyHintDismiss = this::dismissEmptyHint;
    private void dismissEmptyHint() {
        if (!shortcutsRevealed || strip == null) return;
        if (strip.isUserDragging()) { main.postDelayed(emptyHintDismiss, 3000); return; }
        shortcutsRevealed = false; refreshStrip();
    }
    private FrameLayout floatingFrame;
    private AlphabetKeys alphabet;
    private View letterDelete, compactDelete;
    private float floatOffsetX, floatOffsetY;
    private ScrollView expandedPanel;
    private View deleteKey, returnKey;
    private boolean chinese,
            mini,
            shifted,
            caps,
            symbols,
            more,
            secure,
            numeric,
            phone,
            expanded,
            plainLatin;
    private boolean emoji, numericPage;
    private String englishWord = "";
    private long lastShift, voiceId;
    private int surface, keyColor, special, ink;
    private String displaced = "";
    private long pinyinRevision;
    private String spelling = "", notice = "", preview = "", deleted = "";
    private List<String> choices = Collections.emptyList();
    private int autofillGeneration;
    private final ArrayList<View> autofillChips = new ArrayList<>();
    private Dictation voice;
    private PendingDictation pending;
    private DictationPolishPipeline polishPipeline = new DictationPolishPipeline();
    private DictationLatency dictationTiming;
    private String liveFinalCandidate = "";
    private java.util.List<String> voiceDictionary = java.util.List.of();
    private boolean voiceReleased, speculativeAttempted, polishEnabled;
    private boolean sendAfter, translateAfter;
    private View languageKey;
    private KeyGesture activeGesture;
    private int activeZone = -1;
    private boolean voiceZonesVisible;

    static int zoneAt(float x, float y, int width, int height) {
        if (x < 0 || y < 0 || x >= width || y >= height) return -1;
        return Math.min(1, (int)(2 * x / width));
    }

    private int voiceZone(float x, float y) {
        if (!voiceZonesVisible || strip == null || !strip.isShown()) return -1;
        int[] origin = new int[2];
        strip.getLocationOnScreen(origin);
        return zoneAt(x-origin[0], y-origin[1], strip.getWidth(), strip.getHeight());
    }

    private void paintVoiceZones() {
        if (!voiceZonesVisible) return;
        for (int i=0; i<strip.getChildCount(); i++) {
            View icon = ((FrameLayout) strip.getChildAt(i)).getChildAt(0);
            float scale = i == activeZone ? 1.29f : 1f;
            icon.animate().cancel();
            if (!android.animation.ValueAnimator.areAnimatorsEnabled()) {
                icon.setScaleX(scale);
                icon.setScaleY(scale);
            } else {
                icon.animate().scaleX(scale).scaleY(scale).setDuration(i == activeZone ? 290 : 140)
                        .setInterpolator(new android.view.animation.OvershootInterpolator(i == activeZone ? 2f : 0f)).start();
            }
        }
    }

    private void showVoiceZones() {
        int[] icons = {R.drawable.voice_translate, R.drawable.voice_cancel};
        String[] titles = {zh() ? "翻译" : "Translate", zh() ? "取消" : "Cancel"};
        for (int i = 0; i < icons.length; i++) {
            FrameLayout zone = new FrameLayout(this);
            ImageView icon = new ImageView(this);
            icon.setImageResource(icons[i]);
            icon.setContentDescription(titles[i]);
            icon.setColorFilter(ink);
            zone.addView(icon, new FrameLayout.LayoutParams(dp(24), dp(24), Gravity.CENTER));
            strip.addView(zone, new LinearLayout.LayoutParams(0, dp(34), 1));
        }
        voiceZonesVisible = true;
        if (activeZone >= 0) paintVoiceZones();
    }

    private boolean animateLanguage;
    private long lastSpace;
    private String spaceBefore = "", spaceAfter = "";
    private long copiedCodeAt;
    private String copiedCode = "";
    private ClipboardManager.OnPrimaryClipChangedListener clipListener;
    private ClipboardHistory clipboardHistory;
    private Snippets snippets;
    private String codeSource;
    private boolean snippetsOpen;
    private boolean shortcutsRevealed, inputActive;
    private String rawToken = "";
    private Destination rawDestination;
    private List<Snippets.Entry> snippetList = Collections.emptyList();

    private record Destination(InputConnection owner, String text, int start, int end, int offset) {}
    private Destination destination() { return destination(false); }
    private Destination destination(boolean allowComposing) {
        InputConnection owner = editor();
        if (owner == null || secure || voice != null || pending != null || !allowComposing && !spelling.isEmpty()) return null;
        ExtractedText value = owner.getExtractedText(new ExtractedTextRequest(), 0);
        if (value == null || value.text == null || value.partialStartOffset >= 0
                || value.selectionStart < 0 || value.selectionEnd < 0) return null;
        return new Destination(owner, value.text.toString(), value.selectionStart, value.selectionEnd, value.startOffset);
    }
    private void clearRaw() { rawToken = ""; rawDestination = null; }
    private void loadSnippets() {
        try { snippetList = snippets.list(); }
        catch (IllegalStateException e) { snippetList = Collections.emptyList(); message(e.getMessage()); }
    }
    private InputConnection emojiOwner;
    private String emojiBefore = "", emojiAfter = "";
    private float voiceLevel, voiceInputLevel;
    private long lastMeter;
    private Destination typedDestination, correctionDestination;
    private String typedEnglish = "", correctionOriginal = "", correctionResult = "", correctionAfter = "";
    private int restorePosition = -1, selectionStart = -1, selectionEnd = -1;
    private String restoreBefore = "", restoreAfter = "";
    private final Runnable timeout =
            () -> {
                if (voice != null) {
                    DiagnosticLog.record(DiagnosticLog.Event.commitTimeout);
                    cancelVoice(true);
                    message("Dictation timed out");
                }
            };
    /** Two minutes is the service's limit. Finish normally instead of losing the hold. */
    private final Runnable holdLimit = () -> stopVoice(false);
    private final Runnable clearNotice =
            () -> {
                notice = "";
                refreshStrip();
            };

    private boolean isSelectedKeyboard() {
        String selected=android.provider.Settings.Secure.getString(getContentResolver(),android.provider.Settings.Secure.DEFAULT_INPUT_METHOD);
        return selected!=null && new ComponentName(this,KeyboardService.class).equals(ComponentName.unflattenFromString(selected));
    }

    private SharedPreferences prefs() {
        return getSharedPreferences("keyboard", 0);
    }

    private InputConnection editor() {
        return getCurrentInputConnection();
    }

    private int dp(float n) {
        return Math.round(n * getResources().getDisplayMetrics().density);
    }

    @Override
    public void onCreate() {
        super.onCreate();
        DiagnosticLog.initialize(this);
        if (VoiceService.enabled) VoiceService.initialize(this);
        wordPairs = new PersonalBigram.Store(this);
        clipboardHistory = new ClipboardHistory(this);
        snippets = new Snippets(this);
        clipListener = () -> {
            copiedCode = ""; codeSource = null;
            if (!isSelectedKeyboard() || inputActive && secure) return;
            ClipData clip = getSystemService(ClipboardManager.class).getPrimaryClip();
            String copied = ClipboardHistory.textFrom(clip);
            clipboardHistory.record(copied);
            if (copied != null) {
                String code = CopiedCode.extract(copied);
                if (code != null) { copiedCode = code; codeSource = copied; copiedCodeAt = SystemClock.uptimeMillis(); }
            }
            if (isInputViewShown()) refreshStrip();
            main.postDelayed(() -> { if (SystemClock.uptimeMillis() - copiedCodeAt >= 120000) { copiedCode = ""; refreshStrip(); } }, 120000);
        };
        getSystemService(ClipboardManager.class).addPrimaryClipChangedListener(clipListener);
        worker.execute(
                () -> {
                    try {
                        dictionary.open(this);
                        main.post(
                                () -> {
                                    if (!spelling.isEmpty()) compose();
                                });
                    } catch (Exception e) {
                        main.post(() -> message("Pinyin dictionary unavailable"));
                    }
                });
    }

    @Override
    public void onDestroy() {
        cancelVoice(false);
        main.removeCallbacksAndMessages(null);
        worker.execute(dictionary::close);
        worker.shutdown();
        getSystemService(ClipboardManager.class).removePrimaryClipChangedListener(clipListener);
        super.onDestroy();
    }

    @Override
    public boolean onEvaluateFullscreenMode() {
        return false;
    }

    @Override
    public View onCreateInputView() {
        board = new KeyboardBoard(this, this::setCompact);
        board.canReplay = () -> activeGesture != null && !activeGesture.consumed
                && !activeGesture.dictating && !activeGesture.cursor && !activeGesture.deleteSwipe
                && activeGesture.pressOwner == editor();
        board.setOrientation(LinearLayout.VERTICAL);
        board.setOnApplyWindowInsetsListener(
                (v, insets) -> {
                    reserveNavigationSpace(insets);
                    return insets;
                });
        board.post(() -> reserveNavigationSpace(board.getRootWindowInsets()));
        render();
        if (!floating()) {
            floatingFrame = null;
            return board;
        }
        // A phone in landscape keeps the host editor at its normal size.
        floatingFrame = new FrameLayout(this);
        floatingFrame.setClipChildren(false);
        floatingFrame.setClipToPadding(false);
        FrameLayout.LayoutParams panel =
                new FrameLayout.LayoutParams(dp(324), -2, Gravity.RIGHT | Gravity.BOTTOM);
        panel.rightMargin = dp(55);
        panel.bottomMargin = dp(63.5f);
        floatingFrame.addView(board, panel);
        getWindow()
                .getWindow()
                .setBackgroundDrawable(new ColorDrawable(android.graphics.Color.TRANSPARENT));
        return floatingFrame;
    }

    @Override
    public void onComputeInsets(Insets out) {
        super.onComputeInsets(out);
        if (!floating() || floatingFrame == null || !board.isShown()) return;
        int[] where = new int[2];
        board.getLocationInWindow(where);
        out.contentTopInsets =
                out.visibleTopInsets = getWindow().getWindow().getDecorView().getHeight();
        out.touchableInsets = Insets.TOUCHABLE_INSETS_REGION;
        out.touchableRegion.set(
                where[0], where[1], where[0] + board.getWidth(), where[1] + board.getHeight());
    }

    @Override
    public void onStartInput(EditorInfo info, boolean restarting) {
        super.onStartInput(info, restarting);
        inputActive=true;
        if (board != null) { board.clearPreview(); board.cancelModeGesture(); }
        shortcutsRevealed = false; snippetsOpen = false; clearRaw(); snippetList = Collections.emptyList();
        closeVoice();
        clearAutofill();
        clearPairs();
        dictionary.setPersonalized((info.imeOptions & EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING) == 0);
        dictionary.resetPinyin();
        spelling = "";
        choices = Collections.emptyList();
        deleted = "";
        notice = "";
        expanded = false;
        selectionStart = info.initialSelStart;
        selectionEnd = info.initialSelEnd;
        int type = info.inputType & InputType.TYPE_MASK_CLASS;
        int variation = info.inputType & InputType.TYPE_MASK_VARIATION;
        numeric = type == InputType.TYPE_CLASS_NUMBER || type == InputType.TYPE_CLASS_DATETIME;
        phone = type == InputType.TYPE_CLASS_PHONE;
        secure =
                (type == InputType.TYPE_CLASS_TEXT
                                && (variation == InputType.TYPE_TEXT_VARIATION_PASSWORD
                                        || variation
                                                == InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD
                                        || variation == InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD))
                        || (numeric && variation == InputType.TYPE_NUMBER_VARIATION_PASSWORD);
        plainLatin =
                secure
                        || variation == InputType.TYPE_TEXT_VARIATION_URI
                        || variation == InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS
                        || variation == InputType.TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS;
        chinese = prefs().getBoolean("chinese", Locale.getDefault().getLanguage().equals("zh"));
        mini = prefs().getBoolean("mini", false);
        caps = symbols = more = emoji = numericPage = false;
        lastSpace = 0; typedEnglish = correctionOriginal = correctionResult = ""; typedDestination = correctionDestination = null;
        englishWord = "";
        shifted =
                !plainLatin
                        && !chinese
                        && editor() != null
                        && editor().getCursorCapsMode(info.inputType) != 0;
    }

    @Override
    public void onStartInputView(EditorInfo info, boolean restarting) {
        super.onStartInputView(info, restarting);
        DirectVoice.warmUp();
        DiagnosticLog.record(DiagnosticLog.Event.keyboardOpened);
        wordPairs.update(pairToken(), null, null, null); // Applies Clear Learned Words.
        if (!secure) loadSnippets();
        if (!secure && isSelectedKeyboard()) clipboardHistory.record(ClipboardHistory.textFrom(getSystemService(ClipboardManager.class).getPrimaryClip()));
        render();
    }

    @Override
    public void onFinishInputView(boolean finishing) {
        DiagnosticLog.record(DiagnosticLog.Event.keyboardClosed);
        clearPairs();
        typedEnglish=correctionResult="";typedDestination=correctionDestination=null;
        activeZone = -1;
        if (board != null) { board.clearPreview(); board.cancelModeGesture(); }
        if (alphabet != null) alphabet.setCompact(mini, false);
        cancelVoice(false);
        clearAutofill();
        finishSpelling(false);
        deleted = "";
        main.removeCallbacks(clearNotice);
        shortcutsRevealed = false; snippetsOpen = false; clearRaw(); snippetList = Collections.emptyList();
        super.onFinishInputView(finishing);
    }

    @Override
    public void onFinishInput() {
        inputActive=false;
        if (board != null) { board.clearPreview(); board.cancelModeGesture(); }
        cancelVoice(false);
        finishSpelling(false);
        super.onFinishInput();
    }

    @Override
    public void onCurrentInputMethodSubtypeChanged(InputMethodSubtype sub) {
        super.onCurrentInputMethodSubtypeChanged(sub);
        if (sub != null) {
            finishSpelling(true);
            chinese = sub.getLanguageTag().startsWith("zh");
            prefs().edit().putBoolean("chinese", chinese).apply();
            render();
        }
    }

    @Override
    public void onUpdateSelection(int os, int oe, int ns, int ne, int cs, int ce) {
        super.onUpdateSelection(os, oe, ns, ne, cs, ce);
        selectionStart = ns;
        selectionEnd = ne;
        Destination observed = destination();
        if(typedDestination!=null && !typedDestination.equals(observed)) {typedEnglish="";typedDestination=null;}
        if(correctionDestination!=null && !correctionDestination.equals(observed)) {correctionResult="";correctionDestination=null;}

        if (!deleted.isEmpty() && (ns != restorePosition || ne != ns)) deleted = "";
        if (pending != null) {
            if (cs < 0 || ns != ne || ne != ce || !pending.owns(editor())) cancelVoice(true);
            return;
        }
        if (pairAnchor != null && !pairAnchor.equals(observed)) { boolean shown = !nextWords.isEmpty(); clearPairs(); if (shown) refreshStrip(); }
        if (rawDestination != null && !rawDestination.equals(destination())) { clearRaw(); refreshStrip(); }
        else if (snippetsOpen || symbols) refreshStrip();
        if (os == ns && oe == ne) return;
        String prefix = englishPrefix();
        if (!englishWord.equals(prefix)) {
            englishWord = prefix;
            refreshStrip();
        }
        if ((voice != null || !spelling.isEmpty()) && (cs < 0 || ns != ce || ne != ce)) {
            cancelVoice(true);
            if (editor() != null) editor().finishComposingText();
            dictionary.resetPinyin();
            spelling = "";
            choices = Collections.emptyList();
            expanded = false;
            refreshStrip();
        }
    }

    private String englishPrefix() {
        EditorInfo i = getCurrentInputEditorInfo();
        if (i == null
                || editor() == null
                || zh()
                || plainLatin
                || secure
                || numeric
                || phone
                || symbols
                || emoji
                || mini
                || voice != null
                || selectionStart != selectionEnd
                || (i.inputType & InputType.TYPE_MASK_CLASS) != InputType.TYPE_CLASS_TEXT
                || (i.inputType & InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS) != 0) return "";
        CharSequence before = editor().getTextBeforeCursor(40, 0);
        if (before == null) return "";
        int start = before.length();
        while (start > 0) {
            char c = before.charAt(start - 1);
            if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'))) break;
            start--;
        }
        return start == 0 && before.length() == 40
                ? ""
                : before.subSequence(start, before.length()).toString();
    }

    private boolean zh() {
        return chinese && !plainLatin;
    }

    private void reserveNavigationSpace(WindowInsets insets) {
        if (board == null || insets == null) return;
        int bottom =
                Build.VERSION.SDK_INT >= 30
                        ? insets.getInsets(WindowInsets.Type.navigationBars()).bottom
                        : insets.getStableInsetBottom();
        // A new keyboard window reports no insets on its first pass. Ask the display, so
        // the keyboard does not open short and then jump up by the navigation bar.
        if (bottom == 0 && Build.VERSION.SDK_INT >= 35)
            bottom = getSystemService(android.view.WindowManager.class).getCurrentWindowMetrics()
                    .getWindowInsets().getInsets(WindowInsets.Type.navigationBars()).bottom;
        board.setPadding(
                dp(mini ? 8 : floating() ? 6 : 2),
                dp(mini ? 8 : 0),
                dp(mini ? 8 : floating() ? 6 : 2),
                floating() ? 0 : dp(29.67f) + bottom);
    }

    private void render() {
        if (board == null) return;
        board.cancelModeGesture();
        board.setCompactMode(mini);
        renderKeys();
        if (floating()) addFloatingNavigation();
    }

    private void addFloatingNavigation() {
        LinearLayout nav = new LinearLayout(this);
        nav.setGravity(Gravity.CENTER_VERTICAL);
        board.addView(nav, -1, dp(44));
        TextView hide = new Keycap(this,"",R.drawable.hide_keyboard,"",ink,14,false); hide.setContentDescription("Hide keyboard");
        hide.setOnClickListener(v -> requestHideSelf(0));
        nav.addView(hide, dp(52), -1);
        FrameLayout grip = new FrameLayout(this);
        grip.setContentDescription("Move keyboard");
        View bar = new View(this);
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(ink);
        shape.setCornerRadius(dp(8));
        bar.setBackground(shape);
        bar.setAlpha(.6f);
        grip.addView(bar, new FrameLayout.LayoutParams(dp(72), dp(4), Gravity.CENTER));
        nav.addView(grip, new LinearLayout.LayoutParams(0, -1, 1));
        grip.setOnTouchListener(
                (v, event) -> {
                    if (floatingFrame == null) return false;
                    if (event.getActionMasked() == MotionEvent.ACTION_DOWN) {
                        floatOffsetX = event.getRawX() - board.getTranslationX();
                        floatOffsetY = event.getRawY() - board.getTranslationY();
                    } else if (event.getActionMasked() == MotionEvent.ACTION_MOVE) {
                        board.setTranslationX(
                                Math.max(
                                        -board.getLeft(),
                                        Math.min(
                                                floatingFrame.getWidth() - board.getRight(),
                                                event.getRawX() - floatOffsetX)));
                        board.setTranslationY(
                                Math.max(
                                        -board.getTop(),
                                        Math.min(
                                                floatingFrame.getHeight() - board.getBottom(),
                                                event.getRawY() - floatOffsetY)));
                        floatingFrame.requestLayout();
                    }
                    return true;
                });
        ImageButton picker = new ImageButton(this);
        picker.setBackgroundColor(0);
        picker.setImageResource(R.drawable.globe);
        picker.setColorFilter(ink);
        picker.setContentDescription("Choose keyboard");
        picker.setOnClickListener(
                v -> getSystemService(InputMethodManager.class).showInputMethodPicker());
        nav.addView(picker, dp(52), -1);
    }

    private void renderKeys() {
        boolean dark =
                (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                        == Configuration.UI_MODE_NIGHT_YES;
        Window window = getWindow().getWindow();
        if (Build.VERSION.SDK_INT >= 30 && window.getInsetsController() != null) {
            WindowInsetsController controller = window.getInsetsController();
            int light = WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
            controller.setSystemBarsAppearance(dark ? 0 : light, light);
            if (Build.VERSION.SDK_INT >= 35) {
                if (floating()) controller.hide(WindowInsets.Type.captionBar());
                else controller.show(WindowInsets.Type.captionBar());
            }
        } else {
            window.getDecorView()
                    .setSystemUiVisibility(dark ? 0 : View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR);
        }
        surface = dark ? 0xff1f1f1f : 0xffeeeeee;
        keyColor = dark ? 0xff393939 : 0xffffffff;
        special = dark ? 0xff474747 : 0xffd4d4d4;
        ink = dark ? 0xffe2e2e2 : 0xff1b1b1b;
        if (Build.VERSION.SDK_INT >= 34) {
            surface =
                    getColor(
                            dark
                                    ? android.R.color.system_surface_container_dark
                                    : android.R.color.system_surface_container_light);
            keyColor =
                    getColor(
                            dark
                                    ? android.R.color.system_surface_bright_dark
                                    : android.R.color.system_surface_container_lowest_light);
            ink =
                    getColor(
                            dark
                                    ? android.R.color.system_on_surface_dark
                                    : android.R.color.system_on_surface_light);
        }
        if (Build.VERSION.SDK_INT >= 31) {
            int high = getColor(android.R.color.system_neutral1_100);
            int low = getColor(android.R.color.system_neutral1_200);
            special =
                    dark
                            ? getColor(android.R.color.system_neutral1_700)
                            : android.graphics.Color.rgb(
                                    (android.graphics.Color.red(high)
                                                    + android.graphics.Color.red(low))
                                            / 2,
                                    (android.graphics.Color.green(high)
                                                    + android.graphics.Color.green(low))
                                            / 2,
                                    (android.graphics.Color.blue(high)
                                                    + android.graphics.Color.blue(low))
                                            / 2);
        }
        activeZone = -1;
        board.removeAllViews();
        alphabet = null;
        expandedPanel = null;
        deleteKey = returnKey = languageKey = null;
        GradientDrawable backdrop = new GradientDrawable();
        backdrop.setColor(surface);
        backdrop.setCornerRadius(floating() ? dp(20) : 0);
        board.setBackground(backdrop);
        board.setClipToOutline(floating());
        board.setElevation(floating() ? dp(4) : 0);
        board.setPadding(dp(floating() ? 6 : 2), 0, dp(floating() ? 6 : 2), 0);
        reserveNavigationSpace(board.getRootWindowInsets());
        strip = new ShortcutStrip(this);
        strip.setGravity(Gravity.CENTER_VERTICAL);
        board.addView(strip, -1, dp(48));
        refreshStrip();
        if (mini && !symbols && !emoji && !numericPage && !numeric && !phone) {
            strip.setVisibility(View.GONE);
            board.setPadding(dp(8), dp(8), dp(8), board.getPaddingBottom());
            newRow();
            function("↗", "Full keyboard", 1, () -> setCompact(false));
            function("●", "Hold to dictate", 6, this::toggleVoice);
            deleteButton(); actionKey();
            return;
        }
        if (expanded && !spelling.isEmpty()) {
            candidatePanel();
            return;
        }
        if (numericPage) {
            renderNumericPage();
            return;
        }
        if (numeric || phone) {
            String[] groups = {"123", "456", "789"};
            String[] extras = phone ? new String[] {"+", "*", "#"} : new String[] {"-", ".", ","};
            for (int i = 0; i < groups.length; i++) {
                newRow();
                chars(groups[i]);
                character(extras[i]);
            }
            newRow();
            deleteButton();
            character("0");
            actionKey();
            return;
        }
        if (emoji) {
            strip.setVisibility(View.GONE);
            NativeEmojiPanel panel = new NativeEmojiPanel(this, ink, () -> {
                emojiOwner = editor(); emojiBefore = contextText(true); emojiAfter = contextText(false);
            }, glyph -> {
                if (editor() == emojiOwner && emojiBefore.equals(contextText(true)) && emojiAfter.equals(contextText(false))) {
                    editor().commitText(glyph, 1); KeyFeedback.play(board, HapticFeedbackConstants.KEYBOARD_TAP);
                }
            }, () -> { emoji = false; render(); });
            board.addView(panel, -1, strip.getLayoutParams().height + keyRowsHeight(4));
            return;
        } else if (symbols) {
            newRow();
            chars(more ? "~`|•√π÷×§∆" : "1234567890");
            newRow();
            chars(more ? "€¥$¢^°={}\\" : "@#£_&-+()/");
            newRow();
            function(
                    more ? "?123" : "=\\<",
                    "More symbols",
                    1.5f,
                    () -> {
                        more = !more;
                        render();
                    });
            chars(more ? "%©®™✓[]" : zh() ? "＊「」：；！？" : "*\"':;!?");
            deleteButton();
        } else {
            newRow();
            letterGroups("qwert", "yuiop");
            newRow();
            spacer(.5f);
            letterGroups("asdfg", "hjkl");
            spacer(.5f);
            newRow();
            shiftButton();
            letterGroups("zxcv", "bnm");
            deleteButton();
        }
        newRow();
        function(
                symbols || emoji ? "ABC" : "?123",
                "Letters or symbols",
                1.25f,
                () -> {
                    finishSpelling(true);
                    snippetsOpen = false;
                    symbols = !emoji && !symbols;
                    emoji = false;
                    render();
                });
        if (symbols || plainLatin) {
            character(symbols && more ? "<" : zh() ? "，" : ",");
        } else {
            function("", "Switch typing language", 1.25f, this::switchLanguage);
            languageKey = row.getChildAt(row.getChildCount() - 1);
            ((Keycap)languageKey).setLanguage(zh(),animateLanguage); animateLanguage=false;
        }
        if (symbols)
            function(
                    "12\n34",
                    "Numeric keypad",
                    1f,
                    () -> {
                        numericPage = !numericPage;
                        render();
                    });
        else if (!plainLatin)
            function(
                    "",
                    "Emoji",
                    1f,
                    () -> {
                        finishSpelling(true);
                        emoji = !emoji;
                        render();
                    });
        if (wideLayout()) {
            function("", "Space", 2f, this::space);
            spacer(2);
            function("", "Space", 2f, this::space);
        } else function("", "Space", plainLatin ? 4.25f : zh() && !symbols ? 4f : symbols ? 3.25f : 3f, this::space);
        if (symbols || !zh() || plainLatin) character(symbols && more ? ">" : zh() ? "。" : ".");
        actionKey();

    }

    private void bindAlphabet() {
        KeyboardRow top = (KeyboardRow) board.getChildAt(1);
        KeyboardRow home = (KeyboardRow) board.getChildAt(2);
        KeyboardRow letters = (KeyboardRow) board.getChildAt(3);
        letterDelete = deleteKey;
        newRow();
        shiftButton();
        function("●", "Hold to dictate", wideLayout() ? 9f : 7f, this::toggleVoice);
        deleteButton();
        compactDelete = deleteKey;
        KeyboardRow dictate = (KeyboardRow) row;
        board.removeView(dictate);
        board.removeViews(1, 3);
        alphabet = new AlphabetKeys(this, top, home, letters, dictate, mini);
        board.addView(alphabet, 1, new LinearLayout.LayoutParams(-1, -2));
        deleteKey = mini ? compactDelete : letterDelete;
    }

    private void setCompact(boolean compact) {
        if (numeric || phone || mini == compact) return;
        cancelVoice(false); finishSpelling(true);
        emoji = numericPage = symbols = false;
        mini = compact; prefs().edit().putBoolean("mini", mini).apply();
        board.animate().cancel(); render();
        if (android.animation.ValueAnimator.areAnimatorsEnabled()) {
            board.setAlpha(.65f); board.setTranslationY(dp(compact?6:-6));
            board.animate().alpha(1).translationY(0).setDuration(160)
                    .setInterpolator(new android.view.animation.PathInterpolator(.23f,1f,.32f,1f)).start();
        } else { board.setAlpha(1); board.setTranslationY(0); }
    }

    private void renderNumericPage() {
        LinearLayout group = new LinearLayout(this);
        float pitch = floating() ? 48 : 58.98f;
        board.addView(group, -1, dp(3 * pitch));
        LinearLayout operations = new LinearLayout(this);
        operations.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(special);
        shape.setCornerRadius(dp(7));
        operations.setBackground(shape);
        // Give the entire operator column one continuous keycap.
        FrameLayout slot = new FrameLayout(this);
        group.addView(slot, new LinearLayout.LayoutParams(0, -1, 1.5f));
        FrameLayout.LayoutParams inset = new FrameLayout.LayoutParams(-1, -1);
        inset.setMargins(dp(2.33f), dp(6), dp(2.33f), 0);
        slot.addView(operations, inset);
        for (String op : new String[] {"+", "-", "*", "/"}) {
            TextView key = tile(op, op, 16);
            key.setOnClickListener(v -> type(op, false));
            operations.addView(key, new LinearLayout.LayoutParams(-1, 0, 1));
        }
        LinearLayout digits = new LinearLayout(this);
        digits.setOrientation(LinearLayout.VERTICAL);
        group.addView(digits, new LinearLayout.LayoutParams(0, -1, 8.5f));
        for (int i = 0; i < 3; i++) {
            row = new KeyboardRow(this);
            digits.addView(row, new LinearLayout.LayoutParams(-1, 0, 1));
            for (int j = 1; j <= 3; j++) {
                String n = Integer.toString(3 * i + j);
                addKey(n, n, 7f / 3, keyColor, () -> type(n, false), "symbol");
            }
            if (i == 0) function("%", "Percent", 1.5f, () -> type("%", false));
            else if (i == 1) addKey("␣", "Space", 1.5f, special, this::space, "Space");
            else deleteButton();
            for (int j = 0; j < row.getChildCount(); j++) {
                LinearLayout.LayoutParams lp =
                        (LinearLayout.LayoutParams) row.getChildAt(j).getLayoutParams();
                lp.setMargins(dp(2.33f), dp(6), dp(2.33f), 0);
            }
        }
        newRow();
        function(
                "ABC",
                "Letters or symbols",
                1.5f,
                () -> {
                    numericPage = symbols = more = false;
                    render();
                });
        function(",", ",", 1, () -> type(",", false));
        addKey(
                "!?#",
                "Symbols",
                4f / 3,
                keyColor,
                () -> {
                    numericPage = more = false;
                    render();
                },
                "Symbols");
        addKey("0", "0", 7f / 3, keyColor, () -> type("0", false), "symbol");
        addKey("=", "=", 4f / 3, keyColor, () -> type("=", false), "symbol");
        function(".", ".", 1, () -> type(".", false));
        actionKey();
    }

    private boolean floating() {
        Configuration config = getResources().getConfiguration();
        return config.orientation == Configuration.ORIENTATION_LANDSCAPE
                && config.smallestScreenWidthDp < 600;
    }

    private boolean wideLayout() {
        return !floating() && getResources().getConfiguration().screenWidthDp >= 700;
    }

    private void letterGroups(String left, String right) {
        chars(left);
        if (wideLayout()) spacer(2);
        chars(right);
    }

    private void switchLanguage() {
        typedEnglish=correctionResult="";typedDestination=correctionDestination=null;
        englishWord = "";
        finishSpelling(true);
        chinese = !chinese; animateLanguage=true;
        prefs().edit().putBoolean("chinese", chinese).apply();
        shifted = caps = false;
        render();
    }

    private void newRow() {
        row = new KeyboardRow(this);
        int n = board.getChildCount() - 1;
        board.addView(row, -1, keyRowsHeight(n + 1) - keyRowsHeight(n));
    }

    private int keyRowsHeight(int rows) {
        float pitch = floating() ? 48 : 58.98f;
        return (int) (rows * pitch * getResources().getDisplayMetrics().density);
    }

    private void spacer(float w) {
        row.addView(new View(this), new LinearLayout.LayoutParams(0, -1, w));
    }

    private void chars(String s) {
        s.codePoints().forEach(c -> character(new String(Character.toChars(c))));
    }

    private void character(String raw) {
        if (symbols && zh()) raw = MobileSymbols.chinese(raw);
        boolean letter = Character.isLetter(raw.codePointAt(0)) && !symbols;
        String label = letter && (shifted || caps) ? raw.toUpperCase(Locale.ROOT) : raw;
        boolean punctuation = board.getChildCount() == 5 && (",，.。<>".contains(raw));
        addKey(
                label,
                label,
                1,
                punctuation ? special : keyColor,
                () -> type(label, letter),
                letter ? "letter" : "symbol");
    }

    private void shiftButton() {
        function(
                caps ? "⇪" : "⇧",
                "Shift",
                1.5f,
                () -> {
                    long now = SystemClock.uptimeMillis();
                    if (!caps && shifted && now - lastShift < 420) caps = true;
                    else {
                        shifted = !shifted;
                        caps = false;
                    }
                    lastShift = now;
                    render();
                });
    }

    private void deleteButton() {
        deleteKey = function("⌫", "Delete", 1.5f, this::erase);
    }

    private void actionKey() {
        returnKey =
                addKey(
                        actionLabel(),
                        "Enter, " + actionLabel(),
                        2.5f,
                        actionLabel().equals("↵") ? special : actionFill(),
                        this::enter,
                        "action");
    }

    private int actionFill() {
        boolean dark=(getResources().getConfiguration().uiMode & android.content.res.Configuration.UI_MODE_NIGHT_MASK)==android.content.res.Configuration.UI_MODE_NIGHT_YES;
        return dark ? Color.WHITE : Color.BLACK;
    }

    private boolean actionIsSend() {
        EditorInfo info = getCurrentInputEditorInfo();
        return info != null && (info.imeOptions & EditorInfo.IME_FLAG_NO_ENTER_ACTION) == 0
                && (info.imeOptions & EditorInfo.IME_MASK_ACTION) == EditorInfo.IME_ACTION_SEND;
    }

    private String actionLabel() {
        EditorInfo i = getCurrentInputEditorInfo();
        if (i == null || (i.imeOptions & EditorInfo.IME_FLAG_NO_ENTER_ACTION) != 0) return "↵";
        if (i.actionLabel != null) return i.actionLabel.toString();
        switch (i.imeOptions & EditorInfo.IME_MASK_ACTION) {
            case EditorInfo.IME_ACTION_GO:
                return "Go";
            case EditorInfo.IME_ACTION_NEXT:
                return "Next";
            case EditorInfo.IME_ACTION_PREVIOUS:
                return "Prev";
            case EditorInfo.IME_ACTION_DONE:
                return "Done";
            case EditorInfo.IME_ACTION_SEARCH:
                return "Search";
            case EditorInfo.IME_ACTION_SEND:
                return "Send";
            default:
                return "↵";
        }
    }

    private TextView function(String label, String desc, float w, Runnable click) {
        return addKey(
                label,
                desc,
                w,
                desc.equals("Space") || desc.equals("Emoji") || desc.equals("Numeric keypad")
                        ? keyColor
                        : special,
                click,
                desc);
    }

    private TextView addKey(
            String label, String desc, float w, int color, Runnable click, String kind) {
        int icon =
                switch (desc) {
                    case "Shift" -> shifted || caps ? R.drawable.shift_on : R.drawable.shift_off;
                    case "Delete" -> R.drawable.backspace;
                    case "Enter, ↵" -> R.drawable.enter_key;
                    case "Enter, Search" -> R.drawable.search_key;
                    case "Emoji" -> R.drawable.face;
                    case "Full keyboard" -> R.drawable.open_fullscreen;
                    case "Hold to dictate" -> R.drawable.mic;
                    default -> 0;
                };
        if (kind.equals("action")) icon = actionIsSend() ? R.drawable.send_key : R.drawable.enter_key;
        int size = kind.equals("letter") || kind.equals("symbol") ? 21 : 14;
        if (desc.equals("Letters or symbols")) size = 15;
        int textColor = ink;
        if (kind.equals("action") && !label.equals("↵")) {
            textColor = color == Color.BLACK ? Color.WHITE : Color.BLACK;
        }
        Keycap cap = new Keycap(this, label, icon, "", textColor, size,
                kind.equals("letter") || kind.equals("symbol"));
        TextView key = cap;
        cap.recordingFill = keyColor;
        cap.circularPalette = desc.equals("Letters or symbols");
        // The dedicated number pad has no Space in its bottom row.
        cap.absorbsPaletteWidth = kind.equals("Space") || (numericPage && label.equals("0"));
        if (cap.circularPalette)
            cap.setAutoSizeTextTypeUniformWithConfiguration(8, size, 1, android.util.TypedValue.COMPLEX_UNIT_SP);
        key.setContentDescription(desc);
        key.setFocusable(true);
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(color);
        float radius=dp(kind.equals("action") || desc.equals("Letters or symbols") ? 28 : 7);
        shape.setCornerRadius(radius);
        cap.setFaceRadius(radius);
        cap.setFace(shape, color);
        // The character preview is the press feedback. Only keys without one ripple.
        key.setBackground(kind.equals("letter") || kind.equals("symbol") ? shape
                : new RippleDrawable(ColorStateList.valueOf(0x33888888), shape, null));
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(0, -1, w);
        p.setMargins(dp(3), dp(floating() ? 4.5f : 6), dp(3), dp(floating() ? 4.5f : 6));
        row.addView(key, p);
        key.setOnClickListener(
                v -> {
                    if (shortcutsRevealed) { shortcutsRevealed = false; refreshStrip(); }
                    if (voice != null || pending != null) cancelVoice(true);
                    click.run();
                });
        if (kind.equals("letter") || kind.equals("symbol") || desc.equals("Space") || desc.equals("Delete"))
            ((Keycap) key).rollover = click;
        key.setOnTouchListener(new KeyGesture(key, kind));
        return key;
    }

    private TextView tile(String label, String desc, int sp) {
        TextView v = new TextView(this);
        v.setText(label);
        v.setTextSize(sp);
        v.setGravity(Gravity.CENTER);
        v.setSingleLine();
        v.setTextColor(ink);
        v.setContentDescription(desc);
        v.setFocusable(true);
        return v;
    }

    @Override public boolean onKeyDown(int keyCode, KeyEvent event) {
        typedEnglish=correctionResult="";typedDestination=correctionDestination=null;
        // Hardware typing/deletion must invalidate polish before the host edits.
        if (pending != null && !KeyEvent.isModifierKey(keyCode)) cancelVoice(true);
        return super.onKeyDown(keyCode, event);
    }

    private void type(String label, boolean letter) {
        shortcutsRevealed = false; refreshStrip();
        if (pending != null) cancelVoice(true);
        if (editor() == null) return;
        deleted = ""; lastSpace = 0; correctionResult = ""; correctionDestination=null;
        if (label.equals("＿") && !rawToken.isEmpty()) label = "_";
        boolean marker = label.equals("@") || label.equals("＠");
        if (!secure && (marker || !rawToken.isEmpty())) {
            Destination before = destination();
            if (before == null || !before.equals(rawDestination)) clearRaw();
            if (before != null && before.start == before.end &&
                    (marker || !rawToken.isEmpty() && label.matches("[A-Za-z0-9_.+\\-]"))) {
                String literal = marker ? "@" : label;
                if (!before.owner.commitText(literal, 1)) { clearRaw(); return; }
                int i = before.start;
                if (i < 0 || i > before.text.length()) { clearRaw(); return; }
                rawToken += literal;
                rawDestination = new Destination(before.owner,
                        before.text.substring(0,i) + literal + before.text.substring(i),
                        i + literal.length(), i + literal.length(), before.offset);
                if (marker) loadSnippets();
                typedEnglish = "";
                if (marker && symbols) { symbols = more = false; shifted = caps = false; render(); }
                else refreshStrip();
                return;
            }
            clearRaw();
        }
        Destination beforeTyping=destination();
        boolean trackEnglish=letter && !zh() && proseCorrectionAllowed() && beforeTyping!=null
                && beforeTyping.start==beforeTyping.end && beforeTyping.start>=0 && beforeTyping.start<=beforeTyping.text.length();
        if(trackEnglish) {
            if(!beforeTyping.equals(typedDestination))typedEnglish="";
            String prefix=beforeTyping.text.substring(0,beforeTyping.start), after=beforeTyping.text.substring(beforeTyping.end);
            if(typedEnglish.isEmpty() && (!prefix.isEmpty() && !Character.isWhitespace(prefix.charAt(prefix.length()-1)) && "(\"'".indexOf(prefix.charAt(prefix.length()-1))<0
                    || !after.isEmpty() && !Character.isWhitespace(after.charAt(0))))trackEnglish=false;
        }
        if (letter && zh() && !shifted && !caps) {
            if (spelling.length() >= 256) finishSpelling(true);
            if (spelling.isEmpty()) beginPairWord();
            spelling += label;
            compose();
        } else {
            finishSpelling(true);
            String insertion = label;
            if (!zh() && !plainLatin && prefs().getBoolean("smartSpacing", true) && ",!?;:".contains(label)) insertion += " ";
            if(letter || !correctEnglishBoundary(insertion)) {
                boolean committed=editor().commitText(insertion, 1);
                if(trackEnglish && committed) {
                    typedEnglish+=label;
                    typedDestination=new Destination(beforeTyping.owner,beforeTyping.text.substring(0,beforeTyping.start)+insertion+beforeTyping.text.substring(beforeTyping.end),beforeTyping.start+insertion.length(),beforeTyping.start+insertion.length(),beforeTyping.offset);
                    if(typedEnglish.length()>32){typedEnglish="";typedDestination=null;}
                } else if(letter) {typedEnglish="";typedDestination=null;}
            }
        }
        if (symbols && label.codePoints().allMatch(c -> {
            int t = Character.getType(c); return t >= Character.DASH_PUNCTUATION && t <= Character.OTHER_PUNCTUATION || t == Character.INITIAL_QUOTE_PUNCTUATION || t == Character.FINAL_QUOTE_PUNCTUATION;
        })) { symbols = more = false; render(); }
        if (shifted && !caps) {
            shifted = false;
            render();
        }
    }

    private PersonalBigram.Store wordPairs;
    private int pairRevision;
    private Destination pairStart, pairAnchor;
    private String previousWord;
    private List<String> nextWords = Collections.emptyList();

    private int pairToken() { return getSharedPreferences("typing-learning", 0).getInt("pinyinLearningReset", 0); }
    private boolean canLearnPair() {
        EditorInfo info = getCurrentInputEditorInfo();
        return zh() && !symbols && proseCorrectionAllowed() && prefs().getBoolean("pinyinLearning", true)
                && (info.imeOptions & EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING) == 0;
    }
    private void clearPairs() {
        ++pairRevision;
        pairStart = pairAnchor = null; previousWord = null; nextWords = Collections.emptyList();
    }
    /** Only two consecutive keyboard commits with nothing changed between them form a pair. */
    private void beginPairWord() {
        Destination now = destination();
        String prior = pairAnchor != null && pairAnchor.equals(now) ? previousWord : null;
        clearPairs();
        if (now == null || now.start != now.end || now.start > now.text.length() || !canLearnPair()) return;
        pairStart = now; previousWord = prior;
    }
    private void finishPairWord(String word) {
        Destination start = pairStart;
        String prior = previousWord;
        clearPairs();
        if (start == null || !PersonalBigram.accepts(word) || !canLearnPair()) return;
        int caret = start.start + word.length();
        Destination anchor = new Destination(start.owner,
                start.text.substring(0, start.start) + word + start.text.substring(start.end), caret, caret, start.offset);
        // An editor that rewrote or refused the text did not take this word.
        if (!anchor.equals(destination())) return;
        pairAnchor = anchor; previousWord = word;
        int revision = pairRevision;
        wordPairs.update(pairToken(), prior, word, suggestions -> {
            if (revision != pairRevision || suggestions.isEmpty() || !anchor.equals(destination())) return;
            nextWords = suggestions; refreshStrip();
        });
    }
    private void acceptNextWord(String word) {
        if (pairAnchor == null || !pairAnchor.equals(destination())) { clearPairs(); refreshStrip(); return; }
        beginPairWord();
        if (editor() == null || !editor().commitText(word, 1)) { clearPairs(); refreshStrip(); return; }
        finishPairWord(word);
        refreshStrip();
    }

    private String textBeforeComposition() {
        InputConnection owner = editor();
        CharSequence before = owner == null ? null : owner.getTextBeforeCursor(64, 0);
        return before == null ? "" : before.toString();
    }

    private void compose() {
        ++pinyinRevision;
        if (editor() == null) return;
        choices = spelling.isEmpty() ? Collections.emptyList() : dictionary.lookup(spelling, this::textBeforeComposition);
        editor().setComposingText(dictionary.preedit(spelling), 1);
        if (!spelling.isEmpty() && prefs().getBoolean("mixedTyping", false) && !choices.contains(spelling)) {
            choices = new ArrayList<>(choices); choices.add(spelling);
        }
        if (!spelling.isEmpty()) {
            List<String> queries = new ArrayList<>();
            queries.add(spelling);
            queries.addAll(choices.subList(0, Math.min(5, choices.size())));
            List<String> glyphs = dictionary.emojiSuggestions(queries);
            if (!glyphs.isEmpty()) {
                choices = new ArrayList<>(choices);
                if (choices.isEmpty()) choices.add(spelling);
                choices.addAll(1, glyphs);
            }
        }
        refreshStrip();
    }

    private void finishSpelling(boolean first) {
        if (spelling.isEmpty()) return;
        // Boundaries finish the whole composition; ordinary candidate taps/Space
        // retain Rime's selected segments until the entire phrase is committed.
        if (first && !choices.isEmpty()) {
            for (int i = 0; i < 64 && !spelling.isEmpty(); i++) {
                String before = dictionary.preedit(spelling);
                accept(choices.isEmpty() ? spelling : choices.get(0));
                if (!spelling.isEmpty() && before.equals(dictionary.preedit(spelling))) { commitLiteralSpelling(); break; }
            }
        } else commitLiteralSpelling();
    }

    private void commitLiteralSpelling() {
        ++pinyinRevision;
        String literal = spelling;
        dictionary.resetPinyin();
        spelling = ""; choices = Collections.emptyList();
        clearPairs();
        if (editor() != null) editor().commitText(literal, 1);
        if (expanded) { expanded = false; render(); } else refreshStrip();
    }

    private void accept(String text) {
        ++pinyinRevision;
        boolean redraw = expanded;
        expanded = false;
        RimeEngine.Selection result = dictionary.choose(spelling, text);
        spelling = result.remaining();
        choices = Collections.emptyList();
        if (editor() != null) {
            if (!result.committed().isEmpty() || spelling.isEmpty()) editor().commitText(result.committed(), 1);
            if (!spelling.isEmpty()) compose();
        }
        if (spelling.isEmpty()) { dictionary.resetPinyin(); finishPairWord(result.committed()); }
        if (redraw) render(); else refreshStrip();
    }

    private void space() {
        deleted = "";
        if (!spelling.isEmpty()) {
            String first = choices.isEmpty() ? spelling : choices.get(0);
            accept(first.matches("[a-zA-Z]+") ? first + " " : first);
        } else if (editor() != null) {
            long now = SystemClock.uptimeMillis();
            String before = contextText(true), after = contextText(false);
            if (!plainLatin && !numeric && !phone && selectionStart == selectionEnd && now - lastSpace <= 450
                    && before.equals(spaceBefore) && after.equals(spaceAfter) && before.endsWith(" ")
                    && before.length() > 1 && Character.isLetterOrDigit(before.codePointBefore(before.length() - 1))) {
                editor().deleteSurroundingText(1, 0); editor().commitText(zh() ? "。" : ". ", 1); lastSpace = 0; typedEnglish = "";
            } else {
                if(!correctEnglishBoundary(" "))editor().commitText(" ", 1);
                lastSpace = now; spaceBefore = contextText(true); spaceAfter = contextText(false);
            }
        }
    }
    private boolean contextEndsWith(String text) {
        if (editor() == null) return false;
        CharSequence before = editor().getTextBeforeCursor(Math.max(1, text.length()), 0);
        return before != null && before.toString().endsWith(text);
    }
    private boolean proseCorrectionAllowed() {
        EditorInfo info=getCurrentInputEditorInfo();
        if(info==null || secure || plainLatin || numeric || phone || (info.inputType & InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS)!=0)return false;
        int variation=info.inputType & InputType.TYPE_MASK_VARIATION;
        return variation!=InputType.TYPE_TEXT_VARIATION_PERSON_NAME && variation!=InputType.TYPE_TEXT_VARIATION_POSTAL_ADDRESS;
    }
    private boolean correctEnglishBoundary(String suffix) {
        String original=typedEnglish;Destination target=typedDestination;
        typedEnglish="";typedDestination=null;correctionResult="";correctionDestination=null;
        if(zh() || !proseCorrectionAllowed() || !prefs().getBoolean("automaticCorrection",true)
                || original.isEmpty() || target==null || !target.equals(destination()) || target.start!=target.end
                || target.start<original.length() || !target.text.substring(0,target.start).endsWith(original)
                || suffix.isEmpty() || " .,!?;:".indexOf(suffix.charAt(0))<0)return false;
        String after=target.text.substring(target.end);
        if(!after.isEmpty() && !Character.isWhitespace(after.charAt(0)))return false;
        String prefix=target.text.substring(0,target.start-original.length());
        String fixed=dictionary.automaticCorrection(original,prefix);
        if(fixed==null || fixed.equals(original))return false;
        String replacement=fixed+suffix;
        target.owner.beginBatchEdit();
        try {
            if(!target.equals(destination()))return false;
            if(!target.owner.deleteSurroundingText(original.length(),0))return false;
            if(!target.owner.commitText(replacement,1))return true; // Never retry an unacknowledged edit.
            correctionOriginal=original;correctionResult=replacement;correctionAfter=after;
            correctionDestination=new Destination(target.owner,prefix+replacement+after,prefix.length()+replacement.length(),prefix.length()+replacement.length(),target.offset);
        } finally {target.owner.endBatchEdit();}
        return true;
    }

    private void erase() {
        if (pending != null) cancelVoice(true);
        lastSpace = 0; typedEnglish = ""; deleted = "";
        Destination before = rawDestination;
        if (before != null && before.equals(destination()) && contextEndsWith(rawToken)) {
            int end = before.start;
            if (end > 0 && before.owner.deleteSurroundingText(1, 0)) {
                rawToken = rawToken.substring(0, rawToken.length() - 1);
                rawDestination = rawToken.isEmpty() ? null : new Destination(before.owner,
                        before.text.substring(0, end - 1) + before.text.substring(end),
                        end - 1, end - 1, before.offset);
                refreshStrip();
                return;
            }
        }
        clearRaw();
        if (!spelling.isEmpty()) {
            spelling = spelling.substring(0, spelling.length() - 1);
            if (spelling.isEmpty()) accept("");
            else compose();
        } else if (!correctionResult.isEmpty() && correctionDestination!=null && correctionDestination.equals(destination()) && contextEndsWith(correctionResult) && correctionAfter.equals(contextText(false))) {
            editor().deleteSurroundingText(correctionResult.length(), 0); editor().commitText(correctionOriginal, 1);
            typedEnglish = ""; correctionResult = ""; correctionDestination=null;
        } else if (mini) editSwipe(-dp(48), 0);
        else { correctionResult = ""; correctionDestination=null; sendDownUpKeyEvents(KeyEvent.KEYCODE_DEL); }
    }

    private void enter() {
        if (pending != null) cancelVoice(true);
        deleted = "";
        if (!spelling.isEmpty()) {
            finishSpelling(false);
            return;
        }
        EditorInfo info = getCurrentInputEditorInfo();
        if (editor() == null || info == null) return;
        if (info.actionLabel != null
                && (info.imeOptions & EditorInfo.IME_FLAG_NO_ENTER_ACTION) == 0)
            editor().performEditorAction(info.actionId);
        else if (!sendDefaultEditorAction(true)) sendDownUpKeyEvents(KeyEvent.KEYCODE_ENTER);
    }

    private void submitDictation() {
        if (editor() != null && actionIsSend()) {
            if (editor().performEditorAction(EditorInfo.IME_ACTION_SEND)) return;
        }
        message("Text ready. Tap Send in the app.");
    }

    private void clearAutofill() {
        autofillGeneration++;
        autofillChips.clear();
    }

    @android.annotation.TargetApi(30)
    @Override
    public InlineSuggestionsRequest onCreateInlineSuggestionsRequest(Bundle extras) {
        android.util.Size minimum = new android.util.Size(dp(40), dp(36));
        android.util.Size maximum =
                new android.util.Size(getResources().getDisplayMetrics().widthPixels, dp(40));
        Bundle style =
                androidx.autofill.inline.UiVersions.newStylesBuilder()
                        .addStyle(
                                androidx.autofill.inline.v1.InlineSuggestionUi.newStyleBuilder()
                                        .build())
                        .build();
        android.widget.inline.InlinePresentationSpec spec =
                new android.widget.inline.InlinePresentationSpec.Builder(minimum, maximum)
                        .setStyle(style)
                        .build();
        return new InlineSuggestionsRequest.Builder(Collections.singletonList(spec))
                .setMaxSuggestionCount(6)
                .build();
    }

    @android.annotation.TargetApi(30)
    @Override
    public boolean onInlineSuggestionsResponse(InlineSuggestionsResponse response) {
        clearAutofill();
        int generation = autofillGeneration;
        refreshStrip();
        for (InlineSuggestion suggestion : response.getInlineSuggestions()) {
            suggestion.inflate(
                    this,
                    new android.util.Size(-2, dp(36)),
                    getMainExecutor(),
                    chip -> {
                        if (chip != null && generation == autofillGeneration) {
                            autofillChips.add(chip);
                            refreshStrip();
                        }
                    });
        }
        return true;
    }

    private static final String MICROPHONE_PERMISSION_NOTICE = "Microphone permission needed";

    private void refreshStrip() {
        if (strip == null) return;
        if (strip.isUserDragging() && shortcutsRevealed && voice==null && pending==null && notice.isEmpty()
                && spelling.isEmpty() && englishWord.isEmpty() && !snippetsOpen) return;
        main.removeCallbacks(emptyHintDismiss);
        strip.configure(false, false, null, null);
        voiceZonesVisible = false;
        strip.removeAllViews();
        strip.setOnTouchListener(null);
        strip.setOnClickListener(null);
        strip.setContentDescription(null);
        if (voice != null && !voiceReleased && pending == null && notice.isEmpty()) {
            showVoiceZones();
            return;
        }
        if (voice != null && (notice.isEmpty() || notice.equals("Finishing…") || notice.equals("Polishing…") || notice.equals("Translating…"))) return;
        if (voice != null || !notice.isEmpty()) {
            TextView status =
                    tile(!notice.isEmpty() ? notice : "Listening…", "Dictation status", 15);
            status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
            strip.addView(status, new LinearLayout.LayoutParams(0, -1, 1));
            if (MICROPHONE_PERMISSION_NOTICE.equals(notice)) {
                TextView settings = tile("Settings", "Open microphone permission settings", 15);
                settings.setPadding(dp(12), 0, dp(12), 0);
                settings.setOnClickListener(v -> startActivity(new Intent(
                        android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        android.net.Uri.fromParts("package", getPackageName(), null))
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)));
                strip.addView(settings, -2, -1);
            }
            if (voice != null && pending == null && !notice.equals("Finishing…"))
                tool("✓", "Finish dictation", () -> stopVoice(false));
            if (voice != null) tool("×", "Cancel dictation", () -> cancelVoice(false));
            return;
        }
        if (mini && !emoji && !symbols && !numericPage && !numeric && !phone) return;

        if (!spelling.isEmpty()) {
            shortcutsRevealed = false;
            HorizontalScrollView scroller = new CandidateScroll(this, () -> setCandidatesExpanded(true));
            scroller.setHorizontalScrollBarEnabled(false);
            LinearLayout options = new LinearLayout(this);
            for (int index=0; index<choices.size(); index++) {
                options.addView(option(choices.get(index)));
                if (index == 0) addSnippetCandidate(options, spelling, true);
            }
            scroller.addView(options,new FrameLayout.LayoutParams(-2,dp(44),Gravity.CENTER_VERTICAL));
            strip.addView(scroller, new LinearLayout.LayoutParams(0, -1, 1));
            icon(expanded ? R.drawable.expand_less : R.drawable.expand_more,
                    "Expand or collapse candidates", () -> setCandidatesExpanded(!expanded));
            return;
        }
        if (!autofillChips.isEmpty()) {
            HorizontalScrollView scroller = new HorizontalScrollView(this);
            LinearLayout chips = new LinearLayout(this);
            for (View chip : autofillChips) {
                if (chip.getParent() instanceof ViewGroup)
                    ((ViewGroup) chip.getParent()).removeView(chip);
                chips.addView(chip);
            }
            scroller.addView(chips);
            strip.addView(scroller, new LinearLayout.LayoutParams(0, -1, 1));
            return;
        }
        if (!secure && snippetsOpen) { showSnippets(snippetList, false); return; }
        if (!secure && rawToken.equals("@") && rawDestination != null && !contextEndsWith("@@")) {
            showSnippets(snippetList, true); return;
        }
        if (!nextWords.isEmpty() && zh() && !symbols && !emoji && !mini && !numericPage) {
            shortcutsRevealed = false;
            HorizontalScrollView scroller = new HorizontalScrollView(this);
            scroller.setHorizontalScrollBarEnabled(false);
            LinearLayout items = new LinearLayout(this);
            // Nothing is highlighted: Space still types a space.
            for (String word : nextWords) {
                TextView candidate = candidateLabel(word, false);
                candidate.setOnClickListener(v -> acceptNextWord(word));
                items.addView(candidate, -2, dp(44));
            }
            scroller.addView(items, new FrameLayout.LayoutParams(-2, dp(44), Gravity.CENTER_VERTICAL));
            strip.addView(scroller, new LinearLayout.LayoutParams(0, -1, 1));
            return;
        }
        if (rawToken.isEmpty() && !englishWord.isEmpty()
                && !zh()
                && !symbols
                && !emoji
                && !mini
                && !numericPage
                && !plainLatin) {
            shortcutsRevealed = false;
            List<String> options = new ArrayList<>();
            options.add(englishWord);
            List<String> glyphs = dictionary.emojiSuggestions(Collections.singletonList(englishWord));
            options.addAll(glyphs);
            if (prefs().getBoolean("autoCorrection", true)) {
                String corrected = dictionary.correctEnglish(englishWord);
                if (!corrected.equals(englishWord) && !options.contains(corrected)) options.add(corrected);
                for (String completion : dictionary.completions(englishWord)) if (!options.contains(completion)) options.add(completion);
            }
            String prefix = englishWord;
            HorizontalScrollView scroller = new HorizontalScrollView(this);
            LinearLayout items = new LinearLayout(this); scroller.setHorizontalScrollBarEnabled(false); scroller.addView(items,new FrameLayout.LayoutParams(-2,dp(44),Gravity.CENTER_VERTICAL));
            InputConnection owner = editor();
            int caret = selectionEnd;
            Destination expected = destination();
            for (int i = 0; i < Math.min(3 + glyphs.size(), options.size()); i++) {
                String option = options.get(i);
                if (i > 0 && Character.isUpperCase(prefix.charAt(0))) option = Character.toUpperCase(option.charAt(0)) + option.substring(1);
                String word = option;
                TextView candidate = candidateLabel(word, i == 0);
                candidate.setOnClickListener(v -> {
                    if (owner == null || editor() != owner || caret != selectionEnd || !englishPrefix().equals(prefix)) return;
                    Destination target = destination();
                    if (target == null || !target.equals(expected) || target.start != target.end || target.start < prefix.length() || !contextEndsWith(prefix)) return;
                    owner.beginBatchEdit();
                    try {
                        if (!owner.setComposingRegion(target.offset + target.start - prefix.length(), target.offset + target.start)) return;
                        owner.commitText(word + (!glyphs.contains(word) && prefs().getBoolean("smartSpacing", true) ? " " : ""), 1);
                    } finally { owner.endBatchEdit(); }
                    typedEnglish = "";
                });
                items.addView(candidate, -2, dp(44));
                if (i == 0) addSnippetCandidate(items, prefix, false);
            }
            strip.addView(scroller, new LinearLayout.LayoutParams(0,-1,1));
            return;
        }
        if (!emoji && !secure) {
            strip.configure(!shortcutsRevealed, shortcutsRevealed,
                    () -> { loadSnippets(); shortcutsRevealed=true; refreshStrip(); },
                    () -> { shortcutsRevealed=false; refreshStrip(); });
            if (shortcutsRevealed) addSymbolShortcuts();
            else {
                strip.setContentDescription("Show shortcuts");
                strip.setOnClickListener(v -> { loadSnippets(); shortcutsRevealed = true; refreshStrip(); });

            }
        }
    }

    private LinearLayout scrollingPills() {
        HorizontalScrollView scroll = new HorizontalScrollView(this);
        scroll.setHorizontalScrollBarEnabled(false);

        scroll.setHorizontalFadingEdgeEnabled(true);
        scroll.setFadingEdgeLength(dp(24));
        LinearLayout items = new LinearLayout(this);
        items.setGravity(Gravity.CENTER_VERTICAL);
        items.setPadding(dp(8),0,dp(8),0);
        scroll.addView(items);
        strip.addView(scroll,new LinearLayout.LayoutParams(0,-1,1));
        return items;
    }
    private TextView newPill(String title, String label, int background) {
        TextView button = tile(title, label, 15);
        button.setPadding(dp(12), 0, dp(12), 0);
        button.setMinWidth(dp(44));
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(background);
        shape.setCornerRadius(dp(24));
        button.setBackground(new InsetDrawable(shape, 0, dp(6), 0, dp(6)));
        button.setPadding(dp(12),0,dp(12),0);
        return button;
    }

    private TextView pill(LinearLayout row, String title, String label, int background, Runnable action) {
        TextView button = newPill(title, label, background);
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-2, dp(44));
        params.setMarginEnd(dp(6));
        row.addView(button, params);
        button.setOnClickListener(v -> {
            KeyFeedback.play(v, HapticFeedbackConstants.KEYBOARD_TAP);
            action.run();
        });
        return button;
    }
    private void shortcut(LinearLayout row, int drawable, String label, int color, Runnable action) {
        TextView button = pill(row,"",label,color,action);
        var icon = getDrawable(drawable).mutate(); icon.setTint(android.graphics.Color.WHITE);
        icon.setBounds(0,0,dp(20),dp(20)); button.setCompoundDrawables(icon,null,null,null);
    }
    private record ShortcutItem(String text, Snippets.Entry snippet, boolean code) {}
    private void addSymbolShortcuts() {
        if (secure) return;
        Destination target = destination();
        List<ShortcutItem> items=new ArrayList<>();
        boolean fresh = !copiedCode.isEmpty() && SystemClock.uptimeMillis()-copiedCodeAt < 120000;
        if (fresh) items.add(new ShortcutItem(copiedCode,null,true));
        for (String clip : clipboardHistory.items()) items.add(new ShortcutItem(clip,null,false));
        for (Snippets.Entry entry : snippetList) items.add(new ShortcutItem(null,entry,false));
        if (items.isEmpty()) {
            // A revealed strip with nothing to offer must not look like an ignored gesture.
            TextView hint=tile("Copied text and snippets appear here","No shortcuts yet",14);
            hint.setAlpha(.6f);
            strip.addView(hint,new LinearLayout.LayoutParams(0,-1,1));
            main.postDelayed(emptyHintDismiss, 3000);
            return;
        }
        // Bind only visible pills: retained history is no longer limited to five items.
        RecyclerView list=new RecyclerView(this);
        list.setLayoutManager(new LinearLayoutManager(this,RecyclerView.HORIZONTAL,false));
        list.setPadding(dp(8),0,dp(8),0); list.setClipToPadding(false);
        list.setAdapter(new RecyclerView.Adapter<RecyclerView.ViewHolder>() {
            @Override public RecyclerView.ViewHolder onCreateViewHolder(ViewGroup parent,int type) {
                TextView button=newPill("","",special);
                RecyclerView.LayoutParams params=new RecyclerView.LayoutParams(-2,dp(44)); params.setMarginEnd(dp(6));
                button.setLayoutParams(params); return new RecyclerView.ViewHolder(button) {};
            }
            @Override public void onBindViewHolder(RecyclerView.ViewHolder holder,int position) {
                ShortcutItem item=items.get(position); TextView button=(TextView)holder.itemView;
                if(item.snippet()!=null) {
                    Snippets.Entry entry=item.snippet();
                    button.setText(entry.abbreviation()+" · "+ClipPill.title(entry.content(),20));
                    button.setContentDescription("Insert snippet "+entry.abbreviation());
                    button.setOnClickListener(v->{KeyFeedback.play(v,HapticFeedbackConstants.KEYBOARD_TAP);insertSnippet(entry,target,"");});
                } else if(item.code()) {
                    button.setText("#  "+item.text()); button.setContentDescription("Paste Code");
                    button.setOnClickListener(v->{if(target!=null && target.equals(destination()) && item.text().equals(copiedCode)) pasteCode();});
                } else {
                    String clip=item.text();
                    button.setText(ClipPill.title(clip,20)); button.setContentDescription("Paste "+ClipPill.kind(clip)+": "+ClipPill.title(clip,70));
                    button.setOnClickListener(v->{
                        if(target!=null && target.equals(destination()) && clipboardHistory.items().contains(clip)) {
                            KeyFeedback.play(v,HapticFeedbackConstants.KEYBOARD_TAP);
                            target.owner.commitText(clip,1); typedEnglish=correctionOriginal=correctionResult=deleted="";
                        }
                    });
                }
            }
            @Override public int getItemCount() { return items.size(); }
        });
        // Raise the 44dp shortcut row by 2dp inside the 48dp header.
        LinearLayout.LayoutParams layout = new LinearLayout.LayoutParams(0,dp(44),1);
        layout.gravity = Gravity.TOP;
        strip.addView(list,layout);
    }
    private void showSnippets(List<Snippets.Entry> items, boolean matching) {
        if (!matching) pill(strip,"‹","Back to clipboard",special,()->{snippetsOpen=false; refreshStrip();});
        Destination target = matching ? rawDestination : destination();
        String token = matching ? rawToken : "";
        if (items.isEmpty()) {
            strip.addView(tile("Add snippets in vvhisper settings", "No snippets", 14));
            return;
        }
        RecyclerView list = new RecyclerView(this);
        list.setLayoutManager(new LinearLayoutManager(this, RecyclerView.HORIZONTAL, false));
        list.setAdapter(new RecyclerView.Adapter<RecyclerView.ViewHolder>() {
            @Override public RecyclerView.ViewHolder onCreateViewHolder(ViewGroup parent, int type) {
                TextView button = newPill("", "", special);
                RecyclerView.LayoutParams params = new RecyclerView.LayoutParams(-2, -1);
                params.setMarginEnd(dp(6));
                button.setLayoutParams(params);
                return new RecyclerView.ViewHolder(button) {};
            }
            @Override public void onBindViewHolder(RecyclerView.ViewHolder holder, int position) {
                Snippets.Entry entry = items.get(position);
                TextView button = (TextView) holder.itemView;
                button.setText(entry.abbreviation() + " · " + ClipPill.title(entry.content(), 20));
                button.setContentDescription("Insert snippet " + entry.abbreviation());
                button.setOnClickListener(v -> {
                    KeyFeedback.play(v, HapticFeedbackConstants.KEYBOARD_TAP);
                    insertSnippet(entry, target, token);
                });
            }
            @Override public int getItemCount() { return items.size(); }
        });
        strip.addView(list, new LinearLayout.LayoutParams(0, -1, 1));
    }

    private void insertSnippet(Snippets.Entry entry, Destination target, String token) {
        if (!isInputViewShown() || target == null || target.start != target.end || !target.equals(destination())) return;
        try {
            if (!snippets.list().contains(entry)) {
                loadSnippets();
                refreshStrip();
                return;
            }
        } catch (IllegalStateException error) {
            message(error.getMessage());
            return;
        }
        boolean matching = !token.isEmpty();
        if (matching && (!token.equals(rawToken) || !target.equals(rawDestination)
                || !contextEndsWith(token))) return;
        InputConnection connection = target.owner;
        connection.beginBatchEdit();
        try {
            if (matching && !connection.setComposingRegion(target.offset + target.start - token.length(),
                    target.offset + target.start)) return;
            connection.commitText(entry.content(), 1);
            clearRaw();
            typedEnglish = correctionOriginal = correctionResult = deleted = "";
        } finally {
            connection.endBatchEdit();
        }
        refreshStrip();
    }

    private void addSnippetCandidate(LinearLayout container, String token, boolean composing) {
        if (secure || plainLatin || token.isEmpty() || !rawToken.isEmpty()) return;
        Snippets.Entry entry = Snippets.match(snippetList, token);
        Destination target = destination(composing);
        if (entry == null || target == null || target.start != target.end) return;
        long revision = pinyinRevision;
        String visible = composing ? dictionary.preedit(token) : token;
        if (!contextEndsWith(visible)) return;
        TextView candidate = candidateLabel(ClipPill.title(entry.content(), 60), false);
        candidate.setContentDescription("Insert snippet " + entry.abbreviation());
        candidate.setOnClickListener(v -> {
            if (!isInputViewShown() || secure || plainLatin || !target.equals(destination(composing)) || !contextEndsWith(visible)) return;
            if (composing ? revision != pinyinRevision || !token.equals(spelling) : !token.equals(englishPrefix())) return;
            try { if (!snippets.list().contains(entry)) { loadSnippets(); refreshStrip(); return; } }
            catch (IllegalStateException e) { return; }
            InputConnection owner = target.owner;
            owner.beginBatchEdit();
            try {
                if (target.start < visible.length() || !owner.setComposingRegion(target.offset+target.start-visible.length(), target.offset+target.start)) return;
                if (!owner.commitText(entry.content(), 1)) return;
                spelling = ""; pinyinRevision++; dictionary.resetPinyin(); choices = Collections.emptyList();
                typedEnglish = englishWord = correctionOriginal = correctionResult = ""; clearRaw();
            } finally { owner.endBatchEdit(); }
            expanded = false; refreshStrip();
        });
        container.addView(candidate, -2, dp(44));
    }

    private void pillBackground(View view) {
        GradientDrawable shape = new GradientDrawable(); shape.setColor(special); shape.setCornerRadius(dp(18));
        view.setBackground(new InsetDrawable(shape, dp(3), dp(6), dp(3), dp(6)));
    }
    private void openShortcut(String app) {
        try {
            Intent intent;
            if (app.equals("password")) {
                intent = getPackageManager().getLaunchIntentForPackage("com.onepassword.android");
                if (intent == null) intent = getPackageManager().getLaunchIntentForPackage("com.agilebits.onepassword");
                if (intent == null) { message("Install 1Password to use this shortcut"); return; }
            } else if (app.equals("messages")) intent = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_APP_MESSAGING);
            else intent = new Intent(Intent.ACTION_DIAL);
            startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        } catch (ActivityNotFoundException error) { message("This app is unavailable"); }
    }

    private void setCandidatesExpanded(boolean value) {
        if (expanded == value) return;
        expanded = value;
        if (value && !spelling.isEmpty()) {
            LinkedHashSet<String> all = new LinkedHashSet<>(choices);
            all.addAll(dictionary.morePinyin());
            choices = new ArrayList<>(all);
        }
        render();
        View panel=expandedPanel != null ? expandedPanel : strip;
        if (android.animation.ValueAnimator.areAnimatorsEnabled()) {
            panel.setAlpha(.6f); panel.setTranslationY(dp(value ? -10 : 6));
            panel.animate().alpha(1).translationY(0).setDuration(180)
                .setInterpolator(new android.view.animation.PathInterpolator(.23f,1f,.32f,1f)).start();
        }
    }

    private void toolbarSpace() {
        strip.addView(new View(this), new LinearLayout.LayoutParams(0, 1, 1));
    }

    private void pasteCode() {
        ClipboardManager manager = getSystemService(ClipboardManager.class);
        ClipData clip = manager.getPrimaryClip();
        if (clip == null || clip.getItemCount() != 1 || editor() == null) return;
        String text = ClipboardHistory.textFrom(clip);
        if (text == null || !text.equals(codeSource)) return;
        String code = CopiedCode.extract(text);
        if (code != null && code.equals(copiedCode) && SystemClock.uptimeMillis() - copiedCodeAt < 120000) { editor().commitText(code, 1); copiedCode = ""; codeSource = null; refreshStrip(); }
        else message("No unique verification code");
    }

    private ImageButton icon(int resource, String label, Runnable click) {
        ImageButton button = new ImageButton(this);
        button.setImageResource(resource);
        button.setImageTintList(ColorStateList.valueOf(ink));
        button.setScaleType(ImageView.ScaleType.FIT_CENTER);
        button.setPadding(dp(12), dp(12), dp(12), dp(12));
        button.setBackgroundColor(0);
        button.setContentDescription(label);
        button.setOnClickListener(v -> click.run());
        if (resource == R.drawable.mic) {
            GradientDrawable circle = new GradientDrawable();
            circle.setShape(GradientDrawable.OVAL);
            circle.setColor(keyColor);
            int inset = dp(5);
            button.setBackground(new InsetDrawable(circle, inset));
        }
        strip.addView(button, dp(44), dp(44));
        return button;
    }

    private void tool(String text, String label, Runnable click) {
        TextView view = tile(text, label, 22);
        view.setOnClickListener(v -> click.run());
        strip.addView(view, dp(46), -1);
    }

    private TextView candidateLabel(String word, boolean selected) {
        TextView view=tile(word,word,18);
        view.setIncludeFontPadding(false); view.setTypeface(Typeface.DEFAULT,Typeface.NORMAL);
        view.setHeight(dp(44)); view.setGravity(Gravity.CENTER);
        if(selected) {
            GradientDrawable shape=new GradientDrawable(); shape.setColor(special); shape.setCornerRadius(dp(6));
            view.setBackground(new InsetDrawable(shape,dp(3),dp(6),dp(3),dp(6)));
        }
        view.setPadding(dp(15),0,dp(15),0);
        return view;
    }

    private TextView option(String word) {
        TextView v = candidateLabel(word, !choices.isEmpty() && word.equals(choices.get(0)));
        InputConnection owner = editor();
        String original = spelling;
        long revision = pinyinRevision;
        v.setOnClickListener(it -> {
            if (owner != null && editor() == owner && revision == pinyinRevision && original.equals(spelling) && contextEndsWith(dictionary.preedit(original))) accept(word);
        });
        return v;
    }

    private void candidatePanel() {
        expandedPanel = new ScrollView(this);
        LinearLayout list = new LinearLayout(this);
        list.setOrientation(LinearLayout.VERTICAL);
        LinearLayout line = null;
        int width = 0, available = getResources().getDisplayMetrics().widthPixels - dp(8);
        for (String word : choices) {
            TextView v = option(word);
            int needed = (int) v.getPaint().measureText(word) + dp(30);
            if (line == null || width + needed > available) {
                line = new LinearLayout(this);
                list.addView(line);
                width = 0;
            }
            line.addView(v);
            width += needed;
        }
        LinearLayout snippetsRow = new LinearLayout(this);
        addSnippetCandidate(snippetsRow, spelling, true);
        if (snippetsRow.getChildCount() > 0) list.addView(snippetsRow, Math.min(1, list.getChildCount()));
        expandedPanel.addView(list);
        board.addView(expandedPanel, -1, keyRowsHeight(4));
    }

    private void settings() {
        startActivity(
                new Intent(this, SetupActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
    }

    private void message(String text) {
        notice = text;
        refreshStrip();
        main.removeCallbacks(clearNotice);
        main.postDelayed(clearNotice, 3500);
    }

    private void toggleVoice() {
        if (voice == null) beginVoice();
        else stopVoice(false);
    }

    private void beginVoice() {
        activeZone = -1;
        if (secure || editor() == null || voice != null) return;
        DiagnosticLog.record(DiagnosticLog.Event.hold);
        if (VoiceService.enabled && !VoiceService.enrolled()) {
            DiagnosticLog.record(DiagnosticLog.Event.activationRequired);
            message("Open vvhisper → Voice Access to pair this device.");
            return;
        }
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO)
                != PackageManager.PERMISSION_GRANTED) {
            DiagnosticLog.record(DiagnosticLog.Event.microphoneDenied);
            message(MICROPHONE_PERMISSION_NOTICE);
            return;
        }
        finishSpelling(true);
        deleted = "";
        notice = "";
        preview = "";
        sendAfter = translateAfter = false;
        typedEnglish = correctionResult = "";
        CharSequence selected = editor().getSelectedText(0);
        displaced = selected == null ? "" : selected.toString();
        InputConnection owner = editor();
        int start = Math.min(selectionStart, selectionEnd);
        boolean sentencePunctuation = prefs().getBoolean("sentencePunctuation", true);
        long id = ++voiceId;
        dictationTiming = new DictationLatency();
        dictationTiming.put("packetMilliseconds", prefs().getInt("dictationAudioPacketMilliseconds", 100) == 200 ? 200 : 100);
        voiceReleased = speculativeAttempted = false; liveFinalCandidate = "";
        java.util.ArrayList<String> words = new java.util.ArrayList<>();
        try {
            var entries = PortableConfiguration.cached(this).profile.optJSONArray("dictionary");
            if (entries != null) for (int i = 0; i < entries.length(); i++) {
                String word = entries.getString(i).trim();
                if (!word.isEmpty()) words.add(word);
            }
        } catch (Exception ignored) { }
        voiceDictionary = java.util.List.copyOf(words);
        var dictionary = voiceDictionary;
        polishPipeline.cancel();
        polishPipeline = new DictationPolishPipeline((source, key, completion) -> DictationPolisher.start(source, key, dictionary, translateAfter, completion));
        DictationMode mode = DictationMode.load(prefs());
        polishEnabled = mode == DictationMode.POLISHED;
        DiagnosticLog.record(switch (mode) {
            case FASTEST -> DiagnosticLog.Event.modeFastest;
            case BALANCED -> DiagnosticLog.Event.modeBalanced;
            case POLISHED -> DiagnosticLog.Event.modePolished;
        });
        clearPairs();
        try {
            voice =
                    Dictation.start(
                            this,
                            VoiceService.enabled ? "" : ProviderKey.SEED.read(this),
                            zh() ? "zh-CN" : "en-US",
                            new Dictation.Listener() {
                                private String previous = "";
                                public void text(String result, boolean done) {
                                    if (id != voiceId || pending != null || editor() != owner) return;
                                    if (!result.isEmpty() && dictationTiming != null) dictationTiming.firstText();
                                    if (done) {
                                        preview = result.isEmpty() ? previous : result;
                                        finalizeRecognition(owner, start, sentencePunctuation);
                                    } else if (!result.isEmpty()) {
                                        // The owned composing span is provisional: show each partial immediately.
                                        String agreed = result;
                                        previous = result;
                                        if (!preview.equals(agreed)) {
                                            preview = agreed;
                                            editor().setComposingText(preview, 1);
                                        }
                                    }
                                }

                                public void liveFinal(String text) {
                                    if (id != voiceId || editor() != owner || pending != null) return;
                                    liveFinalCandidate = text.trim(); speculatePolish();
                                }
                                public void route(String path) {
                                    if (id == voiceId && dictationTiming != null) dictationTiming.put("path", path);
                                }
                                public void timing(String stage) {
                                    long at = android.os.SystemClock.elapsedRealtime();
                                    main.post(() -> {
                                        if (id != voiceId || dictationTiming == null) return;
                                        long origin = stage.equals("micLive") ? dictationTiming.started : dictationTiming.released;
                                        if (origin != 0) dictationTiming.put(stage, Math.max(0, at - origin) / 1000.0);
                                    });
                                }
                                public void level(float level) {
                                    main.post(() -> { if (id == voiceId && voice != null && !voiceReleased && pending == null && notice.isEmpty()) updateVoiceLevel(level); });
                                }
                                public void error(String reason) {
                                    if (id == voiceId && pending == null) {
                                        cancelVoice(true);
                                        message(reason);
                                    }
                                }
                            });
            updateVoiceLevel(0); refreshStrip();
            main.postDelayed(holdLimit, 118000);
        } catch (Exception e) {
            closeVoice();
            message("Check the speech service and microphone in Settings");
        }
    }

    private void speculatePolish() {
        if (translateAfter || !voiceReleased || speculativeAttempted || liveFinalCandidate.isEmpty() ||
                (!polishEnabled || (voiceDictionary.isEmpty() && DictationShortText.skipsPolishing(liveFinalCandidate)))) return;
        try {
            String key = VoiceService.enabled ? "" : ProviderKey.ARK.read(this);
            if (!VoiceService.enabled && key.isEmpty()) return;
            speculativeAttempted = true;
            polishPipeline.start(liveFinalCandidate, key);
            if (dictationTiming != null) dictationTiming.put("speculation", "started");
        } catch (Exception ignored) {}
    }

    private void finalizeRecognition(InputConnection owner, int start, boolean sentencePunctuation) {
        preview = preview.trim();
        if (preview.isEmpty()) { closeVoice(); return; }
        if (dictationTiming != null) dictationTiming.mark("recognition");
        if (!translateAfter && (!polishEnabled || (voiceDictionary.isEmpty() && DictationShortText.skipsPolishing(preview)))) {
            if (dictationTiming != null) { dictationTiming.put("polish", polishEnabled ? "skippedShort" : "disabled"); dictationTiming.mark("textReady"); }
            boolean committed = owner.commitText(SentencePunctuation.apply(preview, sentencePunctuation), 1);
            if (committed) DiagnosticLog.record(DiagnosticLog.Event.commitAcknowledged);
            if (committed && dictationTiming != null) dictationTiming.mark("committed");
            boolean send = committed && sendAfter;
            closeVoice(); if (send) submitDictation(); return;
        }
        main.removeCallbacks(timeout);
        main.removeCallbacks(clearNotice);
        if (preview.isEmpty()) {
            closeVoice();
            return;
        }
        String key = "";
        if (!VoiceService.enabled && (translateAfter || polishEnabled)) {
            try { key = ProviderKey.ARK.read(this); } catch (Exception ignored) { }
        }
        String unavailable = translateAfter ? "Translation unavailable in this editor." : "Polishing unavailable in this editor.";
        if ((!VoiceService.enabled && key.isEmpty()) || start < 0 || owner.getExtractedText(new ExtractedTextRequest(), 0) == null) {
            boolean send = owner.commitText(SentencePunctuation.apply(preview, sentencePunctuation), 1) && sendAfter;
            closeVoice();
            message(!VoiceService.enabled && key.isEmpty()
                    ? "Import a profile with a polishing key in vvhisper → Sync."
                    : unavailable);
            if (send) submitDictation();
            return;
        }
        if (!owner.setComposingText(preview, 1)) {
            owner.commitText(SentencePunctuation.apply(preview, sentencePunctuation), 1);
            closeVoice();
            message(unavailable);
            return;
        }
        PendingDictation draft = new PendingDictation(owner, start, preview);
        if (!draft.owns(owner)) {
            // Editors that cannot verify the range keep the ASR draft locally.
            owner.finishComposingText();
            closeVoice();
            message(unavailable);
            return;
        }
        pending = draft;
        notice = translateAfter ? "Translating…" : "Polishing…";
        refreshStrip();
        DiagnosticLog.record(DiagnosticLog.Event.polishStarted);
        boolean reused = polishPipeline.matches(preview);
        if (dictationTiming != null && speculativeAttempted) dictationTiming.put("speculation", reused ? "reused" : "discarded");
        polishPipeline.select(preview, key,
                (text, error) -> finishPolish(draft, text, sentencePunctuation, error));
    }

    private void finishPolish(PendingDictation draft, String text, boolean sentencePunctuation, String error) {
        if (pending != draft) return;
        if (dictationTiming != null) { dictationTiming.put("polishDuration", polishPipeline.duration()); dictationTiming.mark("textReady"); }
        boolean committed = draft.complete(editor(), translateAfter && error == null && text != null ? text : SentencePunctuation.apply(text == null ? preview : text, sentencePunctuation));
        DiagnosticLog.record(DiagnosticLog.Event.polishFinished, error == null ? null : DictationFailure.OTHER, null, 0);
        if (committed) DiagnosticLog.record(DiagnosticLog.Event.commitAcknowledged);
        if (committed && dictationTiming != null) dictationTiming.mark("committed");
        boolean send = committed && sendAfter;
        closeVoice();
        if (error != null) message(error + ". Kept the transcript.");
        if (send) submitDictation();
    }

    private void updateVoiceLevel(float raw) {
        long now = SystemClock.uptimeMillis();
        boolean listening = voice != null && !voiceReleased && pending == null && notice.isEmpty();
        voiceInputLevel = listening && Float.isFinite(raw) ? Math.max(0, Math.min(1, raw)) : 0;
        float target = listening ? (float) Math.pow(Math.max(0, (voiceInputLevel - .06f) / .94f), .65) : 0;
        float dt = Math.max(0, now - lastMeter); lastMeter = now;
        voiceLevel += (target - voiceLevel) * (1f - (float) Math.exp(-dt / (target > voiceLevel ? 35 : 140)));
        if (!listening) voiceLevel = 0;
        if (board != null) illuminate(board, listening);
    }
    private void illuminate(View view, boolean listening) {
        if (view instanceof Keycap) {
            Keycap cap = (Keycap) view;
            int[] a = new int[2], b = new int[2]; cap.getLocationOnScreen(a); board.getLocationOnScreen(b);
            float position = (a[0] - b[0] + cap.getWidth() / 2f) / Math.max(1, board.getWidth());
            float extent = Math.max(0, 1 - Math.abs(position - .5f) * 2 / Math.max(.12f, voiceLevel));
            boolean motion = android.animation.ValueAnimator.areAnimatorsEnabled();
            cap.setVoice(listening, motion ? extent * voiceLevel : listening && Math.abs(position-.5f)<.2f ? .2f : 0);
        } else if (view instanceof ViewGroup) {
            ViewGroup group = (ViewGroup) view;
            for (int i = 0; i < group.getChildCount(); i++) illuminate(group.getChildAt(i), listening);
        }
    }

    private void stopVoice(boolean send) { stopVoice(send, false); }

    private void stopVoice(boolean send, boolean translate) {
        if (voice == null || pending != null || voiceReleased) return;
        sendAfter = send;
        translateAfter = translate;
        voiceReleased = true;
        DiagnosticLog.record(DiagnosticLog.Event.released);
        if (translate) DiagnosticLog.record(DiagnosticLog.Event.translate);
        if (dictationTiming != null) { dictationTiming.released = SystemClock.elapsedRealtime(); dictationTiming.duration("hold", dictationTiming.started); }
        voice.stop();
        speculatePolish();
        notice = "Finishing…"; updateVoiceLevel(0);
        refreshStrip();
        main.removeCallbacks(holdLimit);
        main.removeCallbacks(timeout);
        // SeedStreams owns the real budgets: up to 12 s while connecting, then a 6 s resend.
        main.postDelayed(timeout, 20000);
    }

    private void closeVoice() {
        ++voiceId;
        polishPipeline.cancel();
        if (dictationTiming != null) { dictationTiming.save(this); dictationTiming = null; }
        pending = null;
        main.removeCallbacks(holdLimit);
        main.removeCallbacks(timeout);
        if (voice != null) voice.cancel();
        voice = null;
        activeZone = -1;
        preview = "";
        displaced = "";
        notice = "";
        sendAfter = translateAfter = false; updateVoiceLevel(0);
        refreshStrip();
    }

    private void cancelVoice(boolean keep) {
        if (voice == null && pending == null) return;
        DiagnosticLog.record(DiagnosticLog.Event.cancelled);
        if (pending != null) pending.cancel(editor());
        else if (!preview.isEmpty() && editor() != null) {
            if (keep) editor().finishComposingText();
            else editor().commitText(displaced, 1);
        }
        closeVoice();
    }

    private void editSwipe(float dx, float dy) {
        if (pending != null) cancelVoice(true);
        if (editor() == null) return;
        finishSpelling(true);
        if (-dy > Math.abs(dx)) {
            ExtractedText text = editor().getExtractedText(new ExtractedTextRequest(), 0);
            if (text != null && text.text != null && text.partialStartOffset < 0 && text.startOffset == 0)
                editor().setSelection(text.text.length(), text.text.length());
            else {
                long now = SystemClock.uptimeMillis();
                editor().sendKeyEvent(new KeyEvent(now, now, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MOVE_END, 0, KeyEvent.META_CTRL_ON));
                editor().sendKeyEvent(new KeyEvent(now, now, KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MOVE_END, 0, KeyEvent.META_CTRL_ON));
            }
            deleted = "";
        } else if (dy > Math.abs(dx)) {
            editor().commitText("\u2028", 1);
            deleted = "";
        } else if (dx > 0) {
            if (!deleted.isEmpty()
                    && selectionStart == restorePosition
                    && selectionEnd == selectionStart
                    && restoreBefore.contentEquals(contextText(true))
                    && restoreAfter.contentEquals(contextText(false)))
                editor().commitText(deleted, 1);
            deleted = "";
        } else if (!secure && selectionStart == selectionEnd) {
            CharSequence before = editor().getTextBeforeCursor(256, 0);
            if (before == null) return;
            String text = before.toString();
            int i = text.length();
            while (i > 0 && Character.isWhitespace(text.codePointBefore(i)) && text.charAt(i - 1) != '\n')
                i -= Character.charCount(text.codePointBefore(i));
            if (i > 0) {
                android.icu.text.BreakIterator words = android.icu.text.BreakIterator.getWordInstance(zh() ? Locale.CHINESE : Locale.ENGLISH);
                words.setText(text.substring(0, i));
                int boundary = words.preceding(i);
                i = Math.max(0, boundary);
            }
            deleted = text.substring(i);
            restorePosition = selectionStart - deleted.length();
            restoreBefore = text.substring(Math.max(0, i - 16), i);
            restoreAfter = contextText(false);
            editor().deleteSurroundingText(deleted.length(), 0);
        }
    }

    private String contextText(boolean before) {
        CharSequence value =
                before ? editor().getTextBeforeCursor(16, 0) : editor().getTextAfterCursor(16, 0);
        return value == null ? "" : value.toString();
    }

    private boolean inside(View v, float x, float y) {
        if (v == null) return false;
        int[] loc = new int[2];
        v.getLocationOnScreen(loc);
        return x >= loc[0]
                && x < loc[0] + v.getWidth()
                && y >= loc[1]
                && y < loc[1] + v.getHeight();
    }

    static int holdDelayMillis(String kind, boolean gap) {
        if (gap || kind.equals("letter")) return 200;
        return kind.equals("Hold to dictate") ? 250 : 380;
    }

    private final class KeyGesture implements View.OnTouchListener {
        final TextView key;
        final String kind;
        float x, y;
        boolean consumed, dictating, cursor, gap, deleteSwipe, clearedAll;
        Destination deleteOwner;
        InputConnection pressOwner;
        long heldId;
        PopupWindow bubble;
        DeleteExpansion deleteExpansion;
        LinearLayout alternatives;
        List<String> symbolsToChoose;
        int symbolIndex;
        String symbolBefore, symbolAfter;
        InputConnection symbolOwner;
        void hideBubble() { removeDeleteExpansion(); if (board != null) board.hidePreview(key); if (bubble != null) bubble.dismiss(); bubble = null; alternatives = null; symbolsToChoose = null; }
        void removeDeleteExpansion() {
            clearTarget=null;
            if(deleteExpansion!=null) {
                deleteExpansion.cancel(); if(board!=null)board.getOverlay().remove(deleteExpansion); deleteExpansion=null;
            }
        }
        void dismissClearTarget() {
            clearTarget=null;
            DeleteExpansion retiring=deleteExpansion; deleteExpansion=null;
            if(retiring!=null && board!=null) {
                KeyboardBoard host=board;
                retiring.dismiss(()->host.getOverlay().remove(retiring));
            }
        }
        android.graphics.Rect clearTarget;
        void showClearTarget() {
            removeDeleteExpansion();
            if (!(key.getParent() instanceof LinearLayout parent) || board==null) return;
            int index=parent.indexOfChild(key); if(index<1)return;
            View neighbor=parent.getChildAt(index-1);
            // On the alphabet row, extend across M to the N clear-all target.
            if(index>=2 && neighbor instanceof TextView label && label.getText().toString().equalsIgnoreCase("m"))
                neighbor=parent.getChildAt(index-2);
            int[] xy=new int[2];neighbor.getLocationOnScreen(xy);
            // Mini's Dictate key is wide: expose only its rightmost key-sized region.
            int width=Math.min(neighbor.getWidth(),dp(48));
            clearTarget=new android.graphics.Rect(xy[0]+neighbor.getWidth()-width,xy[1],xy[0]+neighbor.getWidth(),xy[1]+neighbor.getHeight());
            int[] origin=new int[2];board.getLocationOnScreen(origin);
            android.graphics.Rect neighborBounds=new android.graphics.Rect(clearTarget);neighborBounds.offset(-origin[0],-origin[1]);
            android.graphics.Rect keyBounds=new android.graphics.Rect();key.getDrawingRect(keyBounds);board.offsetDescendantRectToMyCoords(key,keyBounds);
            deleteExpansion=new DeleteExpansion(board,keyBounds,neighborBounds,special,ink);
            board.getOverlay().add(deleteExpansion);deleteExpansion.reveal();
        }

        void preview() {
            if (!kind.equals("letter") && !kind.equals("symbol")) return;
            board.showPreview(key, keyColor, ink);
        }
        void showSymbols() {
            hideBubble(); symbolsToChoose = MobileSymbols.alternatives(key.getText().toString());
            symbolBefore = contextText(true); symbolAfter = contextText(false); symbolOwner = editor(); symbolIndex = 0;
            alternatives = new LinearLayout(KeyboardService.this); alternatives.setBackgroundColor(keyColor);
            for (String value : symbolsToChoose) alternatives.addView(tile(value,value,25),new LinearLayout.LayoutParams(0,-1,1));
            int width = Math.min(board.getWidth(), dp(44)*symbolsToChoose.size());
            bubble = new PopupWindow(alternatives,width,dp(54),false); bubble.setTouchable(false); bubble.setElevation(dp(4));
            showAboveKey(0);
            for (int i=0;i<alternatives.getChildCount();i++) alternatives.getChildAt(i).setAlpha(i==0 ? 1 : .45f);
        }

        private void showAboveKey(int offset) {
            // Drop-down offsets are relative to the key. The IME window has its own screen origin.
            int[] anchor = new int[2], keyboard = new int[2];
            key.getLocationOnScreen(anchor);
            board.getLocationOnScreen(keyboard);
            int left = Math.max(keyboard[0], Math.min(anchor[0] + offset,
                    keyboard[0] + board.getWidth() - bubble.getWidth()));
            bubble.showAsDropDown(key, left - anchor[0], -key.getHeight() - bubble.getHeight(), Gravity.LEFT);
        }

        KeyGesture(TextView key, String kind) {
            this.key = key;
            this.kind = kind;
            key.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener() {
                public void onViewAttachedToWindow(View v) {}
                public void onViewDetachedFromWindow(View v) { if(activeGesture==KeyGesture.this)activeGesture=null; activeZone = -1; hideBubble(); key.removeCallbacks(holdAction); key.removeCallbacks(repeat); }
            });
        }

        final Runnable repeat =
                new Runnable() {
                    public void run() {
                        if (key.isPressed() && key.isShown() && key.isAttachedToWindow()) {
                            if (pressOwner == null || editor() != pressOwner) {
                                key.setPressed(false); hideBubble(); return;
                            }
                            erase();
                            key.postDelayed(this, 80);
                        }
                    }
                };

        void hold() {
            if (!key.isPressed() || !key.isShown() || !key.isAttachedToWindow()) return;
            if (pressOwner == null || editor() != pressOwner || deleteOwner != null && !deleteOwner.equals(destination())) { consumed = true; return; }
            hideBubble();
            if (!gap && kind.equals("Space")) {
                finishSpelling(true);
                cursor = true;
            } else if (!gap && key == languageKey) {
                getSystemService(InputMethodManager.class).showInputMethodPicker();
            } else if (!gap && key == returnKey && editor() != null) {
                finishSpelling(true);
                editor().commitText("\n", 1);
            } else if (!gap && kind.equals("Delete")) {
                showClearTarget();
                repeat.run();
            } else if (gap || kind.equals("letter") || kind.equals("Hold to dictate")) {
                if (secure) return;
                beginVoice();
                heldId = voiceId;
                dictating = voice != null;
            } else if (kind.equals("symbol")) {
                showSymbols();
            } else return;
            consumed = true;
            KeyFeedback.play(key, HapticFeedbackConstants.LONG_PRESS);
        }

        final Runnable holdAction = this::hold;

        public boolean onTouch(View v, MotionEvent event) {
            float px = event.getRawX(), py = event.getRawY();
            switch (event.getActionMasked()) {
                case MotionEvent.ACTION_DOWN:
                    activeGesture = this;
                    if (shortcutsRevealed) { shortcutsRevealed = false; refreshStrip(); }
                    if (voice != null || pending != null) cancelVoice(true);
                    gap = !inside(key, px, py);
                    clearTarget = null; deleteSwipe=clearedAll=false; deleteOwner=destination(); pressOwner=editor();
                    x = px;
                    y = py;
                    consumed = dictating = cursor = false;
                    key.setPressed(true);
                    KeyFeedback.play(key, HapticFeedbackConstants.KEYBOARD_TAP);
                    preview();
                    long deadline = event.getEventTime() + holdDelayMillis(kind, gap);
                    key.postDelayed(holdAction, Math.max(0, deadline - SystemClock.uptimeMillis()));
                    return true;
                case MotionEvent.ACTION_MOVE:
                    if (symbolsToChoose != null && alternatives != null) {
                        int[] loc = new int[2]; alternatives.getLocationOnScreen(loc);
                        symbolIndex = px < loc[0]-dp(8) || px > loc[0]+alternatives.getWidth()+dp(8)
                                || py < loc[1]-dp(14) || py > y+key.getHeight()/2f+dp(12) ? -1
                                : Math.max(0, Math.min(symbolsToChoose.size()-1, (int)((px-loc[0])/Math.max(1,alternatives.getWidth()/symbolsToChoose.size()))));
                        for (int i=0;i<alternatives.getChildCount();i++) alternatives.getChildAt(i).setAlpha(i==symbolIndex ? 1 : .45f);
                        return true;
                    }
                    if (dictating && heldId == voiceId) {
                        if (!inside(board, px, py)) {
                            cancelVoice(false);
                            dictating = false;
                        } else {
                            int zone = voiceZone(px, py);
                            if (zone != activeZone) {
                                activeZone = zone;
                                paintVoiceZones();
                                if (zone >= 0) KeyFeedback.play(key,HapticFeedbackConstants.KEYBOARD_TAP);
                            }
                        }
                    } else if (!gap && !consumed && kind.equals("Delete") && x-px>dp(16) && x-px>Math.abs(py-y)*1.5f) {
                        key.removeCallbacks(holdAction); hideBubble(); deleteSwipe=true;
                        key.setTranslationX(-Math.min(dp(12),(x-px)*.15f)); key.setAlpha(.65f);
                    } else if (!gap && consumed && kind.equals("Delete") && clearTarget != null) {
                        if (!clearedAll && clearTarget.contains((int)px,(int)py)) {
                            key.removeCallbacks(repeat);
                            if (editor()!=null && editor()==pressOwner
                                    && editor().performContextMenuAction(android.R.id.selectAll)
                                    && editor().commitText("",1)) {
                                clearedAll=true;
                                if(deleteExpansion!=null)deleteExpansion.confirmClear();
                                KeyFeedback.play(key,HapticFeedbackConstants.KEYBOARD_TAP);
                            }
                        }
                    } else if (cursor) {
                        int horizontal = (int) ((px - x) / dp(13)),
                                vertical = (int) ((py - y) / dp(25));
                        if (vertical != 0) {
                            sendDownUpKeyEvents(
                                    vertical > 0
                                            ? KeyEvent.KEYCODE_DPAD_DOWN
                                            : KeyEvent.KEYCODE_DPAD_UP);
                            y = py;
                        }
                        for (int i = 0; i < Math.min(20, Math.abs(horizontal)); i++)
                            sendDownUpKeyEvents(
                                    horizontal > 0
                                            ? KeyEvent.KEYCODE_DPAD_RIGHT
                                            : KeyEvent.KEYCODE_DPAD_LEFT);
                        x += horizontal * dp(13);
                    } else if (!consumed && Math.hypot(px - x, py - y) > dp(14)) {
                        key.removeCallbacks(holdAction); hideBubble();
                        if (Math.abs(px-x)>key.getWidth()/2f+dp(30) || Math.abs(py-y)>key.getHeight()/2f+dp(40)) consumed=true;
                    }
                    return true;
                case MotionEvent.ACTION_UP:
                case MotionEvent.ACTION_CANCEL:
                    if(activeGesture==this)activeGesture=null;
                    activeZone = -1;
                    key.removeCallbacks(holdAction);
                    key.removeCallbacks(repeat);
                    key.setPressed(false); key.setTranslationX(0); key.setAlpha(1);
                    if (deleteSwipe) {
                        consumed=true;
                        if (event.getActionMasked()==MotionEvent.ACTION_UP && x-px>=dp(32)
                                && deleteOwner!=null && deleteOwner.equals(destination())) editSwipe(-dp(48),0);
                    }
                    String choice = symbolsToChoose != null && symbolIndex >= 0 && event.getActionMasked() == MotionEvent.ACTION_UP ? symbolsToChoose.get(symbolIndex) : null;
                    if (clearTarget != null && event.getActionMasked() == MotionEvent.ACTION_UP) dismissClearTarget();
                    hideBubble();
                    if (choice != null && editor() == symbolOwner && symbolBefore.equals(contextText(true)) && symbolAfter.equals(contextText(false))) type(choice,false);
                    if (event.getActionMasked() == MotionEvent.ACTION_CANCEL) {
                        if (dictating && heldId == voiceId) cancelVoice(false);
                    } else if (dictating && heldId == voiceId) {
                        int zone = voiceZone(px, py);
                        if (pressOwner != editor() || !inside(board,px,py) || zone == 1)
                            cancelVoice(false);
                        else stopVoice(false, zone == 0);
                    }
                    else if (!consumed && !kind.equals("Hold to dictate")) key.performClick();
                    return true;
                default:
                    return true;
            }
        }
    }
}
