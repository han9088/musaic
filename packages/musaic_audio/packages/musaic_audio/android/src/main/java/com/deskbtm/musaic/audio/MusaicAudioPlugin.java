package com.deskbtm.musaic.audio;

import android.content.Context;
import androidx.annotation.NonNull;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.embedding.engine.FlutterEngine.EngineLifecycleListener;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

/**
 * MusaicAudioPlugin
 */
public class MusaicAudioPlugin implements FlutterPlugin {
    private MethodChannel channel;
    private MainMethodCallHandler methodCallHandler;
    private AndroidSoundPools sounds;
    private EngineLifecycleListener lifecycleListener;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        Context applicationContext = binding.getApplicationContext();
        BinaryMessenger messenger = binding.getBinaryMessenger();
        sounds = new AndroidSoundPools(binding);
        methodCallHandler = new MainMethodCallHandler(applicationContext, messenger);

        channel = new MethodChannel(messenger, "com.deskbtm.musaic.audio.methods");
        channel.setMethodCallHandler(methodCallHandler);
        @SuppressWarnings("deprecation")
        FlutterEngine engine = binding.getFlutterEngine();
        lifecycleListener = new EngineLifecycleListener() {
            @Override
            public void onPreEngineRestart() {
                sounds.reset();
                methodCallHandler.dispose();
            }

            @Override
            public void onEngineWillDestroy() {
            }
        };
        engine.addEngineLifecycleListener(lifecycleListener);
    }

    @Override
    @SuppressWarnings("deprecation")
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        binding.getFlutterEngine().removeEngineLifecycleListener(lifecycleListener);
        channel.setMethodCallHandler(null);
        sounds.close();
        methodCallHandler.dispose();
        methodCallHandler = null;
    }
}
