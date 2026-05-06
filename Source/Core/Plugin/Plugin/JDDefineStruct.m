//
//  JDDefineStruct.m
//  JSDebugger
//
//  Implementation of the `defineStruct` JS function. It accepts either of two
//  shapes:
//
//      defineStruct("MyStruct", [{type:"i", keyword:"a"}, {type:"d", keyword:"b"}]);
//      defineStruct({name:"MyStruct", def:[{type:"i", keyword:"a"}, ...]});
//
//  Once registered, the struct can be passed to / returned from Objective-C
//  methods through the existing JDFFIContext machinery. Type characters use
//  the standard Objective-C encoding (i, q, d, F, ^, @, ...). Nested structs
//  may be referenced using "{StructName}".
//

#import "JDDefineStruct.h"
#import "JDStruct.h"
#import "JDLog.h"
#import "JDJSTypeToOCType.h"

static BOOL JDValidateStructDef(NSArray *defs)
{
    if (![defs isKindOfClass:[NSArray class]]) { return NO; }
    if (defs.count == 0) { return NO; }
    for (NSDictionary *entry in defs) {
        if (![entry isKindOfClass:[NSDictionary class]]) { return NO; }
        NSString *type = entry[@"type"];
        NSString *keyword = entry[@"keyword"];
        if (![type isKindOfClass:[NSString class]] || type.length == 0) { return NO; }
        if (![keyword isKindOfClass:[NSString class]] || keyword.length == 0) { return NO; }
    }
    return YES;
}

static JSValueRef defineStruct(JSContextRef ctx, JSObjectRef function, JSObjectRef thisObject, size_t argumentCount, const JSValueRef arguments[], JSValueRef *exception)
{
    if (argumentCount == 0) {
        JDLog(@"defineStruct() requires at least one argument");
        return JSValueMakeBoolean(ctx, false);
    }

    NSString *name = nil;
    NSArray *defs = nil;

    if (argumentCount >= 2) {
        id n = JDConvertJSValueToNSObject(ctx, arguments[0]);
        id d = JDConvertJSValueToNSObject(ctx, arguments[1]);
        if ([n isKindOfClass:[NSString class]]) { name = n; }
        if ([d isKindOfClass:[NSArray class]])  { defs = d; }
    } else {
        // single-arg form: pass a dictionary
        id obj = JDConvertJSValueToNSObject(ctx, arguments[0]);
        if ([obj isKindOfClass:[NSDictionary class]]) {
            NSDictionary *d = obj;
            if ([d[@"name"] isKindOfClass:[NSString class]]) { name = d[@"name"]; }
            if ([d[@"def"]  isKindOfClass:[NSArray class]])  { defs = d[@"def"]; }
        }
    }

    if (name.length == 0 || !JDValidateStructDef(defs)) {
        JDLog(@"defineStruct() got malformed definition");
        return JSValueMakeBoolean(ctx, false);
    }

    [JDStruct define:@{@"def": defs} name:name];
    return JSValueMakeBoolean(ctx, true);
}

@implementation JDDefineStruct

JD_REGISTER_PLUGIN(&defineStruct, "defineStruct");

@end
