//
//  JDDefineStruct.h
//  JSDebugger
//
//  Exposes a JS-side `defineStruct` function so script authors can register
//  custom C structs at runtime, mirroring the format used by JDStruct.
//

#import <Foundation/Foundation.h>
#import "JDFunctionPlugin.h"

@interface JDDefineStruct : NSObject<JDFunctionPlugin>
@end
