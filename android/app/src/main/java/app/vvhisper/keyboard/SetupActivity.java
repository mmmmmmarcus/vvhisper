package app.vvhisper.keyboard;

import android.graphics.Color;

import android.Manifest;
import androidx.appcompat.app.AppCompatActivity;
import com.google.android.material.button.MaterialButton;
import com.google.android.material.card.MaterialCardView;
import com.google.android.material.color.DynamicColors;
import com.google.android.material.color.MaterialColors;
import com.google.android.material.materialswitch.MaterialSwitch;
import com.google.android.material.slider.Slider;
import com.google.android.material.textfield.TextInputEditText;
import com.google.android.material.textfield.TextInputLayout;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.provider.Settings;
import android.text.InputType;
import android.view.View;
import android.view.inputmethod.InputMethodManager;
import android.widget.*;

public final class SetupActivity extends AppCompatActivity {
    private ConfigurationTransfer configurationTransfer;
    private LinearLayout form, section;
    private Button enable, microphone;
    private String page = "vvhisper";
    private com.google.android.material.appbar.MaterialToolbar toolbar;

    @Override protected void onSaveInstanceState(Bundle state) {
        super.onSaveInstanceState(state); configurationTransfer.saveState(state); state.putString("page", page);
    }
    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        configurationTransfer.result(request, result, data);
    }

    private int dp(float n) {
        return Math.round(n * getResources().getDisplayMetrics().density);
    }

    @Override
    public void onCreate(Bundle state) {
        DynamicColors.applyToActivityIfAvailable(this);
        super.onCreate(state);
        DiagnosticLog.initialize(this);
        if (VoiceService.enabled) VoiceService.initialize(this);
        configurationTransfer = new ConfigurationTransfer(this, state);
        ScrollView scroll = new ScrollView(this);
        form = new LinearLayout(this);
        form.setOrientation(LinearLayout.VERTICAL);
        form.setFocusableInTouchMode(true);
        form.setPadding(dp(20), dp(16), dp(20), dp(24));
        scroll.addView(form);
        LinearLayout screen = new LinearLayout(this); screen.setOrientation(LinearLayout.VERTICAL);
        toolbar = new com.google.android.material.appbar.MaterialToolbar(this);
        screen.addView(toolbar); screen.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1));
        setContentView(screen);
        screen.setOnApplyWindowInsetsListener(
                (v, i) -> {
                    v.setPadding(0, i.getSystemWindowInsetTop(), 0, i.getSystemWindowInsetBottom());
                    return i.consumeSystemWindowInsets();
                });
        getOnBackPressedDispatcher().addCallback(this, toHome);
        showPage(state == null ? "vvhisper" : state.getString("page", "vvhisper"));
    }

    private void showPage(String name) {
        page = name; form.removeAllViews(); enable = microphone = null;
        toolbar.setTitle(name); toolbar.getMenu().clear();
        toolbar.setNavigationIcon(name.equals("vvhisper") ? null : androidx.appcompat.content.res.AppCompatResources.getDrawable(this, R.drawable.settings_back));
        toolbar.setNavigationIconTint(MaterialColors.getColor(form, com.google.android.material.R.attr.colorOnSurface));
        toolbar.setNavigationContentDescription("Back"); toolbar.setNavigationOnClickListener(v -> getOnBackPressedDispatcher().onBackPressed());
        toHome.setEnabled(!name.equals("vvhisper"));
        switch (name) {
            case "vvhisper":
                heading("Voice Input");
                navigationRow("Dictation Mode", v -> showPage("Dictation Mode"));
                toggle("Sentence Punctuation", "sentencePunctuation", true);
                navigationRow("Dictionary", v -> showPage("Dictionary"));
                if (VoiceService.enabled) navigationRow("Voice Access", v -> showPage("Voice Access"));
                else navigationRow("API Keys", v -> showPage("API Keys"));
                heading("On-screen Keyboard");
                navigationRow("System Keyboard Settings", v -> startActivity(new Intent(Settings.ACTION_INPUT_METHOD_SETTINGS)));
                navigationRow("Typing Settings", v -> showPage("Typing Settings"));
                navigationRow("Snippet", v -> showPage("Snippet"));
                navigationRow("Haptics", v -> showPage("Haptics"));
                heading(" ");
                navigationRow("Keyboard Playground", v -> showPage("Keyboard Playground"));
                heading(" ");
                navigationRow("Sync", v -> showPage("Sync"));
                navigationRow("Diagnostics", v -> showPage("Diagnostics"));
                break;
            case "Dictation Mode":
                heading("Voice Input"); dictationModes();
                try {
                    if (!VoiceService.enabled && ProviderKey.ARK.read(this).isEmpty()) description("Enter a polishing key in API Keys, or choose a profile in Sync.");
                } catch (Exception e) { description("The local profile could not be read. Choose it again in Sync."); }
                description("Translation works in every mode.");
                break;
            case "System Keyboard Settings":
                heading("Keyboard");
                enable = button("Enable vvhisper", v -> startActivity(new Intent(Settings.ACTION_INPUT_METHOD_SETTINGS)));
                button("Choose keyboard", v -> getSystemService(InputMethodManager.class).showInputMethodPicker());
                break;
            case "Typing Settings":
                heading("Typing");
                toggle("English Word Suggestions", "autoCorrection", true);
                toggle("Smart Spacing", "smartSpacing", true);
                toggle("Auto-Correction", "automaticCorrection", true);
                description("Auto-Correction fixes likely English typos on Space or punctuation. Backspace immediately restores the original word. Suggestions can also be selected manually.");
                heading("Chinese");
                toggle("Sentence Prediction", "sentencePrediction", true);
                toggle("Learn My Words", "pinyinLearning", true);
                toggle("Fuzzy Pinyin", "fuzzyPinyin", false);
                button("Clear Learned Words", v -> new com.google.android.material.dialog.MaterialAlertDialogBuilder(this)
                        .setTitle("Clear Learned Words?")
                        .setMessage("The keyboard forgets every Chinese word and word pair it learned from your typing. This cannot be undone.")
                        .setNegativeButton("Cancel", null)
                        .setPositiveButton("Clear", (dialog, which) -> {
                            var prefs = getSharedPreferences("typing-learning", 0);
                            prefs.edit().putInt("pinyinLearningReset", prefs.getInt("pinyinLearningReset", 0) + 1).apply();
                        }).show());
                description("Sentence Prediction ranks whole Chinese sentences with an on-device language model and the text you just typed. Turn it off to compare with word-by-word ranking. Learn My Words remembers the Chinese words and names you choose and ranks them higher. After you choose the same two words in a row twice, the keyboard suggests the second one. Learned words stay on this device and are never uploaded or backed up. Fuzzy Pinyin treats z/zh, c/ch, s/sh, n/l, en/eng and in/ing as the same sound.");
                break;
            case "Diagnostics": DiagnosticLog.load(this::showDiagnostics); break;
            case "Snippet": showSnippets(); break;
            case "Haptics": showHaptics(); break;
            case "Dictionary": showDictionary(); break;
            case "Voice Access":
                heading("Voice Access");
                if (VoiceService.enrolled()) {
                    description("Paired. Daily access renews automatically.");
                    break;
                }
                description("Enter the one-time pairing code from your server. It expires in ten minutes.");
                TextInputEditText field = keyField("Pairing code", "");
                button("Pair device", view -> {
                    String code = field.getText().toString().trim();
                    field.setText("");
                    view.setEnabled(false);
                    new Thread(() -> {
                        try {
                            VoiceService.pair(code);
                            runOnUiThread(() -> { if (!isFinishing() && view.isAttachedToWindow()) showPage("Voice Access"); });
                        } catch (Exception error) {
                            runOnUiThread(() -> {
                                view.setEnabled(true);
                                Toast.makeText(this, "Pairing failed. Check the code and connection.", Toast.LENGTH_LONG).show();
                            });
                        }
                    }, "voice-pair").start();
                });
                break;
            case "API Keys": showAPIKeys(); break;
            case "Keyboard Playground":
                heading("Try keyboard");
                TextInputLayout input = new TextInputLayout(this);
                TextInputEditText test = new TextInputEditText(input.getContext());
                test.setMinLines(3); test.setHint("Type here, or hold a letter to dictate");
                test.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
                input.setEndIconMode(TextInputLayout.END_ICON_CLEAR_TEXT); input.addView(test); section.addView(input);
                microphone = button("Allow microphone", v -> requestPermissions(new String[]{Manifest.permission.RECORD_AUDIO}, 1));
                break;
            case "Sync":
                heading("Syncing States");
                description(configurationTransfer.status());
                heading("Syncing Options");
                button("Choose Profile", v -> configurationTransfer.importFile());
                button("Create New Profile", v -> configurationTransfer.exportFile(true));
                button("Sync Now", v -> configurationTransfer.syncNow()).setEnabled(configurationTransfer.linked());
                break;
        }
        update();
    }

    /** Predictive back: only subpages intercept, so Home can animate away normally. */
    private final androidx.activity.OnBackPressedCallback toHome = new androidx.activity.OnBackPressedCallback(false) {
        @Override public void handleOnBackPressed() { showPage("vvhisper"); }
    };

    private void description(String text) {
        TextView view = new TextView(this); view.setText(text);
        view.setTextAppearance(com.google.android.material.R.style.TextAppearance_Material3_BodyMedium);
        section.addView(view);
    }

    private void dictationModes() {
        android.content.SharedPreferences prefs = getSharedPreferences("keyboard", 0);
        RadioGroup group = new RadioGroup(this);
        DictationMode current = DictationMode.load(prefs);
        for (DictationMode mode : DictationMode.values()) {
            var button = new com.google.android.material.radiobutton.MaterialRadioButton(this);
            button.setId(View.generateViewId());
            android.text.SpannableString label = new android.text.SpannableString(mode.title + "\n" + mode.detail);
            label.setSpan(new android.text.style.TextAppearanceSpan(this, com.google.android.material.R.style.TextAppearance_Material3_BodyMedium),
                    mode.title.length() + 1, label.length(), 0);
            button.setText(label);
            button.setTextAppearance(com.google.android.material.R.style.TextAppearance_Material3_BodyLarge);
            button.setMinHeight(dp(56)); button.setPadding(dp(8), dp(8), 0, dp(8));
            group.addView(button, new RadioGroup.LayoutParams(-1, -2));
            if (mode == current) group.check(button.getId());
            button.setOnCheckedChangeListener((view, on) -> { if (on) mode.save(prefs); });
        }
        section.addView(group);
    }

    private void showDiagnostics(DiagnosticLog.Report report) {
        // The log loads off the main thread; the user may have left the page.
        if (isFinishing() || isDestroyed() || !page.equals("Diagnostics")) return;
        form.removeAllViews();
        heading("Recording");
        boolean recording = report != null && report.recording();
        description(report == null ? "Ready to capture diagnostic events."
                : recording ? "Recording since " + java.text.DateFormat.getTimeInstance().format(new java.util.Date(report.started)) + "."
                : report.entries.size() + " events · Recording stopped");
        if (recording) button("Stop Recording", v -> DiagnosticLog.stop(this::showDiagnostics));
        else button("Start Recording", v -> {
            if (report == null) DiagnosticLog.start(this::showDiagnostics);
            else confirmDiagnostics("Replace previous recording?", "Replace", () -> DiagnosticLog.start(this::showDiagnostics));
        });
        description("Start recording, switch to any app and reproduce the issue with vvhisper. Return here to stop and export. Only vvhisper events, timing and error categories are saved on this device. No audio, typed text, transcripts or credentials. The latest 2,000 events are kept.");
        if (report == null || recording) return;
        heading("Export log");
        for (DiagnosticLog.Format format : DiagnosticLog.Format.values()) button(format.title, v -> shareDiagnostics(report, format));
        button("Delete Recording", v -> confirmDiagnostics("Delete recording?", "Delete", () -> DiagnosticLog.delete(this::showDiagnostics)));
    }
    private void confirmDiagnostics(String title, String action, Runnable confirmed) {
        new com.google.android.material.dialog.MaterialAlertDialogBuilder(this).setTitle(title)
                .setMessage("The previous log will be deleted from vvhisper.").setNegativeButton("Cancel", null)
                .setPositiveButton(action, (dialog, which) -> confirmed.run()).show();
    }
    private void shareDiagnostics(DiagnosticLog.Report report, DiagnosticLog.Format format) {
        try {
            java.io.File folder = new java.io.File(getCacheDir(), "diagnostics");
            if (!folder.isDirectory() && !folder.mkdirs()) throw new java.io.IOException();
            java.io.File file = new java.io.File(folder, "vvhisper-diagnostics." + format.name());
            java.nio.file.Files.write(file.toPath(), report.export(format).getBytes(java.nio.charset.StandardCharsets.UTF_8));
            var uri = androidx.core.content.FileProvider.getUriForFile(this, getPackageName() + ".diagnostics", file);
            Intent send = new Intent(Intent.ACTION_SEND).setType(format.mime).putExtra(Intent.EXTRA_STREAM, uri)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            send.setClipData(android.content.ClipData.newRawUri("", uri));
            startActivity(Intent.createChooser(send, "Export log"));
        } catch (Exception error) { Toast.makeText(this, "Couldn’t export the log. Try again.", Toast.LENGTH_LONG).show(); }
    }

    private void showAPIKeys() {
        heading("Provider keys");
        description("Keys are saved on this device and included in your JSON profile. You can enter either key to get started.");
        final PortableConfiguration baseline;
        try { baseline = PortableConfiguration.cached(this); }
        catch (Exception error) { description("Couldn’t read the local profile. Reopen this page to try again."); return; }
        TextInputEditText seed = keyField("Seed ASR API Key", baseline.seed);
        TextInputEditText ark = keyField("Volcengine Ark API Key", baseline.ark);
        toolbar.getMenu().add("Save API keys").setShowAsAction(android.view.MenuItem.SHOW_AS_ACTION_ALWAYS);
        toolbar.setOnMenuItemClickListener(item -> {
            try {
                PortableConfiguration.saveKeys(this, baseline.seed, baseline.ark,
                        seed.getText().toString().trim(), ark.getText().toString().trim());
                Toast.makeText(this, "API keys saved", Toast.LENGTH_SHORT).show();
                showPage("API Keys");
            } catch (java.util.ConcurrentModificationException error) {
                Toast.makeText(this, "The profile changed. Reopen this page to load its latest keys.", Toast.LENGTH_LONG).show();
            } catch (Exception error) {
                Toast.makeText(this, "Couldn’t save. Keep existing keys or enter replacements without spaces.", Toast.LENGTH_LONG).show();
            }
            return true;
        });
    }

    private TextInputEditText keyField(String title, String value) {
        TextInputLayout layout = new TextInputLayout(this); layout.setHint(title);
        TextInputEditText field = new TextInputEditText(layout.getContext());
        field.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
        field.setSingleLine(true); field.setSaveEnabled(false); field.setText(value);
        field.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
        field.setContentDescription(title);
        layout.addView(field); layout.setEndIconMode(TextInputLayout.END_ICON_PASSWORD_TOGGLE);
        section.addView(layout); return field;
    }

    private void showDictionary() {
        heading("Words and names");
        description("Add words and names to improve final dictation polishing.");
        try {
            var values = PortableConfiguration.cached(this).profile.optJSONArray("dictionary");
            java.util.List<String> words = new java.util.ArrayList<>();
            if (values != null) for (int i = 0; i < values.length(); i++) words.add(values.getString(i));
            toolbar.getMenu().add("Add word").setShowAsAction(android.view.MenuItem.SHOW_AS_ACTION_ALWAYS);
            toolbar.setOnMenuItemClickListener(item -> { editDictionaryWord(words, -1); return true; });
            if (words.isEmpty()) description("No words yet");
            for (int i = 0; i < words.size(); i++) {
                final int index = i; navigationRow(words.get(i), v -> editDictionaryWord(words, index));
            }
        } catch (Exception error) { description("Couldn’t load the dictionary."); }
    }

    private void editDictionaryWord(java.util.List<String> original, int index) {
        TextInputLayout layout = new TextInputLayout(this); layout.setHint("Word or name");
        TextInputEditText word = new TextInputEditText(layout.getContext()); word.setSingleLine();
        word.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        if (index >= 0) word.setText(original.get(index)); layout.addView(word);
        var builder = new com.google.android.material.dialog.MaterialAlertDialogBuilder(this)
            .setTitle(index < 0 ? "Add Word" : "Edit Word").setView(layout)
            .setNegativeButton("Cancel", null).setPositiveButton("Save", null);
        if (index >= 0) builder.setNeutralButton("Delete", null);
        var dialog = builder.show();
        java.util.function.Consumer<Boolean> save = remove -> {
            try {
                var current = PortableConfiguration.capture(this, true);
                var before = current.profile.optJSONArray("dictionary");
                var baseline = new org.json.JSONArray(original);
                if (!(before == null ? "[]" : before.toString()).equals(baseline.toString())) throw new IllegalStateException();
                var updated = new java.util.ArrayList<>(original);
                if (remove) updated.remove(index);
                else {
                    String value = word.getText().toString().trim();
                    if (value.isEmpty() || value.length() > 1024) { layout.setError("Enter a word or name (up to 1024 characters)."); return; }
                    if (index < 0) updated.add(value); else updated.set(index, value);
                }
                current.profile.put("dictionary", new org.json.JSONArray(updated)); current.apply(this);
                dialog.dismiss(); showPage("Dictionary");
            } catch (Exception error) { Toast.makeText(this, "Couldn’t save. Reopen the dictionary and try again.", Toast.LENGTH_LONG).show(); }
        };
        dialog.getButton(-1).setOnClickListener(v -> save.accept(false));
        if (index >= 0) dialog.getButton(-3).setOnClickListener(v -> save.accept(true));
    }


    private void showHaptics() {
        heading("Key feedback");
        slider(section, "Strength", "strength", 50); slider(section, "Sharpness", "sharpness", 65);
        button("Test tap", v -> KeyFeedback.play(v, android.view.HapticFeedbackConstants.KEYBOARD_TAP));
        description("Use − and + for 1% adjustments. Set Strength to 0% for no haptics.");
    }

    private void slider(LinearLayout controls, String name, String key, int initial) {
        android.content.SharedPreferences prefs = getSharedPreferences("keyboard", 0);
        TextView label = new TextView(this);
        Slider bar = new Slider(this);
        bar.setValueFrom(0);
        bar.setValueTo(100);
        bar.setStepSize(1);
        bar.setValue(prefs.getInt(key, initial));
        bar.setContentDescription(name);
        controls.addView(label);
        LinearLayout adjustments = new LinearLayout(this);
        adjustments.setGravity(android.view.Gravity.CENTER_VERTICAL);
        controls.addView(adjustments);
        stepButton(adjustments, bar, name, -1);
        adjustments.addView(bar, new LinearLayout.LayoutParams(0, -2, 1));
        stepButton(adjustments, bar, name, 1);
        label.setText(name + " · " + (int) bar.getValue() + "%");
        bar.addOnChangeListener((slider, value, fromUser) -> {
            label.setText(name + " · " + (int) value + "%");
            prefs.edit().putInt(key, (int) value).putBoolean("customHaptics", true).apply();
        });
    }

    private void stepButton(LinearLayout row, Slider slider, String name, int step) {
        MaterialButton button = new MaterialButton(this, null, com.google.android.material.R.attr.materialButtonTonalStyle);
        button.setPadding(0, 0, 0, 0);
        button.setText(step < 0 ? "−" : "+");
        button.setContentDescription((step < 0 ? "Decrease " : "Increase ") + name + " by one percent");
        button.setOnClickListener(v -> slider.setValue(Math.max(0, Math.min(100, slider.getValue() + step))));
        row.addView(button, dp(48), dp(48));
    }

    private MaterialSwitch toggle(String name, String key, boolean initial) {
        android.content.SharedPreferences prefs = getSharedPreferences("keyboard", 0);
        MaterialSwitch toggle = new MaterialSwitch(this);
        toggle.setText(name);
        toggle.setMinHeight(dp(56));
        toggle.setTextAppearance(com.google.android.material.R.style.TextAppearance_Material3_BodyLarge);
        toggle.setChecked(prefs.getBoolean(key, initial));
        toggle.setOnCheckedChangeListener((v, on) -> prefs.edit().putBoolean(key, on).apply());
        section.addView(toggle);
        return toggle;
    }

    private void heading(String title) {
        TextView heading = new TextView(this);
        heading.setText(title);
        heading.setAccessibilityHeading(true);
        heading.setTextAppearance(com.google.android.material.R.style.TextAppearance_Material3_TitleSmall);
        heading.setTextColor(MaterialColors.getColor(form, androidx.appcompat.R.attr.colorPrimary));
        heading.setPadding(dp(4), dp(20), dp(4), dp(8));
        if (!title.isBlank()) form.addView(heading);
        MaterialCardView card = new MaterialCardView(this);
        card.setCardBackgroundColor(MaterialColors.getColor(form, com.google.android.material.R.attr.colorSurfaceContainer));
        card.setRadius(dp(20));
        card.setCardElevation(0);
        card.setStrokeWidth(0);
        section = new LinearLayout(this);
        section.setOrientation(LinearLayout.VERTICAL);
        section.setPadding(dp(16), dp(8), dp(16), dp(8));
        card.addView(section);
        LinearLayout.LayoutParams cardParams = new LinearLayout.LayoutParams(-1, -2);
        cardParams.bottomMargin = dp(12); form.addView(card, cardParams);
    }

    private Button navigationRow(String label, View.OnClickListener listener) {
        MaterialButton row = new MaterialButton(this);
        row.setBackgroundTintList(android.content.res.ColorStateList.valueOf(android.graphics.Color.TRANSPARENT));
        row.setText(label); row.setAllCaps(false); row.setGravity(android.view.Gravity.START | android.view.Gravity.CENTER_VERTICAL);
        row.setTextAppearance(com.google.android.material.R.style.TextAppearance_Material3_BodyLarge);
        row.setTextColor(MaterialColors.getColor(form, com.google.android.material.R.attr.colorOnSurface));
        row.setMinHeight(dp(56)); row.setMinimumHeight(dp(56));
        row.setInsetTop(0); row.setInsetBottom(0);
        row.setPaddingRelative(0, 0, 0, 0);
        row.setIconTint(android.content.res.ColorStateList.valueOf(MaterialColors.getColor(form, com.google.android.material.R.attr.colorOnSurfaceVariant)));
        row.setIconResource(R.drawable.settings_chevron); row.setIconGravity(MaterialButton.ICON_GRAVITY_END);
        row.setIconSize(dp(20)); row.setOnClickListener(listener); section.addView(row, new LinearLayout.LayoutParams(-1, -2));
        return row;
    }

    private void showSnippets() {
        heading("Saved snippets");
        description("Save frequently used content and give it an abbreviation. Type @ to choose a snippet, or select it from matching candidates.");
        Runnable refresh = () -> showPage("Snippet");
        SnippetSettings editor = new SnippetSettings(this);
        toolbar.getMenu().add("Add snippet").setShowAsAction(android.view.MenuItem.SHOW_AS_ACTION_ALWAYS);
        toolbar.setOnMenuItemClickListener(item -> { editor.edit(null, refresh); return true; });
        try {
            var rows = new Snippets(this).list();
            if (rows.isEmpty()) {
                description("No snippets yet"); button("Add snippet", v -> editor.edit(null, refresh));
            }
            for (var entry : rows) {
                navigationRow(entry.abbreviation(), v -> editor.edit(entry, refresh));
                TextView preview = new TextView(this); preview.setText(entry.content()); preview.setMaxLines(2);
                preview.setEllipsize(android.text.TextUtils.TruncateAt.END); section.addView(preview);
            }
        } catch (RuntimeException error) { description("Couldn’t load snippets."); button("Retry", v -> refresh.run()); }
    }

    private Button button(String label, View.OnClickListener listener) {
        MaterialButton button = new MaterialButton(this, null, com.google.android.material.R.attr.materialButtonTonalStyle);
        button.setText(label);
        button.setOnClickListener(listener);
        section.addView(button);
        return button;
    }

    private void update() {
        boolean enabled =
                getSystemService(InputMethodManager.class).getEnabledInputMethodList().stream()
                        .anyMatch(i -> i.getPackageName().equals(getPackageName()));
        if (enable != null) enable.setText(enabled ? "Manage enabled keyboards" : "Enable vvhisper");
        boolean granted =
                checkSelfPermission(Manifest.permission.RECORD_AUDIO)
                        == PackageManager.PERMISSION_GRANTED;
        if (microphone == null) return;
        microphone.setText(granted ? "Microphone allowed" : "Allow microphone");
        microphone.setEnabled(!granted);

    }

    @Override
    public void onResume() {
        super.onResume();
        update();
    }

    @Override
    public void onRequestPermissionsResult(int code, String[] permissions, int[] results) {
        super.onRequestPermissionsResult(code, permissions, results);
        update();
        if (code == 1 && checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) return;
        if (code == 1 && !shouldShowRequestPermissionRationale(Manifest.permission.RECORD_AUDIO))
            startActivity(
                    new Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            android.net.Uri.parse("package:" + getPackageName())));
    }
}
