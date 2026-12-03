#import "RTAtomic.h"

// AVAudioUnit constructors can raise an Objective-C exception when an audio
// component is missing. Treat that as an unavailable effect on this runtime.
AVAudioUnitReverb * _Nullable judy_make_reverb(void) {
    @try {
        return [[AVAudioUnitReverb alloc] init];
    } @catch (NSException *exception) {
        return nil;
    }
}

AVAudioUnitDelay * _Nullable judy_make_delay(void) {
    @try {
        return [[AVAudioUnitDelay alloc] init];
    } @catch (NSException *exception) {
        return nil;
    }
}


bool judy_audio_graph_available(void) {
    @try {
        AVAudioMixerNode *mixer = [[AVAudioMixerNode alloc] init];
        AVAudioPlayerNode *player = [[AVAudioPlayerNode alloc] init];
        return mixer != nil && player != nil;
    } @catch (NSException *exception) {
        return false;
    }
}
