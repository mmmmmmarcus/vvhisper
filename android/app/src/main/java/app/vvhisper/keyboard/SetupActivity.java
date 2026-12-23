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
        showPage(state == null ? "vvhisper" : state.getString("page", "vvhisper"));
    }

    private void showPage(String name) {
        page = name; form.removeAllViews(); enable = microphone = null;
        toolbar.setTitle(name); toolbar.getMenu().clear();
        toolbar.setNavigationIcon(name.equals("vvhisper") ? null : androidx.appcompat.content.res.AppCompatResources.getDrawable(this, R.drawable.settings_back));
        toolbar.setNavigationIconTint(MaterialColors.getColor(form, com.google.android.material.R.attr.colorOnSurface));
        toolbar.setNavigationContentDescription("Back"); toolbar.setNavigationOnClickListener(v -> onBackPressed());
        switch (name) {
            case "vvhisper":
                heading("Voice Input");
                navigationRow("Polishing", v -> showPage("Polishing"));
                toggle("Sentence Punctuation", "sentencePunctuation", true);
                navigationRow("Dictionary", v -> showPage("Dictionary"));
                if (VoiceService.enabled) navigationRow("Voice Access", v -> showPage("Voice Access"));
                else navigationRow("API Keys", v -> showPage("API Keys"));
                heading("On-screen Keyboard");
                navigationRow("System Keyboard Settings", v -> startActivity(new Intent(Settings.ACTION_INPUT_METHOD_SETTINGS)));
                navigationRow("Typing Settings", v -> showPage("Typing Settings"));
                navigationRow("Snippet", v -> showPage("Snippet"));
                navigationRow("Haptics", v -> showPage("Haptics"));
                navigationRow("Keyboard Skin", v -> showPage("Keyboard Skin"));
                heading(" ");
                navigationRow("Keyboard Playground", v -> showPage("Keyboard Playground"));
                heading(" ");
                navigationRow("Sync", v -> showPage("Sync"));
                break;
            case "Polishing":
                heading("Voice Input"); toggle("Polish dictation", "polish", true);
                try {
                    if (!VoiceService.enabled && ProviderKey.ARK.read(this).isEmpty()) description("Enter a polishing key in API Keys, or choose a profile in Sync.");
                } catch (Exception e) { description("The local profile could not be read. Choose it again in Sync."); }
                description("Model · Seed 2.0 Mini");
                description("Correct grammar and phrasing while preserving your meaning and languages.");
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
                break;
            case "Snippet": showSnippets(); break;
            case "Haptics": showHaptics(); break;
            case "Keyboard Skin": showSkins(); break;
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

    @Override public void onBackPressed() {
        if (!page.equals("vvhisper")) showPage("vvhisper"); else super.onBackPressed();
    }

    private void description(String text) {
        TextView view = new TextView(this); view.setText(text);
        view.setTextAppearance(com.google.android.material.R.style.TextAppearance_Material3_BodyMedium);
        section.addView(view);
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

    private void showSkins() {
        heading("Keyboard Skin");
        var prefs = getSharedPreferences("keyboard", 0);
        String selected = KeyboardSkin.find(this, prefs.getString("skinID", "native")).id;
        boolean dark = (getResources().getConfiguration().uiMode & android.content.res.Configuration.UI_MODE_NIGHT_MASK) == android.content.res.Configuration.UI_MODE_NIGHT_YES;
        for (KeyboardSkin skin : KeyboardSkin.catalog(this)) {
            android.widget.RadioButton choice = new android.widget.RadioButton(this);
            choice.setText(skin.name); choice.setChecked(selected.equals(skin.id)); choice.setMinHeight(dp(56));
            choice.setOnClickListener(v -> { prefs.edit().putString("skinID", skin.id).apply(); showPage("Keyboard Skin"); });
            section.addView(choice);
            LinearLayout preview = new LinearLayout(this);
            preview.setPadding(dp(8), dp(8), dp(8), dp(8));
            preview.setBackground(new SkinFinishDrawable.Background(skin, dark, getResources().getDisplayMetrics().density, dark ? 0xff222222 : 0xffeeeeee));
            preview.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
            for (String letter : new String[]{"A", "B", "C", "↵"}) {
                boolean action = letter.equals("↵");
                TextView cap = new TextView(this); cap.setText(letter); cap.setTextSize(18); cap.setGravity(android.view.Gravity.CENTER);
                cap.setTextColor(skin.color(dark, action ? "actionText" : "text", action ? Color.WHITE : dark ? Color.WHITE : Color.BLACK));
                android.graphics.drawable.GradientDrawable fill = new SkinFinishDrawable(getResources().getDisplayMetrics().density);
                skin.paint(fill, dark, action ? "action" : "key", action ? Color.BLACK : dark ? 0xff444444 : Color.WHITE, true);
                fill.setCornerRadius(dp(skin.custom() ? (action ? skin.pillRadius : skin.radius(dark)) : 7));
                fill.setStroke(dp(skin.borderWidth), skin.color(dark, "border", Color.TRANSPARENT)); cap.setBackground(fill);
                LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(0, dp(44), 1); params.setMargins(dp(3), 0, dp(3), 0);
                preview.addView(cap, params);
            }
            section.addView(preview);
        }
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
