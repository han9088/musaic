package com.deskbtm.musaic.audio.android;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import androidx.annotation.NonNull;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.BinaryMessenger;
import java.util.HashMap;
import java.util.Map;

public final class MusaicAudioPlugin implements FlutterPlugin, AudioPlayerMessages.PlayersHost,
        FlutterEngine.EngineLifecycleListener {
    private final Map<String, AudioPlayer> players = new HashMap<>();
    private final Handler main = new Handler(Looper.getMainLooper());
    private Context context;
    private BinaryMessenger messenger;
    private AndroidSoundPools sounds;

    @Override
    @SuppressWarnings("deprecation")
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        messenger = binding.getBinaryMessenger();
        sounds = new AndroidSoundPools(binding);
        AudioPlayerMessages.PlayersHost.setUp(messenger, this);
        binding.getFlutterEngine().addEngineLifecycleListener(this);
    }

    @Override
    public void create(String id, AudioPlayerMessages.PlayerOptions options) {
        if (players.containsKey(id)) {
            throw new AudioPlayerMessages.FlutterError("duplicate", "Player already exists", id);
        }
        AudioPlayer player = new AudioPlayer(context, messenger, id, options);
        AudioPlayerMessages.PlayerHost.setUp(messenger, id, player);
        players.put(id, player);
    }

    @Override
    public void dispose(String id) {
        AudioPlayer player = players.remove(id);
        if (player != null) {
            AudioPlayerMessages.PlayerHost.setUp(messenger, id, null);
            player.dispose();
        }
    }

    @Override
    public void disposeAll() {
        for (String id : players.keySet().toArray(new String[0])) dispose(id);
    }

    @Override
    public void clearStreamCache(AudioPlayerMessages.VoidResult result) {
        Context application = context;
        new Thread(() -> {
            try {
                AudioPlayer.clearStreamCache(application);
                main.post(result::success);
            } catch (RuntimeException e) {
                main.post(() -> result.error(new AudioPlayerMessages.FlutterError(
                        "clearStreamCacheFailed", e.getMessage(), null)));
            }
        }, "musaic-stream-cache-clear").start();
    }

    @Override
    public void onPreEngineRestart() {
        disposeAll();
        sounds.reset();
    }

    @Override
    public void onEngineWillDestroy() {}

    @Override
    @SuppressWarnings("deprecation")
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        binding.getFlutterEngine().removeEngineLifecycleListener(this);
        AudioPlayerMessages.PlayersHost.setUp(messenger, null);
        disposeAll();
        sounds.close();
    }
}
