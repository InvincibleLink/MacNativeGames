#pragma once
#include <math.h>
#include <string.h>
/* World-space units treated as metres, host elapsed seconds (including bullet time).
   Never infer grounded/gliding state from velocity alone. */
typedef struct {
    int valid, speed_valid, discontinuity;
    double xyz[3], origin[3], anchor[3], at, horizontal, vertical, total, peak, distance, height, bearing;
} BotwStatus;
static inline void botw_status_sample(BotwStatus *s, const double p[3], double t, int valid) {
    if(!valid || !isfinite(t)) { memset(s,0,sizeof *s); return; }
    for(int i=0;i<3;i++) if(!isfinite(p[i])) { memset(s,0,sizeof *s); return; }
    if(!s->valid) {
        memset(s,0,sizeof *s);s->valid=1;s->at=t;
        for(int i=0;i<3;i++)s->xyz[i]=s->origin[i]=s->anchor[i]=p[i];
        return;
    }
    double dt=t-s->at,dx=p[0]-s->anchor[0],dy=p[1]-s->anchor[1],dz=p[2]-s->anchor[2];
    if(dt==0)return;
    if(dt<0 || dt>.75 || (dt>.001 && sqrt(dx*dx+dy*dy+dz*dz)/dt>400)) {
        memset(s,0,sizeof *s);botw_status_sample(s,p,t,1);s->discontinuity=1;return;
    }
    memcpy(s->xyz,p,sizeof s->xyz);
    s->distance=hypot(p[0]-s->origin[0],p[2]-s->origin[2]);s->height=p[1]-s->origin[1];
    if(dt>=.18) {
        s->horizontal=hypot(dx,dz)/dt;s->vertical=dy/dt;s->total=hypot(s->horizontal,s->vertical);
        s->bearing=fmod(atan2(dx,-dz)*180/3.141592653589793+360,360);
        s->peak=fmax(s->peak,s->horizontal);s->speed_valid=1;s->discontinuity=0;
        memcpy(s->anchor,p,sizeof s->anchor);s->at=t;
    }
}
