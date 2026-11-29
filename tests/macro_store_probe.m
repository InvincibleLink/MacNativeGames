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
    NSString *file=[s.directory stringByAppendingPathComponent:@"library.json"];
    assert([@"broken" writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    MNGMacroStore *broken=[[MNGMacroStore alloc] initWithDirectory:s.directory];assert(![broken load]&&broken.readOnly);assert(![broken save]);
    assert([[NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:nil] isEqual:@"broken"]);
    puts("pass: macro catalog, immutable variants, history, persistence and hostile imports");
}return 0;}
