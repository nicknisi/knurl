#import "../camera/menu.m"
#include <assert.h>

// Exercise the actual manager shutdown callback, but never launch a second app.
@interface TestMenu : KnurlMenu
@property int launches, alerts, settingsOpens;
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
- (void)settings:(NSMenuItem *)item { (void)item; self.settingsOpens++; }
- (void)alert:(NSString *)title message:(NSString *)message { (void)title; (void)message; self.alerts++; }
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

        // Verify Scene & Overlay submenus populate from config.json with accurate checkmarks.
        NSString *cfgPath = [dir stringByAppendingPathComponent:@"cam.json"];
        NSString *cfgJson = @"{\"camera\":{\"active_scene\":\"main\",\"overlays\":{\"logo\":{\"path\":\"~/logo.svg\"},\"lower\":{\"path\":\"~/lower.png\"}},\"scenes\":{\"main\":{\"overlays\":[\"logo\"]},\"clean\":{\"overlays\":[]}}}}";
        assert([cfgJson writeToFile:cfgPath atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        menu.config = cfgPath;
        menu.sceneMenu = [NSMenu new];
        menu.overlayMenu = [NSMenu new];
        [menu menuNeedsUpdate:items];
        // None + separator + clean + main = 4 items
        assert(menu.sceneMenu.numberOfItems == 4);
        assert([[menu.sceneMenu itemAtIndex:3].title isEqual:@"main"]);
        assert([menu.sceneMenu itemAtIndex:3].state == NSControlStateValueOn);
        assert([menu.sceneMenu itemAtIndex:2].state == NSControlStateValueOff);
        // logo (on) + lower (off) + separator + Clear Overlays = 4 items
        assert(menu.overlayMenu.numberOfItems == 4);
        assert([[menu.overlayMenu itemAtIndex:0].title isEqual:@"logo"]);
        assert([menu.overlayMenu itemAtIndex:0].state == NSControlStateValueOn);
        assert([[menu.overlayMenu itemAtIndex:1].title isEqual:@"lower"]);
        assert([menu.overlayMenu itemAtIndex:1].state == NSControlStateValueOff);
        // Verify launch argument detection, reopen-to-Settings, and Settings-triggered update relaunch.
        assert(kn_menu_should_open_settings(@[@"KnurlDesktop"]));
        assert(!kn_menu_should_open_settings(@[@"KnurlDesktop", @"menu", @"/a.json"]));
        assert(kn_menu_should_open_settings(@[@"KnurlDesktop", @"menu-settings", @"/a.json"]));
        assert(kn_menu_should_open_settings(@[@"KnurlDesktop", @"-psn_0_123"]));
        assert([kn_menu_config_arg(@[@"KnurlDesktop", @"menu", @"/a.json"], @"/def.json") isEqual:@"/a.json"]);
        assert([kn_menu_config_arg(@[@"KnurlDesktop", @"menu-settings", @"/a.json"], @"/def.json") isEqual:@"/a.json"]);
        assert([kn_menu_config_arg(@[@"KnurlDesktop"], @"/def.json") isEqual:@"/def.json"]);

        menu.restarting = NO;
        assert(![menu applicationShouldHandleReopen:NSApplication.sharedApplication hasVisibleWindows:NO]);
        assert(menu.settingsOpens == 1);
        menu.restarting = YES;
        assert(![menu applicationShouldHandleReopen:NSApplication.sharedApplication hasVisibleWindows:NO]);
        assert(menu.settingsOpens == 1);

        menu.restarting = NO;
        menu.reopenSettings = NO;
        menu.launches = 0;
        menu.runningBuild = @"1.1 (42)";
        [menu handleUpdateRelaunch:nil];
        assert(!menu.restarting && menu.launches == 0);
        menu.runningBuild = @"1.0";
        [menu handleUpdateRelaunch:nil];
        assert(menu.restarting && menu.reopenSettings && menu.launches == 1);

        puts("Menu version detection, editor protection, ordered restart, reopen and camera menus passed");
    }
}
