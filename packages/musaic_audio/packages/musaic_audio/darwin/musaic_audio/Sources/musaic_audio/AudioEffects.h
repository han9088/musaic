#import "AudioEffectMessages.g.h"
#import "./include/musaic_audio/MusaicAudioPlugin.h"

@interface MSAAudioEffects : NSObject <MSAAudioEffectHostApi>
- (instancetype)initWithRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar;
@end
