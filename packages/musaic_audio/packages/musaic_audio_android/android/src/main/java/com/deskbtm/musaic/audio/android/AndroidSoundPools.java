package com.deskbtm.musaic.audio.android;

import android.content.res.AssetFileDescriptor;
import android.media.AudioAttributes;
import android.media.SoundPool;
import android.os.Handler;
import android.os.HandlerThread;
import android.util.Log;
import io.flutter.embedding.engine.plugins.FlutterPlugin.FlutterPluginBinding;
import io.flutter.plugin.common.BinaryMessenger;
import com.deskbtm.musaic.audio.android.AudioEffectMessages.AudioEffectHostApi;
import com.deskbtm.musaic.audio.android.AudioEffectMessages.EffectStart;
import com.deskbtm.musaic.audio.android.AudioEffectMessages.Result;
import com.deskbtm.musaic.audio.android.AudioEffectMessages.VoidResult;
import java.io.IOException;
import java.util.concurrent.Future;
import java.util.concurrent.ScheduledThreadPoolExecutor;

/** Serializes sound loading, playback and teardown off the UI thread. */
final class AndroidSoundPools implements AudioEffectHostApi {
    private final BinaryMessenger messenger;
    private final AndroidSoundAssets assets;
    private final ScheduledThreadPoolExecutor io = new ScheduledThreadPoolExecutor(1);
    private HandlerThread thread;
    private Handler worker;
    private SoundPool pool;
    private SoundPoolBank bank;

    AndroidSoundPools(FlutterPluginBinding binding) {
        assets = new AndroidSoundAssets(binding.getApplicationContext(), binding.getFlutterAssets());
        io.setRemoveOnCancelPolicy(true);
        messenger = binding.getBinaryMessenger();
        AudioEffectHostApi.setUp(messenger, this);
    }

    private interface Failure { void report(Throwable error); }

    private void dispatch(Runnable operation, Failure onError) {
        if (worker == null) {
            thread = new HandlerThread("musaic-sound-pool");
            thread.start();
            worker = new Handler(thread.getLooper());
        }
        worker.post(() -> {
            try {
                operation.run();
            } catch (RuntimeException failure) {
                onError.report(failure);
            } finally {
                releaseIfIdle();
            }
        });
    }

    @Override
    public void load(String id, String asset, Long maxVoices, byte[] encoded, VoidResult result) {
        dispatch(() -> ensureBank().prepare(id, asset, maxVoices.intValue(), error -> {
            if (error == null) result.success();
            else result.error(new IllegalStateException(error));
        }), result::error);
    }

    @Override
    public void trigger(String id, Double volume, Result<EffectStart> result) {
        dispatch(() -> {
            SoundPoolBank.Start start;
            try {
                start = bank == null ? SoundPoolBank.Start.NEEDS_PREPARE : bank.play(id, volume.floatValue());
            } catch (IllegalStateException invalidPool) {
                releasePool();
                start = SoundPoolBank.Start.NEEDS_PREPARE;
            }
            switch (start) {
                case PLAYING: result.success(EffectStart.ACCEPTED); break;
                case REJECTED: result.success(EffectStart.DROPPED); break;
                case NEEDS_PREPARE: result.success(EffectStart.NEEDS_LOAD); break;
            }
        }, result::error);
    }

    @Override
    public void stop(String id, VoidResult result) {
        dispatch(() -> {
            if (bank != null) bank.stop(id);
            result.success();
        }, result::error);
    }

    @Override
    public void dispose(String id, VoidResult result) {
        dispatch(() -> {
            if (bank != null) bank.release(id);
            result.success();
        }, result::error);
    }

    private SoundPoolBank ensureBank() {
        if (bank != null) return bank;
        final SoundPool nativePool = new SoundPool.Builder().setMaxStreams(SoundPoolBank.MAX_STREAMS)
            .setAudioAttributes(new AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()).build();
        pool = nativePool;
        bank = new SoundPoolBank(new SoundPoolBank.Output() {
            public Runnable open(String asset, SoundPoolBank.Opened callback) {
                Future<?> task = io.submit(() -> openAsset(nativePool, asset, callback));
                return () -> task.cancel(true);
            }
            public int play(int sample, float volume) { return nativePool.play(sample, volume, volume, 1, 0, 1f); }
            public void stop(int stream) { clean("stop stream", () -> nativePool.stop(stream)); }
            public void unload(int sample) { clean("unload sample", () -> nativePool.unload(sample)); }
        });
        nativePool.setOnLoadCompleteListener((source, soundId, status) -> {
            // IDs can be reused by a new pool after a restart.
            if (pool != source) return;
            bank.decoded(soundId, status);
            releaseIfIdle();
        });
        return bank;
    }

    private void releaseIfIdle() {
        if (bank != null && bank.isEmpty()) releasePool();
    }

    private void releasePool() {
        if (pool == null) return;
        SoundPool previous = pool;
        pool = null;
        bank.close();
        bank = null;
        clean("detach load listener", () -> previous.setOnLoadCompleteListener(null));
        clean("release pool", previous::release);
    }

    private static void clean(String operation, Runnable cleanup) {
        try {
            cleanup.run();
        } catch (RuntimeException error) {
            // Continue releasing the other streams and samples if the media server is gone.
            Log.w("MusaicSoundPool", operation, error);
        }
    }

    private void openAsset(SoundPool target, String asset, SoundPoolBank.Opened callback) {
        try {
            AssetFileDescriptor descriptor = assets.open(asset);
            if (!worker.post(() -> {
                try (AssetFileDescriptor file = descriptor) {
                    callback.finish(() -> target.load(file, 1), null);
                } catch (IOException error) {
                    Log.w("MusaicSoundPool", "Could not close sound asset", error);
                } finally {
                    releaseIfIdle();
                }
            })) descriptor.close();
        } catch (IOException | RuntimeException error) {
            worker.post(() -> {
                callback.finish(null, error);
                releaseIfIdle();
            });
        }
    }

    void reset() {
        if (worker != null) worker.post(this::releasePool);
    }

    void close() {
        AudioEffectHostApi.setUp(messenger, null);
        io.shutdownNow();
        if (worker != null) {
            reset();
            thread.quitSafely();
        }
    }
}
