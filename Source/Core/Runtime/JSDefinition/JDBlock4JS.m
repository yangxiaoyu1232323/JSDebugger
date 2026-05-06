//
//  JDBlock4JS.m
//  JSDebugger
//

#import "JDBlock4JS.h"
#import "JDBlock.h"

static void JDBlockJSFinalize(JSObjectRef object)
{
    void *blk = JSObjectGetPrivate(object);
    if (blk) {
        // The block was retained when the JS object was created; release the
        // ARC reference here.
        CFRelease(blk);
    }
}

static JSValueRef JDBlockJSCallAsFunction(JSContextRef ctx,
                                          JSObjectRef function,
                                          JSObjectRef thisObject,
                                          size_t argumentCount,
                                          const JSValueRef arguments[],
                                          JSValueRef *exception)
{
    void *blk = JSObjectGetPrivate(function);
    if (!blk) { return JSValueMakeUndefined(ctx); }

    return JDInvokeOCBlockFromJS(ctx, (__bridge id)blk, argumentCount, arguments);
}

JSClassRef JDBlock4JS(void)
{
    static dispatch_once_t onceToken;
    static JSClassRef ref = nil;
    dispatch_once(&onceToken, ^{
        JSClassDefinition def;
        def = kJSClassDefinitionEmpty;
        def.className = "JDBlock4JS";
        def.callAsFunction = &JDBlockJSCallAsFunction;
        def.finalize = &JDBlockJSFinalize;
        ref = JSClassCreate(&def);
    });
    return ref;
}
