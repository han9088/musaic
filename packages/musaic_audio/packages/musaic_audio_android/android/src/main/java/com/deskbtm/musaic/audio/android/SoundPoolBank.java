package com.deskbtm.musaic.audio.android;

import java.io.IOException;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashSet;
import java.util.Map;
import java.util.Set;

/** Decoded samples are shared, while each effect owns its playback streams.
 * All operations and decoder callbacks run on the same audio looper.
 */
final class SoundPoolBank {
    static final int MAX_STREAMS = 32;

    interface Output {
        /** Opens the asset off the audio thread, returning a cancellation hook. */
        Runnable open(String asset, Opened callback);
        int play(int soundId, float volume);
        void stop(int streamId);
        void unload(int soundId);
    }

    interface Loader { int load() throws IOException; }
    interface Opened { void finish(Loader loader, Exception error); }

    interface Prepared {
        void finish(String error);
    }

    enum Start { PLAYING, REJECTED, NEEDS_PREPARE }

    private final Output output;
    private final Map<String, Sample> byAsset = new HashMap<>();
    private final Map<Integer, Sample> decoding = new HashMap<>();
    private final Map<String, Effect> effects = new HashMap<>();

    SoundPoolBank(Output output) {
        this.output = output;
    }

    boolean isEmpty() {
        return effects.isEmpty();
    }

    void prepare(String handle, String asset, int voices, Prepared reply) {
        if (handle == null || asset == null || asset.isEmpty() || voices < 1 || voices > MAX_STREAMS) {
            throw new IllegalArgumentException("Invalid sound effect or stream limit");
        }
        Effect effect = effects.get(handle);
        if (effect != null) {
            if (!effect.sample.asset.equals(asset) || effect.streams.length != voices) {
                throw new IllegalArgumentException("A sound effect cannot change its asset or stream limit");
            }
            if (effect.sample.ready) reply.finish(null);
            else effect.waiting.add(reply);
            return;
        }
        Sample sample = byAsset.get(asset);
        boolean first = sample == null;
        if (first) {
            sample = new Sample(asset);
            byAsset.put(asset, sample);
        }
        effect = new Effect(handle, sample, voices);
        effects.put(handle, effect);
        sample.owners.add(effect);
        if (sample.ready) {
            reply.finish(null);
        } else {
            effect.waiting.add(reply);
            if (first) open(sample);
        }
    }

    private void open(Sample sample) {
        try {
            sample.cancelOpen = output.open(sample.asset, (loader, error) -> {
                if (byAsset.get(sample.asset) != sample) return;
                sample.cancelOpen = null;
                if (error != null) {
                    discard(sample, error.toString());
                    return;
                }
                try {
                    sample.id = loader.load();
                    if (sample.id == 0) throw new IOException("SoundPool rejected " + sample.asset);
                    decoding.put(sample.id, sample);
                } catch (IOException | RuntimeException failure) {
                    discard(sample, failure.toString());
                }
            });
        } catch (RuntimeException failure) {
            discard(sample, failure.toString());
        }
    }

    void decoded(int soundId, int status) {
        Sample sample = decoding.remove(soundId);
        if (sample == null) return; // Released while the asynchronous decoder was running.
        if (status != 0) {
            discard(sample, "SoundPool decode failed (" + status + ")");
            return;
        }
        sample.ready = true;
        for (Effect effect : sample.owners) effect.finish(null);
    }

    Start play(String handle, float volume) {
        Effect effect = effects.get(handle);
        if (effect == null || !effect.sample.ready) return Start.NEEDS_PREPARE;
        Sample sample = effect.sample;
        int oldest = effect.streams[effect.cursor];
        if (oldest != 0) {
            // Make room in this effect before the shared pool can steal another effect's voice.
            effect.streams[effect.cursor] = 0;
            output.stop(oldest);
        }
        int stream = output.play(sample.id, volume);
        if (stream == 0) {
            // A single rejection can be transient. Two successive failures on
            // this sample evict it, so the next tick can decode it afresh.
            if (++sample.rejections < 2) return Start.REJECTED;
            discard(sample, "SoundPool rejected the decoded sample");
            return Start.NEEDS_PREPARE;
        }
        sample.rejections = 0;
        effect.streams[effect.cursor] = stream;
        effect.cursor = (effect.cursor + 1) % effect.streams.length;
        return Start.PLAYING;
    }

    void stop(String handle) {
        Effect effect = effects.get(handle);
        if (effect != null) stop(effect);
    }

    private void stop(Effect effect) {
        for (int i = 0; i < effect.streams.length; i++) {
            int stream = effect.streams[i];
            if (stream == 0) continue;
            effect.streams[i] = 0;
            output.stop(stream);
        }
    }

    void release(String handle) {
        Effect effect = effects.remove(handle);
        if (effect == null) return;
        Sample sample = effect.sample;
        sample.owners.remove(effect);
        try {
            stop(effect);
        } finally {
            effect.finish("Sound effect released");
            if (sample.owners.isEmpty()) unload(sample);
        }
    }

    private void discard(Sample sample, String reason) {
        for (Effect effect : sample.owners) {
            effects.remove(effect.handle);
            stop(effect);
            effect.finish(reason);
        }
        sample.owners.clear();
        unload(sample);
    }

    private void unload(Sample sample) {
        byAsset.remove(sample.asset);
        if (sample.cancelOpen != null) sample.cancelOpen.run();
        if (sample.id != 0) {
            decoding.remove(sample.id);
            output.unload(sample.id);
        }
    }

    /** The adapter releases the whole native pool immediately after this. */
    void close() {
        for (Sample sample : byAsset.values()) {
            if (sample.cancelOpen != null) sample.cancelOpen.run();
        }
        for (Effect effect : effects.values()) effect.finish("Sound pool closed");
        effects.clear();
        decoding.clear();
        byAsset.clear();
    }

    private static final class Sample {
        final String asset;
        int id;
        Runnable cancelOpen;
        final Set<Effect> owners = new LinkedHashSet<>();
        boolean ready;
        int rejections;
        Sample(String asset) { this.asset = asset; }
    }

    private static final class Effect {
        final String handle;
        final Sample sample;
        final int[] streams;
        final ArrayList<Prepared> waiting = new ArrayList<>(1);
        int cursor;

        Effect(String handle, Sample sample, int voices) {
            this.handle = handle;
            this.sample = sample;
            streams = new int[voices];
        }

        void finish(String error) {
            for (Prepared reply : waiting) reply.finish(error);
            waiting.clear();
        }
    }
}
