#import "AudioEffects.h"

static FlutterError *effectError(NSString *message) {
    return [FlutterError errorWithCode:@"audio-effect" message:message details:nil];
}

// One handle owns its voices. Stopping a shutter never stops a wheel tick.
@interface MSASample : NSObject
- (instancetype)initWithBuffer:(AVAudioPCMBuffer *)sample voices:(NSInteger)count;
- (BOOL)trigger:(float)volume error:(NSError **)error;
- (void)stop;
@end

@implementation MSASample {
    AVAudioEngine *_engine;
    NSArray<AVAudioPlayerNode *> *_voices;
    AVAudioPCMBuffer *_sample;
    NSUInteger _nextVoice;
}

- (instancetype)initWithBuffer:(AVAudioPCMBuffer *)sample voices:(NSInteger)count {
    if ((self = [super init])) {
        _sample = sample;
        _engine = [[AVAudioEngine alloc] init];
        NSMutableArray *voices = [NSMutableArray arrayWithCapacity:count];
        for (NSInteger i = 0; i < count; i++) {
            AVAudioPlayerNode *node = [[AVAudioPlayerNode alloc] init];
            [_engine attachNode:node];
            [_engine connect:node to:_engine.mainMixerNode format:sample.format];
            [voices addObject:node];
        }
        _voices = [voices copy];
        [_engine prepare];
    }
    return self;
}

- (BOOL)trigger:(float)volume error:(NSError **)error {
    if (!_engine.running) {
        for (AVAudioPlayerNode *voice in _voices) [voice stop];
        if (![_engine startAndReturnError:error]) return NO;
    }
    AVAudioPlayerNode *voice = _voices[_nextVoice];
    _nextVoice = (_nextVoice + 1) % _voices.count;
    [voice stop];
    voice.volume = volume;
    [voice scheduleBuffer:_sample completionHandler:nil];
    [voice play];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(stop) object:nil];
    NSTimeInterval duration = _sample.frameLength / _sample.format.sampleRate;
    [self performSelector:@selector(stop) withObject:nil afterDelay:MAX(0.5, duration + 0.05)];
    return YES;
}

- (void)stop {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(stop) object:nil];
    for (AVAudioPlayerNode *voice in _voices) [voice stop];
    [_engine pause];
}
@end

@implementation MSAAudioEffects {
    __weak NSObject<FlutterPluginRegistrar> *_registrar;
    NSMutableDictionary<NSString *, MSASample *> *_samples;
    NSMutableDictionary<NSString *, NSObject *> *_loading;
    dispatch_queue_t _decoder;
}

- (instancetype)initWithRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
    if ((self = [super init])) {
        _registrar = registrar;
        _samples = [NSMutableDictionary dictionary];
        _loading = [NSMutableDictionary dictionary];
        _decoder = dispatch_queue_create("com.deskbtm.musaic.audio.effect.decode", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)loadId:(NSString *)owner asset:(NSString *)asset maxVoices:(NSInteger)count
       encoded:(FlutterStandardTypedData *)encoded completion:(void (^)(FlutterError *))completion {
    if (_samples[owner]) { completion(nil); return; }
    if (count < 1 || count > 32) { completion(effectError(@"Invalid voice count")); return; }
    NSString *key = [_registrar lookupKeyForAsset:asset];
#if TARGET_OS_OSX
    NSURL *url = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:key];
#else
    NSURL *url = [NSBundle.mainBundle URLForResource:key withExtension:nil];
#endif
    if (!url) { completion(effectError(@"Audio asset not found")); return; }
    NSObject *token = [[NSObject alloc] init];
    _loading[owner] = token;
    dispatch_async(_decoder, ^{
        NSError *error = nil;
        AVAudioFile *file = [[AVAudioFile alloc] initForReading:url error:&error];
        AVAudioPCMBuffer *buffer = nil;
        if (file && file.length > 0 && file.length <= UINT32_MAX) {
            buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat
                                                   frameCapacity:(AVAudioFrameCount)file.length];
            if (buffer && ![file readIntoBuffer:buffer error:&error]) buffer = nil;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->_loading[owner] != token) { completion(effectError(@"Load cancelled")); return; }
            [self->_loading removeObjectForKey:owner];
            if (!buffer) { completion(effectError(error.localizedDescription ?: @"Empty audio sample")); return; }
            self->_samples[owner] = [[MSASample alloc] initWithBuffer:buffer voices:count];
            completion(nil);
        });
    });
}

- (void)triggerId:(NSString *)owner volume:(double)volume
       completion:(void (^)(MSAEffectStartBox *, FlutterError *))completion {
    MSASample *sample = _samples[owner];
    NSError *error = nil;
    MSAEffectStart start = MSAEffectStartNeedsLoad;
    if (sample) start = [sample trigger:volume error:&error] ? MSAEffectStartAccepted : MSAEffectStartDropped;
    completion([[MSAEffectStartBox alloc] initWithValue:start], nil);
}

- (void)stopId:(NSString *)owner completion:(void (^)(FlutterError *))completion {
    [_samples[owner] stop];
    completion(nil);
}

- (void)disposeId:(NSString *)owner completion:(void (^)(FlutterError *))completion {
    [_loading removeObjectForKey:owner];
    [_samples[owner] stop];
    [_samples removeObjectForKey:owner];
    completion(nil);
}

- (void)dealloc {
    for (MSASample *sample in _samples.allValues) [sample stop];
}
@end
