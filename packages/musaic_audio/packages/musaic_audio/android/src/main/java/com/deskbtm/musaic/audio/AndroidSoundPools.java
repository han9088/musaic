package com.deskbtm.musaic.audio;

import android.content.res.AssetFileDescriptor;
import android.media.AudioAttributes;
import android.media.SoundPool;
import android.os.Handler;
import android.os.HandlerThread;
import android.util.Log;
import io.flutter.embedding.engine.plugins.FlutterPlugin.FlutterPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.io.IOException;
import java.util.concurrent.Future;
import java.util.concurrent.ScheduledThreadPoolExecutor;

/** Serializes sound loading, playback and teardown off the UI thread. */
final class AndroidSoundPools {
    private final MethodChannel channel;
    private final AndroidSoundAssets assets;
    private final ScheduledThreadPoolExecutor io = new ScheduledThreadPoolExecutor(1);
    private HandlerThread thread;
    private Handler worker;
    private SoundPool pool;
    private SoundPoolBank bank;

    AndroidSoundPools(FlutterPluginBinding binding) {
        assets = new AndroidSoundAssets(binding.getApplicationContext(), binding.getFlutterAssets());
        io.setRemoveOnCancelPolicy(true);
        channel = new MethodChannel(binding.getBinaryMessenger(), "com.deskbtm.musaic.audio.sound_pool");
        channel.setMethodCallHandler((call, result) -> {
            if (worker == null) {
                thread = new HandlerThread("musaic-sound-pool");
                thread.start();
                worker = new Handler(thread.getLooper());
            }
            worker.post(() -> handle(call, result));
        });
    }

    private void handle(MethodCall call, MethodChannel.Result result) {
        try {
            String handle = call.argument("id");
            switch (call.method) {
                case "load":
                    ensureBank().prepare(handle, call.argument("asset"), call.argument("maxStreams"), error -> {
                        if (error == null) result.success(null);
                        else result.error("soundPoolLoad", error, null);
                    });
                    return;
                case "play":
                    Number volume = call.argument("volume");
                    SoundPoolBank.Start start;
                    try {
                        start = bank == null ? SoundPoolBank.Start.NEEDS_PREPARE : bank.play(handle, volume.floatValue());
                    } catch (IllegalStateException invalidPool) {
                        // Recreate the native output on the next prepare. Existing
                        // handles will re-register as used, independently of music.
                        releasePool();
                        start = SoundPoolBank.Start.NEEDS_PREPARE;
                    }
                    if (start != SoundPoolBank.Start.PLAYING) {
                        result.error(start == SoundPoolBank.Start.REJECTED ? "soundPoolStart" : "soundPoolNotReady",
                            "SoundPool could not start this effect", null);
                        return;
                    }
                    break;
                case "stop":
                    if (bank != null) bank.stop(handle);
                    break;
                case "dispose":
                    if (bank != null) bank.release(handle);
                    break;
                default:
                    result.notImplemented();
                    return;
            }
            result.success(null);
        } catch (RuntimeException error) {
            result.error("soundPool", error.getMessage(), null);
        } finally {
            releaseIfIdle();
        }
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
        channel.setMethodCallHandler(null);
        io.shutdownNow();
        if (worker != null) {
            reset();
            thread.quitSafely();
        }
    }
}
