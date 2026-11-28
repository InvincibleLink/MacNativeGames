#pragma once
#import <Foundation/Foundation.h>
#include "macro_engine.h"
NS_ASSUME_NONNULL_BEGIN
@interface MNGMacroCompiled : NSObject
@property(nonatomic) MacroProgram program;
@property(nonatomic) MacroEvent *events;
@end
@interface MNGMacroStore : NSObject
@property(nonatomic,copy) NSString *directory;
@property(nonatomic,strong) NSMutableArray<NSMutableDictionary *> *items;
@property(nonatomic,strong) NSMutableDictionary *preferences;
@property(nonatomic,copy) NSString *lastError;
@property(nonatomic) BOOL readOnly;
- (instancetype)initWithDirectory:(NSString *)directory;
- (BOOL)load;
- (BOOL)save;
- (BOOL)checkpoint:(NSMutableDictionary *)item;
- (BOOL)importData:(NSData *)data;
- (nullable NSData *)exportItems:(NSArray *)items;
- (nullable MNGMacroCompiled *)compile:(NSDictionary *)item error:(NSString * _Nullable * _Nullable)error;
+ (NSMutableDictionary *)copyJSON:(NSDictionary *)value;
+ (NSArray<NSString *> *)buttonNames;
+ (uint64_t)buttonMask:(NSArray *)names;
+ (NSArray<NSString *> *)namesForMask:(uint64_t)mask;
@end
NS_ASSUME_NONNULL_END
