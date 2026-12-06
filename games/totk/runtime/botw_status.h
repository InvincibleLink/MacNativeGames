/* Included by frontend.m on macOS BotW only. Read-only, independent of survey
   diagnostics; no physics writes, diagnostic ownership or save mutations. */
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include "botw_status_model.h"
static int botw_status_visible(void);
static void botw_status_set_visible(int on);
static int botw_status_opacity(void);
static void botw_status_set_opacity(int value);
#ifdef GAME_BOTW160
static int bs_read(uintptr_t a,void *out,size_t size) {
    if(!a||a>UINTPTR_MAX-size)return 0;
    mach_vm_size_t got=0;return mach_vm_read_overwrite(mach_task_self(),a,size,(uintptr_t)out,&got)==KERN_SUCCESS&&got==size;
}
static uintptr_t bs_ptr(uintptr_t a){uintptr_t p=0;return bs_read(a,&p,sizeof p)?p:0;}
#endif
static int bs_position(double p[3],double *heading) {
#ifdef GAME_BOTW160
    uintptr_t main=(uintptr_t)runtime_module_base("main");if(!main)return 0;
    uintptr_t root=bs_ptr(main+0x2d37af0),a=root?bs_ptr(root+0xf0):0;
    uintptr_t body=a?bs_ptr(a+0xd28):0;
    uintptr_t actor=bs_ptr(main+0x2ca1140);actor=actor?bs_ptr(actor+0x60):0;
    float h[3],m[12];
    if(!body||!actor||!bs_read(body+0x5e0,h,sizeof h)||!bs_read(actor+0x398,m,sizeof m))return 0;
    for(int i=0;i<12;i++)if(!isfinite(m[i]))return 0;
    for(int i=0;i<3;i++)if(!isfinite(h[i])||fabs(h[i]-m[4*i+3])>8.0)return 0;
    if(fabs(h[0])>6000||fabs(h[2])>6000||h[1]<-1000||h[1]>3000||
       (fabs(h[0])+fabs(h[1])+fabs(h[2])<.01))return 0;
    /* Recheck roots: a load/actor replacement invalidates this whole sample. */
    if(bs_ptr(main+0x2d37af0)!=root||bs_ptr(bs_ptr(main+0x2ca1140)+0x60)!=actor)return 0;
    for(int i=0;i<3;i++)p[i]=h[i];
    *heading=fmod(atan2(m[2],-m[10])*180/M_PI+360,360);return 1;
#else
    (void)p;(void)heading;return 0;
#endif
}
@interface MNGBotwStatus : NSView
@property(strong) NSTextField *text;
@property(strong) NSTimer *timer;
@property BotwStatus sample;
@property double heading;
@property NSPoint grab;
@property double px,py;
@property BOOL shown;
@property int opacity;
-(void)refresh;
-(void)position;
@end
static MNGBotwStatus *botwStatusBox;
@implementation MNGBotwStatus
-(instancetype)initWithFrame:(NSRect)frame {
    if((self=[super initWithFrame:frame])) {
        self.wantsLayer=YES;self.layer.cornerRadius=12;self.layer.backgroundColor=[NSColor colorWithCalibratedWhite:.025 alpha:.8].CGColor;
        self.shown=YES;self.opacity=85;self.px=1;self.py=.55;
        char word[64];if(runtime_setting_word("status-visible.txt",word,sizeof word))self.shown=strcmp(word,"off")!=0;
        int v;if(runtime_setting_word("status-opacity.txt",word,sizeof word)&&sscanf(word,"%d",&v)==1&&v>=40&&v<=100)self.opacity=v;
        double x,y;if(runtime_setting_word("status-position.txt",word,sizeof word)&&sscanf(word,"%lf,%lf",&x,&y)==2&&isfinite(x)&&isfinite(y)){self.px=fmax(0,fmin(1,x));self.py=fmax(0,fmin(1,y));}
        self.text=[NSTextField labelWithString:@""];self.text.frame=NSMakeRect(12,35,264,130);self.text.font=[NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightMedium];self.text.textColor=NSColor.whiteColor;self.text.maximumNumberOfLines=0;[self addSubview:self.text];
        NSButton *reset=[NSButton buttonWithTitle:@"重置统计" target:self action:@selector(reset:)];reset.frame=NSMakeRect(180,5,96,25);[self addSubview:reset];
        __weak MNGBotwStatus *weak=self;self.timer=[NSTimer timerWithTimeInterval:.1 repeats:YES block:^(NSTimer *timer){(void)timer;[weak refresh];}];[[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
        [self refresh];
    }return self;
}
-(void)dealloc{[self.timer invalidate];}
-(void)reset:(id)sender{(void)sender;self.sample=(BotwStatus){0};[self refresh];}
-(void)position {
    if(!self.superview)return;
    NSSize b=self.superview.bounds.size;self.frameOrigin=NSMakePoint(fmax(0,b.width-self.frame.size.width)*self.px,fmax(0,b.height-self.frame.size.height)*self.py);
}
-(void)refresh {
    self.hidden=!self.shown;self.alphaValue=self.opacity/100.0;[self position];
    if(!self.shown){self.sample=(BotwStatus){0};return;}
    double p[3],angle=0;int valid=bs_position(p,&angle);BotwStatus s=self.sample;
    botw_status_sample(&s,p,runtime_now_ns()/1e9,valid);self.sample=s;self.heading=angle;
    if(!s.valid) {
#ifdef GAME_BOTW160
        self.text.stringValue=@"状态监测 · 拖动标题移动\n\n等待角色数据…\n读取期间不显示过期坐标与速度";
#else
        self.text.stringValue=@"状态监测\n\n此游戏版本尚未适配状态读取";
#endif
        return;
    }
    NSString *speed=s.speed_valid?[NSString stringWithFormat:@"水平 %6.1f m/s  升降 %+6.1f\n合速 %6.1f m/s  峰值 %6.1f",s.horizontal,s.vertical,s.total,s.peak]:@"速度采样中…\n峰值 —";
    NSString *motion=s.speed_valid&&s.horizontal>.1?[NSString stringWithFormat:@"移向 %5.1f°",s.bearing]:@"移向 —";
    const char *dirs[]={"北","东北","东","东南","南","西南","西","西北"};
    self.text.stringValue=[NSString stringWithFormat:@"状态监测 · 拖动标题移动\nX %9.2f  Z %9.2f\nY %9.2f（世界高度）\n%@\n朝向 %5.1f° %@ · %@\n位移 %6.1f m  高差 %+6.1f\n实际时间估速 · FPS %d%@",s.xyz[0],s.xyz[2],s.xyz[1],speed,angle,@(dirs[((int)floor((angle+22.5)/45))%8]),motion,s.distance,s.height,fps_overlay_value(),s.discontinuity?@" · 已重采样":@""];
}
-(NSView *)hitTest:(NSPoint)p {
    NSPoint q=[self convertPoint:p fromView:self.superview];if(self.hidden||!NSPointInRect(q,self.bounds))return nil;
    if(q.y<32)return [super hitTest:p];if(q.y>self.bounds.size.height-28)return self;return nil;
}
-(void)mouseDown:(NSEvent *)e{self.grab=[self convertPoint:e.locationInWindow fromView:nil];}
-(void)mouseDragged:(NSEvent *)e {
    NSPoint p=[self.superview convertPoint:e.locationInWindow fromView:nil];NSSize b=self.superview.bounds.size;
    self.px=fmax(0,fmin(1,(p.x-self.grab.x)/fmax(1,b.width-self.frame.size.width)));
    self.py=fmax(0,fmin(1,(p.y-self.grab.y)/fmax(1,b.height-self.frame.size.height)));[self position];
}
-(void)mouseUp:(NSEvent *)e{(void)e;char word[64];snprintf(word,sizeof word,"%.5f,%.5f",self.px,self.py);runtime_setting_save("status-position.txt",word,"status position");}
@end
static int botw_status_visible(void){return botwStatusBox.shown;}
static void botw_status_set_visible(int on){botwStatusBox.shown=!!on;runtime_setting_save("status-visible.txt",on?"on":"off","status window");[botwStatusBox refresh];}
static int botw_status_opacity(void){return botwStatusBox.opacity;}
static void botw_status_set_opacity(int value){botwStatusBox.opacity=value;char word[16];snprintf(word,sizeof word,"%d",value);runtime_setting_save("status-opacity.txt",word,"status opacity");[botwStatusBox refresh];}

/* Native AppKit capture: wshot intentionally includes only the game picture. */
void runtime_front_status_shot(const char *path) {
 NSString *p=[NSString stringWithUTF8String:path?:""];
 dispatch_async(dispatch_get_main_queue(),^{
  if(!botwStatusBox||!p.length)return;[botwStatusBox refresh];
  NSBitmapImageRep *rep=[botwStatusBox bitmapImageRepForCachingDisplayInRect:botwStatusBox.bounds];[botwStatusBox cacheDisplayInRect:botwStatusBox.bounds toBitmapImageRep:rep];
  BOOL ok=[[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:p atomically:YES];
  fprintf(stderr,"[player-status] %s %s: %s\n",p.UTF8String,ok?"written":"FAILED",[botwStatusBox.text.stringValue stringByReplacingOccurrencesOfString:@"\n" withString:@" | "].UTF8String);
 });
}
