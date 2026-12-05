#include "macro_engine.h"
#include "macro_record.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    MacroEvent events[] = {{.at=0,.down=1,.axes_mask=1,.axes={20000}}, {.at=2,.up=1,.axes_mask=1}};
    MacroProgram program = {.events=events,.count=2,.duration=4,.gap=1,.repeat=2,.owned_buttons=1,.owned_axes=1,.policy=MACRO_TAKEOVER};
    MacroEngine e = {0}; MacroInput live = {.buttons=3,.axes={10000,0,0,0}};
    assert(macro_engine_start(&e,&program));
    events[0].down=4; /* the engine owns a frozen copy */
    MacroInput out=macro_engine_read(&e,1000000,10,live,0,0); assert(out.buttons==3&&out.axes[0]==20000);
    out=macro_engine_read(&e,2000000,10,live,0,0); assert(out.buttons==3&&e.cursor==1);
    out=macro_engine_read(&e,3000000,11,live,0,0); assert(out.buttons==3);
    out=macro_engine_read(&e,4000000,12,live,0,0); assert(out.buttons==2&&out.axes[0]==0);
    macro_engine_read(&e,5000000,14,live,0,0); assert(e.cycle==1&&e.between);
    out=macro_engine_read(&e,6000000,15,live,0,0); assert(out.buttons==3&&!e.between);
    macro_engine_read(&e,7000000,17,live,0,0);
    out=macro_engine_read(&e,8000000,19,live,0,0); assert(e.status==MACRO_COMPLETED&&out.buttons==live.buttons&&out.axes[0]==10000);
    events[0].down=1;
    assert(macro_engine_start(&e,&program));
    macro_engine_read(&e,0,0,live,0,0);
    macro_engine_stop(&e,"test stop"); out=macro_engine_read(&e,10,1,live,0,0); assert(out.buttons==3&&out.axes[0]==10000);
    assert(macro_engine_start(&e,&program));
    macro_engine_read(&e,0,0,live,0,0);
    /* A skipped interval that would collapse two unobserved events fails. */
    MacroEvent fast[]={{.at=1,.down=1},{.at=2,.up=1}};
    program.events=fast; program.owned_axes=0;
    assert(macro_engine_start(&e,&program)); macro_engine_read(&e,0,0,(MacroInput){0},0,0);
    macro_engine_read(&e,10,3,(MacroInput){0},0,0); assert(e.status==MACRO_FAILED);
    MacroEvent independent[]={{.at=0,.down=1},{.at=10,.down=2},{.at=12,.up=1},{.at=30,.up=2}};
    MacroProgram overlap={.events=independent,.count=4,.duration=50,.repeat=1,.owned_buttons=3,.clock=MACRO_MICROSECONDS};
    assert(macro_engine_start(&e,&overlap));out=macro_engine_read(&e,0,0,(MacroInput){0},0,0);assert(out.buttons==1);
    out=macro_engine_read(&e,15000,1,(MacroInput){0},0,0);assert(out.buttons==2&&e.status==MACRO_RUNNING&&e.cursor==3);
    assert(macro_engine_read(&e,19000,1,(MacroInput){0},0,0).buttons==2&&e.cursor==3);
    macro_engine_read(&e,35000,2,(MacroInput){0},0,0);macro_engine_read(&e,50000,3,(MacroInput){0},0,0);assert(e.status==MACRO_COMPLETED);
    MacroEvent ordered[]={{.at=10,.down=1},{.at=20,.down=2},{.at=40,.up=3}};
    overlap.events=ordered;overlap.count=3;
    assert(macro_engine_start(&e,&overlap));macro_engine_read(&e,0,0,(MacroInput){0},0,0);
    out=macro_engine_read(&e,25000,1,(MacroInput){0},0,0);assert(e.status==MACRO_FAILED&&!out.buttons);
    /* An intentional atomic group (TCR ZR+Y) must still work. */
    MacroEvent atomic[]={{.at=10,.down=3},{.at=40,.up=3}};overlap.events=atomic;overlap.count=2;
    assert(macro_engine_start(&e,&overlap));macro_engine_read(&e,0,0,(MacroInput){0},0,0);
    out=macro_engine_read(&e,25000,1,(MacroInput){0},0,0);assert(e.status==MACRO_RUNNING&&out.buttons==3);
    MacroEvent late[]={{.at=2,.down=1}};MacroProgram lateProgram=program;lateProgram.events=late;lateProgram.count=1;
    assert(macro_engine_start(&e,&lateProgram));macro_engine_read(&e,0,0,(MacroInput){0},0,0);
    out=macro_engine_read(&e,10,5,(MacroInput){0},0,0);assert(e.status==MACRO_FAILED&&!out.buttons); /* do not hide the final press in completion */
    program.policy=MACRO_INTERRUPT; assert(macro_engine_start(&e,&program));
    macro_engine_read(&e,0,0,(MacroInput){0},0,0);
    out=macro_engine_read(&e,10,1,live,0,0); assert(e.status==MACRO_CANCELLED&&out.buttons==3);
    MacroEvent condition[]={{.at=0,.down=1,.condition=1,.expected=1,.timeout_ms=100},{.at=2,.up=1}};
    program.events=condition; program.policy=MACRO_TAKEOVER;
    assert(macro_engine_start(&e,&program));
    out=macro_engine_read(&e,0,0,live,1,0); assert(e.waiting&&out.buttons==2);
    out=macro_engine_read(&e,50000000,5,live,1,1); assert(out.buttons==3&&!e.waiting);
    out=macro_engine_read(&e,60000000,7,live,1,1); assert(out.buttons==2);
    assert(macro_engine_start(&e,&program)); macro_engine_read(&e,0,0,live,0,0);
    macro_engine_read(&e,101000000,1,live,0,0); assert(e.status==MACRO_FAILED);
    condition[0].on_timeout=1;assert(macro_engine_start(&e,&program));macro_engine_read(&e,0,0,live,0,0);
    out=macro_engine_read(&e,101000000,1,live,0,0);assert(e.status==MACRO_RUNNING&&e.condition_fallbacks==1&&out.buttons==3);
    condition[0].on_timeout=0;
    MacroEvent branch[]={{.at=0,.condition=1,.expected=1,.timeout_ms=100,.skip_if_false=1},{.at=1,.down=1},{.at=2,.up=1}};
    MacroProgram branchProgram=program;branchProgram.events=branch;branchProgram.count=3;
    assert(macro_engine_start(&e,&branchProgram));out=macro_engine_read(&e,0,0,live,1,0);assert(e.cursor==2&&out.buttons==2);
    out=macro_engine_read(&e,10000000,2,live,1,0);assert(e.status==MACRO_RUNNING&&out.buttons==2);
    program.clock=MACRO_MICROSECONDS; program.duration=40000; condition[1].at=20000;
    assert(macro_engine_start(&e,&program));
    macro_engine_read(&e,0,0,live,1,1); out=macro_engine_read(&e,25000000,1,live,1,1); assert(out.buttons==2);
    MacroRecorder r={0}; assert(macro_record_init(&r,2,0));
    assert(macro_record_push(&r,1000000000,0,250000,live));
    live.buttons=0; assert(macro_record_push(&r,1400000000,1,250000,live));
    assert(macro_record_at(&r,1)->standard_us==100000);
    live.buttons=1; assert(!macro_record_push(&r,1500000000,2,1000000,live)&&r.overflow);
    assert(macro_record_init(&r,2,1));
    for(int i=0;i<4;i++){live.buttons=(uint64_t)i;assert(macro_record_push(&r,1000000000+(uint64_t)i*1000000,(uint64_t)i,1000000,live));}
    assert(r.count==2&&macro_record_at(&r,0)->input.buttons==2&&macro_record_at(&r,1)->input.buttons==3);
    assert(macro_record_init(&r,2,0));assert(macro_record_push(&r,1,0,250000,live));
    for(uint64_t i=1;i<=10000;i++)assert(macro_record_push(&r,1+i*1001,i,250000,live));
    assert(r.standard_us==2502); /* retain sub-microsecond fractions across samples */
    macro_record_dispose(&r); macro_engine_dispose(&e);
    puts("pass: macro snapshots, edges, loops, cancellation, conditions, clocks and recording");
}
