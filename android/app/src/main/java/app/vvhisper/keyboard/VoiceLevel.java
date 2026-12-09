package app.vvhisper.keyboard;

/** Visual meter only: maps quiet phone-mic speech into a perceptual range. Never gains audio. */
final class VoiceLevel {
    static float fromRms(double rms) {
        if (!Double.isFinite(rms) || rms <= 0) return 0;
        // -70 dBFS is the display floor; -24 dBFS is full scale. The shared
        // normalized 6% gate and attack/release smoothing run after this mapping.
        return (float)Math.max(0, Math.min(1, (20*Math.log10(rms)+70)/46));
    }
}
