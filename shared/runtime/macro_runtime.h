#pragma once
#include <stdint.h>
#if defined(__APPLE__) && !defined(MNG_MACRO_IMPLEMENTATION)
#define MNG_MACRO_OPTIONAL __attribute__((weak_import))
#else
#define MNG_MACRO_OPTIONAL
#endif
void runtime_macros_attach(void *host, void (*pointer_changed)(void)) MNG_MACRO_OPTIONAL;
void runtime_macros_suspend(const char *reason) MNG_MACRO_OPTIONAL;
int runtime_macros_pointer(void) MNG_MACRO_OPTIONAL;
int runtime_macros_gyro_suppressed(void) MNG_MACRO_OPTIONAL;
void runtime_macros_show(void) MNG_MACRO_OPTIONAL;
int runtime_macros_visible(void) MNG_MACRO_OPTIONAL;
void runtime_macros_set_visible(int visible) MNG_MACRO_OPTIONAL;
void runtime_macros_frame(uint64_t ns) MNG_MACRO_OPTIONAL;
double runtime_macros_speed(void) MNG_MACRO_OPTIONAL;
int runtime_macros_fps_limit(void) MNG_MACRO_OPTIONAL;
void runtime_macros_input(uint64_t *buttons,int32_t *lx,int32_t *ly,int32_t *rx,int32_t *ry) MNG_MACRO_OPTIONAL;
void runtime_macros_bow(int state) MNG_MACRO_OPTIONAL;
int runtime_macros_command(const char *line) MNG_MACRO_OPTIONAL;
int runtime_macros_controller(uint64_t buttons,int32_t lx,int32_t ly) MNG_MACRO_OPTIONAL;
void runtime_macros_context(unsigned context,int blocked) MNG_MACRO_OPTIONAL;
#undef MNG_MACRO_OPTIONAL
