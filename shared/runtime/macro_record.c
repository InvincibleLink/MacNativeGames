#include "macro_record.h"
#include <stdlib.h>
#include <string.h>
int macro_record_init(MacroRecorder *r, size_t capacity, int ring) {
    if (!capacity || capacity > MACRO_MAX_EVENTS) return 0;
    MacroSample *samples = calloc(capacity, sizeof *samples);
    if (!samples) return 0;
    free(r->samples); memset(r, 0, sizeof *r);
    r->samples = samples; r->capacity = capacity; r->ring = ring; r->active = 1;
    return 1;
}
void macro_record_dispose(MacroRecorder *r) { free(r->samples); memset(r, 0, sizeof *r); }
const MacroSample *macro_record_at(const MacroRecorder *r, size_t index) {
    return index < r->count ? &r->samples[(r->head + index) % r->capacity] : NULL;
}
int macro_record_push(MacroRecorder *r, uint64_t ns, uint64_t epoch, uint32_t speed_ppm, MacroInput input) {
    if (!r->active || !r->capacity || speed_ppm < 100000 || speed_ppm > 1000000) return 0;
    if (r->last_ns && ns < r->last_ns) { r->active = 0; return 0; }
    if (r->count) {
        __uint128_t scaled=(__uint128_t)(ns-r->last_ns)*speed_ppm+r->fraction;
        r->standard_us+=(uint64_t)(scaled/1000000000);r->fraction=(uint64_t)(scaled%1000000000);
    }
    r->last_ns = ns;
    const MacroSample *last = r->count ? macro_record_at(r, r->count - 1) : NULL;
    if (last && last->input.buttons == input.buttons && !memcmp(last->input.axes, input.axes, sizeof input.axes)) return 1;
    if (r->count == r->capacity) {
        if (!r->ring) { r->overflow = 1; r->active = 0; return 0; }
        r->head = (r->head + 1) % r->capacity; r->count--;
    }
    r->samples[(r->head + r->count++) % r->capacity] = (MacroSample){ns, epoch, r->standard_us, input};
    return 1;
}
