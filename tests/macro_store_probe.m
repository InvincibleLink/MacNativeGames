#import "macro_store.h"
#import "macro_edit.h"
#include <assert.h>
int main(int argc,char **argv){@autoreleasepool{
    assert(argc==2);MNGMacroStore *s=[[MNGMacroStore alloc] initWithDirectory:@(argv[1])];assert([s load]);assert(s.items.count>=5);
    for(NSDictionary *item in s.items){NSString *error=nil;assert([s compile:item error:&error]);}
    NSMutableDictionary *copy=[MNGMacroStore copyJSON:s.items[1]];NSString *original=s.items[1][@"variant"][@"name"];
    copy[@"variant"][@"id"]=@"copy-test";
    copy[@"variant"][@"name"]=@"copy";assert([s.items[1][@"variant"][@"name"] isEqual:original]);
    [s.items addObject:copy];assert([s checkpoint:copy]);NSString *revision=copy[@"variant"][@"revisionId"];
    assert(([[NSFileManager defaultManager] fileExistsAtPath:[s.directory stringByAppendingPathComponent:[NSString stringWithFormat:@"history/%@.json",revision]]]));
    NSString *builtinRevision=s.items[1][@"variant"][@"revisionId"];
    s.items[1][@"variant"][@"revisionId"]=@"old-shipped-revision";s.items[1][@"variant"][@"name"]=@"stale-template";assert([s save]);
    MNGMacroStore *loaded=[[MNGMacroStore alloc] initWithDirectory:s.directory];assert([loaded load]);assert(loaded.items.count==s.items.count);
    assert([loaded.items[1][@"variant"][@"revisionId"] isEqual:builtinRevision]);assert([loaded.items[1][@"variant"][@"name"] isEqual:original]);
    assert([loaded.items.lastObject[@"variant"][@"name"] isEqual:@"copy"]); /* preset updates must not overwrite a personal fork */
    NSData *before=[NSData dataWithContentsOfFile:[s.directory stringByAppendingPathComponent:@"library.json"]];
    assert(![loaded importData:[@"[123]" dataUsingEncoding:NSUTF8StringEncoding]]);
    assert([before isEqual:[NSData dataWithContentsOfFile:[s.directory stringByAppendingPathComponent:@"library.json"]]]);
    assert([loaded importData:[s exportItems:@[copy]]]);assert(loaded.items.count==s.items.count+1);
    assert(![loaded.items.lastObject[@"variant"][@"id"] isEqual:copy[@"variant"][@"id"]]);
    NSMutableDictionary *bad=[MNGMacroStore copyJSON:copy];bad[@"variant"][@"timeline"][@"events"][0][@"at"]=@0.5;
    assert(![s compile:bad error:NULL]);
    NSString *spliceError=nil;NSMutableDictionary *spliced=[MNGMacroStore replaceEvents:NSMakeRange(0,1) inItem:copy withRecording:copy error:&spliceError];
    assert(spliced&&[s compile:spliced error:&spliceError]);assert([spliced[@"variant"][@"timeline"][@"unit"] isEqual:@"microsecond"]);
    assert(![spliced[@"variant"][@"id"] isEqual:copy[@"variant"][@"id"]]);
    NSMutableDictionary *noisy=[MNGMacroStore copyJSON:s.items[0]];noisy[@"variant"][@"input"][@"ownedAxes"]=[@[@0] mutableCopy];
    noisy[@"variant"][@"timeline"][@"events"][0][@"axes"]=[@{@"0":@1300} mutableCopy];
    noisy[@"variant"][@"timeline"][@"events"][1][@"axes"]=[@{@"0":@1000} mutableCopy];
    NSMutableDictionary *cleaned=[MNGMacroStore cleanSticksInItem:noisy deadZonePercent:8 stepPercent:2 error:&spliceError];assert(cleaned);
    assert([cleaned[@"variant"][@"timeline"][@"events"][0][@"axes"][@"0"] intValue]==0);
    assert([cleaned[@"variant"][@"timeline"][@"events"] count]==[noisy[@"variant"][@"timeline"][@"events"] count]);
    assert([noisy[@"variant"][@"timeline"][@"events"][0][@"axes"][@"0"] intValue]==1300);
    noisy[@"variant"][@"input"][@"passthroughAxes"]=[@[@0] mutableCopy];MNGMacroCompiled *passed=[s compile:noisy error:NULL];assert(passed&&!passed.program.owned_axes&&!passed.events[0].axes_mask);
    bad=[MNGMacroStore copyJSON:copy];bad[@"variant"][@"reference"]=@123;assert(![s compile:bad error:NULL]);
    bad=[MNGMacroStore copyJSON:copy];bad[@"variant"][@"timeline"][@"events"][0][@"note"]=@42;assert(![s compile:bad error:NULL]);
    bad=[MNGMacroStore copyJSON:copy];bad[@"variant"][@"reference"][@"tips"]=[@[@42] mutableCopy];assert(![s compile:bad error:NULL]);
    bad=[MNGMacroStore copyJSON:copy];bad[@"variant"][@"repeat"][@"count"]=@0;bad[@"variant"][@"repeat"][@"mode"]=@"count";
    assert(![s compile:bad error:NULL]);
    MNGMacroStore *migration=[[MNGMacroStore alloc] initWithDirectory:[s.directory stringByAppendingPathComponent:@"migration"]];assert([migration load]);
    NSUInteger shipped=migration.items.count;NSString *canonical=migration.items[1][@"variant"][@"id"];
    NSMutableDictionary *legacy=[MNGMacroStore copyJSON:migration.items[1]];legacy[@"variant"][@"id"]=@"imported-old";legacy[@"variant"][@"source"]=@"user";legacy[@"variant"][@"name"]=@"30帧·悬崖修正版";legacy[@"variant"][@"repeat"][@"count"]=@7;
    NSMutableDictionary *retired=[MNGMacroStore copyJSON:legacy];retired[@"variant"][@"id"]=@"30帧·方弹延后实验";retired[@"variant"][@"source"]=@"builtin-experimental";
    NSMutableDictionary *personal=[MNGMacroStore copyJSON:legacy];personal[@"variant"][@"id"]=@"personal";personal[@"variant"][@"name"]=@"我的风弹";
    [migration.items addObjectsFromArray:@[legacy,retired,personal]];
    migration.preferences[@"selected"]=@"imported-old";migration.preferences[@"startupDefault"]=@"30帧·方弹延后实验";
    migration.preferences[@"pinned"]=[@[@"imported-old",canonical] mutableCopy];migration.preferences[@"variantBindings"]=[@{@"imported-old":[@{@"code":@100,@"flags":@0} mutableCopy]} mutableCopy];assert([migration save]);
    NSString *migrationFile=[migration.directory stringByAppendingPathComponent:@"library.json"];NSData *migrationBefore=[NSData dataWithContentsOfFile:migrationFile];
    MNGMacroStore *clean=[[MNGMacroStore alloc] initWithDirectory:migration.directory];assert([clean load]&&clean.items.count==shipped+1);
    assert([clean.preferences[@"selected"] isEqual:canonical]&&[clean.preferences[@"startupDefault"] isEqual:canonical]);assert([clean.preferences[@"pinned"] count]==1&&clean.preferences[@"variantBindings"][canonical]);
    assert([clean.items.lastObject[@"variant"][@"name"] isEqual:@"我的风弹"]&&[clean.items.lastObject[@"variant"][@"repeat"][@"count"] intValue]==7);
    NSString *archiveDir=[clean.directory stringByAppendingPathComponent:@"archive"];NSData *restore=nil;BOOL backedUp=NO;
    for(NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:archiveDir error:nil]){NSData *content=[NSData dataWithContentsOfFile:[archiveDir stringByAppendingPathComponent:name]];if([name hasPrefix:@"library-before-"])backedUp=[content isEqual:migrationBefore];else if([name hasPrefix:@"windbomb-legacy-"])restore=content;}
    assert(backedUp&&restore);NSArray *retiredItems=[NSJSONSerialization JSONObjectWithData:restore options:0 error:nil];assert(retiredItems.count==2&&[retiredItems[0][@"variant"][@"repeat"][@"count"] intValue]==7);
    assert([clean importData:restore]);MNGMacroStore *restored=[[MNGMacroStore alloc] initWithDirectory:clean.directory];assert([restored load]&&restored.items.count==shipped+3); /* explicitly restored copies stay restored */
    NSString *blockedDir=[s.directory stringByAppendingPathComponent:@"blocked-migration"];assert([NSFileManager.defaultManager createDirectoryAtPath:blockedDir withIntermediateDirectories:YES attributes:nil error:nil]);
    NSString *blockedFile=[blockedDir stringByAppendingPathComponent:@"library.json"];assert([migrationBefore writeToFile:blockedFile atomically:YES]);assert([@"blocked" writeToFile:[blockedDir stringByAppendingPathComponent:@"archive"] atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    MNGMacroStore *blocked=[[MNGMacroStore alloc] initWithDirectory:blockedDir];assert(![blocked load]&&blocked.readOnly);assert([migrationBefore isEqual:[NSData dataWithContentsOfFile:blockedFile]]);
    NSString *file=[s.directory stringByAppendingPathComponent:@"library.json"];
    assert([@"broken" writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    MNGMacroStore *broken=[[MNGMacroStore alloc] initWithDirectory:s.directory];assert(![broken load]&&broken.readOnly);assert(![broken save]);
    assert([[NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:nil] isEqual:@"broken"]);
    puts("pass: macro catalog, immutable variants, history, persistence and hostile imports");
}return 0;}
