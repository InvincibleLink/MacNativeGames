#include "macro_engine.h"
#include <stdlib.h>
#include <string.h>
#include <limits.h>

const char *macro_program_validate(const MacroProgram *p) {
    if (!p || !p->events || !p->count || p->count > MACRO_MAX_EVENTS) return "invalid event count";
    if (!p->duration || p->duration > UINT64_MAX / 4 || p->gap > UINT64_MAX / 4) return "invalid duration";
    if (p->clock > MACRO_MICROSECONDS || p->policy > MACRO_INTERRUPT || (p->owned_axes & ~15)) return "invalid execution mode";
    uint64_t held = 0;
    for (size_t i = 0; i < p->count; i++) {
        const MacroEvent *e = &p->events[i];
        if (e->at >= p->duration || (i && e->at <= p->events[i-1].at)) return "events must be grouped in increasing time order";
        if (e->down & e->up || e->axes_mask & ~15 || e->condition > 64 || e->on_timeout > 1) return "invalid input event";
        if ((e->down | e->up) & ~p->owned_buttons || e->axes_mask & ~p->owned_axes) return "event outside owned channels";
        if (e->up & ~held || e->down & held) return "unpaired button edge";
        if (e->condition && (!e->timeout_ms || e->timeout_ms > 60000)) return "condition needs a timeout of 1..60000 ms";
        if (e->skip_if_false > p->count - i - 1) return "branch outside timeline";
        for (int j = 0; j < MACRO_AXES; j++) if (e->axes[j] < -32767 || e->axes[j] > 32767) return "stick outside range";
        held = (held | e->down) & ~e->up;
    }
    return NULL; /* held buttons are always released by completion/cancellation */
}
static void finish(MacroEngine *e, int status, const char *reason) {
    e->status = status; e->reason = reason; e->output = (MacroInput){0}; e->waiting = 0;
}
int macro_engine_start(MacroEngine *e, const MacroProgram *p) {
    const char *error = macro_program_validate(p);
    if (error) { e->reason = error; return 0; }
    MacroEvent *copy = malloc(p->count * sizeof *copy);
    if (!copy) { e->reason = "allocation failed"; return 0; }
    memcpy(copy, p->events, p->count * sizeof *copy);
    free(e->storage); memset(e, 0, sizeof *e);
    e->storage = copy; e->program = *p; e->program.events = copy;
    e->status = MACRO_RUNNING; e->reason = "running";
    return 1;
}
void macro_engine_stop(MacroEngine *e, const char *reason) { finish(e, MACRO_CANCELLED, reason ? reason : "stopped"); }
void macro_engine_dispose(MacroEngine *e) { free(e->storage); memset(e, 0, sizeof *e); }
static MacroInput merge(const MacroEngine *e, MacroInput live) {
    if (e->status != MACRO_RUNNING) return live;
    const MacroProgram *p = &e->program;
    if (p->policy != MACRO_MERGE) live.buttons &= ~p->owned_buttons;
    live.buttons |= e->output.buttons;
    for (int j = 0; j < MACRO_AXES; j++) if (p->owned_axes & (1u << j)) live.axes[j] = e->output.axes[j];
    return live;
}
MacroInput macro_engine_read(MacroEngine *e, uint64_t ns, uint64_t epoch, MacroInput live, uint64_t known, uint64_t truth) {
    if (e->status != MACRO_RUNNING) return live;
    uint64_t now = e->program.clock == MACRO_FRAMES ? epoch : ns / 1000;
    if (!e->started) {
        e->started = 1; e->origin = now; e->start_ns = ns; e->last_epoch = epoch;
        e->previous_live = live;
    } else {
        if (e->program.policy == MACRO_INTERRUPT) {
            int changed = live.buttons != e->previous_live.buttons;
            for (int j = 0; j < MACRO_AXES; j++) if (abs(live.axes[j] - e->previous_live.axes[j]) > 4096) changed = 1;
            if (changed) { finish(e, MACRO_CANCELLED, "manual takeover"); return live; }
        }
        if (epoch == e->last_epoch) return merge(e, live);
        if (epoch < e->last_epoch || now < e->origin || ns < e->start_ns) {
            finish(e, MACRO_FAILED, "clock moved backwards"); return live;
        }
        e->last_epoch = epoch;
    }
    e->previous_live = live;
    if (e->between) {
        if (now < e->next_cycle) return merge(e, live);
        e->origin = now; e->cursor = 0; e->between = 0;
    }
    uint64_t elapsed = now - e->origin;
    uint64_t changed_buttons = 0;
    uint64_t pressed_buttons = 0;
    uint8_t changed_axes = 0;
    while (e->cursor < e->program.count && e->program.events[e->cursor].at <= elapsed) {
        const MacroEvent *event = &e->program.events[e->cursor];
        if (event->condition) {
            uint64_t bit = UINT64_C(1) << (event->condition - 1);
            int available = !!(known & bit), matches = available && !!(truth & bit) == !!event->expected;
            if (available && !matches && event->skip_if_false) {
                e->cursor += 1 + event->skip_if_false;
                return merge(e, live);
            }
            if (!matches) {
                if (!e->waiting) { e->waiting = 1; e->wait_at = now; e->wait_ns = ns; }
                if (ns - e->wait_ns < (uint64_t)event->timeout_ms * 1000000) return merge(e, live);
                if (!event->on_timeout) { finish(e, MACRO_FAILED, available ? "condition timeout" : "condition unknown"); return live; }
                e->condition_fallbacks++;
            }
            if (e->waiting) { e->origin += now - e->wait_at; elapsed = now - e->origin; e->waiting = 0; }
        }
        /* Different channels can change in one sample (e.g. release jump while
           drawing the bow). Reversing the SAME channel without exposing its
           previous edge would erase a pulse, so that is still a missed sample. */
        uint64_t buttons = event->down | event->up;
        /* Separate press groups encode order (jump, THEN drop a bomb).
           Combining them because a read was late changes the action, even on
           different channels. Simultaneous presses belong to ONE event. */
        if (event->down && pressed_buttons) {
            finish(e, MACRO_FAILED, "ordered presses were not sampled separately"); return live;
        }
        if (elapsed >= e->program.duration || (changed_buttons & buttons) || (changed_axes & event->axes_mask)) {
            finish(e, MACRO_FAILED, "input interval was not sampled"); return live;
        }
        changed_buttons |= buttons; changed_axes |= event->axes_mask;
        pressed_buttons |= event->down;
        e->output.buttons = (e->output.buttons | event->down) & ~event->up;
        for (int j = 0; j < MACRO_AXES; j++) if (event->axes_mask & (1u << j)) e->output.axes[j] = event->axes[j];
        e->cursor++;
    }
    if (elapsed >= e->program.duration && e->cursor == e->program.count) {
        e->cycle++;
        if (e->program.repeat && e->cycle >= e->program.repeat) { finish(e, MACRO_COMPLETED, "completed"); return live; }
        e->output = (MacroInput){0}; e->between = 1;
        e->next_cycle = now + e->program.gap;
        /* The completion read exposes a release even with a zero loop gap. */
    }
    return merge(e, live);
}
