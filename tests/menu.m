#import "../camera/menu.m"
#include <assert.h>

// Exercise the actual manager shutdown callback, but never launch a second app.
@interface TestMenu : KnurlMenu
@property int launches, alerts;
@end
@implementation TestMenu
- (NSTask *)task:(NSString *)name args:(NSArray *)args {
    assert([name isEqual:@"knurl"] && [args[0] isEqual:@"session"]);
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/sleep"];
    task.arguments = @[@"10"];
    return task;
}
- (void)relaunch {
    assert(!self.session);
    self.launches++;
}
- (void)alert:(NSString *)title message:(NSString *)message { self.alerts++; }
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        NSString *dir = [NSString stringWithUTF8String:argv[1]];
        NSString *plist = [dir stringByAppendingPathComponent:@"Info.plist"];
        TestMenu *menu = [TestMenu new];
        menu.bin = [dir stringByAppendingPathComponent:@"MacOS"];
        menu.config = @"/test config.json";
        menu.version = [NSMenuItem new];
        menu.restart = [NSMenuItem new];
        menu.runningBuild = @"1.0";
        NSMenu *items = [NSMenu new];
        [menu menuNeedsUpdate:items];
        assert(!menu.restart.enabled);
        [menu restartKnurl:nil];
        assert(menu.alerts == 1 && !menu.restarting);
        NSDictionary *info = @{@"CFBundleShortVersionString": @"1.0", @"CFBundleVersion": @"1.0"};
        assert([info writeToFile:plist atomically:YES]);
        [menu menuNeedsUpdate:items];
        assert(menu.restart.enabled && [menu.restart.title isEqual:@"Restart Knurl"]);
        [menu start];
        assert(menu.session.running);
        info = @{@"CFBundleShortVersionString": @"1.1", @"CFBundleVersion": @"42"};
        assert([info writeToFile:plist atomically:YES]);
        [menu menuNeedsUpdate:items];
        assert([menu.version.title isEqual:@"Running: Knurl 1.0"]);
        assert([menu.restart.title isEqual:@"Restart into Knurl 1.1 (42)"]);
        menu.editor = menu.session;
        [menu restartKnurl:nil];
        assert(menu.alerts == 2 && !menu.restarting && menu.session.running);
        menu.editor = nil;
        [menu restartKnurl:nil];
        [menu restartKnurl:nil];
        NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:4];
        while (!menu.launches && limit.timeIntervalSinceNow > 0)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        assert(menu.launches == 1 && !menu.session);
        puts("Menu version detection, editor protection and ordered restart passed");
    }
}
