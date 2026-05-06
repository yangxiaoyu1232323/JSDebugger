//
//  JDBlockPlugin.m
//  JSDebugger
//

#import "JDBlockPlugin.h"
#import "JDBlock.h"
#import "JDLog.h"
#import "JDJSTypeToOCType.h"

static JSValueRef JDBlockPluginCreate(JSContextRef ctx, JSObjectRef function, JSObjectRef thisObject,
                                      size_t argumentCount, const JSValueRef arguments[],
                                      JSValueRef *exception)
{
    if (argumentCount < 2) {
        JDLog(@"block() requires (jsFunction, signatureString)");
        return JSValueMakeNull(ctx);
    }

    JSValueRef fnVal = arguments[0];
    JSValueRef sigVal = arguments[1];

    if (!JSValueIsObject(ctx, fnVal)) {
        JDLog(@"block(): first argument must be a JS function");
        return JSValueMakeNull(ctx);
    }
    JSObjectRef fn = (JSObjectRef)fnVal;
    if (!JSObjectIsFunction(ctx, fn)) {
        JDLog(@"block(): first argument must be a JS function");
        return JSValueMakeNull(ctx);
    }

    id sigObj = JDConvertJSValueToNSObject(ctx, sigVal);
    if (![sigObj isKindOfClass:[NSString class]]) {
        JDLog(@"block(): second argument must be a type signature string");
        return JSValueMakeNull(ctx);
    }

    id block = JDCreateBlockFromJSFunction(ctx, fn, (NSString *)sigObj);
    if (!block) { return JSValueMakeNull(ctx); }

    return JDWrapOCBlockAsJSValue(ctx, block);
}

@implementation JDBlockPlugin

JD_REGISTER_PLUGIN(&JDBlockPluginCreate, "block");

@end
