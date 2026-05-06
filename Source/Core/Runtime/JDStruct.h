//
//  JDStruct.h
//  JSDebugger
//
//  Created by z on 2018/9/22.
//  Copyright © 2018年 SatanWoo. All rights reserved.
//

@import JavaScriptCore;
@import Foundation;

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXTERN NSString *JDGetStructName(const char *c);

/**
 Compute naturally-aligned layout (matching the C ABI) for a registered struct.
 - outSize:       total size including trailing padding required by the struct's alignment
 - outAlignment:  the alignment of the struct (max alignment of its members)
 - outOffsets:    an array of NSNumber field byte offsets (one per top-level field).
                  Pass NULL if you don't need it.
 Returns NO if the struct is not registered.
 */
FOUNDATION_EXTERN BOOL JDGetStructLayout(NSString *structName,
                                         size_t * _Nullable outSize,
                                         size_t * _Nullable outAlignment,
                                         NSMutableArray<NSNumber *> * _Nullable outOffsets);

@interface JDStruct : NSObject

+ (void)define:(NSDictionary *)structDef name:(NSString *)structName;
+ (NSDictionary *)structDefintion:(NSString *)structName;
+ (NSArray<NSString *> *)allRegisteredStructNames;

+ (void)setupDefaultStruct;

@end

NS_ASSUME_NONNULL_END
