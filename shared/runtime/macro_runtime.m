#define MNG_MACRO_IMPLEMENTATION 1
#import "macro_runtime.h"
#import "macro_session.h"
#include <pthread.h>
#include <stdatomic.h>
#include <string.h>
#include <stdio.h>
#include <math.h>
#include "runtime.h"
#include "game_version.h"
#include "users.h"
#include <CommonCrypto/CommonDigest.h>
extern int runtime_users_active(RuntimeUser *) __attribute__((weak_import));
#ifdef GAME_BOTW190
#include "bow_state.h"
#include <mach/mach.h>
#include <mach/mach_vm.h>
static int macro_bow_read(uint64_t address,void *out,size_t size){mach_vm_size_t got=0;return mach_vm_read_overwrite(mach_task_self(),address,size,(uintptr_t)out,&got)==KERN_SUCCESS&&got==size;}
#endif

static pthread_mutex_t macroLock=PTHREAD_MUTEX_INITIALIZER;
static MacroEngine engine;
static MacroRecorder recorder, recentRecorder, executionRecorder;
static BOOL traceTruncated;
static _Atomic uint64_t inputEpoch, lastFrameNS, frameInterval;
static _Atomic uint32_t speedPPM=1000000;
static _Atomic int playbackFps;
static _Atomic int attached, pointerActive, bowState=-1, suppressGyro, busy;
static _Atomic unsigned blockedContexts;
static _Atomic int holdMode;
static MNGMacroSession *session;
static uint64_t consumedTrigger, previousPad;
/* A replacement must expose a neutral macro contribution for one whole epoch. */
static int replacementRelease;
static uint64_t replacementEpoch;
static _Atomic uint64_t padMasks[6];
static _Atomic int pendingPad;
static BOOL trialSaved=YES;
static void clearRecent(void){recentRecorder.count=0;recentRecorder.head=0;recentRecorder.last_ns=0;recentRecorder.standard_us=0;recentRecorder.fraction=0;}

static NSDictionary *inputObject(MacroInput in) {
    return @{@"buttons":[MNGMacroStore namesForMask:in.buttons],@"axes":@[@(in.axes[0]),@(in.axes[1]),@(in.axes[2]),@(in.axes[3])]};
}
@implementation MNGMacroSession
- (instancetype)initWithDirectory:(NSString *)directory {
    if((self=[super init])){
        _store=[[MNGMacroStore alloc] initWithDirectory:directory];[_store load];_message=_store.lastError;
        _cacheEnabled=[_store.preferences[@"recentEnabled"] boolValue];
        if(_cacheEnabled)macro_record_init(&recentRecorder,MACRO_MAX_EVENTS,1);
        NSArray *actions=@[@"palette",@"run",@"stop",@"record",@"previous",@"next"];
        for(NSUInteger i=0;i<actions.count;i++)atomic_store(&padMasks[i],[MNGMacroStore buttonMask:_store.preferences[@"padBindings"][actions[i]]?:([actions[i] isEqual:@"run"]?_store.preferences[@"padTrigger"]:@[])?:@[]]);
        atomic_store(&suppressGyro,[_store.preferences[@"disableGyro"] boolValue]);
        atomic_store(&holdMode,[_store.preferences[@"holdToRun"] boolValue]);
    }return self;
}
- (BOOL)run:(NSDictionary *)item {
    if(atomic_load(&blockedContexts)){self.message=@"当前窗口、设置或文字输入正在接管操作，请先返回游戏。";return NO;}
    if(self.recording){self.message=@"请先结束录制";return NO;}
    [self stop:@"replaced"];
    self.enhanced=[item[@"variant"][@"enhanced"] boolValue];
    NSMutableDictionary *snapshot=[MNGMacroStore copyJSON:item];
    if(!self.enhanced)for(NSMutableDictionary *e in snapshot[@"variant"][@"timeline"][@"events"])[e removeObjectForKey:@"condition"];
#ifndef GAME_BOTW190
    if(self.enhanced)for(NSDictionary *e in snapshot[@"variant"][@"timeline"][@"events"])if(e[@"condition"]){self.message=@"此版本没有已验证的拉弓识别，请选择普通模式。";return NO;}
#endif
    NSString *error=nil;MNGMacroCompiled *compiled=[self.store compile:snapshot error:&error];
    if(!compiled){self.message=error;return NO;}
    uint64_t interval=atomic_load(&frameInterval);double fps=interval?1e9/interval:0;
    double reference=[snapshot[@"variant"][@"timeline"][@"referenceFps"] doubleValue];
    MacroProgram program=compiled.program;
    pthread_mutex_lock(&macroLock);clearRecent();BOOL ok=macro_engine_start(&engine,&program);
    if(ok){atomic_store(&playbackFps,[snapshot[@"variant"][@"execution"][@"fpsLimit"] intValue]);traceTruncated=!macro_record_init(&executionRecorder,8192,1);if(traceTruncated){executionRecorder.count=0;executionRecorder.active=0;}}pthread_mutex_unlock(&macroLock);
    if(!ok){self.message=@"无法启动宏";return NO;}
    NSData *content=[NSJSONSerialization dataWithJSONObject:snapshot options:NSJSONWritingSortedKeys error:nil];unsigned char digest[CC_SHA256_DIGEST_LENGTH];char hex[65];
    CC_SHA256(content.bytes,(CC_LONG)content.length,digest);for(int i=0;i<32;i++)snprintf(hex+2*i,3,"%02x",(unsigned)digest[i]);
    snapshot[@"runId"]=NSUUID.UUID.UUIDString;snapshot[@"contentSHA256"]=@(hex);
    self.runningItem=[MNGMacroStore copyJSON:snapshot];trialSaved=NO;
    atomic_store(&busy,1);
    self.message=[snapshot[@"variant"][@"timeline"][@"unit"] isEqual:@"input_frame"]&&reference&&fps&&fabs(fps-reference)>reference*0.15?[NSString stringWithFormat:@"已执行 · 参考 %.0f FPS，当前约 %.0f FPS，允许试错",reference,fps]:@"正在执行";
    return YES;
}
- (void)stop:(NSString *)reason {
    pthread_mutex_lock(&macroLock);if(engine.status==MACRO_RUNNING){if(engine.started)replacementRelease=1;macro_engine_stop(&engine,"stopped");}recorder.active=0;executionRecorder.active=0;pthread_mutex_unlock(&macroLock);
    self.message=reason;atomic_store(&speedPPM,1000000);atomic_store(&playbackFps,0);[self poll];
    atomic_store(&busy,self.recording);
}
- (BOOL)beginRecording:(double)speed {
    if(atomic_load(&blockedContexts)){self.message=@"请先关闭设置或文字输入并返回游戏，再录制。";return NO;}
    if(self.recording||speed<0.1||speed>1)return NO;[self stop:@"录制中"];
    pthread_mutex_lock(&macroLock);clearRecent();BOOL ok=macro_record_init(&recorder,MACRO_MAX_EVENTS,0);pthread_mutex_unlock(&macroLock);
    if(ok){self.recording=YES;atomic_store(&busy,1);atomic_store(&speedPPM,(uint32_t)llround(speed*1000000));self.message=speed<1?@"慢录实验中；保存后请常速试跑":@"录制中";}return ok;
}
- (NSMutableDictionary *)itemFromSamples:(NSArray *)samples name:(NSString *)name {
    if(!samples.count){self.message=@"没有采集到输入，请先让游戏运行并操作。";return nil;}
    uint64_t start=[samples[0][@"standardUs"] unsignedLongLongValue];
    NSMutableArray *events=[NSMutableArray array];uint64_t held=0;int32_t axes[4]={0};uint64_t owned=0;uint64_t lastAt=0;
    for(NSDictionary *sample in samples){
        uint64_t at=[sample[@"standardUs"] unsignedLongLongValue]-start;
        uint64_t buttons=[MNGMacroStore buttonMask:sample[@"input"][@"buttons"]];
        NSMutableDictionary *event=[NSMutableDictionary dictionaryWithDictionary:@{@"id":NSUUID.UUID.UUIDString,@"at":@(at)}];
        if(buttons&~held)event[@"down"]=[MNGMacroStore namesForMask:buttons&~held];
        if(held&~buttons)event[@"up"]=[MNGMacroStore namesForMask:held&~buttons];
        NSMutableDictionary *changes=[NSMutableDictionary dictionary];NSArray *values=sample[@"input"][@"axes"];
        for(int j=0;j<4;j++){int32_t value=[values[j] intValue];if(!events.count||value!=axes[j])changes[@(j).stringValue]=@(value);axes[j]=value;}
        if(changes.count)event[@"axes"]=changes;
        if(events.count&&at<=lastAt){at=lastAt+1;event[@"at"]=@(at);}
        [events addObject:event];owned|=held|buttons;held=buttons;lastAt=at;
    }
    NSMutableDictionary *release=[@{@"id":NSUUID.UUID.UUIDString,@"at":@(lastAt+33334),@"up":[MNGMacroStore namesForMask:held],@"axes":@{@"0":@0,@"1":@0,@"2":@0,@"3":@0}} mutableCopy];
    [events addObject:release];
    NSString *identity=NSUUID.UUID.UUIDString;
    return [MNGMacroStore copyJSON:@{@"schemaVersion":@1,@"macroId":identity,@"name":name,@"gameId":@"botw",@"variant":@{
        @"id":NSUUID.UUID.UUIDString,@"revisionId":NSUUID.UUID.UUIDString,@"name":name,@"source":@"recording",
        @"reference":@{@"gameVersions":@[@TOTK_GAME_VERSION],@"scene":@"真人录制",@"tips":@[@"保存了原始记录；慢录归一化结果需常速试跑。"]},
        @"timeline":@{@"unit":@"microsecond",@"referenceFps":@(atomic_load(&frameInterval)?MAX(1,MIN(240,(int)llround(1e9/atomic_load(&frameInterval)))):30),@"duration":@(lastAt+66668),@"events":events},
        @"input":@{@"policy":@"takeover",@"ownedButtons":[MNGMacroStore namesForMask:owned],@"ownedAxes":@[@0,@1,@2,@3]},
        @"repeat":@{@"mode":@"count",@"count":@1,@"gap":@0}}}];
}
- (NSArray *)samples:(MacroRecorder *)source seconds:(double)seconds {
    NSMutableArray *result=[NSMutableArray array];MacroSample *copy=NULL;size_t count;
    pthread_mutex_lock(&macroLock);count=source->count;uint64_t endNS=source->last_ns,endUS=source->standard_us;
    if(count){copy=malloc((count+1)*sizeof *copy);if(copy){for(size_t i=0;i<count;i++)copy[i]=*macro_record_at(source,i);
        if(endUS>copy[count-1].standard_us){copy[count]=copy[count-1];copy[count].ns=endNS;copy[count].standard_us=endUS;count++;}}}
    pthread_mutex_unlock(&macroLock);
    if(!copy)return result;
    uint64_t end=copy[count-1].ns;size_t first=0;
    if(seconds>0){uint64_t span=(uint64_t)(seconds*1e9),cut=end>span?end-span:0;while(first+1<count&&copy[first+1].ns<=cut)first++;
        if(copy[first].ns<cut){copy[first].standard_us+=(cut-copy[first].ns)/1000;copy[first].ns=cut;}}
    for(size_t i=first;i<count;i++)[result addObject:@{@"ns":@(copy[i].ns),@"epoch":@(copy[i].epoch),@"standardUs":@(copy[i].standard_us),@"input":inputObject(copy[i].input)}];
    free(copy);return result;
}
- (NSMutableDictionary *)finishRecording {
    pthread_mutex_lock(&macroLock);recorder.active=0;BOOL overflow=recorder.overflow;pthread_mutex_unlock(&macroLock);
    atomic_store(&speedPPM,1000000);atomic_store(&busy,0);self.recording=NO;
    NSArray *samples=[self samples:&recorder seconds:0];
    NSMutableDictionary *item=[self itemFromSamples:samples name:@"我的录制"];
    if(item){
        NSString *path=[self.store.directory stringByAppendingPathComponent:[NSString stringWithFormat:@"recordings/%@.json",item[@"macroId"]]];
        [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        NSData *raw=[NSJSONSerialization dataWithJSONObject:@{@"schemaVersion":@1,@"gameVersion":@TOTK_GAME_VERSION,@"sourceCommit":@(getenv("TOTK_SOURCE_COMMIT")?:"unknown"),@"incomplete":@(overflow),@"samples":samples} options:0 error:nil];
        NSError *error=nil;if(![raw writeToFile:path options:NSDataWritingAtomic error:&error])self.message=error.localizedDescription;
        else self.message=overflow?@"录制已达容量，保留了不完整草稿":@"录制完成，原始记录已保存";
    }return item;
}
- (NSMutableDictionary *)recent:(double)seconds {return [self itemFromSamples:[self samples:&recentRecorder seconds:seconds] name:@"最近成功片段"];}
- (void)setCacheEnabled:(BOOL)value {
    _cacheEnabled=value;pthread_mutex_lock(&macroLock);
    if(value&&!recentRecorder.samples)macro_record_init(&recentRecorder,MACRO_MAX_EVENTS,1);
    recentRecorder.active=value;pthread_mutex_unlock(&macroLock);
    self.store.preferences[@"recentEnabled"]=@(value);[self.store save];
}
- (NSDictionary *)statistics {
    pthread_mutex_lock(&macroLock);
    NSDictionary *state=@{@"status":@(engine.status),@"step":@(engine.cursor),@"steps":@(engine.program.count),@"cycle":@(engine.cycle),
        @"reason":@(engine.reason?:"idle"),@"conditionWaiting":@(engine.waiting),@"conditionFallbacks":@(engine.condition_fallbacks),@"recordActive":@(recorder.active),@"samples":@(recorder.count),@"speed":@(runtime_macros_speed()),@"fpsLimit":@(runtime_macros_fps_limit()),@"inputEpoch":@(atomic_load(&inputEpoch)),@"blockedContexts":@(atomic_load(&blockedContexts)),@"traceTruncated":@(traceTruncated),@"output":inputObject(engine.output),@"observedFps":@(atomic_load(&frameInterval)?1e9/atomic_load(&frameInterval):0)};
    pthread_mutex_unlock(&macroLock);return state;
}
- (void)poll {
#ifdef GAME_BOTW190
    if(self.enhanced)runtime_macros_bow(bow_state_botw190((uintptr_t)runtime_module_base("main"),macro_bow_read));
#endif
    NSDictionary *stats=[self statistics];
    if(!trialSaved&&[stats[@"status"] intValue]!=MACRO_RUNNING){
        trialSaved=YES;
        NSMutableDictionary *trial=[stats mutableCopy];trial[@"configuration"]=self.runningItem?:@{};trial[@"gameVersion"]=@TOTK_GAME_VERSION;
        trial[@"outputTrace"]=[self samples:&executionRecorder seconds:0];trial[@"traceSource"]=@"merged input actually returned to the game, changes plus final sampling tail";
        trial[@"sourceCommit"]=@(getenv("TOTK_SOURCE_COMMIT")?:"unknown");trial[@"date"]=NSDate.date.description;trial[@"result"]=@"unjudged";
        NSString *path=[self.store.directory stringByAppendingPathComponent:[NSString stringWithFormat:@"trials/%@.json",NSUUID.UUID.UUIDString]];
        [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        NSError *error=nil;BOOL saved=[[NSJSONSerialization dataWithJSONObject:trial options:NSJSONWritingPrettyPrinted error:nil] writeToFile:path options:NSDataWritingAtomic error:&error];
        NSString *reason=@{@"stopped":@"手动停止",@"manual takeover":@"真人输入接管",@"input interval was not sampled":@"按下与松开未被分别采样",@"ordered presses were not sampled separately":@"顺序按键漏采样，已停止以免合并动作",@"condition timeout":@"等待条件超时",@"condition unknown":@"状态不可读",@"focus lost":@"窗口失焦",@"input captured":@"设置或文字输入接管"}[stats[@"reason"]]?:stats[@"reason"];
        self.message=saved?([stats[@"status"] intValue]==MACRO_COMPLETED?@"执行完成（技巧结果可手动标记）":[NSString stringWithFormat:@"已停止：%@",reason]):[@"试跑已结束，记录未保存：" stringByAppendingString:error.localizedDescription?:@"写入失败"];
    }
}
@end

void runtime_macros_attach(void *host,void(*pointer_changed)(void)) {
    if(session)return;
    const char *enabled=getenv("TOTK_MACROS");if(enabled&&!strcmp(enabled,"0"))return;
    const char *controls=getenv("TOTK_CONTROLS");
    NSString *directory=controls&&*controls?[@(controls).stringByDeletingLastPathComponent stringByAppendingPathComponent:@"macros"]:nil;
    if(!directory)return;
    RuntimeUser user;
    if(runtime_users_active&&runtime_users_active(&user)==0)directory=[directory stringByAppendingPathComponent:[NSString stringWithFormat:@"%016llx%016llx",(unsigned long long)user.hi,(unsigned long long)user.lo]];
    session=[[MNGMacroSession alloc] initWithDirectory:directory];atomic_store(&attached,1);
    mng_macros_create_ui(session,host,pointer_changed);
}
void runtime_macros_suspend(const char *reason) {
    pthread_mutex_lock(&macroLock);if(engine.status==MACRO_RUNNING)macro_engine_stop(&engine,reason?:"suspended");recorder.active=0;executionRecorder.active=0;clearRecent();pthread_mutex_unlock(&macroLock);
    atomic_store(&speedPPM,1000000);atomic_store(&playbackFps,0);atomic_store(&pointerActive,0);atomic_store(&busy,0);
    if(NSThread.isMainThread)mng_macros_ui_command(@"suspend");else dispatch_async(dispatch_get_main_queue(),^{mng_macros_ui_command(@"suspend");});
}
int runtime_macros_pointer(void){return atomic_load(&pointerActive);}
int runtime_macros_gyro_suppressed(void){return atomic_load(&suppressGyro)&&atomic_load(&busy);}
void mng_macros_set_pointer(int active){if(active&&!atomic_load(&pointerActive)){pthread_mutex_lock(&macroLock);clearRecent();pthread_mutex_unlock(&macroLock);}atomic_store(&pointerActive,active);}
void runtime_macros_show(void){dispatch_async(dispatch_get_main_queue(),^{mng_macros_open_editor();});}
double runtime_macros_speed(void){return atomic_load(&speedPPM)/1000000.0;}
int runtime_macros_fps_limit(void){return atomic_load(&playbackFps);}
void runtime_macros_frame(uint64_t ns){
    if(!atomic_load(&attached))return;
    atomic_fetch_add(&inputEpoch,1);uint64_t last=atomic_exchange(&lastFrameNS,ns);
    if(last&&ns>last&&ns-last<1000000000){uint64_t previous=atomic_load(&frameInterval);atomic_store(&frameInterval,previous?(previous*7+(ns-last))/8:ns-last);}
}
void runtime_macros_bow(int state){atomic_store(&bowState,state);}
void runtime_macros_input(uint64_t *buttons,int32_t *lx,int32_t *ly,int32_t *rx,int32_t *ry){
    if(!atomic_load(&attached))return;
    uint64_t ns=runtime_now_ns(),epoch=atomic_load(&inputEpoch);
    MacroInput live={.buttons=*buttons,.axes={*lx,*ly,*rx,*ry}};
    pthread_mutex_lock(&macroLock);
    int requested=-1;unsigned most=0;uint64_t trigger=0;
    for(int i=0;i<6;i++){uint64_t mask=atomic_load(&padMasks[i]);unsigned bits=(unsigned)__builtin_popcountll(mask);if(mask&&(live.buttons&mask)==mask&&(previousPad&mask)!=mask&&bits>most){requested=i;most=bits;trigger=mask;}}
    if(atomic_load(&blockedContexts)&&requested!=2)requested=-1;
    if(requested>=0){atomic_store(&pendingPad,requested+1);consumedTrigger=trigger;if(requested==2){macro_engine_stop(&engine,"controller stop");recorder.active=0;atomic_store(&speedPPM,1000000);}}
    uint64_t runMask=atomic_load(&padMasks[1]);
    if(atomic_load(&holdMode)&&runMask&&(previousPad&runMask)==runMask&&(live.buttons&runMask)!=runMask){macro_engine_stop(&engine,"controller hold released");atomic_store(&pendingPad,3);}
    previousPad=live.buttons;if(!(live.buttons&consumedTrigger))consumedTrigger=0;live.buttons&=~consumedTrigger;
    if(recorder.active)macro_record_push(&recorder,ns,epoch,atomic_load(&speedPPM),live);
    else if(recentRecorder.active&&engine.status!=MACRO_RUNNING&&!atomic_load(&pointerActive))macro_record_push(&recentRecorder,ns,epoch,1000000,live);
    int bow=atomic_load(&bowState);uint64_t known=bow>=0?1:0,truth=bow==1?1:0;
    MacroInput result=live;
    if(engine.status!=MACRO_RUNNING)replacementRelease=0;
    else if(replacementRelease==1){replacementRelease=2;replacementEpoch=epoch;}
    else if(replacementRelease!=2||epoch!=replacementEpoch){replacementRelease=0;result=macro_engine_read(&engine,ns,epoch,live,known,truth);}
    if(executionRecorder.active){size_t previous=executionRecorder.head;macro_record_push(&executionRecorder,ns,epoch,1000000,result);if(previous!=executionRecorder.head)traceTruncated=YES;if(engine.status!=MACRO_RUNNING)executionRecorder.active=0;}
    atomic_store(&busy,engine.status==MACRO_RUNNING||recorder.active);
    if(engine.status!=MACRO_RUNNING)atomic_store(&playbackFps,0);
    if(getenv("TOTK_MACRO_TRACE")&&(engine.status==MACRO_RUNNING||recorder.active)){
        static uint64_t last=UINT64_MAX;if(last!=epoch){last=epoch;fprintf(stderr,"[macro-input] ns=%llu epoch=%llu step=%zu buttons=%llx axes=%d,%d,%d,%d\n",(unsigned long long)ns,(unsigned long long)epoch,engine.cursor,(unsigned long long)result.buttons,result.axes[0],result.axes[1],result.axes[2],result.axes[3]);}
    }
    pthread_mutex_unlock(&macroLock);
    *buttons=result.buttons;*lx=result.axes[0];*ly=result.axes[1];*rx=result.axes[2];*ry=result.axes[3];
}
int runtime_macros_command(const char *line){
    if(strncmp(line,"macro ",6))return 0;
    NSString *command=[@(line+6) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    dispatch_async(dispatch_get_main_queue(),^{
        if([command isEqual:@"status"])fprintf(stderr,"[macros] %s\n",[[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:session.statistics?:@{} options:0 error:nil] encoding:NSUTF8StringEncoding] UTF8String]);
        else if([command isEqual:@"stop"])[session stop:@"diagnostic stop"];
        else if(!mng_macros_ui_command(command))fprintf(stderr,"[macros] unknown command: %s\n",command.UTF8String);
    });return 1;
}
int mng_macros_take_pad_request(void){return atomic_exchange(&pendingPad,0);}
void mng_macros_update_trigger(uint64_t mask){atomic_store(&padMasks[1],mask);}
void mng_macros_update_pad(int action,uint64_t mask){if(action>=0&&action<6)atomic_store(&padMasks[action],mask);}
void mng_macros_suppress_gyro(int value){atomic_store(&suppressGyro,value);}
void mng_macros_hold_mode(int value){atomic_store(&holdMode,value);}
int mng_macros_blocked(void){return atomic_load(&blockedContexts)!=0;}
void runtime_macros_context(unsigned context,int blocked){if(blocked){atomic_fetch_or(&blockedContexts,context);runtime_macros_suspend("input captured");}else atomic_fetch_and(&blockedContexts,~context);}
