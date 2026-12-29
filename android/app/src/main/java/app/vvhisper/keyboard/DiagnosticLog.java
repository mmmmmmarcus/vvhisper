package app.vvhisper.keyboard;

import android.content.Context;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.time.Instant;
import java.util.*;
import java.util.concurrent.*;
import java.util.function.Consumer;
import org.json.*;

/**
 * Opt-in event recording. The settings app and the keyboard share one process, so one thread
 * and one append-only file are enough. No strings from the editor, network or microphone enter this API.
 */
final class DiagnosticLog {
    enum Event {
        started, stopped, enrollment, keyboardOpened, keyboardClosed, hold, activationRequired, microphoneDenied,
        modeFastest, modeBalanced, modePolished, captureStarted, firstAudio, captureFailed, signalDetected,
        released, translate, cancelled, waitingForKeys, renewal, liveConnecting, refinedConnecting,
        liveFirstText, liveFinal, liveEmpty, liveFailed, refinedFinal, refinedEmpty, refinedFailed,
        retryStarted, retryFinal, retryEmpty, retryFailed, polishStarted, polishFinished,
        noSpeech, textReady, failed, commitAcknowledged, commitTimeout;
        String source() { return this == started || this == stopped || this == enrollment ? "app" : "keyboard"; }
    }
    enum Format {
        md("Markdown (.md)", "text/markdown"), json("JSON (.json)", "application/json"), txt("Plain Text (.txt)", "text/plain");
        final String title, mime;
        Format(String title, String mime) { this.title = title; this.mime = mime; }
    }
    static final int LIMIT = 2000;

    static final class Report {
        String version, system;
        int build;
        long started, stopped;
        int dropped;
        final List<JSONObject> entries = new ArrayList<>();
        boolean recording() { return stopped == 0; }

        String export(Format format) throws JSONException {
            if (format == Format.json) {
                return new JSONObject().put("version", version).put("build", build).put("system", system)
                        .put("started", Instant.ofEpochMilli(started).toString()).put("stopped", Instant.ofEpochMilli(stopped).toString())
                        .put("dropped", dropped).put("entries", new JSONArray(entries)).toString(2) + "\n";
            }
            boolean md = format == Format.md;
            StringBuilder out = new StringBuilder((md ? "# " : "") + "vvhisper diagnostics\n\nVersion " + version + " (" + build + ") · " + system
                    + "\n\n" + Instant.ofEpochMilli(started) + " – " + Instant.ofEpochMilli(stopped)
                    + "\n\nEvents: " + entries.size() + " · Omitted: " + dropped + "\n\n");
            out.append(md ? "| ms | Source | Event | Failure | Path | HTTP |\n| ---: | --- | --- | --- | --- | ---: |\n"
                    : "ms\tSource\tEvent\tFailure\tPath\tHTTP\n");
            for (JSONObject entry : entries) {
                List<String> values = new ArrayList<>();
                for (String name : new String[]{"ms", "source", "event", "failure", "path", "http"}) values.add(entry.optString(name, "-"));
                out.append(md ? "| " + String.join(" | ", values) + " |" : String.join("\t", values)).append('\n');
            }
            return out.toString();
        }
    }

    private static final ExecutorService IO = Executors.newSingleThreadExecutor();
    // IO thread only, apart from the cheap check that keeps recording free when it is off.
    private static File file;
    private static volatile boolean active;
    private static long started;
    private static int nextID, rows;

    static void initialize(Context context) {
        File target = new File(context.getNoBackupFilesDir(), "diagnostics.jsonl");
        IO.execute(() -> {
            if (target.equals(file)) return;
            file = target; active = false; started = 0; nextID = rows = 0;
            try {
                Report report = read();
                if (report == null) return;
                started = report.started; rows = report.entries.size(); nextID = report.dropped + rows;
                active = report.recording();
            } catch (IOException ignored) { }
        });
    }

    static void record(Event event) { record(event, null, null, 0); }
    static void record(Event event, DictationFailure failure, String path, int http) {
        if (!active) return;
        long now = System.currentTimeMillis();
        IO.execute(() -> { if (active) try { append(event, now, failure, path, http); } catch (IOException | JSONException ignored) { } });
    }

    private static void append(Event event, long at, DictationFailure failure, String path, int http) throws IOException, JSONException {
        JSONObject entry = new JSONObject().put("id", nextID).put("ms", Math.max(0, at - started))
                .put("source", event.source()).put("event", event.name());
        if (failure != null) entry.put("failure", failure.name().toLowerCase(Locale.ROOT));
        if (path != null) entry.put("path", path);
        if (http != 0) entry.put("http", http);
        write(entry, true);
        nextID++; rows++;
        // Trim in batches; readers apply the exact limit.
        if (rows >= LIMIT * 2) rewrite();
    }
    private static void write(JSONObject line, boolean append) throws IOException {
        try (FileOutputStream out = new FileOutputStream(file, append)) {
            out.write((line + "\n").getBytes(StandardCharsets.UTF_8));
        }
    }
    private static void rewrite() throws IOException {
        List<String> lines = Files.readAllLines(file.toPath());
        List<String> kept = new ArrayList<>(List.of(lines.get(0)));
        kept.addAll(lines.subList(Math.max(1, lines.size() - LIMIT), lines.size()));
        android.util.AtomicFile atomic = new android.util.AtomicFile(file);
        FileOutputStream out = atomic.startWrite();
        try { out.write((String.join("\n", kept) + "\n").getBytes(StandardCharsets.UTF_8)); atomic.finishWrite(out); }
        catch (IOException error) { atomic.failWrite(out); throw error; }
        rows = kept.size() - 1;
    }

    private static Report read() throws IOException {
        if (file == null || !file.exists()) return null;
        List<String> lines = Files.readAllLines(file.toPath());
        if (lines.isEmpty()) return null;
        Report report = new Report();
        try {
            JSONObject head = new JSONObject(lines.get(0));
            report.version = head.getString("version"); report.build = head.getInt("build");
            report.system = head.getString("system"); report.started = head.getLong("started");
        } catch (JSONException damaged) { return null; }
        for (String line : lines.subList(1, lines.size())) {
            try {
                JSONObject entry = new JSONObject(line);
                if (Event.stopped.name().equals(entry.getString("event"))) report.stopped = report.started + entry.getLong("ms");
                report.entries.add(entry);
            } catch (JSONException torn) { /* The process may have died mid-write. */ }
        }
        int extra = Math.max(0, report.entries.size() - LIMIT);
        report.entries.subList(0, extra).clear();
        if (!report.entries.isEmpty()) report.dropped = report.entries.get(0).optInt("id");
        for (JSONObject entry : report.entries) entry.remove("id");
        return report;
    }

    /** The callback runs on main with the current report, or null when there is none. */
    static void load(Consumer<Report> done) { perform(() -> { }, done); }
    static void start(Consumer<Report> done) {
        perform(() -> {
            started = System.currentTimeMillis(); nextID = rows = 0;
            write(new JSONObject().put("version", BuildConfig.VERSION_NAME).put("build", BuildConfig.VERSION_CODE)
                    .put("system", "Android " + Build.VERSION.RELEASE + " (API " + Build.VERSION.SDK_INT + ")").put("started", started), false);
            append(Event.started, started, null, null, 0);
            active = true;
        }, done);
    }
    static void stop(Consumer<Report> done) {
        perform(() -> {
            if (!active) return;
            append(Event.stopped, System.currentTimeMillis(), null, null, 0);
            active = false;
        }, done);
    }
    static void delete(Consumer<Report> done) {
        perform(() -> { active = false; Files.deleteIfExists(file.toPath()); }, done);
    }
    private interface Work { void run() throws Exception; }
    private static void perform(Work work, Consumer<Report> done) {
        Handler main = new Handler(Looper.getMainLooper());
        IO.execute(() -> {
            Report report = null;
            try { work.run(); report = read(); } catch (Exception ignored) { }
            Report result = report;
            main.post(() -> done.accept(result));
        });
    }
    /** Tests only: waits for queued work. */
    static void flush() throws Exception { IO.submit(() -> { }).get(); }
}
