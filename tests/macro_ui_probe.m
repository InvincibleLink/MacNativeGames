#import <Cocoa/Cocoa.h>
#include <assert.h>
#include <time.h>
#include "macro_runtime.h"
/* Exercise the actual editor's actions, not a separately implemented UI. */
#include "../shared/runtime/macro_ui.m"
static uint64_t fakeNS=1000000000;
uint64_t runtime_now_ns(void){return fakeNS;}
static unsigned clearCalls;
void runtime_input_clear_window(void){clearCalls++;}
void runtime_gamepad_text_capture(int on){(void)on;}
uint8_t *runtime_module_base(const char *name){(void)name;return NULL;}
static void pointer_changed(void){}
static void presetButtons(NSView *view,NSMutableArray *result){if([view isKindOfClass:NSButton.class]&&[(NSButton *)view action]==@selector(runPreset:))[result addObject:view];for(NSView *child in view.subviews)presetButtons(child,result);}
static void snapshot(NSView *view,NSString *path){[view layoutSubtreeIfNeeded];[view displayIfNeeded];[CATransaction flush];[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];NSBitmapImageRep *bitmap=[view bitmapImageRepForCachingDisplayInRect:view.bounds];[view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];assert([[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES]);}
int main(int argc,char **argv){@autoreleasepool{
    assert(argc>=2);[NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    NSString *controls=[@(argv[1]) stringByAppendingPathComponent:@"controls.txt"];setenv("TOTK_CONTROLS",controls.UTF8String,1);
    NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1280,800) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    w.alphaValue=0;w.ignoresMouseEvents=YES;w.hasShadow=NO;[w orderFront:nil];
    runtime_macros_attach((__bridge void *)w.contentView,pointer_changed);assert(macroUI.session.store.items.count>=5);
    NSMutableArray *direct=[NSMutableArray array];presetButtons(macroUI.bar,direct);assert(direct.count==macroUI.session.store.items.count);assert(!macroUI.variants&&!macroUI.speeds&&!macroUI.toolsExpanded);
    snapshot(macroUI.bar,@"/tmp/mng-macro-buttons.png");[direct[0] performClick:nil];assert([macroUI.session.statistics[@"status"] intValue]==MACRO_RUNNING);[macroUI stop:nil];macroUI.selected=0;[macroUI rebuild];
    [macroUI collapse:nil];assert(macroUI.toolsExpanded&&macroUI.variants&&macroUI.speeds);snapshot(macroUI.bar,@"/tmp/mng-macro-tools.png");[macroUI collapse:nil];assert(!macroUI.variants&&!macroUI.speeds);
    unsigned beforePalette=clearCalls;NSEvent *f7=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:w.windowNumber context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:98];assert(![macroUI event:f7]&&clearCalls==beforePalette); /* keep already-held preparation input */
    assert(runtime_macros_visible());runtime_macros_set_visible(0);assert(!runtime_macros_visible()&&macroUI.bar.hidden);
    [macroUI rebuild];assert(macroUI.bar.hidden); /* rebuilding, collapsing or switching variants must not reveal it */
    NSEvent *hiddenF7=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:w.windowNumber context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:98];assert(![macroUI event:hiddenF7]&&!macroUI.paletteHeld);
    MNGMacroStore *hidden=[[MNGMacroStore alloc] initWithDirectory:macroUI.session.store.directory];assert([hidden load]&&[hidden.preferences[@"paletteHidden"] boolValue]);
    [macroUI openEditor];assert(macroUI.editor.superview);assert(macroUI.editor.table.numberOfRows>0);
    assert(macroUI.bar.hidden);[macroUI closeEditor];runtime_macros_set_visible(1);assert(runtime_macros_visible()&&!macroUI.bar.hidden);[macroUI openEditor];
    MNGMacroEditor *editor=macroUI.editor;
    uint64_t before=[editor.events[1][@"at"] unsignedLongLongValue];
    [editor setGaps:[NSIndexSet indexSetWithIndex:1] value:5 mode:0];assert([editor.events[1][@"at"] unsignedLongLongValue]==5);
    [editor undo:nil];assert([editor.events[1][@"at"] unsignedLongLongValue]==before);
    [editor redo:nil];assert([editor.events[1][@"at"] unsignedLongLongValue]==5);
    NSUInteger count=macroUI.session.store.items.count;[editor duplicate:nil];assert(macroUI.session.store.items.count==count+1);
    assert(![macroUI.session.store.items.lastObject[@"variant"][@"id"] isEqual:macroUI.session.store.items.firstObject[@"variant"][@"id"]]);
    assert(runtime_macros_controller(UINT64_C(1)<<15,0,0));assert(editor.table.selectedRow>=0);runtime_macros_controller(0,0,0);
    [editor.table selectAll:nil];[editor trim:nil];NSString *trimError=nil;assert([macroUI.session.store compile:editor.draft error:&trimError]);[editor undo:nil];
    if(argc>2){
        [w.contentView layoutSubtreeIfNeeded];[w.contentView displayIfNeeded];[CATransaction flush];[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];[w.contentView displayIfNeeded];NSBitmapImageRep *bitmap=[w.contentView bitmapImageRepForCachingDisplayInRect:w.contentView.bounds];[w.contentView cacheDisplayInRect:w.contentView.bounds toBitmapImageRep:bitmap];
        assert([[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(argv[2]) atomically:YES]);
    }
    [macroUI closeEditor];macroUI.selected=0;[macroUI run:nil];
    for(int i=0;i<10;i++){fakeNS+=33333333;runtime_macros_frame(fakeNS);uint64_t b=2;int32_t x=0,y=0,rx=0,ry=0;runtime_macros_input(&b,&x,&y,&rx,&ry);assert(b&2);if(i==0)assert(b&1);}
    assert([macroUI.session run:macroUI.selectedItem]);
    uint64_t replacementButtons=2;int32_t replacementAxes[4]={0};
    fakeNS+=33333333;runtime_macros_frame(fakeNS);runtime_macros_input(&replacementButtons,&replacementAxes[0],&replacementAxes[1],&replacementAxes[2],&replacementAxes[3]);assert(replacementButtons==2);
    runtime_macros_input(&replacementButtons,&replacementAxes[0],&replacementAxes[1],&replacementAxes[2],&replacementAxes[3]);assert(replacementButtons==2);
    fakeNS+=33333333;runtime_macros_frame(fakeNS);runtime_macros_input(&replacementButtons,&replacementAxes[0],&replacementAxes[1],&replacementAxes[2],&replacementAxes[3]);assert(replacementButtons==3);
    runtime_macros_suspend("probe focus loss");assert(runtime_macros_speed()==1);
    runtime_macros_context(1,1);assert(![macroUI.session run:macroUI.selectedItem]);assert(![macroUI.session beginRecording:1]);runtime_macros_context(1,0);
    macroUI.session.store.preferences[@"holdToRun"]=@YES;
    NSEvent *down=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:w.windowNumber context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:100];
    NSEvent *up=[NSEvent keyEventWithType:NSEventTypeKeyUp location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:w.windowNumber context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:100];
    assert(![macroUI event:down]);assert([macroUI.session.statistics[@"status"] intValue]==MACRO_RUNNING);assert(![macroUI event:up]);assert([macroUI.session.statistics[@"status"] intValue]==MACRO_CANCELLED);
    uint64_t b=2;int32_t x=0,y=0,rx=0,ry=0;runtime_macros_input(&b,&x,&y,&rx,&ry);assert(b==2);
    assert([macroUI.session beginRecording:0.25]);
    for(int i=0;i<20;i++){fakeNS+=33333333;runtime_macros_frame(fakeNS);b=i<10?1:0;runtime_macros_input(&b,&x,&y,&rx,&ry);}
    NSMutableDictionary *recorded=[macroUI.session finishRecording];assert(recorded);assert(runtime_macros_speed()==1);
    NSString *error=nil;assert([macroUI.session.store compile:recorded error:&error]);
    assert([recorded[@"variant"][@"timeline"][@"duration"] unsignedLongLongValue]>180000);
    [macroUI.session.store.items addObject:recorded];assert([macroUI.session.store checkpoint:recorded]);
    NSMutableDictionary *steady=[MNGMacroStore copyJSON:recorded];
    steady[@"variant"][@"execution"]=@{@"fpsLimit":@30};
    steady[@"variant"][@"timeline"]=[@{@"unit":@"microsecond",@"referenceFps":@30,@"duration":@200000,@"events":@[@{@"id":@"a",@"at":@0,@"down":@[@"A"]},@{@"id":@"b",@"at":@100000,@"up":@[@"A"]}]} mutableCopy];
    steady[@"variant"][@"input"]=@{@"policy":@"takeover",@"ownedButtons":@[@"A"],@"ownedAxes":@[]};
    for(int mode=0;mode<4;mode++){
        assert([macroUI.session run:steady]&&runtime_macros_fps_limit()==30);
        if(mode==0)[macroUI.session stop:@"rate probe stop"];
        else if(mode==1)runtime_macros_suspend("rate probe focus loss");
        else if(mode==2)for(int i=0;i<30;i++){fakeNS+=33333333;runtime_macros_frame(fakeNS);uint64_t buttons=0;int32_t axes[4]={0};runtime_macros_input(&buttons,&axes[0],&axes[1],&axes[2],&axes[3]);}
        else {uint64_t buttons=0;int32_t axes[4]={0};fakeNS+=33333333;runtime_macros_frame(fakeNS);runtime_macros_input(&buttons,&axes[0],&axes[1],&axes[2],&axes[3]);fakeNS+=300000000;runtime_macros_frame(fakeNS);runtime_macros_input(&buttons,&axes[0],&axes[1],&axes[2],&axes[3]);assert([macroUI.session.statistics[@"status"] intValue]==MACRO_FAILED);}
        assert(runtime_macros_fps_limit()==0);
    }
    puts("pass: actual macro UI, batch editing, undo, variants, input hook, cancellation, slow recording and scoped frame pacing");
    [w orderOut:nil];
}return 0;}
