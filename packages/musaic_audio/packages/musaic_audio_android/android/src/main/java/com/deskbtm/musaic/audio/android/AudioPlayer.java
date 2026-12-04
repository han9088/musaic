package com.deskbtm.musaic.audio.android;

import com.deskbtm.musaic.audio.android.AudioPlayerMessages.*;

import android.content.Context;
import android.media.AudioManager;
import android.media.audiofx.AudioEffect;
import android.media.audiofx.Equalizer;
import android.media.audiofx.LoudnessEnhancer;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import androidx.media3.common.C;
import androidx.media3.exoplayer.DefaultLivePlaybackSpeedControl;
import androidx.media3.exoplayer.DefaultLoadControl;
import androidx.media3.exoplayer.DefaultRenderersFactory;
import androidx.media3.exoplayer.ExoPlaybackException;
import androidx.media3.exoplayer.LivePlaybackSpeedControl;
import androidx.media3.exoplayer.LoadControl;
import androidx.media3.common.MediaItem;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.PlaybackParameters;
import androidx.media3.common.Player;
import androidx.media3.common.Player.PositionInfo;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.common.Timeline;
import androidx.media3.common.Tracks;
import androidx.media3.common.TrackSelectionParameters;
import androidx.media3.common.TrackSelectionParameters.AudioOffloadPreferences;
import androidx.media3.common.AudioAttributes;
import androidx.media3.exoplayer.NoSampleRenderer;
import androidx.media3.exoplayer.Renderer;
import androidx.media3.exoplayer.RenderersFactory;
import androidx.media3.extractor.DefaultExtractorsFactory;
import androidx.media3.common.Metadata;
import androidx.media3.exoplayer.metadata.MetadataOutput;
import androidx.media3.extractor.metadata.icy.IcyHeaders;
import androidx.media3.extractor.metadata.icy.IcyInfo;
import androidx.media3.exoplayer.source.ClippingMediaSource; // Deprecated
// For some reason, this import triggers the [deprecation] warning, despite the
// warnings being suppressed at each use.
// import androidx.media3.exoplayer.source.ConcatenatingMediaSource; // Deprecated
import androidx.media3.exoplayer.source.MediaSource; // Deprecated
import androidx.media3.exoplayer.source.ProgressiveMediaSource; // Deprecated
import androidx.media3.exoplayer.source.ShuffleOrder;
import androidx.media3.exoplayer.source.ShuffleOrder.DefaultShuffleOrder;
import androidx.media3.exoplayer.source.SilenceMediaSource; // Deprecated
import androidx.media3.common.TrackGroup;
import androidx.media3.exoplayer.dash.DashMediaSource; // Deprecated
import androidx.media3.exoplayer.hls.HlsMediaSource; // Deprecated
import androidx.media3.exoplayer.trackselection.TrackSelectionArray;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.DefaultDataSource;
import androidx.media3.datasource.DefaultHttpDataSource;
import androidx.media3.datasource.cache.CacheDataSource;
import androidx.media3.datasource.cache.CacheWriter;
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor;
import androidx.media3.datasource.cache.SimpleCache;
import androidx.media3.database.StandaloneDatabaseProvider;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.util.Util;
import io.flutter.Log;
import io.flutter.plugin.common.BinaryMessenger;
import java.io.File;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.Random;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class AudioPlayer implements PlayerHost, Player.Listener, MetadataOutput {
    public static final int ERROR_ABORT = 10000000;

    static final String TAG = "AudioPlayer";
    private static final long STREAM_CACHE_BYTES = 64L * 1024 * 1024;
    private static final long STREAM_PREFIX_BYTES = 96L * 1024;
    private static SimpleCache streamCache;

    private static Random random = new Random();

    private final Context context;
    private final PlayerEvents events;
    private final VoidResult eventReply = new VoidResult() {
        @Override public void success() {}
        @Override public void error(Throwable error) { Log.w(TAG, "Playback event delivery failed", error); }
    };

    private ProcessingState processingState;
    private long updatePosition;
    private long updateTime;
    private long bufferedPosition;
    private Long seekPos;
    private NullableResult<Long> prepareResult;
    private VoidResult playResult;
    private VoidResult seekResult;
    private Map<String, MediaSource> mediaSources = new HashMap<String, MediaSource>();
    private IcyInfo icyInfo;
    private IcyHeaders icyHeaders;
    private AudioAttributes pendingAudioAttributes;
    private LoadControl loadControl;
    private Long preloadDurationUs;
    private ExecutorService streamPrefetchExecutor;
    private StreamPrefetch streamPrefetch;
    private AudioOffloadPreferences audioOffloadPreferences;
    private boolean useLazyPreparation;
    private LivePlaybackSpeedControl livePlaybackSpeedControl;
    private List<EffectOptions> rawAudioEffects;
    private List<AudioEffect> audioEffects = new ArrayList<AudioEffect>();
    private Map<String, AudioEffect> audioEffectsMap = new HashMap<String, AudioEffect>();
    private int lastPlaylistLength = 0;
    private PlaybackEvent pendingPlaybackEvent;

    private ExoPlayer player;
    private Integer audioSessionId;
    private Integer errorCode;
    private String errorMessage;
    private Integer currentIndex;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Runnable bufferWatcher = new Runnable() {
        @Override
        public void run() {
            if (player == null) {
                return;
            }

            long newBufferedPosition = player.getBufferedPosition();
            if (newBufferedPosition != bufferedPosition) {
                // This method updates bufferedPosition.
                broadcastImmediatePlaybackEvent();
            }
            switch (player.getPlaybackState()) {
            case Player.STATE_BUFFERING:
                handler.postDelayed(this, 200);
                break;
            case Player.STATE_READY:
                if (player.getPlayWhenReady()) {
                    handler.postDelayed(this, 500);
                } else {
                    handler.postDelayed(this, 1000);
                }
                break;
            default:
                // Stop watching buffer
            }
        }
    };

    public AudioPlayer(
        final Context applicationContext,
        final BinaryMessenger messenger,
        final String id,
        PlayerOptions options
    ) {
        context = applicationContext;
        events = new PlayerEvents(messenger, id);
        processingState = ProcessingState.idle;
        rawAudioEffects = options.getEffects();
        useLazyPreparation = options.getLazy();
        preloadDurationUs = options.getPreloadUs();
        OffloadOptions offload = options.getOffload();
        audioOffloadPreferences = new AudioOffloadPreferences.Builder()
                .setAudioOffloadMode(offload.getMode().intValue())
                .setIsGaplessSupportRequired(offload.getRequireGapless())
                .setIsSpeedChangeSupportRequired(offload.getRequireSpeed())
                .build();

        BufferOptions buffer = options.getBuffer();
        if (buffer != null) {
            DefaultLoadControl.Builder builder = new DefaultLoadControl.Builder()
                    .setBufferDurationsMs(buffer.getMinBufferMs().intValue(), buffer.getMaxBufferMs().intValue(),
                            buffer.getPlaybackMs().intValue(), buffer.getRebufferMs().intValue())
                    .setPrioritizeTimeOverSizeThresholds(buffer.getPrioritizeTime())
                    .setBackBuffer(buffer.getBackBufferMs().intValue(), false);
            if (buffer.getTargetBytes() != null) builder.setTargetBufferBytes(buffer.getTargetBytes().intValue());
            loadControl = builder.build();
        }
        LiveOptions live = options.getLive();
        if (live != null) {
            livePlaybackSpeedControl = new DefaultLivePlaybackSpeedControl.Builder()
                    .setFallbackMinPlaybackSpeed(live.getMinSpeed().floatValue())
                    .setFallbackMaxPlaybackSpeed(live.getMaxSpeed().floatValue())
                    .setMinUpdateIntervalMs(live.getUpdateMs())
                    .setProportionalControlFactor(live.getFactor().floatValue())
                    .setMaxLiveOffsetErrorMsForUnitSpeed(live.getMaxErrorMs())
                    .setTargetLiveOffsetIncrementOnRebufferMs(live.getRebufferMs())
                    .setMinPossibleLiveOffsetSmoothingFactor(live.getSmoothing().floatValue())
                    .build();
        }
    }

    private void startWatchingBuffer() {
        handler.removeCallbacks(bufferWatcher);
        handler.post(bufferWatcher);
    }

    private void setAudioSessionId(int audioSessionId) {
        if (this.audioSessionId != null && this.audioSessionId == audioSessionId) return;
        if (audioSessionId == C.AUDIO_SESSION_ID_UNSET) {
            this.audioSessionId = null;
        } else {
            this.audioSessionId = audioSessionId;
        }
        clearAudioEffects();
        if (this.audioSessionId != null) {
            for (EffectOptions rawAudioEffect : rawAudioEffects) {
                AudioEffect audioEffect = decodeAudioEffect(rawAudioEffect, this.audioSessionId);
                if (rawAudioEffect.getEnabled()) {
                    audioEffect.setEnabled(true);
                }
                audioEffects.add(audioEffect);
                audioEffectsMap.put(rawAudioEffect.getType(), audioEffect);
            }
        }
        enqueuePlaybackEvent();
    }

    @Override
    public void onAudioSessionIdChanged(int audioSessionId) {
        setAudioSessionId(audioSessionId);
        broadcastPendingPlaybackEvent();
    }

    @Override
    public void onMetadata(Metadata metadata) {
        for (int i = 0; i < metadata.length(); i++) {
            final Metadata.Entry entry = metadata.get(i);
            if (entry instanceof IcyInfo) {
                icyInfo = (IcyInfo) entry;
                broadcastImmediatePlaybackEvent();
            }
        }
    }

    @Override
    public void onTracksChanged(Tracks tracks) {
        for (int i = 0; i < tracks.getGroups().size(); i++) {
            TrackGroup trackGroup = tracks.getGroups().get(i).getMediaTrackGroup();

            for (int j = 0; j < trackGroup.length; j++) {
                Metadata metadata = trackGroup.getFormat(j).metadata;

                if (metadata != null) {
                    for (int k = 0; k < metadata.length(); k++) {
                        final Metadata.Entry entry = metadata.get(k);
                        if (entry instanceof IcyHeaders) {
                            icyHeaders = (IcyHeaders) entry;
                            broadcastImmediatePlaybackEvent();
                        }
                    }
                }
            }
        }
    }

    private boolean updatePositionIfChanged() {
        if (player == null) return false;
        if (!player.getPlayWhenReady() || processingState != ProcessingState.ready) {
            if (getCurrentPosition() == updatePosition) return false;
        }
        updatePosition = getCurrentPosition();
        updateTime = System.currentTimeMillis();
        return true;
    }

    private void updatePosition() {
        updatePosition = getCurrentPosition();
        updateTime = System.currentTimeMillis();
    }

    @Override
    public void onPositionDiscontinuity(PositionInfo oldPosition, PositionInfo newPosition, int reason) {
        updatePosition();
        switch (reason) {
        case Player.DISCONTINUITY_REASON_AUTO_TRANSITION:
        case Player.DISCONTINUITY_REASON_SEEK:
            updateCurrentIndex();
            break;
        }
        broadcastImmediatePlaybackEvent();
    }

    @Override
    public void onTimelineChanged(Timeline timeline, int reason) {
        if (updateCurrentIndex()) {
            broadcastImmediatePlaybackEvent();
        }
        if (player.getPlaybackState() == Player.STATE_ENDED) {
            try {
                if (player.getPlayWhenReady()) {
                    if (lastPlaylistLength == 0 && player.getMediaItemCount() > 0) {
                        player.seekTo(0, 0L);
                    } else if (player.hasNextMediaItem()) {
                        player.seekToNextMediaItem();
                    }
                } else {
                    if (player.getCurrentMediaItemIndex() < player.getMediaItemCount()) {
                        player.seekTo(player.getCurrentMediaItemIndex(), 0L);
                    }
                }
            } catch (Exception e) {
                e.printStackTrace();
            }
        }
        lastPlaylistLength = player.getMediaItemCount();
        prefetchNextStream();
    }

    @Override
    public void onMediaItemTransition(MediaItem mediaItem, int reason) {
        prefetchNextStream();
    }

    private void prefetchNextStream() {
        if (player == null || preloadDurationUs == null || preloadDurationUs <= 0) return;
        int index = player.getNextMediaItemIndex();
        MediaItem.LocalConfiguration next = index == C.INDEX_UNSET
                ? null : player.getMediaItemAt(index).localConfiguration;
        CachedStream stream = next != null && next.tag instanceof CachedStream
                ? (CachedStream) next.tag : null;
        if (streamPrefetch != null && streamPrefetch.stream == stream) return;
        final MediaItem current = player.getCurrentMediaItem();
        // A manual skip can promote the item that's already downloading.
        if (streamPrefetch != null && !streamPrefetch.finished && current != null
                && current.localConfiguration != null
                && current.localConfiguration.tag == streamPrefetch.stream) return;
        if (streamPrefetch != null) streamPrefetch.cancel();
        streamPrefetch = null;
        if (stream == null) return;
        if (streamPrefetchExecutor == null) {
            streamPrefetchExecutor = Executors.newSingleThreadExecutor();
        }
        final StreamPrefetch task = new StreamPrefetch(context, stream, next.uri, next.customCacheKey);
        streamPrefetch = task;
        streamPrefetchExecutor.execute(() -> {
            task.run();
            handler.post(() -> {
                if (streamPrefetch == task) prefetchNextStream();
            });
        });
    }

    private boolean updateCurrentIndex() {
        Integer newIndex = player.getCurrentMediaItemIndex();
        // newIndex is never null.
        // currentIndex is sometimes null.
        if (!newIndex.equals(currentIndex)) {
            currentIndex = newIndex;
            return true;
        }
        return false;
    }

    @Override
    public void onPlayWhenReadyChanged(boolean ready, int reason) {
        if (reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS
                || reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_BECOMING_NOISY
                || reason == Player.PLAY_WHEN_READY_CHANGE_REASON_REMOTE) {
            events.playingChanged(ready, eventReply);
        }
    }

    @Override
    public void onPlaybackStateChanged(int playbackState) {
        switch (playbackState) {
        case Player.STATE_READY:
            if (player.getPlayWhenReady())
                updatePosition();
            processingState = ProcessingState.ready;
            errorCode = null;
            errorMessage = null;
            broadcastImmediatePlaybackEvent();
            if (prepareResult != null) {
                prepareResult.success(getDuration() == C.TIME_UNSET ? null : (1000 * getDuration()));
                prepareResult = null;
                if (pendingAudioAttributes != null) {
                    player.setAudioAttributes(pendingAudioAttributes, false);
                    pendingAudioAttributes = null;
                }
            }
            completeSeek();
            break;
        case Player.STATE_BUFFERING:
            updatePositionIfChanged();
            if (processingState != ProcessingState.buffering && processingState != ProcessingState.loading) {
                processingState = ProcessingState.buffering;
                errorCode = null;
                errorMessage = null;
                broadcastImmediatePlaybackEvent();
            }
            startWatchingBuffer();
            break;
        case Player.STATE_ENDED:
            completeSeek();
            if (processingState != ProcessingState.completed) {
                updatePosition();
                processingState = ProcessingState.completed;
                errorCode = null;
                errorMessage = null;
                broadcastImmediatePlaybackEvent();
            }
            if (prepareResult != null) {
                prepareResult.success(getDuration() == C.TIME_UNSET ? null : (1000 * getDuration()));
                prepareResult = null;
                if (pendingAudioAttributes != null) {
                    player.setAudioAttributes(pendingAudioAttributes, false);
                    pendingAudioAttributes = null;
                }
            }
            if (playResult != null) {
                playResult.success();
                playResult = null;
            }
            break;
        }
    }

    @Override
    public void onPlayerError(PlaybackException error) {
        if (error instanceof ExoPlaybackException) {
            final ExoPlaybackException exoError = (ExoPlaybackException)error;
            switch (exoError.type) {
            case ExoPlaybackException.TYPE_SOURCE:
                Log.e(TAG, "TYPE_SOURCE: " + exoError.getSourceException().getMessage());
                break;

            case ExoPlaybackException.TYPE_RENDERER:
                Log.e(TAG, "TYPE_RENDERER: " + exoError.getRendererException().getMessage());
                break;

            case ExoPlaybackException.TYPE_UNEXPECTED:
                Log.e(TAG, "TYPE_UNEXPECTED: " + exoError.getUnexpectedException().getMessage());
                break;

            default:
                Log.e(TAG, "ExoPlayer error", exoError);
            }
            // TODO: send both errorCode and type
            sendError(exoError.type, exoError.getMessage(), currentIndex);
        } else {
            Log.e(TAG, "default PlaybackException: " + error.getMessage());
            sendError(error.errorCode, error.getMessage(), currentIndex);
        }
    }

    private void completeSeek() {
        if (seekResult == null) return;
        seekPos = null;
        seekResult.success();
        seekResult = null;
    }

    @Override
    public void load(Source source, Long positionUs, Long index, NullableResult<Long> result) {
        try {
            ensurePlayerInitialized();
            boolean playlist = source.getKind() == SourceKind.CONCATENATING;
            List<MediaSource> items = playlist ? getAudioSources(source.getChildren())
                    : Collections.singletonList(getAudioSource(source));
            ShuffleOrder order = decodeShuffleOrder(playlist ? source.getOrder() : Collections.singletonList(0L));
            load(items, order, positionUs == null ? C.TIME_UNSET : positionUs / 1000,
                    index == null ? null : index.intValue(), result);
        } catch (RuntimeException error) {
            if (prepareResult == result) prepareResult = null;
            result.error(error);
        } finally {
            broadcastPendingPlaybackEvent();
        }
    }

    @Override
    public void insert(String id, Long index, List<Source> sources, List<Long> order, VoidResult result) {
        try {
            ensurePlayerInitialized();
            List<MediaSource> items = getAudioSources(sources);
            ShuffleOrder shuffle = decodeShuffleOrder(order);
            if (id.isEmpty()) {
                player.addMediaSources(index.intValue(), items);
                player.setShuffleOrder(shuffle);
                result.success();
            } else {
                var group = concatenating(id);
                group.addMediaSources(index.intValue(), items, handler, result::success);
                group.setShuffleOrder(shuffle);
            }
        } catch (RuntimeException error) { result.error(error); }
    }

    @Override
    public void remove(String id, Long start, Long end, List<Long> order, VoidResult result) {
        try {
            ensurePlayerInitialized();
            ShuffleOrder shuffle = decodeShuffleOrder(order);
            if (id.isEmpty()) {
                player.removeMediaItems(start.intValue(), end.intValue());
                player.setShuffleOrder(shuffle);
                result.success();
            } else {
                var group = concatenating(id);
                group.removeMediaSourceRange(start.intValue(), end.intValue(), handler, result::success);
                group.setShuffleOrder(shuffle);
            }
        } catch (RuntimeException error) { result.error(error); }
    }

    @Override
    public void move(String id, Long from, Long to, List<Long> order, VoidResult result) {
        try {
            ensurePlayerInitialized();
            ShuffleOrder shuffle = decodeShuffleOrder(order);
            if (id.isEmpty()) {
                player.moveMediaItem(from.intValue(), to.intValue());
                player.setShuffleOrder(shuffle);
                result.success();
            } else {
                var group = concatenating(id);
                group.moveMediaSource(from.intValue(), to.intValue(), handler, result::success);
                group.setShuffleOrder(shuffle);
            }
        } catch (RuntimeException error) { result.error(error); }
    }

    private ShuffleOrder decodeShuffleOrder(List<Long> indexList) {
        int[] shuffleIndices = new int[indexList.size()];
        for (int i = 0; i < shuffleIndices.length; i++) {
            shuffleIndices[i] = indexList.get(i).intValue();
        }
        return new DefaultShuffleOrder(shuffleIndices, random.nextLong());
    }

    @SuppressWarnings("deprecation")
    private androidx.media3.exoplayer.source.ConcatenatingMediaSource concatenating(String id) {
        return (androidx.media3.exoplayer.source.ConcatenatingMediaSource)mediaSources.get(id);
    }

    @SuppressWarnings("deprecation")
    @Override
    public void setShuffleOrder(Source source) {
        ensurePlayerInitialized();
        if (source.getKind() == SourceKind.CONCATENATING) {
            ShuffleOrder shuffle = decodeShuffleOrder(source.getOrder());
            if (source.getId().isEmpty()) {
                player.setShuffleOrder(shuffle);
            } else {
                var group = concatenating(source.getId());
                if (group == null) return;
                group.setShuffleOrder(shuffle);
            }
            for (Source child : source.getChildren()) setShuffleOrder(child);
        } else if (source.getKind() == SourceKind.LOOPING) {
            setShuffleOrder(source.getChildren().get(0));
        }
    }

    private MediaSource getAudioSource(Source source) {
        String id = source.getId();
        MediaSource mediaSource = mediaSources.get(id);
        if (mediaSource == null) {
            mediaSource = decodeAudioSource(source);
            mediaSources.put(id, mediaSource);
        }
        return mediaSource;
    }

    private DefaultExtractorsFactory buildExtractorsFactory(ExtractorOptions options) {
        return new DefaultExtractorsFactory()
                .setConstantBitrateSeekingEnabled(options == null || options.getConstantBitrate())
                .setConstantBitrateSeekingAlwaysEnabled(options != null && options.getAlwaysConstantBitrate())
                .setMp3ExtractorFlags(options == null ? 0 : options.getMp3Flags().intValue());
    }

    @SuppressWarnings("deprecation")
    private MediaSource decodeAudioSource(Source source) {
        String id = source.getId();
        switch (source.getKind()) {
        case PROGRESSIVE: {
            final Uri uri = Uri.parse(source.getUri());
            final String cacheKey = "https".equals(uri.getScheme())
                    ? source.getCacheKey() : null;
            final DataSource.Factory upstream = buildDataSourceFactory(source.getHeaders());
            final CachedStream stream = cacheKey == null ? null : new CachedStream(upstream);
            final DataSource.Factory dataSource = cacheKey == null ? upstream : () -> {
                try {
                    return stream.createFactory(context).createDataSource();
                } catch (RuntimeException error) {
                    Log.w(TAG, "Couldn't open the audio stream cache", error);
                    return upstream.createDataSource();
                }
            };
            return new ProgressiveMediaSource.Factory(dataSource, buildExtractorsFactory(source.getExtractor()))
                    .createMediaSource(new MediaItem.Builder()
                            .setUri(uri)
                            .setCustomCacheKey(cacheKey)
                            .setTag(stream == null ? id : stream)
                            .build());
        }
        case DASH:
            return new DashMediaSource.Factory(buildDataSourceFactory(source.getHeaders()))
                    .createMediaSource(new MediaItem.Builder()
                            .setUri(Uri.parse(source.getUri()))
                            .setMimeType(MimeTypes.APPLICATION_MPD)
                            .setTag(id)
                            .build());
        case HLS:
            return new HlsMediaSource.Factory(buildDataSourceFactory(source.getHeaders()))
                    .createMediaSource(new MediaItem.Builder()
                            .setUri(Uri.parse(source.getUri()))
                            .setMimeType(MimeTypes.APPLICATION_M3U8)
                            .build());
        case SILENCE:
            return new SilenceMediaSource.Factory()
                    .setDurationUs(source.getDurationUs())
                    .setTag(id)
                    .createMediaSource();
        case CONCATENATING:
            return new androidx.media3.exoplayer.source.ConcatenatingMediaSource(
                    false, // isAtomic
                    source.getLazy(),
                    decodeShuffleOrder(source.getOrder()),
                    getAudioSources(source.getChildren()).toArray(new MediaSource[0]));
        case CLIPPING:
            Long start = source.getStartUs();
            Long end = source.getEndUs();
            return new ClippingMediaSource(getAudioSource(source.getChildren().get(0)),
                    start != null ? start : 0,
                    end != null ? end : C.TIME_END_OF_SOURCE);
        case LOOPING:
            Integer count = source.getCount().intValue();
            MediaSource looperChild = getAudioSource(source.getChildren().get(0));
            MediaSource[] looperChildren = new MediaSource[count];
            for (int i = 0; i < looperChildren.length; i++) {
                looperChildren[i] = looperChild;
            }
            return new androidx.media3.exoplayer.source.ConcatenatingMediaSource(looperChildren);
        default:
            throw new IllegalArgumentException("Unknown AudioSource type: " + source.getKind());
        }
    }

    private List<MediaSource> getAudioSources(List<Source> sources) {
        List<MediaSource> items = new ArrayList<>(sources.size());
        for (Source source : sources) items.add(getAudioSource(source));
        return items;
    }

    private AudioEffect decodeAudioEffect(EffectOptions effect, int audioSessionId) {
        String type = effect.getType();
        switch (type) {
        case "AndroidLoudnessEnhancer":
            if (Build.VERSION.SDK_INT < 19)
                throw new RuntimeException("AndroidLoudnessEnhancer requires minSdkVersion >= 19");
            int targetGain = (int)Math.round((effect.getTargetGain() * 100.0)); // target gain needs to be provided in milliBel, the user provides the value in deciBel
            LoudnessEnhancer loudnessEnhancer = new LoudnessEnhancer(audioSessionId);
            loudnessEnhancer.setTargetGain(targetGain);
            return loudnessEnhancer;
        case "AndroidEqualizer":
            Equalizer equalizer = new Equalizer(0, audioSessionId);
            return equalizer;
        default:
            throw new IllegalArgumentException("Unknown AudioEffect type: " + type);
        }
    }

    private void clearAudioEffects() {
        for (Iterator<AudioEffect> it = audioEffects.iterator(); it.hasNext();) {
            AudioEffect audioEffect = it.next();
            audioEffect.release();
            it.remove();
        }
        audioEffectsMap.clear();
    }

    private DataSource.Factory buildDataSourceFactory(Map<String, String> headers) {
        final Map<String, String> stringHeaders = headers == null ? null : new HashMap<>(headers);
        String userAgent = null;
        if (stringHeaders != null) {
            userAgent = stringHeaders.remove("User-Agent");
            if (userAgent == null) {
                userAgent = stringHeaders.remove("user-agent");
            }
        }
        if (userAgent == null) {
            userAgent = Util.getUserAgent(context, "musaic_audio");
        }
        DefaultHttpDataSource.Factory httpDataSourceFactory = new DefaultHttpDataSource.Factory()
            .setUserAgent(userAgent)
            .setAllowCrossProtocolRedirects(true);
        if (stringHeaders != null && stringHeaders.size() > 0) {
            httpDataSourceFactory.setDefaultRequestProperties(stringHeaders);
        }
        return new DefaultDataSource.Factory(context, httpDataSourceFactory);
    }

    static void clearStreamCache(Context context) {
        final SimpleCache cache;
        synchronized (AudioPlayer.class) {
            if (streamCache == null && !streamCacheDirectory(context).isDirectory()) return;
            cache = getStreamCache(context);
        }
        for (String key : cache.getKeys()) {
            cache.removeResource(key);
        }
    }

    private static File streamCacheDirectory(Context context) {
        return new File(context.getCacheDir(), "musaic_audio_streams");
    }

    private static synchronized SimpleCache getStreamCache(Context context) {
        if (streamCache == null) {
            streamCache = new SimpleCache(
                    streamCacheDirectory(context),
                    new LeastRecentlyUsedCacheEvictor(STREAM_CACHE_BYTES),
                    new StandaloneDatabaseProvider(context));
        }
        return streamCache;
    }

    private static final class CachedStream {
        private final DataSource.Factory upstream;

        CachedStream(DataSource.Factory upstream) {
            this.upstream = upstream;
        }

        CacheDataSource.Factory createFactory(Context context) {
            return new CacheDataSource.Factory()
                    .setCache(getStreamCache(context))
                    .setUpstreamDataSourceFactory(upstream)
                    .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR);
        }
    }

    private static final class StreamPrefetch implements Runnable {
        private final Context context;
        private final CachedStream stream;
        private final DataSpec data;
        private volatile boolean cancelled;
        private volatile boolean finished;
        private volatile CacheWriter writer;

        StreamPrefetch(Context context, CachedStream stream, Uri uri, String cacheKey) {
            this.context = context;
            this.stream = stream;
            data = new DataSpec.Builder()
                    .setUri(uri)
                    .setKey(cacheKey)
                    .setLength(STREAM_PREFIX_BYTES)
                    .setFlags(DataSpec.FLAG_ALLOW_CACHE_FRAGMENTATION)
                    .build();
        }

        @Override
        public void run() {
            try {
                if (cancelled) return;
                writer = new CacheWriter(stream.createFactory(context).createDataSourceForDownloading(),
                        data, null, null);
                if (!cancelled) writer.cache();
            } catch (IOException | RuntimeException ignored) {
                // Playback can still stream unfilled cache ranges as needed.
            } finally {
                writer = null;
                finished = true;
            }
        }

        void cancel() {
            cancelled = true;
            CacheWriter active = writer;
            if (active != null) active.cancel();
        }
    }

    private void load(final List<MediaSource> mediaSources, ShuffleOrder shuffleOrder, final long initialPosition, final Integer initialIndex, final NullableResult<Long> result) {
        completeSeek();
        currentIndex = initialIndex != null ? initialIndex : 0;
        switch (processingState) {
        case idle:
            break;
        case loading:
            abortExistingConnection(false);
            player.stop();
            break;
        default:
            player.stop();
            break;
        }
        prepareResult = result;
        updatePosition();
        processingState = ProcessingState.loading;
        errorCode = null;
        errorMessage = null;
        enqueuePlaybackEvent();
        int windowIndex = initialIndex != null ? initialIndex : 0;
        player.setMediaSources(mediaSources, windowIndex, initialPosition);
        player.setShuffleOrder(shuffleOrder);
        player.prepare();
    }

    private void ensurePlayerInitialized() {
        if (player == null) {
            RenderersFactory renderersFactory = (eventHandler, videoListener, audioListener, textOutput, metadataOutput) -> {
                Renderer[] defaultRenderers = new DefaultRenderersFactory(context)
                    .createRenderers(eventHandler, videoListener, audioListener, textOutput, metadataOutput);
                Renderer[] allRenderers = Arrays.copyOf(defaultRenderers, defaultRenderers.length + 1);
                allRenderers[defaultRenderers.length] = new ObserverRenderer();
                return allRenderers;
            };
            ExoPlayer.Builder builder = new ExoPlayer.Builder(context, renderersFactory);
            builder.setUseLazyPreparation(useLazyPreparation);
            if (loadControl != null) {
                builder.setLoadControl(loadControl);
            }
            if (livePlaybackSpeedControl != null) {
                builder.setLivePlaybackSpeedControl(livePlaybackSpeedControl);
            }
            player = builder.build();
            if (preloadDurationUs != null && preloadDurationUs > 0) {
                player.setPreloadConfiguration(new ExoPlayer.PreloadConfiguration(preloadDurationUs));
            }
            player.setTrackSelectionParameters(
                player.getTrackSelectionParameters()
                    .buildUpon()
                    .setAudioOffloadPreferences(audioOffloadPreferences)
                    .build()
            );
            int sessionId = player.getAudioSessionId();
            if (!rawAudioEffects.isEmpty() && sessionId <= 0 && Build.VERSION.SDK_INT >= 21) {
                // Dart queries equalizer capabilities before it loads the first track.
                // Media3 can defer creating the AudioTrack (and its session) until playback.
                AudioManager audio = (AudioManager)context.getSystemService(Context.AUDIO_SERVICE);
                sessionId = audio.generateAudioSessionId();
                if (sessionId <= 0) throw new IllegalStateException("Cannot allocate an audio effects session");
                player.setAudioSessionId(sessionId);
            }
            setAudioSessionId(sessionId);
            player.addListener(this);
            broadcastPendingPlaybackEvent();
        }
    }

    @Override
    public void setAudioAttributes(Long contentType, Long flags, Long usage) {
        ensurePlayerInitialized();
        AudioAttributes.Builder builder = new AudioAttributes.Builder();
        builder.setContentType(contentType.intValue());
        builder.setFlags(flags.intValue());
        builder.setUsage(usage.intValue());
        //builder.setAllowedCapturePolicy((Integer)json.get("allowedCapturePolicy"));
        AudioAttributes audioAttributes = builder.build();
        if (processingState == ProcessingState.loading) {
            // audio attributes should be set either before or after loading to
            // avoid an ExoPlayer glitch.
            pendingAudioAttributes = audioAttributes;
        } else {
            player.setAudioAttributes(audioAttributes, false);
        }
    }

    @Override
    public void setEffectEnabled(String type, Boolean enabled) {
        ensurePlayerInitialized();
        audioEffectsMap.get(type).setEnabled(enabled);
    }

    @Override
    public void setLoudness(Double targetGain) {
        ensurePlayerInitialized();
        int targetGainMillibels = (int)Math.round(targetGain * 100.0); // target gain needs to be provided in milliBel, the user provides the value in deciBel
        ((LoudnessEnhancer)audioEffectsMap.get("AndroidLoudnessEnhancer")).setTargetGain(targetGainMillibels);
    }

    @Override
    public EqualizerParameters equalizerParameters() {
        ensurePlayerInitialized();
        Equalizer equalizer = (Equalizer)audioEffectsMap.get("AndroidEqualizer");
        List<EqualizerBand> bands = new ArrayList<>();
        for (short i = 0; i < equalizer.getNumberOfBands(); i++) {
            int[] range = equalizer.getBandFreqRange(i);
            bands.add(new EqualizerBand.Builder().setIndex((long)i)
                    .setLowerFrequency(range[0] / 1000.0).setUpperFrequency(range[1] / 1000.0)
                    .setCenterFrequency(equalizer.getCenterFreq(i) / 1000.0)
                    .setGain(equalizer.getBandLevel(i) / 100.0).build());
        }
        short[] levels = equalizer.getBandLevelRange();
        return new EqualizerParameters.Builder().setMinDecibels(levels[0] / 100.0)
                .setMaxDecibels(levels[1] / 100.0).setBands(bands).build();
    }

    @Override
    public void setBandGain(Long index, Double gain) {
        ensurePlayerInitialized();
        ((Equalizer)audioEffectsMap.get("AndroidEqualizer")).setBandLevel(
                index.shortValue(), (short)Math.round(gain * 100.0));
    }

    private PlaybackEvent createPlaybackEvent() {
        long duration = getDuration();
        bufferedPosition = player == null ? 0 : player.getBufferedPosition();
        return new PlaybackEvent.Builder()
                .setState((long)processingState.ordinal()).setTimeMs(updateTime)
                .setPositionUs(1000 * updatePosition)
                .setBufferedUs(1000 * Math.max(updatePosition, bufferedPosition))
                .setDurationUs(duration == C.TIME_UNSET ? null : 1000 * duration)
                .setIndex(currentIndex == null ? null : currentIndex.longValue())
                .setSessionId(audioSessionId == null ? null : audioSessionId.longValue())
                .setErrorCode(errorCode == null ? null : errorCode.longValue()).setErrorMessage(errorMessage)
                .setInfo(icyInfo == null ? null : new IceInfo.Builder()
                        .setTitle(icyInfo.title).setUrl(icyInfo.url).build())
                .setHeaders(icyHeaders == null ? null : new IceHeaders.Builder()
                        .setBitrate((long)icyHeaders.bitrate).setGenre(icyHeaders.genre).setName(icyHeaders.name)
                        .setInterval((long)icyHeaders.metadataInterval).setUrl(icyHeaders.url)
                        .setIsPublic(icyHeaders.isPublic).build())
                .build();
    }

    // Broadcast the pending playback event if it was set.
    private void broadcastPendingPlaybackEvent() {
        if (pendingPlaybackEvent != null) {
            events.playbackChanged(pendingPlaybackEvent, eventReply);
            pendingPlaybackEvent = null;
        }
    }

    // Set a pending playback event that should be broadcast at
    // a later time. If we're in a Flutter method call, it will
    // be broadcast just before that method call returns. If
    // we're in an asynchronous callback, it is up to the caller
    // to eventually broadcast that event via
    // broadcastPendingPlaybackEvent.
    //
    // If this is called multiple times before
    // broadcastPendingPlaybackEvent, only the last event is
    // broadcast.
    private void enqueuePlaybackEvent() {
        pendingPlaybackEvent = createPlaybackEvent();
    }

    // Broadcasts a new event immediately.
    private void broadcastImmediatePlaybackEvent() {
        enqueuePlaybackEvent();
        broadcastPendingPlaybackEvent();
    }

    private long getCurrentPosition() {
        if (processingState == ProcessingState.idle || processingState == ProcessingState.loading) {
            long pos = player.getCurrentPosition();
            if (pos < 0) pos = 0;
            return pos;
        } else if (seekPos != null && seekPos != C.TIME_UNSET) {
            return seekPos;
        } else {
            return player.getCurrentPosition();
        }
    }

    private long getDuration() {
        if (processingState == ProcessingState.idle || processingState == ProcessingState.loading || player == null) {
            return C.TIME_UNSET;
        } else {
            return player.getDuration();
        }
    }

    private void sendError(int errorCode, String errorMsg, Integer index) {
        sendError(errorCode, errorMsg, index, true);
    }

    private void sendError(int errorCode, String errorMsg, Integer index, boolean switchToIdle) {
        events.playbackError((long)errorCode, errorMsg, index == null ? null : index.longValue(), eventReply);
        this.errorCode = errorCode;
        this.errorMessage = errorMsg;
        if (switchToIdle) {
            processingState = ProcessingState.idle;
        }
        broadcastImmediatePlaybackEvent();
        FlutterError error = new FlutterError(String.valueOf(errorCode), errorMsg,
                index == null ? null : Collections.singletonMap("index", index));
        if (prepareResult != null) {
            prepareResult.error(error);
            prepareResult = null;
        }
        if (errorCode != ERROR_ABORT) {
            if (seekResult != null) {
                seekPos = null;
                seekResult.error(error);
                seekResult = null;
            }
            if (playResult != null) {
                playResult.error(error);
                playResult = null;
            }
        }
    }

    @Override
    public void play(VoidResult result) {
        try {
            ensurePlayerInitialized();
            startPlayback(result);
        } catch (RuntimeException error) {
            if (playResult == result) playResult = null;
            result.error(error);
        }
    }

    private void startPlayback(VoidResult result) {
        if (player.getPlayWhenReady()) {
            result.success();
            return;
        }
        if (playResult != null) {
            playResult.success();
        }
        playResult = result;
        player.setPlayWhenReady(true);
        updatePosition();
        if (processingState == ProcessingState.completed && playResult != null) {
            playResult.success();
            playResult = null;
        }
    }

    @Override
    public void pause() {
        ensurePlayerInitialized();
        if (!player.getPlayWhenReady()) return;
        player.setPlayWhenReady(false);
        updatePosition();
        broadcastImmediatePlaybackEvent();
        if (playResult != null) {
            playResult.success();
            playResult = null;
        }
    }

    @Override
    public void setVolume(Double volume) {
        ensurePlayerInitialized();
        player.setVolume(volume.floatValue());
    }

    @Override
    public void setSpeed(Double value) {
        ensurePlayerInitialized();
        float speed = value.floatValue();
        PlaybackParameters params = player.getPlaybackParameters();
        if (params.speed == speed) return;
        player.setPlaybackParameters(new PlaybackParameters(speed, params.pitch));
        if (player.getPlayWhenReady())
            updatePosition();
        broadcastImmediatePlaybackEvent();
    }

    @Override
    public void setPitch(Double value) {
        ensurePlayerInitialized();
        float pitch = value.floatValue();
        PlaybackParameters params = player.getPlaybackParameters();
        if (params.pitch == pitch) return;
        player.setPlaybackParameters(new PlaybackParameters(params.speed, pitch));
        broadcastImmediatePlaybackEvent();
    }

    @Override
    public void setSkipSilence(Boolean enabled) {
        ensurePlayerInitialized();
        player.setSkipSilenceEnabled(enabled);
    }

    @Override
    public void setRepeat(Long mode) {
        ensurePlayerInitialized();
        player.setRepeatMode(mode.intValue());
    }

    @Override
    public void setShuffle(Boolean enabled) {
        ensurePlayerInitialized();
        player.setShuffleModeEnabled(enabled);
    }

    @Override
    public void seek(Long positionUs, Long index, VoidResult result) {
        try {
            ensurePlayerInitialized();
            seekTo(positionUs == null ? C.TIME_UNSET : positionUs / 1000,
                    index == null ? null : index.intValue(), result);
        } catch (RuntimeException error) {
            result.error(error);
        }
    }

    private void seekTo(long position, Integer index, VoidResult result) {
        if (processingState == ProcessingState.idle || processingState == ProcessingState.loading) {
            result.success();
            return;
        }
        completeSeek();
        seekPos = position;
        seekResult = result;
        try {
            int windowIndex = index != null ? index : player.getCurrentMediaItemIndex();
            player.seekTo(windowIndex, position);
            // A no-op seek or a seek on an ended timeline may leave the state unchanged.
            int state = player.getPlaybackState();
            if (state == Player.STATE_READY || state == Player.STATE_ENDED) completeSeek();
        } catch (RuntimeException e) {
            seekResult = null;
            seekPos = null;
            throw e;
        }
    }

    public void dispose() {
        if (streamPrefetch != null) {
            streamPrefetch.cancel();
            streamPrefetch = null;
        }
        if (streamPrefetchExecutor != null) {
            streamPrefetchExecutor.shutdownNow();
            streamPrefetchExecutor = null;
        }
        if (processingState == ProcessingState.loading) {
            abortExistingConnection(true);
        }
        if (playResult != null) {
            playResult.success();
            playResult = null;
        }
        completeSeek();
        handler.removeCallbacks(bufferWatcher);
        mediaSources.clear();
        clearAudioEffects();
        if (player != null) {
            player.release();
            player = null;
            processingState = ProcessingState.idle;
            broadcastImmediatePlaybackEvent();
        }

    }

    private void abortExistingConnection(boolean switchToIdle) {
        sendError(ERROR_ABORT, "Connection aborted", null, switchToIdle);
    }

    enum ProcessingState {
        idle,
        loading,
        buffering,
        ready,
        completed
    }

    public class ObserverRenderer extends NoSampleRenderer {
        private long lastPosUs = 0L;
        private int consecutivePosCount = 0;

        @Override
        public void render(long positionUs, long elapsedRealtimeUs) {
            if (positionUs == lastPosUs) {
                consecutivePosCount++;
            } else {
                if (consecutivePosCount >= 3) {
                    handler.post(() -> {
                        if (updatePositionIfChanged()) {
                            broadcastImmediatePlaybackEvent();
                        }
                    });
                }
                consecutivePosCount = 0;
            }
            lastPosUs = positionUs;
        }

        @Override
        public String getName() {
            return "ObserverRenderer";
        }
    }
}
