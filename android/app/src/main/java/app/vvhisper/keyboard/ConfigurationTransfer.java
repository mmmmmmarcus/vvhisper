package app.vvhisper.keyboard;

import android.app.Activity;
import androidx.appcompat.app.AlertDialog;
import com.google.android.material.dialog.MaterialAlertDialogBuilder;
import android.content.Intent;
import android.os.Bundle;
import android.text.InputType;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.Toast;
import java.io.ByteArrayOutputStream;

final class ConfigurationTransfer {
    private static final int EXPORT = 7101, IMPORT = 7102;
    private final Activity activity;
    private boolean includeKeys;
    ConfigurationTransfer(Activity activity, Bundle saved) {
        this.activity = activity; includeKeys = saved != null && saved.getBoolean("config.exportKeys", false);
    }
    void saveState(Bundle state) { state.putBoolean("config.exportKeys", includeKeys); }
    void exportFile(boolean keys) {
        includeKeys = keys;
        activity.startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                .setType("application/json").putExtra(Intent.EXTRA_TITLE, "vvhisper-config.json"), EXPORT);
    }
    String status() {
        return prefs().contains("uri") ? "Profile selected. Tap Sync Now to exchange changes with the file." : "No profile selected. Choose or create a profile to sync.";
    }
    boolean linked() { return prefs().contains("uri"); }
    private android.content.SharedPreferences prefs() { return activity.getSharedPreferences("profile-file", 0); }
    private static String hash(byte[] data) throws Exception {
        return android.util.Base64.encodeToString(java.security.MessageDigest.getInstance("SHA-256").digest(data), android.util.Base64.NO_WRAP);
    }
    private byte[] read(android.net.Uri uri) throws Exception {
        try (var stream = activity.getContentResolver().openInputStream(uri); var output = new ByteArrayOutputStream()) {
            if (stream == null) throw new IllegalStateException();
            byte[] buffer = new byte[4096]; int count;
            while ((count = stream.read(buffer)) != -1) {
                if (output.size() + count > PortableConfiguration.MAX_BYTES) throw new IllegalArgumentException();
                output.write(buffer, 0, count);
            }
            return output.toByteArray();
        }
    }
    private void remember(android.net.Uri uri, byte[] file) throws Exception {
        prefs().edit().putString("uri", uri.toString()).putString("fileHash", hash(file))
            .putString("localHash", hash(PortableConfiguration.capture(activity, true).encode())).commit();
    }
    void syncNow() {
        if (!linked()) return;
        new Thread(() -> {
            try {
                var uri = android.net.Uri.parse(prefs().getString("uri", ""));
                byte[] remote = read(uri), local = PortableConfiguration.capture(activity, true).encode();
                PortableConfiguration.decode(remote);
                boolean remoteChanged = !hash(remote).equals(prefs().getString("fileHash", ""));
                boolean localChanged = !hash(local).equals(prefs().getString("localHash", ""));
                if (remoteChanged && localChanged) {
                    onUI(() -> new MaterialAlertDialogBuilder(activity).setTitle("Profile changed in both places")
                        .setMessage("Choose which profile values to keep.").setNegativeButton("Cancel", null)
                        .setNeutralButton("Keep File Values", (d,w) -> syncChoice(uri, remote, local, false))
                        .setPositiveButton("Keep This Device’s Values", (d,w) -> syncChoice(uri, remote, local, true)).show());
                } else syncChoice(uri, remote, local, localChanged);
            } catch (Exception error) { onUI(() -> notice("Couldn’t access the profile. Choose it again; local settings are unchanged.")); }
        }, "ProfileSync").start();
    }
    private void syncChoice(android.net.Uri uri, byte[] remote, byte[] local, boolean write) {
        new Thread(() -> {
            try {
                if (!hash(read(uri)).equals(hash(remote)) || !hash(PortableConfiguration.capture(activity, true).encode()).equals(hash(local))) {
                    onUI(() -> notice("The profile changed again. Tap Sync Now to retry.")); return;
                }
                if (write) {
                    try (var stream = activity.getContentResolver().openOutputStream(uri, "wt")) {
                        if (stream == null) throw new IllegalStateException(); stream.write(local);
                    }
                    remember(uri, local);
                } else { PortableConfiguration.decode(remote).apply(activity); remember(uri, remote); }
                onUI(() -> { notice("Profile synced."); activity.recreate(); });
            } catch (Exception error) { onUI(() -> notice("Couldn’t sync the profile. Local keys remain available.")); }
        }, "ProfileSyncChoice").start();
    }
    void importFile() {
        activity.startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                .setType("application/json"), IMPORT);
    }
    boolean result(int request, int result, Intent intent) {
        if (request != EXPORT && request != IMPORT) return false;
        if (result != Activity.RESULT_OK || intent == null || intent.getData() == null) return true;
        final android.net.Uri uri = intent.getData();
        try {
            activity.getContentResolver().takePersistableUriPermission(uri, (intent.getFlags() & Intent.FLAG_GRANT_WRITE_URI_PERMISSION) != 0
                ? Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION : Intent.FLAG_GRANT_READ_URI_PERMISSION);
        } catch (SecurityException error) { notice("This file provider may require choosing the profile again after restarting."); }
        final boolean keys = includeKeys;
        askPassword(request == EXPORT, password -> new Thread(() -> {
            try {
                if (request == EXPORT) {
                    byte[] data = PortableConfiguration.capture(activity, true).encode();
                    try (var stream = activity.getContentResolver().openOutputStream(uri, "wt")) {
                        if (stream == null) throw new IllegalStateException(); stream.write(data);
                    }
                    remember(uri, data);
                    onUI(() -> { notice("Profile created and selected."); activity.recreate(); });
                } else {
                    byte[] data;
                    try (var stream = activity.getContentResolver().openInputStream(uri); var output = new ByteArrayOutputStream()) {
                        if (stream == null) throw new IllegalStateException();
                        byte[] buffer = new byte[4096]; int count;
                        while ((count = stream.read(buffer)) != -1) {
                            if (output.size() + count > PortableConfiguration.MAX_BYTES) throw new IllegalArgumentException();
                            output.write(buffer, 0, count);
                        }
                        data = output.toByteArray();
                    }
                    PortableConfiguration config = PortableConfiguration.decode(data);
                    onUI(() -> new MaterialAlertDialogBuilder(activity).setTitle("Import configuration?")
                            .setMessage("Apply the included keys, dictionary and preferences?")
                            .setNegativeButton("Cancel", null).setPositiveButton("Import", (d,w) -> new Thread(() -> {
                                try { config.apply(activity); remember(uri, data); onUI(() -> { notice("Configuration imported."); activity.recreate(); }); }
                                catch (Exception error) { onUI(() -> notice("Couldn’t save the configuration. Please try again.")); }
                            }, "ConfigurationImport").start()).show());
                }
            } catch (Exception error) {
                onUI(() -> notice(request == IMPORT ? "Couldn’t import the profile. Check the JSON format."
                        : "Couldn’t export the profile."));
            }
        }, "ConfigurationCrypto").start());
        return true;
    }
    private interface PasswordAction { void run(String password); }
    private void askPassword(boolean creating, PasswordAction action) {
        action.run("");
    }
    private EditText passwordField(String hint) {
        EditText field = new EditText(activity); field.setHint(hint);
        field.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
        field.setSaveEnabled(false); return field;
    }
    private void onUI(Runnable action) {
        activity.runOnUiThread(() -> { if (!activity.isFinishing() && !activity.isDestroyed()) action.run(); });
    }
    private void notice(String text) { Toast.makeText(activity, text, Toast.LENGTH_LONG).show(); }
}
