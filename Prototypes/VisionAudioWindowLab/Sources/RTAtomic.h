#include <stdint.h>
#include <stdbool.h>
typedef struct RTQueue RTQueue;
RTQueue *rt_create(int capacity);
void rt_destroy(RTQueue *q);
int rt_reserve(RTQueue *q);
void rt_publish(RTQueue *q);
int rt_front(RTQueue *q);
void rt_consume(RTQueue *q);
void rt_close(RTQueue *q);
void rt_drop(RTQueue *q);
uint64_t rt_dropped(RTQueue *q);

#ifdef __OBJC__
#import <AVFAudio/AVFAudio.h>
AVAudioUnitReverb * _Nullable judy_make_reverb(void);
AVAudioUnitDelay * _Nullable judy_make_delay(void);
bool judy_audio_graph_available(void);
#endif
