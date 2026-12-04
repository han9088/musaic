package com.deskbtm.musaic.audio.android;

import android.content.Context;
import android.content.res.AssetFileDescriptor;
import android.os.ParcelFileDescriptor;
import io.flutter.embedding.engine.plugins.FlutterPlugin.FlutterAssets;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InterruptedIOException;

/** Supplies a seekable descriptor to SoundPool, including for compressed APK assets. */
final class AndroidSoundAssets {
    private final Context context;
    private final FlutterAssets assets;

    AndroidSoundAssets(Context context, FlutterAssets assets) {
        this.context = context;
        this.assets = assets;
    }

    AssetFileDescriptor open(String asset) throws IOException {
        String key = assets.getAssetFilePathByName(asset);
        try {
            return context.getAssets().openFd(key);
        } catch (FileNotFoundException compressed) {
            try (InputStream input = context.getAssets().open(key)) {
                File copy = File.createTempFile("musaic-sound", null, context.getCacheDir());
                try {
                    try (FileOutputStream output = new FileOutputStream(copy)) {
                        byte[] buffer = new byte[8192];
                        int count;
                        while ((count = input.read(buffer)) != -1) {
                            if (Thread.currentThread().isInterrupted()) throw new InterruptedIOException();
                            output.write(buffer, 0, count);
                        }
                    }
                    return new AssetFileDescriptor(
                        ParcelFileDescriptor.open(copy, ParcelFileDescriptor.MODE_READ_ONLY), 0, copy.length());
                } finally {
                    // The open descriptor remains valid after unlinking the temporary file.
                    copy.delete();
                }
            }
        }
    }
}
