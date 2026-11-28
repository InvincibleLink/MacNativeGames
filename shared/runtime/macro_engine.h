/* Declarative controller macros. No platform APIs, file IO, or internal locks.
   The owner serializes commands and reads, and supplies a game-input epoch. */
#pragma once
#include <stddef.h>
#include <stdint.h>

enum { MACRO_MAX_EVENTS = 65536, MACRO_AXES = 4 };
typedef struct { uint64_t buttons; int32_t axes[MACRO_AXES]; } MacroInput;
typedef struct {
    uint64_t at, down, up;
    int32_t axes[MACRO_AXES];
    uint8_t axes_mask;
    uint8_t condition;       /* 0 none; n tests bit (n-1) of known/truth */
    uint8_t expected;
    uint8_t on_timeout;      /* 0 stop, 1 continue */
    uint32_t timeout_ms;
    uint32_t skip_if_false;  /* conditional branch, skip this many following events */
} MacroEvent;
enum { MACRO_FRAMES, MACRO_MICROSECONDS };
enum { MACRO_MERGE, MACRO_TAKEOVER, MACRO_INTERRUPT };
enum { MACRO_IDLE, MACRO_RUNNING, MACRO_COMPLETED, MACRO_CANCELLED, MACRO_FAILED };
typedef struct {
    const MacroEvent *events;
    size_t count;
    uint64_t duration, gap, owned_buttons;
    uint32_t repeat;         /* 0 until stopped */
    uint8_t clock, policy, owned_axes;
} MacroProgram;
typedef struct {
    MacroProgram program;
    MacroEvent *storage;
    MacroInput output, previous_live;
    uint64_t origin, start_ns, last_epoch, wait_at, wait_ns, next_cycle;
    size_t cursor;
    uint32_t cycle;
    uint32_t condition_fallbacks;
    int status, started, waiting, between;
    const char *reason;
} MacroEngine;

const char *macro_program_validate(const MacroProgram *program);
int macro_engine_start(MacroEngine *engine, const MacroProgram *program);
void macro_engine_stop(MacroEngine *engine, const char *reason);
void macro_engine_dispose(MacroEngine *engine);
MacroInput macro_engine_read(MacroEngine *engine, uint64_t ns, uint64_t epoch,
                            MacroInput live, uint64_t known, uint64_t truth);
