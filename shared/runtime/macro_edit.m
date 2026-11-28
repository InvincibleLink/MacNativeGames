#import "macro_edit.h"
#include <math.h>

static MacroInput applyEvent(MacroInput input,NSDictionary *event){
    input.buttons=(input.buttons|[MNGMacroStore buttonMask:event[@"down"]?:@[]])&~[MNGMacroStore buttonMask:event[@"up"]?:@[]];
    for(NSString *axis in event[@"axes"])input.axes[axis.integerValue]=[event[@"axes"][axis] intValue];return input;
}
static NSMutableDictionary *microseconds(NSDictionary *source){
    NSMutableDictionary *copy=[MNGMacroStore copyJSON:source],*timeline=copy[@"variant"][@"timeline"];
    if([timeline[@"unit"] isEqual:@"input_frame"]){
        double scale=1e6/[timeline[@"referenceFps"] doubleValue];
        for(NSMutableDictionary *event in timeline[@"events"])event[@"at"]=@(llround([event[@"at"] doubleValue]*scale));
        timeline[@"duration"]=@(llround([timeline[@"duration"] doubleValue]*scale));
        copy[@"variant"][@"repeat"][@"gap"]=@(llround([copy[@"variant"][@"repeat"][@"gap"] doubleValue]*scale));timeline[@"unit"]=@"microsecond";
    }return copy;
}
static void appendState(NSMutableArray *states,uint64_t at,MacroInput input,id condition){
    NSMutableDictionary *state=[@{@"at":@(at),@"input":[NSValue valueWithBytes:&input objCType:@encode(MacroInput)]} mutableCopy];
    if(condition)state[@"condition"]=condition;
    if(states.count&&[states.lastObject[@"at"] unsignedLongLongValue]==at)states[states.count-1]=state;else[states addObject:state];
}
@implementation MNGMacroStore (Editing)
+ (NSMutableDictionary *)cleanSticksInItem:(NSDictionary *)item deadZonePercent:(double)deadZone stepPercent:(double)step error:(NSString **)error {
    if(!isfinite(deadZone)||!isfinite(step)||deadZone<0||deadZone>=100||step<0||step>100){if(error)*error=@"死区应为 0–99%，量化步长为 0–100%（0 为关闭）。";return nil;}
    MNGMacroStore *validator=[[self alloc] initWithDirectory:@""];if(![validator compile:item error:error])return nil;
    NSMutableDictionary *copy=[self copyJSON:item];NSMutableArray *output=[NSMutableArray array];int32_t previous[4]={0};unsigned seen=0;BOOL branches=NO;
    for(NSDictionary *e in copy[@"variant"][@"timeline"][@"events"])if([e[@"condition"][@"skipIfFalse"] unsignedIntegerValue])branches=YES;
    for(NSMutableDictionary *event in copy[@"variant"][@"timeline"][@"events"]){
        NSMutableDictionary *axes=[NSMutableDictionary dictionary];
        for(NSString *key in event[@"axes"]){int axis=key.intValue;double value=[event[@"axes"][key] doubleValue]/327.67;
            if(fabs(value)<deadZone)value=0;else if(step>0)value=round(value/step)*step;
            int32_t quantized=(int32_t)llround(fmax(-100,fmin(100,value))*327.67);
            if(branches||!(seen&(1u<<axis))||previous[axis]!=quantized)axes[key]=@(quantized);previous[axis]=quantized;seen|=1u<<axis;
        }
        event[@"axes"]=axes;
        if(branches||!output.count||axes.count||[event[@"down"] count]||[event[@"up"] count]||event[@"condition"])[output addObject:event];
    }
    copy[@"variant"][@"timeline"][@"events"]=output;
    if(![validator compile:copy error:error])return nil;return copy;
}
+ (NSMutableDictionary *)replaceEvents:(NSRange)range inItem:(NSDictionary *)item withRecording:(NSDictionary *)recording error:(NSString **)error {
    MNGMacroStore *validator=[[self alloc] initWithDirectory:@""];NSString *why=nil;
    if(![validator compile:item error:&why]||![validator compile:recording error:&why]){if(error)*error=why;return nil;}
    NSMutableDictionary *base=microseconds(item),*clip=microseconds(recording);
    NSArray *events=base[@"variant"][@"timeline"][@"events"],*replacement=clip[@"variant"][@"timeline"][@"events"];
    if(!range.length||range.location>=events.count||range.length>events.count-range.location){if(error)*error=@"Invalid replacement range";return nil;}
    for(NSArray *group in @[events,replacement])for(NSDictionary *e in group)if([e[@"condition"][@"skipIfFalse"] unsignedIntegerValue]){if(error)*error=@"含跳转分支的版本需单独另存录制，避免改变跳转索引。";return nil;}
    NSUInteger endIndex=NSMaxRange(range);uint64_t start=[events[range.location][@"at"] unsignedLongLongValue];
    uint64_t oldDuration=[base[@"variant"][@"timeline"][@"duration"] unsignedLongLongValue];
    uint64_t oldEnd=endIndex<events.count?[events[endIndex][@"at"] unsignedLongLongValue]:oldDuration;
    uint64_t clipDuration=[clip[@"variant"][@"timeline"][@"duration"] unsignedLongLongValue],newEnd=start+clipDuration;
    NSMutableArray *states=[NSMutableArray array];MacroInput state={0};
    for(NSUInteger i=0;i<range.location;i++){state=applyEvent(state,events[i]);appendState(states,[events[i][@"at"] unsignedLongLongValue],state,events[i][@"condition"]);}
    MacroInput before=state,after=before;
    for(NSUInteger i=range.location;i<endIndex;i++)after=applyEvent(after,events[i]);
    state=(MacroInput){0};appendState(states,start,state,nil);
    for(NSDictionary *event in replacement){state=applyEvent(state,event);appendState(states,start+[event[@"at"] unsignedLongLongValue],state,event[@"condition"]);}
    if(endIndex<events.count){
        state=after;appendState(states,newEnd,state,nil);
        for(NSUInteger i=endIndex;i<events.count;i++){state=applyEvent(state,events[i]);appendState(states,newEnd+[events[i][@"at"] unsignedLongLongValue]-oldEnd,state,events[i][@"condition"]);}
    }
    NSMutableArray *output=[NSMutableArray array];MacroInput previous={0};uint64_t owned=0;
    for(NSDictionary *snapshot in states){MacroInput input={0};[snapshot[@"input"] getValue:&input size:sizeof input];
        NSMutableDictionary *event=[@{@"id":NSUUID.UUID.UUIDString,@"at":snapshot[@"at"],@"down":[self namesForMask:input.buttons&~previous.buttons],@"up":[self namesForMask:previous.buttons&~input.buttons]} mutableCopy];
        NSMutableDictionary *axes=[NSMutableDictionary dictionary];for(int j=0;j<4;j++)if(!output.count||input.axes[j]!=previous.axes[j])axes[@(j).stringValue]=@(input.axes[j]);
        if(axes.count)event[@"axes"]=axes;if(snapshot[@"condition"])event[@"condition"]=snapshot[@"condition"];
        owned|=input.buttons|previous.buttons;previous=input;[output addObject:event];
    }
    NSMutableDictionary *v=base[@"variant"];v[@"parentRevisionId"]=v[@"revisionId"]?:@"";v[@"recordingSource"]=recording[@"macroId"];
    v[@"id"]=NSUUID.UUID.UUIDString;v[@"revisionId"]=NSUUID.UUID.UUIDString;v[@"source"]=@"user";v[@"name"]=[v[@"name"] stringByAppendingString:@" · 片段重录"];
    v[@"timeline"][@"events"]=output;v[@"timeline"][@"duration"]=@(oldDuration-(oldEnd-start)+clipDuration);
    v[@"input"][@"ownedButtons"]=[self namesForMask:owned];v[@"input"][@"ownedAxes"]=@[@0,@1,@2,@3];
    if(![validator compile:base error:&why]){if(error)*error=why;return nil;}return base;
}
@end
