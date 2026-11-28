#pragma once
#import "macro_store.h"
#include "macro_record.h"
@interface MNGMacroSession : NSObject
@property(nonatomic,strong) MNGMacroStore *store;
@property(nonatomic,copy) NSString *message;
@property(nonatomic,strong) NSDictionary *runningItem;
@property(nonatomic) BOOL recording;
@property(nonatomic) BOOL enhanced;
@property(nonatomic) BOOL cacheEnabled;
- (instancetype)initWithDirectory:(NSString *)directory;
- (BOOL)run:(NSDictionary *)item;
- (void)stop:(NSString *)reason;
- (BOOL)beginRecording:(double)speed;
- (NSMutableDictionary *)finishRecording;
- (NSMutableDictionary *)recent:(double)seconds;
- (NSDictionary *)statistics;
- (void)poll;
@end
#ifdef __OBJC__
void mng_macros_create_ui(MNGMacroSession *session, void *host, void (*pointer_changed)(void));
void mng_macros_open_editor(void);
void mng_macros_set_pointer(int active);
BOOL mng_macros_ui_command(NSString *command);
#endif
