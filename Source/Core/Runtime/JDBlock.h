//
//  JDBlock.h
//  JSDebugger
//
//  Bridge layer for Objective-C blocks. Two directions are supported:
//
//      JDCreateBlockFromJSFunction(ctx, func, "v@?@@")
//          -> creates a heap-allocated Objective-C block whose -invoke calls
//             the supplied JS function, marshalling arguments / return value.
//
//      JDInvokeOCBlockFromJS(ctx, block, argc, argv)
//          -> calls an Objective-C block from JavaScript, marshalling args.
//             The block's signature must be embedded via the BLOCK_HAS_SIGNATURE
//             flag (clang produces this for any normal Objective-C block) or
//             registered via JDRegisterBlockSignature.
//

#import <Foundation/Foundation.h>
#import <JavaScriptCore/JavaScriptCore.h>

NS_ASSUME_NONNULL_BEGIN

/**
 Wrap a JavaScript function in an Objective-C block. The returned object is
 retained: callers are responsible for releasing it (or for handing it off to
 a method that takes ownership). The signature follows Objective-C method
 signature conventions (the first argument is the block itself, encoded as
 "@?"). Examples:

    "v@?"        -> ^void()
    "v@?@"       -> ^void(id)
    "@@?@"       -> ^id(id)
    "v@?d"       -> ^void(double)

 Returns NULL on error (bad signature etc.).
 */
FOUNDATION_EXTERN id _Nullable JDCreateBlockFromJSFunction(JSContextRef ctx,
                                                           JSObjectRef jsFunction,
                                                           NSString *signature);

/**
 Invoke an existing Objective-C block from JavaScript.
 */
FOUNDATION_EXTERN JSValueRef JDInvokeOCBlockFromJS(JSContextRef ctx,
                                                   id block,
                                                   size_t argumentCount,
                                                   const JSValueRef arguments[]);

/**
 Returns a JSValueRef wrapping the given block so it can be called from JS.
 */
FOUNDATION_EXTERN JSValueRef JDWrapOCBlockAsJSValue(JSContextRef ctx, id block);

/**
 Test whether an arbitrary id is an Objective-C block. The runtime gives us
 -[NSObject isKindOfClass:[NSBlock class]] but NSBlock is private; this
 helper inspects the object's isa to decide.
 */
FOUNDATION_EXTERN BOOL JDObjectIsBlock(id obj);

NS_ASSUME_NONNULL_END
