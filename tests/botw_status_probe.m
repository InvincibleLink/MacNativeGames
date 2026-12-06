#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
static uint8_t *memory;
static uint64_t now=1000000000;
static uint8_t *runtime_module_base(const char *name){(void)name;return memory;}
static uint64_t runtime_now_ns(void){return now;}
static int runtime_setting_word(const char *a,char *b,size_t n){(void)a;(void)b;(void)n;return 0;}
static void runtime_setting_save(const char *a,const char *b,const char *c){(void)a;(void)b;(void)c;}
static int fps_overlay_value(void){return 60;}
#include "botw_status.h"
int main(void){@autoreleasepool{
 [NSApplication sharedApplication];
 BotwStatus s={0};double p[3]={100,200,300};botw_status_sample(&s,p,1,1);assert(s.valid&&!s.speed_valid);
 p[0]+=3;p[1]+=1;p[2]+=4;botw_status_sample(&s,p,1.2,1);assert(fabs(s.horizontal-25)<.001&&fabs(s.vertical-5)<.001&&fabs(s.distance-5)<.001);
 p[0]+=1000;botw_status_sample(&s,p,1.4,1);assert(s.discontinuity&&!s.speed_valid&&s.peak==0);
 botw_status_sample(&s,p,3,1);assert(!s.speed_valid);botw_status_sample(&s,p,3.2,0);assert(!s.valid);
 memory=calloc(1,0x2e00000);uint8_t *root=calloc(1,0x100),*h1=calloc(1,0xd30),*body=calloc(1,0x600),*aroot=calloc(1,0x68),*actor=calloc(1,0x400);
 memcpy(memory+0x2d37af0,&root,8);memcpy(root+0xf0,&h1,8);memcpy(h1+0xd28,&body,8);memcpy(memory+0x2ca1140,&aroot,8);memcpy(aroot+0x60,&actor,8);
 float h[3]={-572,247,1698},m[12]={1,0,-.7071,-572,0,1,0,247,0,0,.7071,1698};memcpy(body+0x5e0,h,sizeof h);memcpy(actor+0x398,m,sizeof m);
 NSView *host=[[NSView alloc] initWithFrame:NSMakeRect(0,0,960,540)];botwStatusBox=[[MNGBotwStatus alloc] initWithFrame:NSMakeRect(0,0,288,170)];[host addSubview:botwStatusBox];[botwStatusBox refresh];assert(botwStatusBox.sample.valid);
 h[0]-=3;h[1]+=1;h[2]+=4;m[3]=h[0];m[7]=h[1];m[11]=h[2];memcpy(body+0x5e0,h,sizeof h);memcpy(actor+0x398,m,sizeof m);now+=200000000;[botwStatusBox refresh];assert(botwStatusBox.sample.speed_valid);
 assert(botw_status_visible());botw_status_set_opacity(60);assert(botw_status_opacity()==60);botw_status_set_visible(0);assert(botwStatusBox.hidden&&!botwStatusBox.sample.valid);botw_status_set_visible(1);
 now+=200000000;h[0]-=3;h[2]+=4;m[3]=h[0];m[11]=h[2];memcpy(body+0x5e0,h,sizeof h);memcpy(actor+0x398,m,sizeof m);[botwStatusBox refresh];botw_status_set_opacity(85);
 assert(botwStatusBox.sample.speed_valid);
 NSPoint middle=NSMakePoint(botwStatusBox.frame.origin.x+100,botwStatusBox.frame.origin.y+100);assert([botwStatusBox hitTest:middle]==nil);
 NSPoint title=NSMakePoint(botwStatusBox.frame.origin.x+100,botwStatusBox.frame.origin.y+161);assert([botwStatusBox hitTest:title]==botwStatusBox);
 [botwStatusBox displayIfNeeded];NSBitmapImageRep *rep=[botwStatusBox bitmapImageRepForCachingDisplayInRect:botwStatusBox.bounds];[botwStatusBox cacheDisplayInRect:botwStatusBox.bounds toBitmapImageRep:rep];assert([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@"/tmp/mng-player-status.png" atomically:YES]);
 memset(body+0x5e0,0,sizeof h);[botwStatusBox refresh];assert(!botwStatusBox.sample.valid);
 puts("pass: position adapter, estimated velocities, load gaps, teleport rejection, visibility and native status view");
 [botwStatusBox.timer invalidate];
}return 0;}
