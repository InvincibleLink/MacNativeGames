#pragma once
#import "macro_store.h"
@interface MNGMacroStore (Editing)
/* Replace a contiguous event interval with a recording, in a new independent
   variant. Reconstruct boundary input states, preserve suffix timing, and use
   microseconds so recordings are not silently quantized to rendered frames. */
+ (NSMutableDictionary *)replaceEvents:(NSRange)range inItem:(NSDictionary *)item
                         withRecording:(NSDictionary *)recording error:(NSString **)error;
+ (NSMutableDictionary *)cleanSticksInItem:(NSDictionary *)item deadZonePercent:(double)deadZone
                              stepPercent:(double)step error:(NSString **)error;
@end
