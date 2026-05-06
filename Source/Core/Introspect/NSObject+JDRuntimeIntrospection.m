//
//  NSObject+JDRuntimeIntrospection.m
//  JSDebugger
//
//  Created by JunyiXie on 2/10/2018.
//

#import "NSObject+JDRuntimeIntrospection.h"
#import "JDEncoding.h"
@import ObjectiveC.runtime;

// Decode an Objective-C type encoding into a one-shot human readable string.
// Handles all encodings produced by `@encode(...)` including pointers, SELs,
// structs, unions, arrays, blocks and bitfields. Used to render ivar values
// in `jd_logAllProperties`.
static NSString *JDDescribeIvarValue(id self_, Ivar ivar)
{
    const char *type = ivar_getTypeEncoding(ivar);
    ptrdiff_t offset = ivar_getOffset(ivar);
    void *base = (void *)((uintptr_t)self_ + offset);

    if (type == NULL || strlen(type) == 0) { return @"<unknown>"; }

    // Bitfield: type encoding looks like "b3" (3-bit field).
    if (type[0] == 'b') {
        int bits = atoi(type + 1);
        return [NSString stringWithFormat:@"<bitfield: %d bits>", bits];
    }

    JDEncoding enc = JDGetEncoding(type);
    switch (enc) {
        case JDEncodingBool:        return [NSString stringWithFormat:@"%d",   *(BOOL *)base];
        case JDEncodingInt8:        return [NSString stringWithFormat:@"%d",   *(int8_t *)base];
        case JDEncodingUInt8:       return [NSString stringWithFormat:@"%u",   *(uint8_t *)base];
        case JDEncodingInt16:       return [NSString stringWithFormat:@"%d",   *(int16_t *)base];
        case JDEncodingUInt16:      return [NSString stringWithFormat:@"%u",   *(uint16_t *)base];
        case JDEncodingInt32:       return [NSString stringWithFormat:@"%d",   *(int32_t *)base];
        case JDEncodingUInt32:      return [NSString stringWithFormat:@"%u",   *(uint32_t *)base];
        case JDEncodingInt64:       return [NSString stringWithFormat:@"%lld", *(int64_t *)base];
        case JDEncodingUInt64:      return [NSString stringWithFormat:@"%llu", *(uint64_t *)base];
        case JDEncodingFloat:       return [NSString stringWithFormat:@"%f",   *(float *)base];
        case JDEncodingDouble:      return [NSString stringWithFormat:@"%g",   *(double *)base];
        case JDEncodingLongDouble:  return [NSString stringWithFormat:@"%Lg",  *(long double *)base];
        case JDEncodingCString: {
            char *s = *(char **)base;
            return s ? [NSString stringWithFormat:@"\"%s\"", s] : @"NULL";
        }
        case JDEncodingObject: {
            id value = object_getIvar(self_, ivar);
            return [NSString stringWithFormat:@"%@", value];
        }
        case JDEncodingClass: {
            Class value = (__bridge Class)(*(void **)base);
            return value ? NSStringFromClass(value) : @"Nil";
        }
        case JDEncodingSEL: {
            SEL sel = *(SEL *)base;
            return sel ? [NSString stringWithFormat:@"@selector(%@)", NSStringFromSelector(sel)] : @"NULL";
        }
        case JDEncodingPointer:
            return [NSString stringWithFormat:@"%p (%s)", *(void **)base, type];
        case JDEncodingBlock: {
            id block = (__bridge id)(*(void **)base);
            return block ? [NSString stringWithFormat:@"<block %p>", *(void **)base] : @"NULL";
        }
        case JDEncodingStruct: {
            // Use NSValue's standard description for the bytes so we at least
            // report the encoding string and a memory dump.
            NSValue *v = [NSValue valueWithBytes:base objCType:type];
            return [NSString stringWithFormat:@"<struct %s = %@>", type, v];
        }
        case JDEncodingUnion:
            return [NSString stringWithFormat:@"<union %s>", type];
        case JDEncodingCArray: {
            // "[N<type>]" — fish out the count.
            int count = atoi(type + 1);
            return [NSString stringWithFormat:@"<C array length=%d, type=%s>", count, type];
        }
        case JDEncodingVoid:
        case JDEncodingUnknown:
        default:
            return [NSString stringWithFormat:@"<unsupported type=%s>", type];
    }
}

@implementation NSObject (JDRuntimeIntrospection)

- (NSArray<NSString *> *)jd_logAllProperties
{
    NSMutableArray<NSString *> *result = @[].mutableCopy;
    unsigned int count = 0;
    Ivar *ivars = class_copyIvarList([self class], &count);
    for (unsigned int i = 0; i < count; i++) {
        Ivar ivar = ivars[i];
        const char *name = ivar_getName(ivar);
        NSString *value = JDDescribeIvarValue(self, ivar);
        [result addObject:[NSString stringWithFormat:@"%s = %@", name, value]];
    }
    free(ivars);
    return [result copy];
}

@end
