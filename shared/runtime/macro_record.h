#pragma once
#include "macro_engine.h"
typedef struct { uint64_t ns, epoch, standard_us; MacroInput input; } MacroSample;
typedef struct {
    MacroSample *samples;
    size_t capacity, count, head;
    uint64_t last_ns, standard_us, fraction;
    int active, ring, overflow;
} MacroRecorder;
int macro_record_init(MacroRecorder *r, size_t capacity, int ring);
void macro_record_dispose(MacroRecorder *r);
int macro_record_push(MacroRecorder *r, uint64_t ns, uint64_t epoch, uint32_t speed_ppm, MacroInput input);
const MacroSample *macro_record_at(const MacroRecorder *r, size_t index);
