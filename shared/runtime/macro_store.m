#import "macro_store.h"
#include <math.h>
#include <stdlib.h>
#include "macro_presets.inc"
static const NSUInteger macroJSONLimit=64*1024*1024;

@implementation MNGMacroCompiled
- (void)dealloc { free(_events); }
@end
static BOOL integer(id n, uint64_t maximum) {
    return [n isKindOfClass:NSNumber.class] && isfinite([n doubleValue]) && [n doubleValue]>=0 &&
           floor([n doubleValue])==[n doubleValue] && [n doubleValue]<=(double)maximum;
}
static BOOL array(id a) { return [a isKindOfClass:NSArray.class]; }
static BOOL string(id s) { return [s isKindOfClass:NSString.class] && [s length]>0 && [s length]<4096; }
static BOOL dictionary(id d) { return [d isKindOfClass:NSDictionary.class]; }
static BOOL validNames(id names) {
    if(!array(names)||[names count]>16)return NO;
    for(id name in names)if(!string(name)||![[MNGMacroStore buttonNames] containsObject:name])return NO;
    return YES;
}
static BOOL strings(id value,NSUInteger maximum){if(!array(value)||[value count]>maximum)return NO;for(id s in value)if(![s isKindOfClass:NSString.class]||[s length]>=4096)return NO;return YES;}
static BOOL validPreferences(NSDictionary *p){
    for(NSString *key in @[@"selected",@"startupDefault"])if(p[key]&&![p[key] isKindOfClass:NSString.class])return NO;
    if(p[@"pinned"]&&!strings(p[@"pinned"],3))return NO;
    for(NSString *key in @[@"size",@"speedIndex"])if(p[key]&&!integer(p[key],[key isEqual:@"size"]?2:3))return NO;
    for(NSString *key in @[@"x",@"y",@"opacity"]){id value=p[key];if(value&&(![value isKindOfClass:NSNumber.class]||!isfinite([value doubleValue])||[value doubleValue]<0||[value doubleValue]>1))return NO;}
    for(NSString *key in @[@"collapsed",@"toolsExpanded",@"paletteHidden",@"recentEnabled",@"disableGyro",@"holdToRun"])if(p[key]&&!integer(p[key],1))return NO;
    if(p[@"padTrigger"]&&!validNames(p[@"padTrigger"]))return NO;
    if(p[@"padBindings"]){if(!dictionary(p[@"padBindings"]))return NO;for(id key in p[@"padBindings"])if(![@[@"palette",@"run",@"stop",@"record",@"previous",@"next"] containsObject:key]||!validNames(p[@"padBindings"][key]))return NO;}
    if(p[@"hiddenBuiltins"]&&!strings(p[@"hiddenBuiltins"],1024))return NO;
    id bindings=p[@"bindings"];if(bindings){if(!dictionary(bindings))return NO;for(id key in bindings){id b=bindings[key];if(![@[@"palette",@"run",@"stop",@"record",@"previous",@"next"] containsObject:key]||!dictionary(b)||!integer(b[@"code"],65535)||!integer(b[@"flags"],UINT32_MAX))return NO;}}
    bindings=p[@"variantBindings"];if(bindings){if(!dictionary(bindings)||[bindings count]>1024)return NO;for(id key in bindings){id b=bindings[key];if(!string(key)||!dictionary(b)||!integer(b[@"code"],65535)||!integer(b[@"flags"],UINT32_MAX))return NO;}}
    return YES;
}
static BOOL uniqueVariants(NSArray *items){NSMutableSet *seen=[NSMutableSet set];for(NSDictionary *item in items){NSString *identity=item[@"variant"][@"id"];if([seen containsObject:identity])return NO;[seen addObject:identity];}return YES;}
@implementation MNGMacroStore
+ (NSArray<NSString *> *)buttonNames { return @[@"A",@"B",@"X",@"Y",@"L3",@"R3",@"L",@"R",@"ZL",@"ZR",@"PLUS",@"MINUS",@"LEFT",@"UP",@"RIGHT",@"DOWN"]; }
+ (uint64_t)buttonMask:(NSArray *)names {
    uint64_t mask=0; NSArray *all=self.buttonNames;
    for(id name in names){NSUInteger at=[all indexOfObject:name];if(at!=NSNotFound)mask|=UINT64_C(1)<<at;}
    return mask;
}
+ (NSArray<NSString *> *)namesForMask:(uint64_t)mask {
    NSMutableArray *names=[NSMutableArray array];NSArray *all=self.buttonNames;
    for(NSUInteger i=0;i<all.count;i++)if(mask&(UINT64_C(1)<<i))[names addObject:all[i]];return names;
}
+ (NSMutableDictionary *)copyJSON:(NSDictionary *)value {
    NSData *data=[NSJSONSerialization dataWithJSONObject:value options:0 error:nil];
    return data?[NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil]:[NSMutableDictionary dictionary];
}
- (instancetype)initWithDirectory:(NSString *)directory {
    if((self=[super init])){_directory=[directory copy];_items=[NSMutableArray array];_preferences=[NSMutableDictionary dictionary];_lastError=@"";}return self;
}
- (MNGMacroCompiled *)compile:(NSDictionary *)item error:(NSString **)error {
    NSString *failure=nil;
    if(!dictionary(item)||![item[@"schemaVersion"] isEqual:@1]||![item[@"gameId"] isEqual:@"botw"]||!string(item[@"macroId"])||!dictionary(item[@"variant"]))failure=@"Invalid macro envelope / unsupported schema or game";
    NSDictionary *v=failure?nil:item[@"variant"], *t=dictionary(v[@"timeline"])?v[@"timeline"]:nil;
    NSDictionary *input=dictionary(v[@"input"])?v[@"input"]:nil, *repeat=dictionary(v[@"repeat"])?v[@"repeat"]:nil;
    if(!failure){id ref=v[@"reference"];
        if((item[@"name"]&&!string(item[@"name"]))||(v[@"buttonTitle"]&&!string(v[@"buttonTitle"]))||(v[@"revisionId"]&&!string(v[@"revisionId"]))||(v[@"source"]&&!string(v[@"source"]))||(v[@"enhanced"]&&!integer(v[@"enhanced"],1))||
           (ref&&(!dictionary(ref)||(ref[@"tips"]&&!strings(ref[@"tips"],64))||(ref[@"gameVersions"]&&!strings(ref[@"gameVersions"],16))||(ref[@"scene"]&&!string(ref[@"scene"])))))failure=@"Invalid names or preset hints";
    }
    id execution=v[@"execution"],fps=dictionary(execution)?execution[@"fpsLimit"]:nil;
    if(!failure&&execution&&(!dictionary(execution)||(fps&&(!integer(fps,30)||([fps intValue]!=0&&[fps intValue]!=30)))))failure=@"Playback FPS must follow the game (0) or hold 30 FPS";
    NSArray *events=array(t[@"events"])?t[@"events"]:nil;
    BOOL frames=[t[@"unit"] isEqual:@"input_frame"];
    if(!failure&&(!string(v[@"id"])||!string(v[@"name"])||!t||!input||!repeat||!events.count||events.count>MACRO_MAX_EVENTS||
        (!frames&&![t[@"unit"] isEqual:@"microsecond"])||!integer(t[@"duration"],UINT64_C(86400000000))||![t[@"duration"] unsignedLongLongValue]||
        !integer(repeat[@"count"]?:@0,1000000)||!integer(repeat[@"gap"],UINT64_C(86400000000))||
        ([repeat[@"mode"] isEqual:@"until_stopped"]?[repeat[@"count"] unsignedIntValue]!=0:(![repeat[@"count"] unsignedIntValue]||(repeat[@"mode"]&&![repeat[@"mode"] isEqual:@"count"])))||
        ((frames||t[@"referenceFps"])&&(!integer(t[@"referenceFps"],240)||![t[@"referenceFps"] unsignedIntegerValue]))||
        !validNames(input[@"ownedButtons"])||!array(input[@"ownedAxes"])))failure=@"Invalid timeline, repeat, or owned channels";
    NSArray *policies=@[@"merge",@"takeover",@"interrupt"];
    NSUInteger policy=[policies indexOfObject:input[@"policy"]?:@""];
    if(!failure&&policy==NSNotFound)failure=@"Unknown input policy";
    uint8_t ownedAxes=0,passAxes=0;
    if(!failure)for(id a in input[@"ownedAxes"]){if(!integer(a,3)){failure=@"Invalid stick axis";break;}ownedAxes|=1u<<[a unsignedIntValue];}
    if(!failure&&input[@"passthroughAxes"]){if(!array(input[@"passthroughAxes"]))failure=@"Invalid manual stick channels";else for(id a in input[@"passthroughAxes"]){if(!integer(a,3)){failure=@"Invalid manual stick channel";break;}passAxes|=1u<<[a unsignedIntValue];}}
    ownedAxes&=~passAxes;
    MNGMacroCompiled *compiled=[MNGMacroCompiled new];
    if(!failure){
        compiled.events=calloc(events.count,sizeof(MacroEvent));
        if(!compiled.events)failure=@"Allocation failed";
    }
    if(!failure)for(NSUInteger i=0;i<events.count;i++){
        NSDictionary *row=events[i];
        if(!dictionary(row)||!integer(row[@"at"],UINT64_C(86400000000))||
           (row[@"note"]&&(![row[@"note"] isKindOfClass:NSString.class]||[row[@"note"] length]>=4096))||
           (row[@"down"]&&!validNames(row[@"down"]))||(row[@"up"]&&!validNames(row[@"up"]))){failure=@"Invalid event time or buttons";break;}
        MacroEvent *e=&compiled.events[i];e->at=[row[@"at"] unsignedLongLongValue];
        e->down=[MNGMacroStore buttonMask:row[@"down"]?:@[]];e->up=[MNGMacroStore buttonMask:row[@"up"]?:@[]];
        id axes=row[@"axes"];
        if(axes){
            if(!dictionary(axes)){failure=@"Stick values must be an object";break;}
            for(id key in axes){
                if(![@[@"0",@"1",@"2",@"3"] containsObject:key]||![axes[key] isKindOfClass:NSNumber.class]||
                   !isfinite([axes[key] doubleValue])||fabs([axes[key] doubleValue])>32767||floor([axes[key] doubleValue])!=[axes[key] doubleValue]){failure=@"Invalid stick value";break;}
                int j=[key intValue];if(!(passAxes&(1u<<j))){e->axes_mask|=1u<<j;e->axes[j]=[axes[key] intValue];}
            }
        }
        id c=row[@"condition"];
        if(c){
            if(!dictionary(c)||![c[@"key"] isEqual:@"bow_drawn"]||!integer(c[@"equals"],1)||!integer(c[@"timeoutMs"],60000)||
               ![c[@"timeoutMs"] unsignedIntValue]||![@[@"stop",@"continue"] containsObject:c[@"onTimeout"]]){failure=@"Invalid condition (supported: bow_drawn)";break;}
            e->condition=1;e->expected=[c[@"equals"] boolValue];e->timeout_ms=[c[@"timeoutMs"] unsignedIntValue];e->on_timeout=[c[@"onTimeout"] isEqual:@"continue"];
            if(c[@"skipIfFalse"]){if(!integer(c[@"skipIfFalse"],MACRO_MAX_EVENTS)){failure=@"Invalid branch";break;}e->skip_if_false=[c[@"skipIfFalse"] unsignedIntValue];}
        }
        if(failure)break;
    }
    if(!failure){
        MacroProgram p={.events=compiled.events,.count=events.count,.duration=[t[@"duration"] unsignedLongLongValue],
            .gap=[repeat[@"gap"] unsignedLongLongValue],.repeat=[repeat[@"count"] unsignedIntValue],
            .clock=frames?MACRO_FRAMES:MACRO_MICROSECONDS,.policy=(uint8_t)policy,
            .owned_buttons=[MNGMacroStore buttonMask:input[@"ownedButtons"]],.owned_axes=ownedAxes};
        const char *err=macro_program_validate(&p);if(err)failure=@(err);else compiled.program=p;
    }
    if(failure){if(error)*error=failure;return nil;}return compiled;
}
/* Retire the temporary windbomb choices shipped/imported during calibration.
   Archive complete snapshots before changing active choices or their bindings. */
- (NSInteger)archiveLegacyWindbombs:(NSData *)original {
    NSDictionary *retired=@{@"30帧·方弹延后实验":@"30帧·悬崖实验",@"60帧·方弹延后实验":@"60帧·悬崖实验",@"30帧·手动引爆校准":@"30帧·悬崖实验"};
    NSMutableDictionary *names=[retired mutableCopy];[names addEntriesFromDictionary:@{@"30帧·悬崖实验":@"30帧·悬崖实验",@"60帧·悬崖实验":@"60帧·悬崖实验",@"30帧·悬崖修正版":@"30帧·悬崖实验",@"60帧·悬崖修正版":@"60帧·悬崖实验"}];
    NSMutableArray *archive=[NSMutableArray array];NSMutableIndexSet *indexes=[NSMutableIndexSet indexSet];NSMutableDictionary *aliases=[NSMutableDictionary dictionary];
    for(NSUInteger i=0;i<self.items.count;i++){
        NSDictionary *item=self.items[i],*v=item[@"variant"];if(![item[@"macroId"] isEqual:@"windbomb"])continue;
        NSString *target=[v[@"source"] hasPrefix:@"builtin"]?retired[v[@"id"]]:[v[@"source"] isEqual:@"user"]?names[v[@"name"]]:nil;
        if(!target)continue;
        NSMutableDictionary *copy=[self.class copyJSON:item];copy[@"variant"][@"source"]=@"user-restored";[archive addObject:copy];[indexes addIndex:i];aliases[v[@"id"]]=target;
    }
    if(!archive.count)return 0;
    NSString *tag=NSUUID.UUID.UUIDString;
    NSString *backup=[self.directory stringByAppendingPathComponent:[NSString stringWithFormat:@"archive/library-before-windbomb-cleanup-%@.json",tag]];
    NSString *path=[self.directory stringByAppendingPathComponent:[NSString stringWithFormat:@"archive/windbomb-legacy-%@.json",tag]];
    if(![self write:original path:backup]||![self write:[self exportItems:archive] path:path])return -1;
    [self.items removeObjectsAtIndexes:indexes];
    for(NSString *key in @[@"selected",@"startupDefault"]){NSString *target=aliases[self.preferences[key]?:@""];if(target)self.preferences[key]=target;}
    if(self.preferences[@"pinned"]){NSMutableArray *pins=[NSMutableArray array];for(NSString *identity in self.preferences[@"pinned"]){NSString *target=aliases[identity]?:identity;if(![pins containsObject:target])[pins addObject:target];}self.preferences[@"pinned"]=pins;}
    NSMutableDictionary *bindings=self.preferences[@"variantBindings"];
    for(NSString *identity in aliases){NSString *target=aliases[identity];if(bindings[identity]&&!bindings[target])bindings[target]=bindings[identity];if(![identity isEqual:target])[bindings removeObjectForKey:identity];}
    return (NSInteger)archive.count;
}
- (BOOL)load {
    NSString *path=[self.directory stringByAppendingPathComponent:@"library.json"];
    NSData *data=[NSData dataWithContentsOfFile:path];
    if(!data&&[NSFileManager.defaultManager fileExistsAtPath:path]){self.readOnly=YES;self.lastError=@"Cannot read saved library; original retained";return NO;}
    NSArray *builtins=[NSJSONSerialization JSONObjectWithData:[@(mng_macro_builtin_json) dataUsingEncoding:NSUTF8StringEncoding] options:NSJSONReadingMutableContainers error:nil];
    NSInteger archived=0;
    if(data){
        NSError *error=nil;id root=data.length<=macroJSONLimit?[NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:&error]:nil;
        if(!dictionary(root)||![root[@"schemaVersion"] isEqual:@1]||!array(root[@"items"])||[root[@"items"] count]>1024||!dictionary(root[@"preferences"])||!validPreferences(root[@"preferences"])){
            self.readOnly=YES;self.lastError=error.localizedDescription?:@"Invalid saved library; original file retained";return NO;
        }
        for(id item in root[@"items"]){NSString *why=nil;if(![self compile:item error:&why]){self.readOnly=YES;self.lastError=why;return NO;}}
        if(!uniqueVariants(root[@"items"])){self.readOnly=YES;self.lastError=@"Duplicate configuration identities; original retained";return NO;}
        self.items=root[@"items"];self.preferences=root[@"preferences"];
        archived=[self archiveLegacyWindbombs:data];if(archived<0){self.readOnly=YES;return NO;}
        for(NSDictionary *builtin in builtins){NSString *identity=builtin[@"variant"][@"id"];if([self.preferences[@"hiddenBuiltins"] containsObject:identity])continue;
            NSUInteger index=[self.items indexOfObjectPassingTest:^BOOL(NSDictionary *item,NSUInteger i,BOOL *stop){(void)i;(void)stop;return [item[@"variant"][@"id"] isEqual:identity];}];
            if(index==NSNotFound)[self.items addObject:[self.class copyJSON:builtin]];
            else if([self.items[index][@"variant"][@"source"] hasPrefix:@"builtin"]&&![self.items[index][@"variant"][@"revisionId"] isEqual:builtin[@"variant"][@"revisionId"]])self.items[index]=[self.class copyJSON:builtin];
        }
    }else{
        self.items=[builtins mutableCopy];
    }
    if(archived&&![self save]){self.readOnly=YES;return NO;}
    self.lastError=@"";return YES;
}
- (BOOL)write:(NSData *)data path:(NSString *)path {
    NSError *error=nil;
    if(!data||![NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&error]||
       ![data writeToFile:path options:NSDataWritingAtomic error:&error]){self.lastError=error.localizedDescription?:@"Cannot save";return NO;}
    self.lastError=@"";return YES;
}
- (BOOL)save {
    if(self.readOnly){self.lastError=@"Saved library could not be read. Original retained; repair or move library.json before relaunching.";return NO;}
    for(NSDictionary *item in self.items){NSString *error=nil;if(![self compile:item error:&error]){self.lastError=error;return NO;}}
    if(!uniqueVariants(self.items)){self.lastError=@"Duplicate configuration identity";return NO;}
    NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"schemaVersion":@1,@"items":self.items,@"preferences":self.preferences} options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:nil];
    if(data.length>macroJSONLimit){self.lastError=@"Library exceeds 64 MiB; export or trim configurations before saving";return NO;}
    return [self write:data path:[self.directory stringByAppendingPathComponent:@"library.json"]];
}
- (BOOL)checkpoint:(NSMutableDictionary *)item {
    NSString *error=nil;if(![self compile:item error:&error]){self.lastError=error;return NO;}
    NSMutableDictionary *v=item[@"variant"];NSString *old=v[@"revisionId"];
    v[@"revisionId"]=NSUUID.UUID.UUIDString;
    NSData *data=[self exportItems:@[item]];
    NSString *history=[self.directory stringByAppendingPathComponent:[NSString stringWithFormat:@"history/%@.json",v[@"revisionId"]]];
    if(![self write:data path:history]||![self save]){if(old)v[@"revisionId"]=old;else[v removeObjectForKey:@"revisionId"];return NO;}return YES;
}
- (NSData *)exportItems:(NSArray *)items {
    return [NSJSONSerialization dataWithJSONObject:items options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:nil];
}
- (BOOL)importData:(NSData *)data {
    if(!data||data.length>macroJSONLimit){self.lastError=@"Cannot read import or file exceeds 64 MiB";return NO;}
    NSError *error=nil;id root=[NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:&error];
    NSArray *items=array(root)?root:dictionary(root)?@[root]:nil;
    if(!items.count||items.count>256){self.lastError=error.localizedDescription?:@"Invalid import";return NO;}
    NSMutableArray *copies=[NSMutableArray array];
    for(id item in items){NSString *why=nil;if(![self compile:item error:&why]){self.lastError=why;return NO;}
        NSMutableDictionary *copy=[self.class copyJSON:item];copy[@"variant"][@"id"]=NSUUID.UUID.UUIDString;copy[@"variant"][@"revisionId"]=NSUUID.UUID.UUIDString;[copies addObject:copy];}
    if(self.items.count+copies.count>1024){self.lastError=@"Library limit: 1024 configurations";return NO;}
    [self.items addObjectsFromArray:copies];if(![self save]){[self.items removeObjectsInArray:copies];return NO;}return YES;
}
@end
