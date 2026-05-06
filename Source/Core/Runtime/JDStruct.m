//
//  JDStruct.m
//  JSDebugger
//
//  Created by z on 2018/9/22.
//  Copyright © 2018年 SatanWoo. All rights reserved.
//

#import "JDStruct.h"
#import "JDEncoding.h"

static NSMutableDictionary *structInfo = nil;

static size_t JDAlignedSizeForEncoding(JDEncoding encoding)
{
    switch (encoding) {
        case JDEncodingBool:
        case JDEncodingInt8:
        case JDEncodingUInt8: return sizeof(int8_t);
        case JDEncodingInt16:
        case JDEncodingUInt16: return sizeof(int16_t);
        case JDEncodingInt32:
        case JDEncodingUInt32:
        case JDEncodingFloat: return sizeof(int32_t);
        case JDEncodingInt64:
        case JDEncodingUInt64:
        case JDEncodingDouble:
        case JDEncodingLongDouble: return sizeof(int64_t);
        case JDEncodingClass:
        case JDEncodingSEL:
        case JDEncodingObject:
        case JDEncodingBlock:
        case JDEncodingCString:
        case JDEncodingPointer: return sizeof(void *);
        default: return 0;
    }
}

BOOL JDGetStructLayout(NSString *structName,
                       size_t *outSize,
                       size_t *outAlignment,
                       NSMutableArray<NSNumber *> *outOffsets)
{
    NSDictionary *definition = [JDStruct structDefintion:structName];
    if (!definition) { return NO; }

    NSArray *defs = definition[@"def"];
    if (![defs isKindOfClass:[NSArray class]]) { return NO; }

    size_t size = 0;
    size_t maxAlignment = 1;

    for (NSDictionary *info in defs) {
        @autoreleasepool {
            NSString *type = info[@"type"];
            size_t fieldSize = 0;
            size_t fieldAlignment = 1;

            if ([type containsString:@"{"] && [type containsString:@"}"]) {
                NSString *subName = [type stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"{}"]];
                if (!JDGetStructLayout(subName, &fieldSize, &fieldAlignment, nil)) {
                    return NO;
                }
            } else {
                JDEncoding enc = JDGetEncoding(type.UTF8String);
                fieldSize = JDAlignedSizeForEncoding(enc);
                fieldAlignment = fieldSize > 0 ? fieldSize : 1;
            }

            // Round up the running size to the field's alignment
            if (fieldAlignment > 0) {
                size_t mask = fieldAlignment - 1;
                size = (size + mask) & ~mask;
            }
            if (outOffsets) { [outOffsets addObject:@(size)]; }
            size += fieldSize;
            if (fieldAlignment > maxAlignment) { maxAlignment = fieldAlignment; }
        }
    }

    // Round up to struct's alignment
    if (maxAlignment > 0) {
        size_t mask = maxAlignment - 1;
        size = (size + mask) & ~mask;
    }

    if (outSize)      { *outSize = size; }
    if (outAlignment) { *outAlignment = maxAlignment; }
    return YES;
}

NSString *JDGetStructName(const char *c)
{
    NSString *typeEncodeString = [NSString stringWithUTF8String:c];
    
    NSArray *array = [typeEncodeString componentsSeparatedByString:@"="];
    NSString *typeString = array[0];
    int firstValidIndex = 0;
    for (int i = 0; i< typeString.length; i++) {
        char c = [typeString characterAtIndex:i];
        if (c == '{' || c=='_') {
            firstValidIndex++;
        } else {
            break;
        }
    }
    return [typeString substringFromIndex:firstValidIndex];
}

@implementation JDStruct

+ (void)initialize
{
    if ([self class] == [JDStruct class]) {
        structInfo = @{}.mutableCopy;
    }
}

+ (void)define:(NSDictionary *)structDef name:(NSString *)structName
{
    if (!structDef || structName.length <= 0) { return; }
    [structInfo setObject:structDef forKey:structName];
}

+ (NSDictionary *)structDefintion:(NSString *)structName
{
    return structInfo[structName];
}

+ (NSArray<NSString *> *)allRegisteredStructNames
{
    return [structInfo.allKeys copy];
}

+ (void)setupDefaultStruct
{
    [self define:@{@"def":@[
                                 @{@"type":@"{CGPoint}", @"keyword":@"origin"},
                                 @{@"type":@"{CGSize}", @"keyword":@"size"}
                                 ]}
            name:@"CGRect"];
    
    [self define:@{@"def":
                             @[@{@"type":@"F", @"keyword":@"x"},
                               @{@"type":@"F", @"keyword":@"y"}
                               ]}
            name:@"CGPoint"];
    
    [self define:@{@"def":
                             @[@{@"type":@"F", @"keyword":@"width"},
                               @{@"type":@"F", @"keyword":@"height"}
                               ]}
            name:@"CGSize"];
}

@end
