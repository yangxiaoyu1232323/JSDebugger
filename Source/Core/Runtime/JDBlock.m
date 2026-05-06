//
//  JDBlock.m
//  JSDebugger
//

#import "JDBlock.h"
#import "JDEncoding.h"
#import "JDStruct.h"
#import "JDClass4JS.h"
#import "JDInstance4JS.h"
#import "JDMethod4JS.h"
#import "JDPointer4JS.h"
#import "JDBlock4JS.h"
#import "JDJSTypeToOCType.h"
#import "JDOCTypeToJSType.h"
#import "ffi.h"
@import ObjectiveC.runtime;

extern void * _NSConcreteMallocBlock[32];

// Apple Block ABI flags (from Block_private.h).
#define JD_BLOCK_NEEDS_FREE        (1 << 24)
#define JD_BLOCK_HAS_COPY_DISPOSE  (1 << 25)
#define JD_BLOCK_HAS_SIGNATURE     (1 << 30)

#pragma mark - Block layout

typedef struct JDBlockDescriptor {
    uintptr_t reserved;
    uintptr_t block_size;
    void (*copy_helper)(void *dst, void *src);
    void (*dispose_helper)(void *src);
    const char *signature;
} JDBlockDescriptor;

typedef struct JDBlockLiteral {
    void *isa;
    volatile int32_t flags;
    int32_t reserved;
    void *invoke;
    JDBlockDescriptor *descriptor;
    void *target; // Strong reference to a JDBlockTarget. Managed manually.
} JDBlockLiteral;

#pragma mark - JDBlockTarget

// Owns the JS state plus the libffi closure for a block we synthesised. When
// the last copy of the block is released, we release the target which frees
// the libffi closure and unprotects the JS function.
@interface JDBlockTarget : NSObject
@property (nonatomic) JSGlobalContextRef ctx;
@property (nonatomic) JSObjectRef jsFunction;
@property (nonatomic, strong) NSMethodSignature *methodSignature;
@property (nonatomic, copy) NSString *signatureString;
@property (nonatomic, assign) ffi_cif cif;
@property (nonatomic, assign) ffi_closure *closure;
@property (nonatomic, assign) void *closureCode;
@property (nonatomic, assign) ffi_type **argTypes; // owned, freed on dealloc
@property (nonatomic, assign) NSUInteger argCount;
@end

@implementation JDBlockTarget

- (void)dealloc
{
    if (_jsFunction && _ctx) {
        JSValueUnprotect(_ctx, _jsFunction);
        JSGlobalContextRelease(_ctx);
    }
    if (_closure) {
        ffi_closure_free(_closure);
        _closure = NULL;
    }
    if (_argTypes) {
        for (NSUInteger i = 0; i < _argCount; i++) {
            // Struct ffi_types are heap-allocated by JDConvertStructToFFI, but
            // primitives come from libffi globals; we conservatively leak the
            // (small) struct ffi_types here to avoid touching libffi globals.
            // This matches how the rest of JDFFIContext.m handles them.
        }
        free(_argTypes);
        _argTypes = NULL;
    }
}

@end

#pragma mark - Helpers (encoding -> ffi_type and value marshalling)

// Forward declarations from JDFFIContext.m. Re-declared here as static helpers
// so we don't depend on them being public; they implement the same conversion
// rules as the method-call path.
static ffi_type *JDBlock_FFITypeForEncoding(JDEncoding e)
{
    switch (e) {
        case JDEncodingVoid:        return &ffi_type_void;
        case JDEncodingBool:        return &ffi_type_uint8;
        case JDEncodingInt8:        return &ffi_type_sint8;
        case JDEncodingUInt8:       return &ffi_type_uint8;
        case JDEncodingInt16:       return &ffi_type_sint16;
        case JDEncodingUInt16:      return &ffi_type_uint16;
        case JDEncodingInt32:       return &ffi_type_sint32;
        case JDEncodingUInt32:      return &ffi_type_uint32;
        case JDEncodingInt64:       return &ffi_type_sint64;
        case JDEncodingUInt64:      return &ffi_type_uint64;
        case JDEncodingFloat:       return &ffi_type_float;
        case JDEncodingDouble:
        case JDEncodingLongDouble:  return &ffi_type_double;
        case JDEncodingClass:
        case JDEncodingSEL:
        case JDEncodingBlock:
        case JDEncodingObject:
        case JDEncodingCString:
        case JDEncodingPointer:     return &ffi_type_pointer;
        default:                    return NULL;
    }
}

// Read an OC value at `src` according to encoding, return as JSValueRef.
static JSValueRef JDBlock_ReadOCValue(JSContextRef ctx, const char *enc, void *src)
{
    JDEncoding e = JDGetEncoding(enc);
    switch (e) {
        case JDEncodingVoid:        return JSValueMakeUndefined(ctx);
        case JDEncodingBool:        return JSValueMakeBoolean(ctx, *(bool *)src);
        case JDEncodingInt8:        return JSValueMakeNumber(ctx, *(int8_t *)src);
        case JDEncodingUInt8:       return JSValueMakeNumber(ctx, *(uint8_t *)src);
        case JDEncodingInt16:       return JSValueMakeNumber(ctx, *(int16_t *)src);
        case JDEncodingUInt16:      return JSValueMakeNumber(ctx, *(uint16_t *)src);
        case JDEncodingInt32:       return JSValueMakeNumber(ctx, *(int32_t *)src);
        case JDEncodingUInt32:      return JSValueMakeNumber(ctx, *(uint32_t *)src);
        case JDEncodingInt64:       return JSValueMakeNumber(ctx, *(int64_t *)src);
        case JDEncodingUInt64:      return JSValueMakeNumber(ctx, *(uint64_t *)src);
        case JDEncodingFloat:       return JSValueMakeNumber(ctx, *(float *)src);
        case JDEncodingDouble:
        case JDEncodingLongDouble:  return JSValueMakeNumber(ctx, *(double *)src);
        case JDEncodingObject: {
            id obj = (__bridge id)(*(void **)src);
            return obj ? JDConvertNSObjectToJSValue(ctx, obj) : JSValueMakeNull(ctx);
        }
        case JDEncodingClass: {
            Class cls = *(Class *)src;
            return cls ? JSObjectMake(ctx, JDClass4JS(), (__bridge void *)cls) : JSValueMakeNull(ctx);
        }
        case JDEncodingSEL: {
            SEL sel = *(SEL *)src;
            return sel ? JSObjectMake(ctx, JDMethod4JS(), (void *)sel) : JSValueMakeNull(ctx);
        }
        case JDEncodingBlock: {
            id b = (__bridge id)(*(void **)src);
            return b ? JDWrapOCBlockAsJSValue(ctx, b) : JSValueMakeNull(ctx);
        }
        case JDEncodingPointer:
        case JDEncodingCString: {
            void *p = *(void **)src;
            return JSObjectMake(ctx, JDPointer4JS(), p);
        }
        default:
            return JSValueMakeUndefined(ctx);
    }
}

// Write a JSValueRef into `dst` according to encoding. Pointers are __bridge'd
// and not retained; for blocks called from JS this is fine because the OC
// caller owns the returned value and the JS-side wrappers keep their objects
// alive for the duration of the call.
static void JDBlock_WriteJSValue(JSContextRef ctx, const char *enc, JSValueRef value, void *dst)
{
    JDEncoding e = JDGetEncoding(enc);
    if (JSValueIsUndefined(ctx, value) || JSValueIsNull(ctx, value)) {
        size_t s = 0;
        ffi_type *t = JDBlock_FFITypeForEncoding(e);
        if (t) s = t->size;
        if (s > 0) memset(dst, 0, s);
        return;
    }

    switch (e) {
        case JDEncodingVoid:        return;
        case JDEncodingBool:        *(bool *)dst    = JSValueToBoolean(ctx, value); return;
        case JDEncodingInt8:        *(int8_t *)dst  = (int8_t)JSValueToNumber(ctx, value, NULL);  return;
        case JDEncodingUInt8:       *(uint8_t *)dst = (uint8_t)JSValueToNumber(ctx, value, NULL); return;
        case JDEncodingInt16:       *(int16_t *)dst = (int16_t)JSValueToNumber(ctx, value, NULL); return;
        case JDEncodingUInt16:      *(uint16_t *)dst= (uint16_t)JSValueToNumber(ctx, value, NULL);return;
        case JDEncodingInt32:       *(int32_t *)dst = (int32_t)JSValueToNumber(ctx, value, NULL); return;
        case JDEncodingUInt32:      *(uint32_t *)dst= (uint32_t)JSValueToNumber(ctx, value, NULL);return;
        case JDEncodingInt64:       *(int64_t *)dst = (int64_t)JSValueToNumber(ctx, value, NULL); return;
        case JDEncodingUInt64:      *(uint64_t *)dst= (uint64_t)JSValueToNumber(ctx, value, NULL);return;
        case JDEncodingFloat:       *(float *)dst   = (float)JSValueToNumber(ctx, value, NULL);   return;
        case JDEncodingDouble:
        case JDEncodingLongDouble:  *(double *)dst  = JSValueToNumber(ctx, value, NULL); return;
        case JDEncodingObject:
        case JDEncodingClass:
        case JDEncodingBlock: {
            id obj = JDConvertJSValueToNSObject(ctx, value);
            *(void **)dst = (__bridge void *)obj;
            return;
        }
        case JDEncodingSEL:
        case JDEncodingPointer:
        case JDEncodingCString: {
            if (JSValueIsObjectOfClass(ctx, value, JDPointer4JS())) {
                *(void **)dst = JSObjectGetPrivate((JSObjectRef)value);
            } else if (JSValueIsObjectOfClass(ctx, value, JDMethod4JS())) {
                *(void **)dst = (void *)JSObjectGetPrivate((JSObjectRef)value);
            } else {
                *(void **)dst = NULL;
            }
            return;
        }
        default:
            return;
    }
}

#pragma mark - Block invoke trampoline (OC -> JS)

static void JDBlock_InvokeTrampoline(ffi_cif *cif, void *ret, void **args, void *user_data)
{
    JDBlockTarget *target = (__bridge JDBlockTarget *)user_data;
    JSContextRef ctx = target.ctx;
    JSObjectRef func = target.jsFunction;
    NSMethodSignature *sig = target.methodSignature;

    NSUInteger argCount = sig.numberOfArguments; // index 0 is the block itself

    JSValueRef *jsArgs = NULL;
    NSUInteger jsArgCount = (argCount > 0) ? (argCount - 1) : 0;
    if (jsArgCount > 0) {
        jsArgs = (JSValueRef *)alloca(sizeof(JSValueRef) * jsArgCount);
        for (NSUInteger i = 1; i < argCount; i++) {
            const char *enc = [sig getArgumentTypeAtIndex:i];
            jsArgs[i - 1] = JDBlock_ReadOCValue(ctx, enc, args[i]);
        }
    }

    JSValueRef exception = NULL;
    JSValueRef result = JSObjectCallAsFunction(ctx, func, NULL, jsArgCount, jsArgs, &exception);

    const char *retEnc = [sig methodReturnType];
    if (result && retEnc && retEnc[0] != 'v') {
        JDBlock_WriteJSValue(ctx, retEnc, result, ret);
    } else if (ret) {
        // make sure void / failure returns zero out the slot
        size_t retSize = JDBlock_FFITypeForEncoding(JDGetEncoding(retEnc ?: "v"))->size;
        if (retSize > 0) memset(ret, 0, retSize);
    }
}

#pragma mark - Block creation

static JDBlockDescriptor JDBlock_DefaultDescriptor;

static void JDBlock_DescriptorCopyHelper(void *dst, void *src)
{
    JDBlockLiteral *d = (JDBlockLiteral *)dst;
    JDBlockLiteral *s = (JDBlockLiteral *)src;
    if (s->target) {
        CFRetain(s->target);
        d->target = s->target;
    }
}

static void JDBlock_DescriptorDisposeHelper(void *src)
{
    JDBlockLiteral *b = (JDBlockLiteral *)src;
    if (b->target) {
        CFRelease(b->target);
        b->target = NULL;
    }
}

id JDCreateBlockFromJSFunction(JSContextRef ctx, JSObjectRef jsFunction, NSString *signature)
{
    if (!ctx || !jsFunction || signature.length == 0) { return nil; }

    NSMethodSignature *methodSig = nil;
    @try {
        methodSig = [NSMethodSignature signatureWithObjCTypes:signature.UTF8String];
    } @catch (NSException *e) {
        NSLog(@"[JSDebugger] block(): bad signature %@: %@", signature, e);
        return nil;
    }
    if (!methodSig) { return nil; }

    JDBlockTarget *target = [[JDBlockTarget alloc] init];
    target.signatureString = [signature copy];
    target.methodSignature = methodSig;

    // Retain context + function so they survive across async block invocations.
    JSGlobalContextRef gctx = JSContextGetGlobalContext(ctx);
    JSGlobalContextRetain(gctx);
    target.ctx = gctx;
    target.jsFunction = jsFunction;
    JSValueProtect(ctx, jsFunction);

    NSUInteger argc = methodSig.numberOfArguments;
    target.argCount = argc;
    ffi_type **argTypes = malloc(sizeof(ffi_type *) * argc);
    for (NSUInteger i = 0; i < argc; i++) {
        const char *enc = [methodSig getArgumentTypeAtIndex:i];
        argTypes[i] = JDBlock_FFITypeForEncoding(JDGetEncoding(enc));
        if (argTypes[i] == NULL) {
            // Unsupported argument type (struct/array/union). Bail.
            free(argTypes);
            return nil;
        }
    }
    target.argTypes = argTypes;

    ffi_type *returnType = JDBlock_FFITypeForEncoding(JDGetEncoding(methodSig.methodReturnType));
    if (!returnType) { return nil; }

    ffi_cif cif;
    if (ffi_prep_cif(&cif, FFI_DEFAULT_ABI, (unsigned int)argc, returnType, argTypes) != FFI_OK) {
        return nil;
    }
    target.cif = cif;

    void *closureCode = NULL;
    ffi_closure *closure = ffi_closure_alloc(sizeof(ffi_closure), &closureCode);
    if (!closure) { return nil; }
    if (ffi_prep_closure_loc(closure, &target->_cif, &JDBlock_InvokeTrampoline, (__bridge void *)target, closureCode) != FFI_OK) {
        ffi_closure_free(closure);
        return nil;
    }
    target.closure = closure;
    target.closureCode = closureCode;

    JDBlock_DefaultDescriptor.reserved = 0;
    JDBlock_DefaultDescriptor.block_size = sizeof(JDBlockLiteral);
    JDBlock_DefaultDescriptor.copy_helper = &JDBlock_DescriptorCopyHelper;
    JDBlock_DefaultDescriptor.dispose_helper = &JDBlock_DescriptorDisposeHelper;
    JDBlock_DefaultDescriptor.signature = strdup(signature.UTF8String);

    JDBlockLiteral *blk = (JDBlockLiteral *)malloc(sizeof(JDBlockLiteral));
    blk->isa = (void *)_NSConcreteMallocBlock;
    blk->flags = JD_BLOCK_NEEDS_FREE | JD_BLOCK_HAS_COPY_DISPOSE | JD_BLOCK_HAS_SIGNATURE | 1;
    blk->reserved = 0;
    blk->invoke = closureCode;
    blk->descriptor = &JDBlock_DefaultDescriptor;
    blk->target = (__bridge_retained void *)target;

    return (__bridge id)blk;
}

#pragma mark - Calling existing blocks (JS -> OC)

BOOL JDObjectIsBlock(id obj)
{
    if (!obj) return NO;
    static Class blockClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        blockClass = NSClassFromString(@"NSBlock");
        if (!blockClass) {
            // Walk up from a known block instance to find the root NSBlock.
            id sample = ^{};
            Class c = object_getClass(sample);
            while (c) {
                Class sc = class_getSuperclass(c);
                if (!sc || sc == [NSObject class]) {
                    blockClass = c;
                    break;
                }
                c = sc;
            }
        }
    });
    if (!blockClass) return NO;
    return [obj isKindOfClass:blockClass];
}

JSValueRef JDWrapOCBlockAsJSValue(JSContextRef ctx, id block)
{
    if (!block) return JSValueMakeNull(ctx);
    // Retain the block; the JS class finalizer releases it.
    return JSObjectMake(ctx, JDBlock4JS(), (__bridge_retained void *)block);
}

// Pull the embedded type signature off a block, if any.
static const char *JDBlock_Signature(id block)
{
    JDBlockLiteral *b = (__bridge JDBlockLiteral *)block;
    if (!(b->flags & JD_BLOCK_HAS_SIGNATURE)) { return NULL; }
    if (!b->descriptor) { return NULL; }

    uint8_t *p = (uint8_t *)b->descriptor;
    p += sizeof(uintptr_t) * 2; // reserved + block_size
    if (b->flags & JD_BLOCK_HAS_COPY_DISPOSE) {
        p += sizeof(void (*)(void *, void *)) + sizeof(void (*)(void *));
    }
    return *(const char **)p;
}

JSValueRef JDInvokeOCBlockFromJS(JSContextRef ctx, id block, size_t argumentCount, const JSValueRef arguments[])
{
    if (!block) { return JSValueMakeUndefined(ctx); }
    const char *sigStr = JDBlock_Signature(block);
    if (!sigStr) {
        NSLog(@"[JSDebugger] OC block has no embedded signature; cannot call from JS");
        return JSValueMakeUndefined(ctx);
    }

    NSMethodSignature *sig = nil;
    @try {
        sig = [NSMethodSignature signatureWithObjCTypes:sigStr];
    } @catch (NSException *e) {
        NSLog(@"[JSDebugger] OC block has malformed signature \"%s\": %@", sigStr, e);
        return JSValueMakeUndefined(ctx);
    }
    if (!sig) { return JSValueMakeUndefined(ctx); }

    NSUInteger argc = sig.numberOfArguments; // arg 0 is the block itself
    if (argumentCount + 1 != argc) {
        NSLog(@"[JSDebugger] OC block called with %zu args, expected %lu", argumentCount, (unsigned long)(argc - 1));
        return JSValueMakeUndefined(ctx);
    }

    ffi_type **ffiArgTypes = (ffi_type **)alloca(sizeof(ffi_type *) * argc);
    void **ffiArgs = (void **)alloca(sizeof(void *) * argc);

    // Argument 0: the block pointer.
    ffiArgTypes[0] = &ffi_type_pointer;
    void *blkPtr = (__bridge void *)block;
    ffiArgs[0] = &blkPtr;

    for (NSUInteger i = 1; i < argc; i++) {
        const char *enc = [sig getArgumentTypeAtIndex:i];
        ffi_type *t = JDBlock_FFITypeForEncoding(JDGetEncoding(enc));
        if (!t) {
            NSLog(@"[JSDebugger] OC block has unsupported arg type %s", enc);
            return JSValueMakeUndefined(ctx);
        }
        ffiArgTypes[i] = t;
        void *slot = alloca(t->size);
        JDBlock_WriteJSValue(ctx, enc, arguments[i - 1], slot);
        ffiArgs[i] = slot;
    }

    const char *retEnc = sig.methodReturnType;
    ffi_type *retType = JDBlock_FFITypeForEncoding(JDGetEncoding(retEnc));
    if (!retType) {
        NSLog(@"[JSDebugger] OC block has unsupported return type %s", retEnc);
        return JSValueMakeUndefined(ctx);
    }

    ffi_cif cif;
    if (ffi_prep_cif(&cif, FFI_DEFAULT_ABI, (unsigned int)argc, retType, ffiArgTypes) != FFI_OK) {
        return JSValueMakeUndefined(ctx);
    }

    JDBlockLiteral *blk = (__bridge JDBlockLiteral *)block;
    void *invoke = blk->invoke;
    if (!invoke) { return JSValueMakeUndefined(ctx); }

    void *retSlot = (retType->size > 0) ? alloca(retType->size) : NULL;
    ffi_call(&cif, FFI_FN(invoke), retSlot, ffiArgs);

    if (retEnc && retEnc[0] == 'v') { return JSValueMakeUndefined(ctx); }
    if (!retSlot) { return JSValueMakeUndefined(ctx); }
    return JDBlock_ReadOCValue(ctx, retEnc, retSlot);
}
