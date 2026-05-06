//
//  JDBlockPlugin.h
//  JSDebugger
//
//  Exposes `block(jsFunc, signature)` to JavaScript so callers can wrap a JS
//  function in an Objective-C block before passing it to OC APIs that expect
//  a callback. The resulting object behaves like a normal block: it can be
//  passed to setters, methods, etc., and is also callable from JS.
//

#import <Foundation/Foundation.h>
#import "JDFunctionPlugin.h"

@interface JDBlockPlugin : NSObject<JDFunctionPlugin>
@end
