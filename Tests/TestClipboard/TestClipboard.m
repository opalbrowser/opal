#import "TestClipboard.h"
#import <objc/runtime.h>

// The tests run on a Mac someone is using, and what Opal copies it copies to
// NSPasteboard.general. In a test process that is a board of the process's
// own, put in place before the first test: no test takes what the person had
// copied, and none reads it. Only OpalTests links this.
@implementation OpalTestClipboard

+ (void)load {
    Method general = class_getClassMethod(NSPasteboard.class, @selector(generalPasteboard));
    NSString *name = [NSString stringWithFormat:@"app.opal.browser.test.clipboard.%d", NSProcessInfo.processInfo.processIdentifier];
    IMP own = imp_implementationWithBlock(^NSPasteboard *(id type) {
        return [NSPasteboard pasteboardWithName:name];
    });
    method_setImplementation(general, own);
}

@end
