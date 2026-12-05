/* In-window AppKit macro palette and editor. All model and file operations run on
   the main thread; only the session's C input snapshots cross to the game. */
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import "macro_session.h"
#import "macro_edit.h"
#import "macro_runtime.h"
#include "runtime.h"
#include "keyboard_map.h"
#include <math.h>
extern int mng_macros_take_pad_request(void);
extern void mng_macros_update_trigger(uint64_t mask);
extern void mng_macros_update_pad(int action,uint64_t mask);
extern void mng_macros_suppress_gyro(int value);
extern int mng_macros_blocked(void);
extern void runtime_keymap_get(KeyMap *) __attribute__((weak_import));

@class MNGMacroUI;
static MNGMacroUI *macroUI;
static NSButton *button(NSString *title,id target,SEL action,NSRect frame) {
    NSButton *b=[NSButton buttonWithTitle:title target:target action:action];b.frame=frame;b.refusesFirstResponder=YES;return b;
}
static NSTextField *label(NSString *title,NSRect frame) {
    NSTextField *t=[NSTextField labelWithString:title];t.frame=frame;t.textColor=NSColor.whiteColor;t.font=[NSFont systemFontOfSize:12];return t;
}
static NSTextField *field(NSString *text,NSRect frame) {
    NSTextField *t=[[NSTextField alloc] initWithFrame:frame];t.stringValue=text;t.font=[NSFont systemFontOfSize:12];return t;
}
static BOOL numericText(id text,double *value){NSScanner *scanner=[NSScanner scannerWithString:[text description]?:@""];return [scanner scanDouble:value]&&scanner.isAtEnd&&isfinite(*value);}
static NSString *eventText(NSDictionary *e) {
    NSMutableArray *parts=[NSMutableArray array];
    if([e[@"note"] isKindOfClass:NSString.class]&&[e[@"note"] length])[parts addObject:e[@"note"]];
    if([e[@"down"] count])[parts addObject:[@"按下 " stringByAppendingString:[e[@"down"] componentsJoinedByString:@" + "]]];
    if([e[@"up"] count])[parts addObject:[@"松开 " stringByAppendingString:[e[@"up"] componentsJoinedByString:@" + "]]];
    NSArray *names=@[@"LX",@"LY",@"RX",@"RY"];
    for(int j=0;j<4;j++){id n=e[@"axes"][@(j).stringValue];if(n)[parts addObject:[NSString stringWithFormat:@"%@ %.0f%%",names[j],[n doubleValue]/327.67]];}
    if(e[@"condition"])[parts addObject:[NSString stringWithFormat:@"等待%@拉弓",[e[@"condition"][@"equals"] boolValue]?@"":@"结束"]];
    return parts.count?[parts componentsJoinedByString:@" · "]:@"等待 / 初始状态";
}
@interface MNGMacroGrid : NSView
@end
@implementation MNGMacroGrid
- (BOOL)isFlipped{return YES;}
@end
@interface MNGMacroBar : NSView
@property(nonatomic,weak) MNGMacroUI *owner;
@property(nonatomic) NSPoint grab;
@end
@interface MNGMacroEditor : NSView<NSTableViewDataSource,NSTableViewDelegate>
@property(nonatomic,weak) MNGMacroUI *owner;
@property(nonatomic,strong) NSMutableDictionary *draft;
@property(nonatomic,strong) NSTableView *table;
@property(nonatomic,strong) NSTextField *nameField,*tipsField,*repeatField,*gapField,*fpsField,*amountField,*statusField;
@property(nonatomic,strong) NSPopUpButton *clockPicker,*policyPicker,*batchPicker;
@property(nonatomic,strong) NSButton *enhanced;
@property(nonatomic,strong) NSUndoManager *history;
- (void)loadItem:(NSDictionary *)item;
- (void)build;
- (void)save:(id)sender;
- (void)editEvent:(id)sender;
- (BOOL)prepare;
- (NSMutableArray *)events;
- (double)displayUnit;
- (void)remember;
@end
@interface MNGMacroTimeline : NSView
@property(nonatomic,weak) MNGMacroEditor *editor;
@property(nonatomic) NSInteger dragging;
@end
@interface MNGMacroUI : NSObject
@property(nonatomic,strong) MNGMacroSession *session;
@property(nonatomic,weak) NSView *host;
@property(nonatomic,strong) MNGMacroBar *bar;
@property(nonatomic,strong) MNGMacroEditor *editor;
@property(nonatomic,strong) NSScrollView *editorScroll;
@property(nonatomic,strong) NSPopUpButton *variants,*speeds;
@property(nonatomic,strong) NSTextField *status;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) id monitor;
@property(nonatomic,strong) NSMutableIndexSet *consumed;
@property(nonatomic,copy) NSString *bindingAction;
@property(nonatomic) void (*pointerChanged)(void);
@property(nonatomic) double armedUntil;
@property(nonatomic) BOOL toolsExpanded,paletteHeld;
@property(nonatomic) NSSize paletteSize;
@property(nonatomic) NSInteger selected;
@property(nonatomic) unsigned paletteKey;
@property(nonatomic) uint64_t lastController;
@property(nonatomic) unsigned heldRunKey;
@property(nonatomic) BOOL holdingRun;
@property(nonatomic,strong) NSMutableDictionary *workingDraft;
@property(nonatomic,strong) NSDictionary *recordingTarget;
@property(nonatomic) NSRange recordingRange;
- (NSDictionary *)selectedItem;
- (void)rebuild;
- (void)persist;
- (void)openEditor;
- (void)closeEditor;
- (void)run:(id)sender;
- (void)stop:(id)sender;
- (void)record:(id)sender;
- (void)tick;
- (void)message:(NSString *)message;
- (void)refreshPointer;
- (NSArray *)pinnedItems;
@end

@implementation MNGMacroBar
- (BOOL)isFlipped{return YES;}
- (void)mouseDown:(NSEvent *)e{self.grab=[self convertPoint:e.locationInWindow fromView:nil];}
- (void)mouseDragged:(NSEvent *)e{
    NSPoint at=[self.superview convertPoint:e.locationInWindow fromView:nil];NSSize size=self.superview.bounds.size;
    CGFloat gx=self.grab.x*self.frame.size.width/self.bounds.size.width,gy=self.grab.y*self.frame.size.height/self.bounds.size.height;
    self.frameOrigin=NSMakePoint(fmax(0,fmin(size.width-self.frame.size.width,at.x-gx)),fmax(0,fmin(size.height-self.frame.size.height,at.y-(self.frame.size.height-gy))));
}
- (void)mouseUp:(NSEvent *)e{(void)e;[self.owner persist];}
@end

@implementation MNGMacroTimeline
- (BOOL)isFlipped{return YES;}
- (CGFloat)x:(double)at {double duration=MAX(1,[self.editor.draft[@"variant"][@"timeline"][@"duration"] doubleValue]);return 100+(self.bounds.size.width-120)*at/duration;}
- (void)drawRect:(NSRect)dirty {
    (void)dirty;[NSColor.controlBackgroundColor setFill];NSRectFill(self.bounds);NSArray *names=MNGMacroStore.buttonNames;
    NSDictionary *attributes=@{NSFontAttributeName:[NSFont systemFontOfSize:12],NSForegroundColorAttributeName:NSColor.labelColor};
    double duration=[self.editor.draft[@"variant"][@"timeline"][@"duration"] doubleValue];
    for(int i=0;i<=10;i++){double at=duration*i/10;CGFloat x=[self x:at];[[NSString stringWithFormat:@"%.0f",at/self.editor.displayUnit] drawAtPoint:NSMakePoint(x,8) withAttributes:attributes];[NSColor.separatorColor setStroke];NSBezierPath *p=[NSBezierPath bezierPath];[p moveToPoint:NSMakePoint(x,30)];[p lineToPoint:NSMakePoint(x,self.bounds.size.height)];[p stroke];}
    NSArray *owned=self.editor.draft[@"variant"][@"input"][@"ownedButtons"];CGFloat y=45;
    for(NSString *name in owned){[name drawAtPoint:NSMakePoint(12,y) withAttributes:attributes];BOOL held=NO;double start=0;
        for(NSDictionary *e in self.editor.events){double at=[e[@"at"] doubleValue];if([e[@"down"] containsObject:name]){held=YES;start=at;}if(held&&[e[@"up"] containsObject:name]){[NSColor.systemTealColor setFill];NSRectFill(NSMakeRect([self x:start],y,MAX(2,[self x:at]-[self x:start]),20));held=NO;}}
        if(held){[NSColor.systemTealColor setFill];NSRectFill(NSMakeRect([self x:start],y,MAX(2,[self x:duration]-[self x:start]),20));}y+=34;
    }
    (void)names;NSArray *axisNames=@[@"LX",@"LY",@"RX",@"RY"];
    for(NSNumber *axis in self.editor.draft[@"variant"][@"input"][@"ownedAxes"]){NSInteger j=axis.integerValue;[axisNames[(NSUInteger)j] drawAtPoint:NSMakePoint(12,y) withAttributes:attributes];NSBezierPath *p=[NSBezierPath bezierPath];double value=0;[p moveToPoint:NSMakePoint(100,y+15)];
        for(NSDictionary *e in self.editor.events){CGFloat x=[self x:[e[@"at"] doubleValue]];[p lineToPoint:NSMakePoint(x,y+15-value*14)];id n=e[@"axes"][axis.stringValue];if(n)value=[n doubleValue]/32767;[p lineToPoint:NSMakePoint(x,y+15-value*14)];}[p lineToPoint:NSMakePoint([self x:duration],y+15-value*14)];[NSColor.systemOrangeColor setStroke];p.lineWidth=2;[p stroke];y+=40;
    }
    for(NSUInteger i=0;i<self.editor.events.count;i++){CGFloat x=[self x:[self.editor.events[i][@"at"] doubleValue]];[(i==(NSUInteger)self.editor.table.selectedRow?NSColor.systemRedColor:NSColor.secondaryLabelColor) setFill];NSRectFill(NSMakeRect(x-2,29,4,10));}
}
- (void)mouseDown:(NSEvent *)event {
    CGFloat x=[self convertPoint:event.locationInWindow fromView:nil].x;CGFloat distance=CGFLOAT_MAX;self.dragging=-1;
    for(NSUInteger i=0;i<self.editor.events.count;i++){CGFloat delta=fabs(x-[self x:[self.editor.events[i][@"at"] doubleValue]]);if(delta<distance){distance=delta;self.dragging=(NSInteger)i;}}
    if(self.dragging>=0){[self.editor remember];[self.editor.table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)self.dragging] byExtendingSelection:NO];self.needsDisplay=YES;}
}
- (void)mouseDragged:(NSEvent *)event {
    if(self.dragging<0)return;NSUInteger i=(NSUInteger)self.dragging;double duration=[self.editor.draft[@"variant"][@"timeline"][@"duration"] doubleValue];CGFloat x=[self convertPoint:event.locationInWindow fromView:nil].x;
    uint64_t minimum=i?[self.editor.events[i-1][@"at"] unsignedLongLongValue]+1:0;
    uint64_t maximum=i+1<self.editor.events.count?[self.editor.events[i+1][@"at"] unsignedLongLongValue]-1:(uint64_t)duration-1;
    if(maximum<minimum)return;double at=round((x-100)/(self.bounds.size.width-120)*duration);at=fmax((double)minimum,fmin((double)maximum,at));self.editor.events[i][@"at"]=@((uint64_t)at);self.needsDisplay=YES;[self.editor.table reloadData];
}
@end

@implementation MNGMacroEditor
- (BOOL)isFlipped{return YES;}
- (void)build {
    self.wantsLayer=YES;self.layer.backgroundColor=[NSColor colorWithCalibratedRed:0.045 green:0.075 blue:0.095 alpha:0.98].CGColor;
    self.layer.cornerRadius=16;self.history=[NSUndoManager new];CGFloat w=self.bounds.size.width,h=self.bounds.size.height;
    [self addSubview:label(@"快捷操作 · 配置版本与输入编辑",NSMakeRect(18,12,w-80,24))];
    [self addSubview:button(@"关闭",self,@selector(close:),NSMakeRect(w-70,10,56,26))];
    self.nameField=field(@"",NSMakeRect(18,44,w-400,25));[self addSubview:self.nameField];
    [self addSubview:button(@"保存",self,@selector(save:),NSMakeRect(w-370,44,62,25))];
    [self addSubview:button(@"试跑",self,@selector(run:),NSMakeRect(w-302,44,62,25))];
    [self addSubview:button(@"撤销",self,@selector(undo:),NSMakeRect(w-234,44,62,25))];
    [self addSubview:button(@"重做",self,@selector(redo:),NSMakeRect(w-166,44,62,25))];
    [self addSubview:button(@"■ 停止",self.owner,@selector(stop:),NSMakeRect(w-98,44,80,25))];
    self.tipsField=field(@"",NSMakeRect(18,78,w-36,42));self.tipsField.placeholderString=@"准备条件、站位、调参提示（可编辑）";self.tipsField.cell.wraps=YES;[self addSubview:self.tipsField];
    self.clockPicker=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(18,128,130,25)];[self.clockPicker addItemsWithTitles:@[@"输入帧",@"毫秒"]];self.clockPicker.target=self;self.clockPicker.action=@selector(clockChanged:);[self addSubview:self.clockPicker];
    [self addSubview:label(@"参考FPS",NSMakeRect(154,132,62,20))];self.fpsField=field(@"30",NSMakeRect(215,128,48,25));[self addSubview:self.fpsField];
    [self addSubview:label(@"次数 0=循环",NSMakeRect(275,132,82,20))];self.repeatField=field(@"1",NSMakeRect(360,128,50,25));[self addSubview:self.repeatField];
    [self addSubview:label(@"轮间隔",NSMakeRect(420,132,52,20))];self.gapField=field(@"1",NSMakeRect(475,128,60,25));[self addSubview:self.gapField];
    self.policyPicker=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(548,128,150,25)];[self.policyPicker addItemsWithTitles:@[@"叠加输入",@"接管指定通道",@"真人接管停止"]];[self addSubview:self.policyPicker];
    self.enhanced=[NSButton checkboxWithTitle:@"状态增强" target:nil action:nil];self.enhanced.frame=NSMakeRect(710,128,100,25);self.enhanced.state=self.owner.session.enhanced;[self addSubview:self.enhanced];
    [self addSubview:button(@"执行设置",self,@selector(inputChannels:),NSMakeRect(822,128,105,25))];
    NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(18,164,w-36,h-370)];scroll.hasVerticalScroller=YES;scroll.borderType=NSBezelBorder;
    self.table=[[NSTableView alloc] initWithFrame:scroll.bounds];self.table.rowHeight=27;self.table.allowsMultipleSelection=YES;self.table.delegate=self;self.table.dataSource=self;self.table.target=self;self.table.doubleAction=@selector(editEvent:);
    for(NSArray *definition in @[@[@"index",@"步骤",@50],@[@"action",@"输入事件（双击编辑）",@(w-310)],@[@"gap",@"间隔",@85],@[@"at",@"累计",@85]]){
        NSTableColumn *column=[[NSTableColumn alloc] initWithIdentifier:definition[0]];column.title=definition[1];column.width=[definition[2] doubleValue];column.editable=[definition[0] isEqual:@"gap"];[self.table addTableColumn:column];
    }
    scroll.documentView=self.table;[self addSubview:scroll];CGFloat y=h-198;
    NSArray *titles=@[@"新增",@"编辑",@"删除",@"上移",@"下移"];
    NSArray *selectors=@[NSStringFromSelector(@selector(addEvent:)),NSStringFromSelector(@selector(editEvent:)),NSStringFromSelector(@selector(deleteEvents:)),NSStringFromSelector(@selector(moveUp:)),NSStringFromSelector(@selector(moveDown:))];
    for(NSUInteger i=0;i<titles.count;i++)[self addSubview:button(titles[i],self,NSSelectorFromString(selectors[i]),NSMakeRect(18+i*62,y,58,25))];
    self.batchPicker=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(338,y,140,25)];[self.batchPicker addItemsWithTitles:@[@"间隔设为",@"间隔增加",@"间隔乘以"]];[self addSubview:self.batchPicker];
    self.amountField=field(@"1",NSMakeRect(485,y,65,25));[self addSubview:self.amountField];[self addSubview:button(@"应用到选中行",self,@selector(batch:),NSMakeRect(558,y,122,25))];
    [self addSubview:button(@"全选",self,@selector(selectAll:),NSMakeRect(688,y,60,25))];
    NSPopUpButton *tools=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(758,y,160,25) pullsDown:YES];[tools addItemWithTitle:@"片段与时间轴"];
    for(NSArray *entry in @[@[@"裁剪为选中片段",@"trim:"],@[@"重录选中片段并另存",@"rerecord:"],@[@"调整按住时长",@"hold:"],@[@"摇杆死区与量化清理",@"cleanSticks:"],@[@"对齐参考采样周期",@"quantize:"],@[@"时间轴与拖动微调",@"timeline:"]]){NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:entry[0] action:NSSelectorFromString(entry[1]) keyEquivalent:@""];item.target=self;[tools.menu addItem:item];}[self addSubview:tools];
    [tools.menu addItem:NSMenuItem.separatorItem];for(NSArray *entry in @[@[@"固定/取消本版本悬浮按钮",@"pin:"],@[@"设为启动默认版本",@"defaultVariant:"],@[@"同组版本前移",@"variantUp:"],@[@"同组版本后移",@"variantDown:"]]){NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:entry[0] action:NSSelectorFromString(entry[1]) keyEquivalent:@""];item.target=self;[tools.menu addItem:item];}
    y+=35;NSArray *more=@[@"新指令集",@"复制版本",@"删除版本",@"导入",@"导出",@"恢复历史",@"版本对比"];
    NSArray *moreSelectors=@[@"newMacro:",@"duplicate:",@"deleteVariant:",@"import:",@"export:",@"restore:",@"compare:"];
    for(NSUInteger i=0;i<more.count;i++)[self addSubview:button(more[i],self,NSSelectorFromString(moreSelectors[i]),NSMakeRect(18+i*102,y,96,25))];
    y+=35;[self addSubview:button(@"快捷键与手柄",self,@selector(bindings:),NSMakeRect(18,y,125,25))];
    [self addSubview:button(@"外观与最近缓存",self,@selector(appearance:),NSMakeRect(150,y,140,25))];
    [self addSubview:button(@"保存最近片段",self,@selector(recent:),NSMakeRect(298,y,125,25))];
    [self addSubview:button(@"标记试跑结果",self,@selector(markTrial:),NSMakeRect(431,y,125,25))];
    [self addSubview:button(@"打开数据目录",self,@selector(folder:),NSMakeRect(564,y,125,25))];
    self.statusField=label(@"",NSMakeRect(18,h-72,w-36,60));self.statusField.maximumNumberOfLines=3;self.statusField.cell.wraps=YES;[self addSubview:self.statusField];
}
- (NSMutableArray *)events{return self.draft[@"variant"][@"timeline"][@"events"];}
- (double)displayUnit{return [self.draft[@"variant"][@"timeline"][@"unit"] isEqual:@"microsecond"]?1000:1;}
- (void)syncDraft {
    NSDictionary *v=self.draft[@"variant"],*t=v[@"timeline"];
    self.nameField.stringValue=v[@"name"]?:@"";self.tipsField.stringValue=[v[@"reference"][@"tips"] componentsJoinedByString:@"\n"]?:@"";
    [self.clockPicker selectItemAtIndex:[t[@"unit"] isEqual:@"microsecond"]?1:0];self.fpsField.stringValue=[t[@"referenceFps"] description]?:@"30";
    self.repeatField.stringValue=[v[@"repeat"][@"count"] description]?:@"1";self.gapField.doubleValue=[v[@"repeat"][@"gap"] doubleValue]/self.displayUnit;
    self.enhanced.state=[v[@"enhanced"] boolValue];
    NSUInteger policy=[@[@"merge",@"takeover",@"interrupt"] indexOfObject:v[@"input"][@"policy"]];[self.policyPicker selectItemAtIndex:policy==NSNotFound?0:(NSInteger)policy];
    [self.table reloadData];
}
- (void)loadItem:(NSDictionary *)item {
    self.draft=[MNGMacroStore copyJSON:item];[self syncDraft];[self.history removeAllActions];self.statusField.stringValue=@"间隔单位随时钟选择。先在游戏中准备好起点；编辑器不暂停世界。";
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table{(void)table;return self.events.count;}
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    (void)table;NSDictionary *e=self.events[(NSUInteger)row];NSString *key=column.identifier;
    if([key isEqual:@"index"])return @(row+1);if([key isEqual:@"action"])return eventText(e);
    double at=[e[@"at"] doubleValue];if([key isEqual:@"gap"]&&row)at-=[self.events[(NSUInteger)row-1][@"at"] doubleValue];return [NSString stringWithFormat:@"%.3g",at/self.displayUnit];
}
- (void)tableView:(NSTableView *)table willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    (void)table;double gap=[self.events[(NSUInteger)row][@"at"] doubleValue];if(row)gap-=[self.events[(NSUInteger)row-1][@"at"] doubleValue];
    BOOL shortPulse=self.displayUnit>1&&row>0&&gap<1e6/MAX(1,self.fpsField.doubleValue);
    if([cell respondsToSelector:@selector(setTextColor:)])[cell setTextColor:[column.identifier isEqual:@"gap"]&&shortPulse?NSColor.systemOrangeColor:NSColor.labelColor];
}
- (void)restoreDraft:(NSMutableDictionary *)snapshot {
    NSMutableDictionary *current=[MNGMacroStore copyJSON:self.draft];
    [self.history registerUndoWithTarget:self handler:^(MNGMacroEditor *target){[target restoreDraft:current];}];
    self.draft=[MNGMacroStore copyJSON:snapshot];[self syncDraft];
}
- (void)remember {
    [self prepare];
    NSMutableDictionary *snapshot=[MNGMacroStore copyJSON:self.draft];
    [self.history registerUndoWithTarget:self handler:^(MNGMacroEditor *target){[target restoreDraft:snapshot];}];
}
- (void)undo:(id)sender{(void)sender;[self.history undo];}
- (void)redo:(id)sender{(void)sender;[self.history redo];}
- (void)setGaps:(NSIndexSet *)rows value:(double)value mode:(NSInteger)mode {
    if(!isfinite(value)){self.statusField.stringValue=@"请输入有效数值";return;}
    [self prepare];NSMutableDictionary *snapshot=[MNGMacroStore copyJSON:self.draft];double unit=self.displayUnit;uint64_t oldAt=0,newAt=0;
    for(NSUInteger i=0;i<self.events.count;i++){
        NSMutableDictionary *e=self.events[i];uint64_t current=[e[@"at"] unsignedLongLongValue];double gap=(double)(current-oldAt);oldAt=current;
        if([rows containsIndex:i])gap=mode==2?gap*value:mode==1?gap+value*unit:value*unit;
        if(!isfinite(gap)||gap<0||gap>86400000000.0||(!llround(gap)&&i)){self.draft=snapshot;self.statusField.stringValue=@"间隔会造成负值或事件重叠；同时输入请在单个事件中编辑。";return;}
        newAt+=(uint64_t)llround(gap);e[@"at"]=@(newAt);
    }
    uint64_t oldDuration=[snapshot[@"variant"][@"timeline"][@"duration"] unsignedLongLongValue];
    self.draft[@"variant"][@"timeline"][@"duration"]=@(newAt+MAX(UINT64_C(1),oldDuration-oldAt));
    [self.history registerUndoWithTarget:self handler:^(MNGMacroEditor *target){[target restoreDraft:snapshot];}];[self.table reloadData];
    self.statusField.stringValue=[NSString stringWithFormat:@"已修改 %lu 个事件组；总时长 %@。可撤销。",(unsigned long)rows.count,self.draft[@"variant"][@"timeline"][@"duration"]];
}
- (void)tableView:(NSTableView *)table setObjectValue:(id)value forTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    (void)table;double number;if(!numericText(value,&number)){self.statusField.stringValue=@"间隔必须是有限数值";return;}if([column.identifier isEqual:@"gap"])[self setGaps:[NSIndexSet indexSetWithIndex:(NSUInteger)row] value:number mode:0];
}
- (void)selectAll:(id)sender{(void)sender;[self.table selectAll:nil];}
- (void)batch:(id)sender {
    (void)sender;NSIndexSet *selection=self.table.selectedRowIndexes;
    if(!selection.count){self.statusField.stringValue=@"请先选择需要修改的行（支持多选）";return;}
    double amount;if(!numericText(self.amountField.stringValue,&amount)){self.statusField.stringValue=@"请输入有效数值";return;}
    double last=0,total=0;NSInteger mode=self.batchPicker.indexOfSelectedItem;
    for(NSUInteger i=0;i<self.events.count;i++){double at=[self.events[i][@"at"] doubleValue],gap=at-last;last=at;if([selection containsIndex:i])gap=mode==2?gap*amount:mode==1?gap+amount*self.displayUnit:amount*self.displayUnit;
        if(!isfinite(gap)||gap<0||gap>86400000000.0||(!llround(gap)&&i)){self.statusField.stringValue=@"修改会产生负值或重叠，请调整数值。";return;}total+=round(gap);}
    double old=[self.draft[@"variant"][@"timeline"][@"duration"] doubleValue];total+=old-last;
    NSAlert *a=[NSAlert new];a.messageText=@"批量修改间隔";a.informativeText=[NSString stringWithFormat:@"当前版本 %lu 个事件组；总时长 %.3f → %.3f %@。后续事件会顺延，可撤销。",(unsigned long)selection.count,old/self.displayUnit,total/self.displayUnit,self.displayUnit>1?@"毫秒":@"帧"];[a addButtonWithTitle:@"应用"];[a addButtonWithTitle:@"取消"];
    if([a runModal]==NSAlertFirstButtonReturn)[self setGaps:selection value:amount mode:self.batchPicker.indexOfSelectedItem];
}
- (void)addEvent:(id)sender {
    (void)sender;[self remember];uint64_t at=self.events.count?[self.events.lastObject[@"at"] unsignedLongLongValue]+(uint64_t)self.displayUnit:0;
    [self.events addObject:[@{@"id":NSUUID.UUID.UUIDString,@"at":@(at)} mutableCopy]];self.draft[@"variant"][@"timeline"][@"duration"]=@(at+(uint64_t)self.displayUnit);
    [self.table reloadData];[self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:self.events.count-1] byExtendingSelection:NO];[self editEvent:nil];
}
- (void)deleteEvents:(id)sender{(void)sender;if(!self.table.selectedRowIndexes.count)return;[self remember];[self.events removeObjectsAtIndexes:self.table.selectedRowIndexes];[self.table reloadData];}
- (void)move:(NSInteger)delta {
    NSInteger row=self.table.selectedRow,other=row+delta;if(row<0||other<0||other>=(NSInteger)self.events.count)return;[self remember];
    id a=self.events[(NSUInteger)row][@"at"],b=self.events[(NSUInteger)other][@"at"];[self.events exchangeObjectAtIndex:(NSUInteger)row withObjectAtIndex:(NSUInteger)other];
    self.events[(NSUInteger)row][@"at"]=a;self.events[(NSUInteger)other][@"at"]=b;[self.table reloadData];[self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)other] byExtendingSelection:NO];
}
- (void)moveUp:(id)sender{(void)sender;[self move:-1];}
- (void)moveDown:(id)sender{(void)sender;[self move:1];}
- (void)editEvent:(id)sender {
    (void)sender;NSInteger row=self.table.selectedRow;if(row<0)return;NSDictionary *e=self.events[(NSUInteger)row];
    NSAlert *a=[NSAlert new];a.messageText=@"编辑输入事件";a.informativeText=@"同一事件的按键同时改变。摇杆填写 -100 到 100；留空保留之前的值。";
    NSView *v=[[NSView alloc] initWithFrame:NSMakeRect(0,0,510,390)];NSMutableArray *down=[NSMutableArray array],*up=[NSMutableArray array];NSArray *names=MNGMacroStore.buttonNames;
    NSTextField *noteLabel=label(@"步骤说明",NSMakeRect(0,354,80,24));noteLabel.textColor=NSColor.labelColor;[v addSubview:noteLabel];NSTextField *note=field(e[@"note"]?:@"",NSMakeRect(84,350,426,26));[v addSubview:note];
    for(NSUInteger i=0;i<names.count;i++){
        CGFloat x=(i%4)*126,y=310-(i/4)*43;
        NSTextField *l=label(names[i],NSMakeRect(x,y,32,22));l.textColor=NSColor.labelColor;[v addSubview:l];
        NSButton *d=[NSButton checkboxWithTitle:@"按" target:nil action:nil];d.frame=NSMakeRect(x+32,y,43,22);d.state=[e[@"down"] containsObject:names[i]];[v addSubview:d];[down addObject:d];
        NSButton *u=[NSButton checkboxWithTitle:@"松" target:nil action:nil];u.frame=NSMakeRect(x+77,y,43,22);u.state=[e[@"up"] containsObject:names[i]];[v addSubview:u];[up addObject:u];
    }
    NSMutableArray *axes=[NSMutableArray array];NSArray *axisNames=@[@"LX",@"LY",@"RX",@"RY"];
    for(int j=0;j<4;j++){CGFloat x=j*126;NSTextField *l=label(axisNames[j],NSMakeRect(x,118,30,23));l.textColor=NSColor.labelColor;[v addSubview:l];id number=e[@"axes"][@(j).stringValue];NSTextField *f=field(number?[NSString stringWithFormat:@"%.2f",[number doubleValue]/327.67]:@"",NSMakeRect(x+32,118,80,24));[axes addObject:f];[v addSubview:f];}
    NSPopUpButton *condition=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(0,74,220,25)];[condition addItemsWithTitles:@[@"无状态条件",@"等待拉弓（BotW 1.9）",@"等待结束拉弓（BotW 1.9）"]];if(e[@"condition"])[condition selectItemAtIndex:[e[@"condition"][@"equals"] boolValue]?1:2];[v addSubview:condition];
    NSTextField *timeout=field([e[@"condition"][@"timeoutMs"] description]?:@"1000",NSMakeRect(230,74,80,25));[v addSubview:timeout];NSTextField *hint=label(@"超时毫秒",NSMakeRect(320,77,80,20));hint.textColor=NSColor.labelColor;[v addSubview:hint];
    NSPopUpButton *timeoutAction=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(0,31,180,25)];[timeoutAction addItemsWithTitles:@[@"超时停止",@"超时继续"]];[timeoutAction selectItemAtIndex:[e[@"condition"][@"onTimeout"] isEqual:@"continue"]?1:0];[v addSubview:timeoutAction];
    NSTextField *skip=field([e[@"condition"][@"skipIfFalse"] description]?:@"0",NSMakeRect(195,31,65,25));[v addSubview:skip];hint=label(@"条件为假时跳过后续条数（0=等待）",NSMakeRect(270,33,240,22));hint.textColor=NSColor.labelColor;[v addSubview:hint];
    a.accessoryView=v;[a addButtonWithTitle:@"应用"];[a addButtonWithTitle:@"取消"];if([a runModal]!=NSAlertFirstButtonReturn)return;
    NSMutableArray *d=[NSMutableArray array],*u=[NSMutableArray array];NSMutableDictionary *axis=[NSMutableDictionary dictionary];
    for(NSUInteger i=0;i<names.count;i++){if([down[i] state]&&[up[i] state]){self.statusField.stringValue=@"同一事件不能同时按下与松开相同按钮";return;}if([down[i] state])[d addObject:names[i]];if([up[i] state])[u addObject:names[i]];}
    for(int j=0;j<4;j++)if([axes[j] stringValue].length){double n;if(!numericText([axes[j] stringValue],&n)||fabs(n)>100){self.statusField.stringValue=@"摇杆范围为 -100 到 100";return;}axis[@(j).stringValue]=@((int)llround(n*327.67));}
    [self remember];NSMutableDictionary *event=self.events[(NSUInteger)row];event[@"down"]=d;event[@"up"]=u;event[@"axes"]=axis;if(note.stringValue.length)event[@"note"]=note.stringValue;else[event removeObjectForKey:@"note"];
    [event removeObjectForKey:@"condition"];
    if(condition.indexOfSelectedItem)event[@"condition"]=[@{@"key":@"bow_drawn",@"equals":@(condition.indexOfSelectedItem==1),@"timeoutMs":@(timeout.integerValue),@"onTimeout":timeoutAction.indexOfSelectedItem?@"continue":@"stop",@"skipIfFalse":@(skip.integerValue)} mutableCopy];
    [self.table reloadData];
}
- (void)clockChanged:(id)sender {
    (void)sender;NSMutableDictionary *t=self.draft[@"variant"][@"timeline"];BOOL toTime=self.clockPicker.indexOfSelectedItem==1;
    if(toTime==[t[@"unit"] isEqual:@"microsecond"])return;double fps;
    if(!numericText(self.fpsField.stringValue,&fps)||fps<1||fps>240||floor(fps)!=fps){self.statusField.stringValue=@"参考帧率必须为 1 到 240 的整数";[self.clockPicker selectItemAtIndex:toTime?0:1];return;}double scale=toTime?1e6/fps:fps/1e6;
    [self remember];for(NSMutableDictionary *e in self.events)e[@"at"]=@(llround([e[@"at"] doubleValue]*scale));
    t[@"duration"]=@(MAX(1,llround([t[@"duration"] doubleValue]*scale)));t[@"unit"]=toTime?@"microsecond":@"input_frame";t[@"referenceFps"]=@(fps);
    self.draft[@"variant"][@"repeat"][@"gap"]=@(llround([self.draft[@"variant"][@"repeat"][@"gap"] doubleValue]*scale));
    self.gapField.doubleValue=[self.draft[@"variant"][@"repeat"][@"gap"] doubleValue]/self.displayUnit;[self.table reloadData];self.statusField.stringValue=@"已转换时间基准；舍入后的重叠会在保存时提示。";
}
- (void)trim:(id)sender {
    (void)sender;NSIndexSet *selection=self.table.selectedRowIndexes;if(!selection.count)return;NSUInteger first=selection.firstIndex,last=selection.lastIndex;
    for(NSDictionary *e in self.events)if([e[@"condition"][@"skipIfFalse"] unsignedIntegerValue]){self.statusField.stringValue=@"含跳转分支的版本请先复制并移除分支，再裁剪，避免改变跳转目标。";return;}
    MacroInput initial={0};for(NSUInteger i=0;i<=first;i++){NSDictionary *e=self.events[i];initial.buttons=(initial.buttons|[MNGMacroStore buttonMask:e[@"down"]?:@[]])&~[MNGMacroStore buttonMask:e[@"up"]?:@[]];for(NSString *key in e[@"axes"])initial.axes[key.integerValue]=[e[@"axes"][key] intValue];}
    uint64_t start=[self.events[first][@"at"] unsignedLongLongValue];NSMutableArray *clipped=[NSMutableArray array];
    NSMutableDictionary *begin=[@{@"id":NSUUID.UUID.UUIDString,@"at":@0,@"down":[MNGMacroStore namesForMask:initial.buttons],@"axes":@{@"0":@(initial.axes[0]),@"1":@(initial.axes[1]),@"2":@(initial.axes[2]),@"3":@(initial.axes[3])}} mutableCopy];if(self.events[first][@"condition"])begin[@"condition"]=self.events[first][@"condition"];[clipped addObject:begin];
    MacroInput state=initial;for(NSUInteger i=first+1;i<=last;i++){NSMutableDictionary *event=[MNGMacroStore copyJSON:self.events[i]];event[@"at"]=@([event[@"at"] unsignedLongLongValue]-start);[clipped addObject:event];state.buttons=(state.buttons|[MNGMacroStore buttonMask:event[@"down"]?:@[]])&~[MNGMacroStore buttonMask:event[@"up"]?:@[]];}
    uint64_t step=self.displayUnit>1?33334:1,end=[clipped.lastObject[@"at"] unsignedLongLongValue]+step;
    [clipped addObject:[@{@"id":NSUUID.UUID.UUIDString,@"at":@(end),@"up":[MNGMacroStore namesForMask:state.buttons],@"axes":@{@"0":@0,@"1":@0,@"2":@0,@"3":@0}} mutableCopy]];
    [self remember];self.draft[@"variant"][@"timeline"][@"events"]=clipped;self.draft[@"variant"][@"timeline"][@"duration"]=@(end+step);self.draft[@"variant"][@"input"][@"ownedAxes"]=[@[@0,@1,@2,@3] mutableCopy];[self.table reloadData];self.statusField.stringValue=@"已裁剪连续选区，重建入口状态与结束释放。保存为副本可保留整段。";
}
- (void)hold:(id)sender {
    (void)sender;NSInteger row=self.table.selectedRow;if(row<0||![self.events[(NSUInteger)row][@"down"] count]){self.statusField.stringValue=@"请选择包含按下操作的事件";return;}
    NSDictionary *start=self.events[(NSUInteger)row];NSAlert *a=[NSAlert new];a.messageText=@"调整按钮按住时长";
    NSView *view=[[NSView alloc] initWithFrame:NSMakeRect(0,0,400,65)];NSPopUpButton *pick=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(0,35,180,25)];[pick addItemsWithTitles:start[@"down"]];[view addSubview:pick];NSTextField *duration=field(@"1",NSMakeRect(195,35,130,25));[view addSubview:duration];NSTextField *l=label(@"单位同列表；仅移动所选按钮的松开边沿。",NSMakeRect(0,0,400,25));l.textColor=NSColor.labelColor;[view addSubview:l];a.accessoryView=view;[a addButtonWithTitle:@"应用"];[a addButtonWithTitle:@"取消"];if([a runModal]!=NSAlertFirstButtonReturn)return;
    double number;if(!numericText(duration.stringValue,&number)){self.statusField.stringValue=@"时长无效";return;}double amount=number*self.displayUnit;if(amount<1||amount>86400000000.0){self.statusField.stringValue=@"时长无效";return;}NSString *name=pick.titleOfSelectedItem;[self remember];
    for(NSUInteger i=(NSUInteger)row+1;i<self.events.count;i++){NSMutableDictionary *e=self.events[i];if([e[@"up"] containsObject:name]){NSMutableArray *up=[e[@"up"] mutableCopy];[up removeObject:name];e[@"up"]=up;break;}}
    uint64_t at=[start[@"at"] unsignedLongLongValue]+(uint64_t)llround(amount);NSMutableDictionary *end=nil;for(NSMutableDictionary *e in self.events)if([e[@"at"] unsignedLongLongValue]==at){end=e;break;}
    if(!end){end=[@{@"id":NSUUID.UUID.UUIDString,@"at":@(at)} mutableCopy];[self.events addObject:end];}
    NSMutableArray *up=[end[@"up"] mutableCopy]?:[NSMutableArray array];[up addObject:name];end[@"up"]=up;[self.events sortUsingComparator:^NSComparisonResult(NSDictionary *x,NSDictionary *y){return [(NSNumber *)x[@"at"] compare:(NSNumber *)y[@"at"]];}];
    uint64_t length=[self.draft[@"variant"][@"timeline"][@"duration"] unsignedLongLongValue];self.draft[@"variant"][@"timeline"][@"duration"]=@(MAX(length,at+(uint64_t)self.displayUnit));[self.table reloadData];self.statusField.stringValue=@"已调整配对松开边沿；保存时检查重叠按键。";
}
- (void)timeline:(id)sender {
    (void)sender;NSAlert *a=[NSAlert new];a.messageText=@"输入时间轴";a.informativeText=@"点击顶部边界选择事件，拖动进行微调。同一事件组同时移动，可撤销。";
    NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,850,380)];scroll.hasVerticalScroller=YES;scroll.hasHorizontalScroller=YES;
    NSUInteger channels=[self.draft[@"variant"][@"input"][@"ownedButtons"] count]+[self.draft[@"variant"][@"input"][@"ownedAxes"] count];
    MNGMacroTimeline *timeline=[[MNGMacroTimeline alloc] initWithFrame:NSMakeRect(0,0,1400,MAX(170,channels*40+70))];timeline.editor=self;timeline.dragging=-1;scroll.documentView=timeline;a.accessoryView=scroll;[a runModal];[self.table reloadData];
}
- (void)quantize:(id)sender {
    (void)sender;if(self.displayUnit==1){self.statusField.stringValue=@"当前已使用整数帧计时";return;}double fps;if(!numericText(self.fpsField.stringValue,&fps)||fps<1||fps>240)return;
    NSIndexSet *selection=self.table.selectedRowIndexes.count?self.table.selectedRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0,self.events.count)];
    NSAlert *a=[NSAlert new];a.messageText=@"对齐参考采样周期";a.informativeText=[NSString stringWithFormat:@"按 %.0f FPS（每周期 %.3f 毫秒）对齐 %lu 组间隔。独立事件之间至少保留一周期，原始录制保留，可撤销。",fps,1000/fps,(unsigned long)selection.count];[a addButtonWithTitle:@"对齐"];[a addButtonWithTitle:@"取消"];if([a runModal]!=NSAlertFirstButtonReturn)return;
    [self remember];double quantum=1e6/fps;uint64_t previous=0,at=0;
    for(NSUInteger i=0;i<self.events.count;i++){NSMutableDictionary *e=self.events[i];uint64_t current=[e[@"at"] unsignedLongLongValue];double gap=(double)(current-previous);previous=current;
        if([selection containsIndex:i])gap=(i||gap>0)?MAX(1,round(gap/quantum))*quantum:0;at+=(uint64_t)llround(gap);e[@"at"]=@(at);}
    uint64_t duration=[self.draft[@"variant"][@"timeline"][@"duration"] unsignedLongLongValue];self.draft[@"variant"][@"timeline"][@"duration"]=@(at+MAX((uint64_t)llround(quantum),duration>previous?duration-previous:0));[self.table reloadData];self.statusField.stringValue=@"已显式对齐参考周期；请常速试跑确认效果。";
}
- (void)cleanSticks:(id)sender {
    (void)sender;if(![self prepare])return;NSAlert *a=[NSAlert new];a.messageText=@"摇杆死区与量化清理";a.informativeText=@"仅处理当前编辑副本的摇杆值，保留按键边沿与条件。0 表示关闭该处理；原始录制不变，可撤销。";
    NSView *v=[[NSView alloc] initWithFrame:NSMakeRect(0,0,400,70)];NSTextField *dead=field(@"8",NSMakeRect(115,40,85,25)),*step=field(@"2",NSMakeRect(115,5,85,25));
    NSTextField *l=label(@"死区百分比",NSMakeRect(0,42,110,22));l.textColor=NSColor.labelColor;[v addSubview:l];l=label(@"量化步长 %",NSMakeRect(0,7,110,22));l.textColor=NSColor.labelColor;[v addSubview:l];[v addSubview:dead];[v addSubview:step];a.accessoryView=v;[a addButtonWithTitle:@"预览"];[a addButtonWithTitle:@"取消"];if([a runModal]!=NSAlertFirstButtonReturn)return;
    double d,q;NSString *why=nil;if(!numericText(dead.stringValue,&d)||!numericText(step.stringValue,&q)){self.statusField.stringValue=@"请输入有效百分比";return;}
    NSMutableDictionary *cleaned=[MNGMacroStore cleanSticksInItem:self.draft deadZonePercent:d stepPercent:q error:&why];if(!cleaned){self.statusField.stringValue=why;return;}
    NSAlert *preview=[NSAlert new];preview.messageText=@"清理预览";preview.informativeText=[NSString stringWithFormat:@"事件组 %lu → %lu，时长不变。死区 %.2f%%，量化 %.2f%%。",(unsigned long)self.events.count,(unsigned long)[cleaned[@"variant"][@"timeline"][@"events"] count],d,q];[preview addButtonWithTitle:@"应用"];[preview addButtonWithTitle:@"取消"];if([preview runModal]!=NSAlertFirstButtonReturn)return;
    [self remember];self.draft=cleaned;[self syncDraft];self.statusField.stringValue=@"已清理当前副本；原始录制保持不变。可撤销。";
}
- (void)rerecord:(id)sender {
    (void)sender;if(!self.table.selectedRowIndexes.count||![self prepare])return;
    self.owner.recordingTarget=[MNGMacroStore copyJSON:self.draft];NSUInteger first=self.table.selectedRowIndexes.firstIndex,last=self.table.selectedRowIndexes.lastIndex;self.owner.recordingRange=NSMakeRange(first,last-first+1);
    [self.owner record:@"segment"];
}
- (void)inputChannels:(id)sender {
    (void)sender;NSAlert *a=[NSAlert new];a.messageText=@"输入与执行帧率";a.informativeText=@"勾选的轴交给玩家操作。稳帧仅在本版本运行时生效，完成或停止后恢复游戏原帧率设置。";
    NSView *v=[[NSView alloc] initWithFrame:NSMakeRect(0,0,440,120)];NSMutableArray *checks=[NSMutableArray array];NSArray *names=@[@"LX 左右移动",@"LY 前后移动",@"RX 水平视角",@"RY 垂直视角"];
    NSArray *passed=self.draft[@"variant"][@"input"][@"passthroughAxes"];
    for(int j=0;j<4;j++){NSButton *b=[NSButton checkboxWithTitle:names[j] target:nil action:nil];b.frame=NSMakeRect((j%2)*220,85-(j/2)*35,215,25);b.state=[passed containsObject:@(j)];[v addSubview:b];[checks addObject:b];}
    NSButton *steady=[NSButton checkboxWithTitle:@"执行期间保持 30 FPS（风弹建议）" target:nil action:nil];steady.frame=NSMakeRect(0,5,430,25);steady.state=[self.draft[@"variant"][@"execution"][@"fpsLimit"] intValue]==30;[v addSubview:steady];
    a.accessoryView=v;[a addButtonWithTitle:@"应用"];[a addButtonWithTitle:@"取消"];if([a runModal]!=NSAlertFirstButtonReturn)return;
    [self remember];NSMutableArray *axes=[NSMutableArray array];for(int j=0;j<4;j++)if([checks[j] state])[axes addObject:@(j)];self.draft[@"variant"][@"input"][@"passthroughAxes"]=axes;
    NSMutableDictionary *execution=[self.draft[@"variant"][@"execution"] mutableCopy]?:[NSMutableDictionary dictionary];execution[@"fpsLimit"]=steady.state?@30:@0;self.draft[@"variant"][@"execution"]=execution;
    self.statusField.stringValue=@"已设置手动输入与执行帧率；原始事件仍保留。";
}
- (BOOL)prepare {
    double fps,repeat,gap;
    if(!numericText(self.fpsField.stringValue,&fps)||fps<1||fps>240||floor(fps)!=fps||
       !numericText(self.repeatField.stringValue,&repeat)||repeat<0||repeat>1000000||floor(repeat)!=repeat||
       !numericText(self.gapField.stringValue,&gap)||gap<0||gap*self.displayUnit>86400000000.0){self.statusField.stringValue=@"请检查参考帧率、循环次数与轮间隔的范围";return NO;}
    NSMutableDictionary *v=self.draft[@"variant"];v[@"name"]=self.nameField.stringValue;
    if(!v[@"reference"])v[@"reference"]=[NSMutableDictionary dictionary];v[@"reference"][@"tips"]=[self.tipsField.stringValue componentsSeparatedByString:@"\n"];
    v[@"timeline"][@"referenceFps"]=@(self.fpsField.integerValue);v[@"repeat"][@"count"]=@(self.repeatField.integerValue);
    v[@"repeat"][@"mode"]=self.repeatField.integerValue?@"count":@"until_stopped";v[@"repeat"][@"gap"]=@(llround(self.gapField.doubleValue*self.displayUnit));
    v[@"input"][@"policy"]=@[@"merge",@"takeover",@"interrupt"][(NSUInteger)self.policyPicker.indexOfSelectedItem];
    uint64_t owned=0;NSMutableSet *axes=[NSMutableSet set];
    for(NSDictionary *event in self.events){owned|=[MNGMacroStore buttonMask:event[@"down"]?:@[]]|[MNGMacroStore buttonMask:event[@"up"]?:@[]];for(NSString *key in event[@"axes"])[axes addObject:@(key.integerValue)];}
    v[@"input"][@"ownedButtons"]=[MNGMacroStore namesForMask:owned];v[@"input"][@"ownedAxes"]=[[axes allObjects] sortedArrayUsingSelector:@selector(compare:)];
    self.owner.session.enhanced=self.enhanced.state==NSControlStateValueOn;
    v[@"enhanced"]=@(self.owner.session.enhanced);
    NSString *error=nil;if(![self.owner.session.store compile:self.draft error:&error]){self.statusField.stringValue=[@"无法保存：" stringByAppendingString:error];return NO;}return YES;
}
- (void)save:(id)sender {
    (void)sender;if(![self prepare])return;MNGMacroStore *store=self.owner.session.store;
    NSString *identity=self.draft[@"variant"][@"id"];NSUInteger index=[store.items indexOfObjectPassingTest:^BOOL(NSDictionary *obj,NSUInteger i,BOOL *stop){(void)i;(void)stop;return [obj[@"variant"][@"id"] isEqual:identity];}];
    NSMutableDictionary *item=[MNGMacroStore copyJSON:self.draft];
    if([item[@"variant"][@"source"] hasPrefix:@"builtin"]){if(index!=NSNotFound&&[item[@"variant"][@"name"] isEqual:store.items[index][@"variant"][@"name"]])item[@"variant"][@"name"]=[item[@"variant"][@"name"] stringByAppendingString:@" · 我的配置"];item[@"variant"][@"id"]=NSUUID.UUID.UUIDString;item[@"variant"][@"source"]=@"user";index=NSNotFound;}
    if(index==NSNotFound){[store.items addObject:item];self.owner.selected=(NSInteger)store.items.count-1;}else store.items[index]=item;
    BOOL ok=[store checkpoint:item];if(ok){self.draft=[MNGMacroStore copyJSON:item];[self.owner rebuild];}
    self.statusField.stringValue=ok?@"已保存独立版本与历史修订":[@"未保存：" stringByAppendingString:store.lastError];
}
- (void)run:(id)sender{(void)sender;if(![self prepare])return;NSDictionary *item=[MNGMacroStore copyJSON:self.draft];[self.owner closeEditor];[self.owner.session run:item];}
- (void)close:(id)sender{(void)sender;[self.owner closeEditor];}
- (void)pin:(id)sender {
    (void)sender;NSString *identity=self.draft[@"variant"][@"id"];NSMutableArray *pins=[self.owner.session.store.preferences[@"pinned"] mutableCopy]?:[NSMutableArray array];
    if([pins containsObject:identity])[pins removeObject:identity];else if(pins.count<3)[pins addObject:identity];else{self.statusField.stringValue=@"最多固定三个悬浮按钮，请先取消一个。";return;}
    self.owner.session.store.preferences[@"pinned"]=pins;[self.owner rebuild];[self.owner persist];self.statusField.stringValue=@"悬浮按钮已更新，按钮绑定此完整配置版本。";
}
- (void)defaultVariant:(id)sender{(void)sender;NSMutableDictionary *p=self.owner.session.store.preferences;if([p[@"startupDefault"] isEqual:self.draft[@"variant"][@"id"]]){[p removeObjectForKey:@"startupDefault"];self.statusField.stringValue=@"已恢复启动时选择上次版本。";}else{p[@"startupDefault"]=self.draft[@"variant"][@"id"];self.statusField.stringValue=@"下次启动默认选择此版本；再次选择此项可取消。";}[self.owner persist];}
- (void)moveVariant:(NSInteger)delta {
    NSMutableArray *items=self.owner.session.store.items;NSInteger index=-1,other=-1;
    for(NSUInteger i=0;i<items.count;i++)if([items[i][@"variant"][@"id"] isEqual:self.draft[@"variant"][@"id"]]){index=(NSInteger)i;break;}
    for(NSInteger i=index+delta;index>=0&&i>=0&&i<(NSInteger)items.count;i+=delta)if([items[(NSUInteger)i][@"macroId"] isEqual:self.draft[@"macroId"]]){other=i;break;}
    if(other<0)return;[items exchangeObjectAtIndex:(NSUInteger)index withObjectAtIndex:(NSUInteger)other];self.owner.selected=other;[self.owner rebuild];[self.owner persist];self.statusField.stringValue=@"已调整同组版本顺序。";
}
- (void)variantUp:(id)sender{(void)sender;[self moveVariant:-1];}
- (void)variantDown:(id)sender{(void)sender;[self moveVariant:1];}
- (void)duplicate:(id)sender {
    (void)sender;if(![self prepare])return;NSMutableDictionary *item=[MNGMacroStore copyJSON:self.draft];item[@"variant"][@"id"]=NSUUID.UUID.UUIDString;item[@"variant"][@"name"]=[item[@"variant"][@"name"] stringByAppendingString:@" · 副本"];item[@"variant"][@"source"]=@"user";
    [self.owner.session.store.items addObject:item];self.owner.selected=(NSInteger)self.owner.session.store.items.count-1;BOOL ok=[self.owner.session.store checkpoint:item];[self.owner rebuild];[self loadItem:item];if(!ok)self.statusField.stringValue=[@"未保存：" stringByAppendingString:self.owner.session.store.lastError];
}
- (void)newMacro:(id)sender {
    (void)sender;NSMutableDictionary *item=[MNGMacroStore copyJSON:self.owner.session.store.items.firstObject];
    if(!item)return;item[@"macroId"]=NSUUID.UUID.UUIDString;item[@"name"]=@"我的指令集";item[@"variant"][@"id"]=NSUUID.UUID.UUIDString;item[@"variant"][@"name"]=@"新配置";item[@"variant"][@"source"]=@"user";
    NSMutableArray *blankEvents=[NSMutableArray arrayWithObject:[@{@"id":NSUUID.UUID.UUIDString,@"at":@0} mutableCopy]];
    item[@"variant"][@"timeline"]=[@{@"unit":@"input_frame",@"referenceFps":@30,@"duration":@30,@"events":blankEvents} mutableCopy];
    item[@"variant"][@"input"]=[@{@"policy":@"takeover",@"ownedButtons":[NSMutableArray array],@"ownedAxes":[NSMutableArray array]} mutableCopy];
    item[@"variant"][@"reference"]=[@{@"tips":[@[@"添加输入事件，再设置按下、松开与摇杆。"] mutableCopy]} mutableCopy];
    item[@"variant"][@"repeat"]=[@{@"mode":@"count",@"count":@1,@"gap":@1} mutableCopy];
    [self.owner.session.store.items addObject:item];self.owner.selected=(NSInteger)self.owner.session.store.items.count-1;BOOL ok=[self.owner.session.store checkpoint:item];[self.owner rebuild];[self loadItem:item];if(!ok)self.statusField.stringValue=[@"未保存：" stringByAppendingString:self.owner.session.store.lastError];
}
- (void)deleteVariant:(id)sender {
    (void)sender;NSAlert *a=[NSAlert new];a.messageText=@"删除当前配置版本？";a.informativeText=@"历史修订和试跑快照保留。";[a addButtonWithTitle:@"删除"];[a addButtonWithTitle:@"取消"];if([a runModal]!=NSAlertFirstButtonReturn)return;
    MNGMacroStore *store=self.owner.session.store;NSString *identity=self.draft[@"variant"][@"id"];
    NSIndexSet *indexes=[store.items indexesOfObjectsPassingTest:^BOOL(NSDictionary *obj,NSUInteger i,BOOL *stop){(void)i;(void)stop;return [obj[@"variant"][@"id"] isEqual:identity];}];
    if(store.items.count<=indexes.count){self.statusField.stringValue=@"请至少保留一个配置";return;}
    NSMutableArray *hidden=[store.preferences[@"hiddenBuiltins"] mutableCopy]?:[NSMutableArray array];
    [indexes enumerateIndexesUsingBlock:^(NSUInteger i,BOOL *stop){(void)stop;if([store.items[i][@"variant"][@"source"] hasPrefix:@"builtin"])[hidden addObject:store.items[i][@"variant"][@"id"]];}];store.preferences[@"hiddenBuiltins"]=hidden;
    NSMutableArray *pins=[store.preferences[@"pinned"] mutableCopy]?:[NSMutableArray array];[pins removeObject:identity];store.preferences[@"pinned"]=pins;[store.preferences[@"variantBindings"] removeObjectForKey:identity];if([store.preferences[@"startupDefault"] isEqual:identity])[store.preferences removeObjectForKey:@"startupDefault"];
    [store.items removeObjectsAtIndexes:indexes];[store save];self.owner.selected=0;[self.owner rebuild];[self loadItem:self.owner.selectedItem];
}
- (void)import:(id)sender{(void)sender;NSOpenPanel *p=[NSOpenPanel openPanel];p.allowedFileTypes=@[@"json"];if([p runModal]!=NSModalResponseOK)return;BOOL ok=[self.owner.session.store importData:[NSData dataWithContentsOfURL:p.URL]];self.statusField.stringValue=ok?@"已导入为独立版本":self.owner.session.store.lastError;[self.owner rebuild];}
- (void)export:(id)sender{(void)sender;if(![self prepare])return;NSSavePanel *p=[NSSavePanel savePanel];p.nameFieldStringValue=@"macro.json";if([p runModal]!=NSModalResponseOK)return;NSError *error=nil;BOOL ok=[[self.owner.session.store exportItems:@[self.draft]] writeToURL:p.URL options:NSDataWritingAtomic error:&error];self.statusField.stringValue=ok?@"已导出当前版本":error.localizedDescription;}
- (void)restore:(id)sender {
    (void)sender;NSOpenPanel *p=[NSOpenPanel openPanel];p.allowedFileTypes=@[@"json"];p.directoryURL=[NSURL fileURLWithPath:[self.owner.session.store.directory stringByAppendingPathComponent:@"history"]];if([p runModal]!=NSModalResponseOK)return;
    id root=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:p.URL] options:NSJSONReadingMutableContainers error:nil];NSDictionary *item=[root isKindOfClass:NSArray.class]?[root firstObject]:nil;NSString *error=nil;
    if(![self.owner.session.store compile:item error:&error]){self.statusField.stringValue=error;return;}
    if(![item[@"variant"][@"id"] isEqual:self.draft[@"variant"][@"id"]]){self.statusField.stringValue=@"请选择当前配置的历史修订；其他版本请使用导入。";return;}
    [self remember];self.draft=[MNGMacroStore copyJSON:item];[self syncDraft];self.statusField.stringValue=@"历史内容已载入；保存后创建新修订，可撤销。";
}
- (void)compare:(id)sender {
    (void)sender;if(![self prepare])return;NSMutableArray *others=[NSMutableArray array];for(NSDictionary *item in self.owner.session.store.items)if([item[@"macroId"] isEqual:self.draft[@"macroId"]])[others addObject:item];
    NSAlert *a=[NSAlert new];a.messageText=@"比较同一指令集的版本";NSPopUpButton *pick=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(0,0,420,28)];for(NSDictionary *item in others)[pick addItemWithTitle:item[@"variant"][@"name"]];a.accessoryView=pick;[a addButtonWithTitle:@"比较"];[a addButtonWithTitle:@"取消"];if([a runModal]!=NSAlertFirstButtonReturn||!others.count)return;
    NSDictionary *other=others[(NSUInteger)pick.indexOfSelectedItem][@"variant"];NSArray *events=other[@"timeline"][@"events"];NSMutableString *text=[NSMutableString stringWithFormat:@"当前：%@\n比较：%@\n",self.nameField.stringValue,other[@"name"]];
    for(NSUInteger i=0;i<MAX(self.events.count,events.count);i++){NSMutableDictionary *left=i<self.events.count?[self.events[i] mutableCopy]:nil,*right=i<events.count?[events[i] mutableCopy]:nil;[left removeObjectForKey:@"id"];[right removeObjectForKey:@"id"];if(![left isEqual:right])[text appendFormat:@"\n步骤 %lu\n  %@ @ %@\n  %@ @ %@\n",(unsigned long)i+1,left?eventText(left):@"无",left[@"at"]?:@"-",right?eventText(right):@"无",right[@"at"]?:@"-"];}
    [text appendFormat:@"\n当前循环：%@\n比较循环：%@\n当前参考条件：%@\n比较参考条件：%@\n当前计时：%@ / %@ FPS\n比较计时：%@ / %@ FPS",self.draft[@"variant"][@"repeat"],other[@"repeat"],self.draft[@"variant"][@"reference"],other[@"reference"],self.draft[@"variant"][@"timeline"][@"unit"],self.draft[@"variant"][@"timeline"][@"referenceFps"],other[@"timeline"][@"unit"],other[@"timeline"][@"referenceFps"]];
    [text appendFormat:@"\n当前执行设置：%@\n比较执行设置：%@",self.draft[@"variant"][@"execution"]?:@{@"fpsLimit":@0},other[@"execution"]?:@{@"fpsLimit":@0}];
    NSAlert *result=[NSAlert new];result.messageText=@"版本差异";NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,580,360)];scroll.hasVerticalScroller=YES;NSTextView *view=[[NSTextView alloc] initWithFrame:scroll.bounds];view.editable=NO;view.string=text;scroll.documentView=view;result.accessoryView=scroll;[result runModal];
}
- (void)bindings:(id)sender {
    (void)sender;NSAlert *a=[NSAlert new];a.messageText=@"快捷键与手柄触发";a.informativeText=@"默认 F7 按住呼出指针，F8 执行，F9 停止，F10 录制，F11/F12 切版本。可重绑；手柄组合使用 Switch 逻辑按钮名称。";
    NSView *v=[[NSView alloc] initWithFrame:NSMakeRect(0,0,440,118)];NSPopUpButton *actions=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(0,83,260,28)];[actions addItemsWithTitles:@[@"呼出操作栏",@"执行当前版本",@"停止",@"录制",@"上一版本",@"下一版本",@"直接执行本配置版本"]];[v addSubview:actions];
    NSTextField *pad=field(@"",NSMakeRect(0,45,440,25));pad.placeholderString=@"手柄组合，例如 L3+R3；留空关闭（直接版本仅键盘）";[v addSubview:pad];
    NSButton *hold=[NSButton checkboxWithTitle:@"执行键采用按住模式，松开即停止（键盘与手柄）" target:nil action:nil];hold.frame=NSMakeRect(0,5,440,25);hold.state=[self.owner.session.store.preferences[@"holdToRun"] boolValue];[v addSubview:hold];
    a.accessoryView=v;[a addButtonWithTitle:@"录入键盘快捷键"];[a addButtonWithTitle:@"仅保存手柄"];[a addButtonWithTitle:@"取消"];
    NSModalResponse response=[a runModal];if(response==NSAlertThirdButtonReturn)return;NSArray *names=pad.stringValue.length?[[pad.stringValue.uppercaseString stringByReplacingOccurrencesOfString:@" " withString:@""] componentsSeparatedByString:@"+"]:@[];
    for(NSString *name in names)if(![MNGMacroStore.buttonNames containsObject:name]){self.statusField.stringValue=@"手柄按钮名称无效";return;}
    self.owner.session.store.preferences[@"holdToRun"]=@(hold.state==NSControlStateValueOn);
    extern void mng_macros_hold_mode(int);mng_macros_hold_mode(hold.state==NSControlStateValueOn);
    NSArray *actionNames=@[@"palette",@"run",@"stop",@"record",@"previous",@"next"];
    if(actions.indexOfSelectedItem==6){if(response==NSAlertFirstButtonReturn)self.owner.bindingAction=[@"variant:" stringByAppendingString:self.draft[@"variant"][@"id"]];[self.owner persist];return;}
    NSString *actionName=actionNames[(NSUInteger)actions.indexOfSelectedItem];
    NSMutableDictionary *padBindings=self.owner.session.store.preferences[@"padBindings"];if(!padBindings){padBindings=[NSMutableDictionary dictionary];self.owner.session.store.preferences[@"padBindings"]=padBindings;}padBindings[actionName]=names;
    mng_macros_update_pad((int)actions.indexOfSelectedItem,[MNGMacroStore buttonMask:names]);[self.owner persist];
    if(response==NSAlertFirstButtonReturn){self.owner.bindingAction=@[@"palette",@"run",@"stop",@"record",@"previous",@"next"][(NSUInteger)actions.indexOfSelectedItem];self.statusField.stringValue=@"请按新快捷键；Esc 取消。已占用的游戏按键会拒绝绑定。";}
}
- (void)appearance:(id)sender {
    (void)sender;NSAlert *a=[NSAlert new];a.messageText=@"悬浮栏外观与最近片段缓存";NSView *v=[[NSView alloc] initWithFrame:NSMakeRect(0,0,400,105)];
    NSSlider *opacity=[NSSlider sliderWithValue:self.owner.bar.alphaValue minValue:0.25 maxValue:1 target:nil action:nil];opacity.frame=NSMakeRect(0,72,270,25);[v addSubview:opacity];
    NSPopUpButton *size=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(280,72,110,25)];[size addItemsWithTitles:@[@"紧凑",@"标准",@"大号"]];[size selectItemAtIndex:[self.owner.session.store.preferences[@"size"] integerValue]];[v addSubview:size];
    NSButton *cache=[NSButton checkboxWithTitle:@"启用最近 30 秒输入缓存" target:nil action:nil];cache.frame=NSMakeRect(0,36,380,25);cache.state=self.owner.session.cacheEnabled;[v addSubview:cache];
    NSButton *gyro=[NSButton checkboxWithTitle:@"录制和宏执行时关闭体感（结束后恢复）" target:nil action:nil];gyro.frame=NSMakeRect(0,2,390,25);gyro.state=[self.owner.session.store.preferences[@"disableGyro"] boolValue];[v addSubview:gyro];
    a.accessoryView=v;[a addButtonWithTitle:@"应用"];[a addButtonWithTitle:@"取消"];if([a runModal]!=NSAlertFirstButtonReturn)return;
    self.owner.session.store.preferences[@"opacity"]=@(opacity.doubleValue);self.owner.session.store.preferences[@"size"]=@(size.indexOfSelectedItem);self.owner.session.store.preferences[@"disableGyro"]=@(gyro.state==NSControlStateValueOn);mng_macros_suppress_gyro(gyro.state==NSControlStateValueOn);self.owner.session.cacheEnabled=cache.state==NSControlStateValueOn;[self.owner rebuild];[self.owner persist];
}
- (void)recent:(id)sender{(void)sender;NSAlert *a=[NSAlert new];a.messageText=@"保存最近操作";NSPopUpButton *pick=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(0,0,280,28)];[pick addItemsWithTitles:@[@"最近 10 秒",@"最近 20 秒",@"最近 30 秒"]];[pick selectItemAtIndex:2];a.accessoryView=pick;[a addButtonWithTitle:@"保存片段"];[a addButtonWithTitle:@"取消"];if([a runModal]!=NSAlertFirstButtonReturn)return;NSMutableDictionary *item=[self.owner.session recent:(pick.indexOfSelectedItem+1)*10];if(!item){self.statusField.stringValue=self.owner.session.message;return;}[self.owner.session.store.items addObject:item];self.owner.selected=(NSInteger)self.owner.session.store.items.count-1;BOOL ok=[self.owner.session.store checkpoint:item];[self.owner rebuild];[self loadItem:item];if(!ok)self.statusField.stringValue=self.owner.session.store.lastError;}
- (void)markTrial:(id)sender {
    (void)sender;NSString *dir=[self.owner.session.store.directory stringByAppendingPathComponent:@"trials"];NSArray *files=[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil];
    NSString *latest=nil;NSDate *date=nil;for(NSString *f in files){NSString *p=[dir stringByAppendingPathComponent:f];NSDate *d=[NSFileManager.defaultManager attributesOfItemAtPath:p error:nil][NSFileModificationDate];if(!date||[d compare:date]==NSOrderedDescending){date=d;latest=p;}}
    if(!latest){self.statusField.stringValue=@"尚无已结束的试跑";return;}
    NSAlert *a=[NSAlert new];a.messageText=@"标记最近一次试跑";NSTextField *note=field(@"",NSMakeRect(0,0,420,26));note.placeholderString=@"失败原因或调参备注";a.accessoryView=note;[a addButtonWithTitle:@"成功"];[a addButtonWithTitle:@"失败"];[a addButtonWithTitle:@"未判断"];
    NSInteger result=[a runModal]-NSAlertFirstButtonReturn;NSMutableDictionary *trial=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:latest] options:NSJSONReadingMutableContainers error:nil];trial[@"result"]=@[@"success",@"failure",@"unjudged"][(NSUInteger)MAX(0,MIN(2,result))];trial[@"note"]=note.stringValue;
    [[NSJSONSerialization dataWithJSONObject:trial options:NSJSONWritingPrettyPrinted error:nil] writeToFile:latest options:NSDataWritingAtomic error:nil];self.statusField.stringValue=@"已记录人工结果与备注，配置快照保留。";
}
- (void)folder:(id)sender{(void)sender;[NSFileManager.defaultManager createDirectoryAtPath:self.owner.session.store.directory withIntermediateDirectories:YES attributes:nil error:nil];[NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:self.owner.session.store.directory]];}
@end

@implementation MNGMacroUI
- (NSDictionary *)selectedItem{return self.selected>=0&&self.selected<(NSInteger)self.session.store.items.count?self.session.store.items[(NSUInteger)self.selected]:nil;}
- (NSArray *)pinnedItems {NSMutableArray *items=[NSMutableArray array];for(NSString *identity in self.session.store.preferences[@"pinned"])for(NSDictionary *item in self.session.store.items)if([item[@"variant"][@"id"] isEqual:identity]){[items addObject:item];break;}return items;}
- (void)message:(NSString *)message{self.session.message=message;self.status.stringValue=message?:@"";}
- (void)persist {
    self.session.store.preferences[@"selected"]=self.selectedItem[@"variant"][@"id"]?:@"";self.session.store.preferences[@"toolsExpanded"]=@(self.toolsExpanded);
    NSSize s=self.host.bounds.size;self.session.store.preferences[@"x"]=@(self.bar.frame.origin.x/MAX(1,s.width-self.bar.frame.size.width));self.session.store.preferences[@"y"]=@(self.bar.frame.origin.y/MAX(1,s.height-self.bar.frame.size.height));
    if(![self.session.store save])[self message:self.session.store.lastError];
}
- (NSString *)titleForItem:(NSDictionary *)item {
    NSString *name=item[@"name"]?:@"宏",*variant=item[@"variant"][@"name"];
    return [NSString stringWithFormat:@"%@ · %@",name,variant];
}
- (NSButton *)actionForItem:(NSDictionary *)item frame:(NSRect)frame {
    NSUInteger sameGroup=0;for(NSDictionary *candidate in self.session.store.items)if([candidate[@"macroId"] isEqual:item[@"macroId"]])sameGroup++;
    NSString *title=item[@"variant"][@"buttonTitle"]?:(sameGroup==1?item[@"name"]:[self titleForItem:item]);NSButton *b=button(title,self,@selector(runPreset:),frame);
    b.tag=(NSInteger)[self.session.store.items indexOfObjectIdenticalTo:(NSMutableDictionary *)item];b.identifier=item[@"variant"][@"id"];
    b.cell.lineBreakMode=NSLineBreakByTruncatingTail;b.toolTip=[NSString stringWithFormat:@"%@\n%@",[self titleForItem:item],[item[@"variant"][@"reference"][@"tips"] componentsJoinedByString:@"\n"]?:@""];
    return b;
}
- (void)rebuild {
    [self.bar removeFromSuperview];self.variants=nil;self.speeds=nil;
    NSArray *pins=self.pinnedItems;NSMutableArray *other=[NSMutableArray array];
    for(NSDictionary *item in self.session.store.items)if(![pins containsObject:item])[other addObject:item];
    CGFloat width=480,y=32;NSUInteger rows=(other.count+2)/3;
    if(pins.count)y+=38;
    CGFloat gridHeight=MIN(2,rows)*34;
    if(other.count)y+=18+gridHeight+6;
    CGFloat toolsY=y;if(self.toolsExpanded)y+=78;CGFloat height=y+25;
    self.paletteSize=NSMakeSize(width,height);CGFloat scale=1+0.15*[self.session.store.preferences[@"size"] integerValue];
    self.bar=[[MNGMacroBar alloc] initWithFrame:NSMakeRect(0,0,MIN(self.host.bounds.size.width,width*scale),MIN(self.host.bounds.size.height,height*scale))];self.bar.bounds=NSMakeRect(0,0,width,height);self.bar.owner=self;self.bar.wantsLayer=YES;self.bar.layer.cornerRadius=14;
    self.bar.layer.backgroundColor=[NSColor colorWithCalibratedRed:0.035 green:0.07 blue:0.09 alpha:0.94].CGColor;self.bar.alphaValue=[self.session.store.preferences[@"opacity"] doubleValue]?:0.88;
    self.bar.hidden=[self.session.store.preferences[@"paletteHidden"] boolValue];
    CGFloat x=[self.session.store.preferences[@"x"] doubleValue],py=[self.session.store.preferences[@"y"] doubleValue];self.bar.frameOrigin=NSMakePoint(fmax(0,(self.host.bounds.size.width-self.bar.frame.size.width)*x),fmax(0,(self.host.bounds.size.height-self.bar.frame.size.height)*py));
    self.bar.autoresizingMask=NSViewMaxXMargin|NSViewMaxYMargin;
    [self.bar addSubview:label(@"快捷指令",NSMakeRect(12,7,130,22))];
    [self.bar addSubview:button(self.toolsExpanded?@"收起管理 ▴":@"录制 / 管理 ▾",self,@selector(collapse:),NSMakeRect(244,4,134,25))];
    [self.bar addSubview:button(@"■ 停止",self,@selector(stop:),NSMakeRect(384,4,84,25))];
    for(NSUInteger i=0;i<pins.count;i++)[self.bar addSubview:[self actionForItem:pins[i] frame:NSMakeRect(12+i*154,33,148,30)]];
    if(other.count){
        CGFloat top=32+(pins.count?38:0);[self.bar addSubview:label(@"其他预设",NSMakeRect(12,top,130,18))];
        NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(12,top+18,456,gridHeight)];scroll.hasVerticalScroller=rows>2;scroll.scrollerStyle=NSScrollerStyleOverlay;scroll.drawsBackground=NO;
        CGFloat contentWidth=456-(rows>2?18:0),columnWidth=(contentWidth-12)/3;MNGMacroGrid *grid=[[MNGMacroGrid alloc] initWithFrame:NSMakeRect(0,0,contentWidth,rows*34)];
        for(NSUInteger i=0;i<other.count;i++)[grid addSubview:[self actionForItem:other[i] frame:NSMakeRect((i%3)*(columnWidth+6),(i/3)*34,columnWidth,30)]];
        scroll.documentView=grid;[self.bar addSubview:scroll];
    }
    self.selected=MAX(0,MIN(self.selected,(NSInteger)self.session.store.items.count-1));
    if(self.toolsExpanded){
        self.variants=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(12,toolsY+2,326,26)];
        for(NSDictionary *item in self.session.store.items){[self.variants addItemWithTitle:[self titleForItem:item]];self.variants.lastItem.toolTip=[item[@"variant"][@"reference"][@"tips"] componentsJoinedByString:@"\n"];}
        if(self.variants.numberOfItems)[self.variants selectItemAtIndex:self.selected];self.variants.target=self;self.variants.action=@selector(select:);[self.bar addSubview:self.variants];
        [self.bar addSubview:button(@"编辑配置…",self,@selector(edit:),NSMakeRect(344,toolsY+2,124,26))];
        [self.bar addSubview:button(@"● 录制",self,@selector(record:),NSMakeRect(12,toolsY+36,110,28))];
        [self.bar addSubview:label(@"录制倍率",NSMakeRect(132,toolsY+41,66,22))];
        self.speeds=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(202,toolsY+36,124,28)];[self.speeds addItemsWithTitles:@[@"1×",@"0.5×",@"0.25×",@"0.1×"]];[self.speeds selectItemAtIndex:MIN(3,[self.session.store.preferences[@"speedIndex"] integerValue])];self.speeds.target=self;self.speeds.action=@selector(speed:);[self.bar addSubview:self.speeds];
    }
    self.status=label(self.session.message.length?self.session.message:@"点击按钮执行 · 按住呼出键使用指针",NSMakeRect(12,height-24,width-24,22));[self.bar addSubview:self.status];
    self.session.store.preferences[@"selected"]=self.selectedItem[@"variant"][@"id"]?:@"";
    [self.host addSubview:self.bar];if(self.editor.superview)[self.host addSubview:self.editorScroll positioned:NSWindowAbove relativeTo:self.bar];
}
- (void)runPreset:(NSButton *)sender {
    if(self.editor.superview){self.editor.statusField.stringValue=@"请先保存并关闭编辑器，再执行预设。";return;}
    if(sender.tag<0||sender.tag>=(NSInteger)self.session.store.items.count)return;
    self.selected=sender.tag;[self persist];[self run:nil];
}
- (void)select:(id)sender{(void)sender;if(self.editor.superview){[self.variants selectItemAtIndex:self.selected];self.editor.statusField.stringValue=@"请先保存并关闭编辑器，再切换版本。";return;}self.selected=self.variants.indexOfSelectedItem;[self persist];}
- (void)speed:(id)sender{(void)sender;self.session.store.preferences[@"speedIndex"]=@(self.speeds.indexOfSelectedItem);[self persist];}
- (void)collapse:(id)sender{(void)sender;self.toolsExpanded=!self.toolsExpanded;[self rebuild];[self persist];}
- (void)edit:(id)sender{(void)sender;[self openEditor];}
- (void)runPinned:(NSButton *)sender {if(self.editor.superview){self.editor.statusField.stringValue=@"请先保存并关闭编辑器，再执行悬浮按钮。";return;}NSArray *pins=self.pinnedItems;if(sender.tag<0||sender.tag>=(NSInteger)pins.count)return;self.selected=(NSInteger)[self.session.store.items indexOfObjectIdenticalTo:pins[(NSUInteger)sender.tag]];[self rebuild];[self persist];[self run:nil];}
- (void)refreshPointer{mng_macros_set_pointer(((self.paletteHeld&&!self.bar.hidden)||self.editor.superview!=nil)&&self.host.window.isKeyWindow);if(self.pointerChanged)self.pointerChanged();}
- (void)openEditor {
    if(self.editor.superview)return;[self.session stop:@"编辑中"];
    if(self.session.recording)[self finishRecording];
    runtime_input_clear_window();runtime_gamepad_text_capture(1);
    CGFloat w=MIN(960,self.host.bounds.size.width-16),h=MIN(700,self.host.bounds.size.height-16);
    self.editorScroll=[[NSScrollView alloc] initWithFrame:NSMakeRect((self.host.bounds.size.width-w)/2,(self.host.bounds.size.height-h)/2,w,h)];self.editorScroll.hasVerticalScroller=YES;self.editorScroll.hasHorizontalScroller=YES;
    self.editor=[[MNGMacroEditor alloc] initWithFrame:NSMakeRect(0,0,960,700)];self.editor.owner=self;self.editor.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];[self.editor build];NSDictionary *item=[self.workingDraft[@"variant"][@"id"] isEqual:self.selectedItem[@"variant"][@"id"]]?self.workingDraft:self.selectedItem;[self.editor loadItem:item?:@{}];self.editorScroll.documentView=self.editor;[self.host addSubview:self.editorScroll];[self refreshPointer];
}
- (void)closeEditor{if(self.editor){[self.editor prepare];self.workingDraft=[MNGMacroStore copyJSON:self.editor.draft];[self persist];}[self.editorScroll removeFromSuperview];self.editorScroll=nil;self.editor=nil;runtime_gamepad_text_capture(0);[self.host.window makeFirstResponder:self.host];[self refreshPointer];}
- (void)run:(id)sender{(void)sender;if(self.editor.superview){[self.editor run:nil];return;}if(self.session.recording||self.armedUntil){[self message:@"请先停止录制"];return;}NSDictionary *stats=self.session.statistics;
    if([stats[@"status"] intValue]==MACRO_RUNNING&&[self.session.runningItem[@"variant"][@"id"] isEqual:self.selectedItem[@"variant"][@"id"]]){[self stop:nil];return;}
    [self.session run:self.selectedItem];[self message:self.session.message];
}
- (void)stop:(id)sender{(void)sender;self.armedUntil=0;self.holdingRun=NO;if(self.session.recording)[self finishRecording];[self.session stop:@"已停止"];}
- (void)finishRecording {
    NSMutableDictionary *item=[self.session finishRecording];if(item){
        if(self.recordingTarget){NSString *why=nil;NSMutableDictionary *merged=[MNGMacroStore replaceEvents:self.recordingRange inItem:self.recordingTarget withRecording:item error:&why];if(merged)item=merged;else self.session.message=[NSString stringWithFormat:@"片段重录已单独保留：%@",why];}
        [self.session.store.items addObject:item];self.selected=(NSInteger)self.session.store.items.count-1;if(![self.session.store checkpoint:item])self.session.message=[@"录制草稿未保存：" stringByAppendingString:self.session.store.lastError];[self rebuild];
    }self.recordingTarget=nil;
}
- (void)record:(id)sender {
    if(self.session.recording){[self finishRecording];return;}if(self.armedUntil){self.armedUntil=0;[self message:@"录制倒计时已取消"];return;}
    if(![sender isEqual:@"segment"])self.recordingTarget=nil;
    [self closeEditor];[self.session stop:@"录制准备"];self.armedUntil=NSDate.timeIntervalSinceReferenceDate+3;[self message:@"3 秒后开始录制，按录制或停止快捷键结束"]; 
}
- (void)tick {
    [self.session poll];int request=mng_macros_take_pad_request();
    if(request==1){if(self.editor.superview)[self closeEditor];else[self openEditor];}else if(request>1)[self perform:@[@"palette",@"run",@"stop",@"record",@"previous",@"next"][(NSUInteger)request-1]];
    if(self.armedUntil){double remaining=self.armedUntil-NSDate.timeIntervalSinceReferenceDate;
        if(remaining<=0&&!self.paletteHeld){self.armedUntil=0;NSInteger index=[self.session.store.preferences[@"speedIndex"] integerValue];double speeds[]={1,0.5,0.25,0.1};[self.session beginRecording:speeds[MAX(0,MIN(3,index))]];}
        else if(remaining<=0)[self message:@"松开呼出键后开始录制"];
        else [self message:[NSString stringWithFormat:@"%.0f 秒后录制 · 停止键取消",ceil(remaining)]];
    }
    NSDictionary *stats=self.session.statistics;
    if(self.session.recording&&![stats[@"recordActive"] boolValue])[self finishRecording];
    if([stats[@"status"] intValue]==MACRO_RUNNING){double reference=[self.session.runningItem[@"variant"][@"timeline"][@"referenceFps"] doubleValue],actual=[stats[@"observedFps"] doubleValue];BOOL frames=[self.session.runningItem[@"variant"][@"timeline"][@"unit"] isEqual:@"input_frame"];NSString *warning=frames&&reference&&actual&&fabs(reference-actual)>reference*0.15?[NSString stringWithFormat:@" · 参考%.0f/当前%.0f FPS",reference,actual]:@"";self.status.stringValue=[NSString stringWithFormat:@"%@ · %lu/%lu 步 · 第 %lu 轮%@",self.session.runningItem[@"variant"][@"name"],(unsigned long)[stats[@"step"] unsignedIntegerValue],(unsigned long)[stats[@"steps"] unsignedIntegerValue],(unsigned long)[stats[@"cycle"] unsignedIntegerValue]+1,warning];}
    else if(self.session.recording)self.status.stringValue=[NSString stringWithFormat:@"录制中 · %@ 个输入变化 · 停止键结束",stats[@"samples"]];
    else self.status.stringValue=self.session.message;
    if(self.session.store.lastError.length){NSString *warning=[@"未保存：" stringByAppendingString:self.session.store.lastError];self.status.stringValue=warning;if(self.editor.superview)self.editor.statusField.stringValue=warning;}
    NSSize size=self.host.bounds.size;NSRect f=self.bar.frame;CGFloat scale=1+0.15*[self.session.store.preferences[@"size"] integerValue];NSSize logical=self.paletteSize;f.size=NSMakeSize(fmin(size.width,logical.width*scale),fmin(size.height,logical.height*scale));f.origin.x=fmax(0,fmin(f.origin.x,size.width-f.size.width));f.origin.y=fmax(0,fmin(f.origin.y,size.height-f.size.height));self.bar.frame=f;self.bar.bounds=NSMakeRect(0,0,logical.width,logical.height);
    if(self.editor.superview){NSSize s=NSMakeSize(fmax(100,fmin(960,size.width-16)),fmax(100,fmin(700,size.height-16)));self.editorScroll.frame=NSMakeRect((size.width-s.width)/2,(size.height-s.height)/2,s.width,s.height);}
}
- (void)perform:(NSString *)action {
    if([action isEqual:@"run"])[self run:nil];else if([action isEqual:@"stop"])[self stop:nil];else if([action isEqual:@"record"])[self record:nil];
    else if([action isEqual:@"previous"]||[action isEqual:@"next"]){if(self.editor.superview){self.editor.statusField.stringValue=@"请先保存并关闭编辑器，再切换版本。";return;}NSInteger count=(NSInteger)self.session.store.items.count;NSString *group=self.selectedItem[@"macroId"];for(NSInteger i=1;i<=count;i++){NSInteger at=(self.selected+count+([action isEqual:@"next"]?i:-i))%count;if([self.session.store.items[(NSUInteger)at][@"macroId"] isEqual:group]){self.selected=at;[self rebuild];[self persist];break;}}}
}
- (NSEvent *)event:(NSEvent *)event {
    if(event.window!=self.host.window)return event;unsigned code=event.keyCode;
    if(event.type==NSEventTypeKeyUp&&[self.consumed containsIndex:code]){[self.consumed removeIndex:code];if(self.paletteHeld&&code==self.paletteKey){self.paletteHeld=NO;[self refreshPointer];}if(self.holdingRun&&code==self.heldRunKey){self.holdingRun=NO;[self stop:nil];}return nil;}
    if(event.type!=NSEventTypeKeyDown)return event;
    if(code==53&&(event.modifierFlags&(NSEventModifierFlagControl|NSEventModifierFlagOption|NSEventModifierFlagCommand))==(NSEventModifierFlagControl|NSEventModifierFlagOption)){[self.consumed addIndex:code];[self stop:nil];return nil;}
    if(mng_macros_blocked())return event;
    if(self.bindingAction){
        NSString *action=self.bindingAction;self.bindingAction=nil;if(code==53)return nil;
        KeyMap map;keymap_default(&map);if(runtime_keymap_get)runtime_keymap_get(&map);
        if(code==18||keymap_action_of(&map,(int)code,NULL)>=0){[self message:@"该按键已用于游戏或设置，请换一个按键。"];return nil;}
        NSMutableDictionary *bindings=self.session.store.preferences[@"bindings"];if(!bindings){bindings=[NSMutableDictionary dictionary];self.session.store.preferences[@"bindings"]=bindings;}
        uint64_t flags=event.modifierFlags&(NSEventModifierFlagShift|NSEventModifierFlagControl|NSEventModifierFlagOption|NSEventModifierFlagCommand);
        NSDictionary *defaults=@{@"palette":@98,@"run":@100,@"stop":@101,@"record":@109,@"previous":@103,@"next":@111};
        for(NSString *key in defaults){NSDictionary *old=bindings[key];unsigned oldCode=old?[old[@"code"] unsignedIntValue]:[defaults[key] unsignedIntValue];uint64_t oldFlags=[old[@"flags"] unsignedLongLongValue];if(![key isEqual:action]&&oldCode==code&&oldFlags==flags)bindings[key]=[@{@"code":@65535,@"flags":@0} mutableCopy];}
        NSMutableDictionary *direct=self.session.store.preferences[@"variantBindings"];if(!direct){direct=[NSMutableDictionary dictionary];self.session.store.preferences[@"variantBindings"]=direct;}
        for(NSString *identity in [direct.allKeys copy])if([direct[identity][@"code"] unsignedIntValue]==code&&[direct[identity][@"flags"] unsignedLongLongValue]==flags)[direct removeObjectForKey:identity];
        NSMutableDictionary *newBinding=[@{@"code":@(code),@"flags":@(flags)} mutableCopy];if([action hasPrefix:@"variant:"])direct[[action substringFromIndex:8]]=newBinding;else bindings[action]=newBinding;
        [self.consumed addIndex:code];[self persist];[self message:@"快捷键已保存"];return nil;
    }
    NSDictionary *defaults=@{@"palette":@98,@"run":@100,@"stop":@101,@"record":@109,@"previous":@103,@"next":@111};NSDictionary *bindings=self.session.store.preferences[@"bindings"];
    uint64_t flags=event.modifierFlags&(NSEventModifierFlagShift|NSEventModifierFlagControl|NSEventModifierFlagOption|NSEventModifierFlagCommand);
    for(NSString *action in defaults){NSDictionary *binding=bindings[action];unsigned key=binding?[binding[@"code"] unsignedIntValue]:[defaults[action] unsignedIntValue];uint64_t modifiers=[binding[@"flags"] unsignedLongLongValue];
        if(code==key&&flags==modifiers){[self.consumed addIndex:code];if(event.isARepeat)return nil;if([action isEqual:@"palette"]){if(self.bar.hidden)return nil;if(self.session.recording)[self finishRecording];self.paletteKey=code;self.paletteHeld=YES;[self refreshPointer];}else{[self perform:action];if([action isEqual:@"run"]&&[self.session.store.preferences[@"holdToRun"] boolValue]){self.heldRunKey=code;self.holdingRun=YES;}}return nil;}
    }
    for(NSString *identity in self.session.store.preferences[@"variantBindings"]){NSDictionary *binding=self.session.store.preferences[@"variantBindings"][identity];if([binding[@"code"] unsignedIntValue]!=code||[binding[@"flags"] unsignedLongLongValue]!=flags)continue;[self.consumed addIndex:code];if(event.isARepeat)return nil;
        if(self.editor.superview){self.editor.statusField.stringValue=@"请先保存并关闭编辑器，再直接执行其他配置。";return nil;}
        for(NSUInteger i=0;i<self.session.store.items.count;i++)if([self.session.store.items[i][@"variant"][@"id"] isEqual:identity]){self.selected=(NSInteger)i;[self rebuild];[self run:nil];if([self.session.store.preferences[@"holdToRun"] boolValue]){self.heldRunKey=code;self.holdingRun=YES;}break;}return nil;
    }
    if(self.editor.superview&&code==53){[self closeEditor];return nil;}return event;
}
@end

int runtime_macros_controller(uint64_t buttons,int32_t lx,int32_t ly){
    if(!macroUI.editor.superview){macroUI.lastController=0;return 0;}
    if(ly>18000)buttons|=UINT64_C(1)<<13;if(ly< -18000)buttons|=UINT64_C(1)<<15;
    if(lx>18000)buttons|=UINT64_C(1)<<14;if(lx< -18000)buttons|=UINT64_C(1)<<12;
    uint64_t edge=buttons&~macroUI.lastController;macroUI.lastController=buttons;
    NSWindow *modal=NSApp.modalWindow;
    if(modal){
        if(edge&2)[NSApp stopModalWithCode:NSAlertSecondButtonReturn];
        else if(edge&(UINT64_C(1)<<13))[modal selectPreviousKeyView:nil];
        else if(edge&(UINT64_C(1)<<15))[modal selectNextKeyView:nil];
        else if(edge&1){id responder=modal.firstResponder;if([responder isKindOfClass:NSButton.class])[(NSButton *)responder performClick:nil];else[NSApp stopModalWithCode:NSAlertFirstButtonReturn];}
        return 1;
    }
    MNGMacroEditor *e=macroUI.editor;NSInteger row=e.table.selectedRow;
    if(edge&2){[macroUI closeEditor];return 1;}
    if(edge&4){[e run:nil];return 1;}
    if(edge&8){[e addEvent:nil];return 1;}
    if(edge&1024){[e save:nil];return 1;}
    if(edge&1){[e editEvent:nil];return 1;}
    if(edge&((UINT64_C(1)<<13)|(UINT64_C(1)<<15))){row=MAX(0,MIN((NSInteger)e.events.count-1,row+((edge&(UINT64_C(1)<<15))?1:-1)));if(e.events.count){[e.table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];[e.table scrollRowToVisible:row];}}
    if(row>=0&&(edge&((UINT64_C(1)<<12)|(UINT64_C(1)<<14))))[e setGaps:[NSIndexSet indexSetWithIndex:(NSUInteger)row] value:(edge&(UINT64_C(1)<<14))?1:-1 mode:1];
    e.statusField.stringValue=@"手柄：↑↓选行，←→改间隔，A编辑，X试跑，Y新增，+保存，B关闭。";return 1;
}

void mng_macros_create_ui(MNGMacroSession *session,void *host,void(*pointer_changed)(void)) {
    macroUI=[MNGMacroUI new];macroUI.session=session;macroUI.host=(__bridge NSView *)host;macroUI.pointerChanged=pointer_changed;macroUI.consumed=[NSMutableIndexSet indexSet];
    if(!session.store.preferences[@"pinned"])session.store.preferences[@"pinned"]=[@[@"30帧·悬崖实验",@"30帧·基础TCR实验",@"30帧·接力实验"] mutableCopy];
    NSString *identity=session.store.preferences[@"startupDefault"]?:session.store.preferences[@"selected"];for(NSUInteger i=0;i<session.store.items.count;i++)if([session.store.items[i][@"variant"][@"id"] isEqual:identity])macroUI.selected=(NSInteger)i;
    macroUI.toolsExpanded=[session.store.preferences[@"toolsExpanded"] boolValue];[macroUI rebuild];
    macroUI.monitor=[NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown|NSEventMaskKeyUp handler:^NSEvent *(NSEvent *event){return [macroUI event:event];}];
    macroUI.timer=[NSTimer timerWithTimeInterval:1.0/30 repeats:YES block:^(NSTimer *timer){(void)timer;[macroUI tick];}];[NSRunLoop.mainRunLoop addTimer:macroUI.timer forMode:NSRunLoopCommonModes];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceWillSleepNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){(void)note;runtime_macros_suspend("sleep");[macroUI refreshPointer];}];
}
void mng_macros_open_editor(void){[macroUI openEditor];}
int runtime_macros_visible(void){return macroUI&&![macroUI.session.store.preferences[@"paletteHidden"] boolValue];}
void runtime_macros_set_visible(int visible){
    void (^apply)(void)=^{if(!macroUI)return;macroUI.session.store.preferences[@"paletteHidden"]=@(!visible);macroUI.paletteHeld=NO;macroUI.bar.hidden=!visible;[macroUI refreshPointer];[macroUI persist];};
    if(NSThread.isMainThread)apply();else dispatch_async(dispatch_get_main_queue(),apply);
}
BOOL mng_macros_ui_command(NSString *command) {
    if([command hasPrefix:@"snapshot "]){NSString *directory=[command substringFromIndex:9];[NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
        for(NSView *view in macroUI.editor.superview?@[macroUI.bar,macroUI.editor]:@[macroUI.bar]){[view layoutSubtreeIfNeeded];[view displayIfNeeded];NSBitmapImageRep *bitmap=[view bitmapImageRepForCachingDisplayInRect:view.bounds];[view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];NSString *path=[directory stringByAppendingPathComponent:view==macroUI.bar?@"palette.png":@"editor.png"];BOOL ok=[[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];fprintf(stderr,"[macros-ui] %s %s\n",path.UTF8String,ok?"written":"FAILED");}return YES;}
    if([command isEqual:@"suspend"]){macroUI.armedUntil=0;macroUI.paletteHeld=NO;macroUI.holdingRun=NO;[macroUI.consumed removeAllIndexes];[macroUI refreshPointer];return YES;}
    if([command isEqual:@"focus"]){[macroUI refreshPointer];return YES;}
    if([command isEqual:@"show"]){[macroUI openEditor];return YES;}
    if([command isEqual:@"hide"]){[macroUI closeEditor];return YES;}
    if([command isEqual:@"run"]){[macroUI run:nil];return YES;}
    if([command isEqual:@"record"]){[macroUI record:nil];return YES;}
    if([command hasPrefix:@"record "]){[macroUI closeEditor];[macroUI.session beginRecording:[[command substringFromIndex:7] doubleValue]];return YES;}
    if([command hasPrefix:@"select "]){NSString *identity=[command substringFromIndex:7];for(NSUInteger i=0;i<macroUI.session.store.items.count;i++)if([macroUI.session.store.items[i][@"variant"][@"id"] isEqual:identity]){macroUI.selected=(NSInteger)i;[macroUI rebuild];return YES;}return NO;}
    return NO;
}
