#include "RTAtomic.h"
#include <stdatomic.h>
#include <stdlib.h>
struct RTQueue { _Atomic uint64_t read, write, dropped; _Atomic bool open; int capacity; };
RTQueue *rt_create(int capacity) { RTQueue *q=calloc(1,sizeof(*q)); q->capacity=capacity; atomic_init(&q->read,0); atomic_init(&q->write,0); atomic_init(&q->dropped,0); atomic_init(&q->open,true); return q; }
void rt_destroy(RTQueue*q){free(q);}
int rt_reserve(RTQueue*q){if(!atomic_load_explicit(&q->open,memory_order_acquire))return -1; uint64_t w=atomic_load_explicit(&q->write,memory_order_relaxed),r=atomic_load_explicit(&q->read,memory_order_acquire);if(w-r >= q->capacity){atomic_fetch_add(&q->dropped,1);return -2;} return (int)(w%q->capacity);}
void rt_publish(RTQueue*q){atomic_fetch_add_explicit(&q->write,1,memory_order_release);}
int rt_front(RTQueue*q){uint64_t r=atomic_load_explicit(&q->read,memory_order_relaxed),w=atomic_load_explicit(&q->write,memory_order_acquire);return r==w?-1:(int)(r%q->capacity);}
void rt_consume(RTQueue*q){atomic_fetch_add_explicit(&q->read,1,memory_order_release);}
void rt_close(RTQueue*q){atomic_store_explicit(&q->open,false,memory_order_release);}
void rt_drop(RTQueue*q){atomic_fetch_add(&q->dropped,1);}
uint64_t rt_dropped(RTQueue*q){return atomic_load(&q->dropped);}
