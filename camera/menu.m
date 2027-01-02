#import <AppKit/AppKit.h>
#import "update.h"

// Same path as brand/menu.svg. Embedded because Homebrew builds its app from bare executables.
static const char NARWHAL[] =
    "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 100 100'><path d='"
    "M17.54 51.32C18.53 51.67 19.42 52.64 19.68 53.66C19.98 54.89 19.59 55.88 19.55 57.1C19.45 59.97 20.35 63.1 21."
    "29 65.76C23.29 71.38 26.37 77.25 30.41 81.68C36.13 87.96 44.69 92.44 53.2 93.06C57 93.34 60.89 92.75 64.5 91.5"
    "7C71.39 89.31 77.2 84.46 80.62 78.05C83.82 72.05 84.48 64.7 81.99 58.34C78.96 50.6 71.13 45.33 62.88 45.08C59."
    "91 44.99 56.91 45.59 54.14 46.64C52.03 47.43 50.04 48.45 48.14 49.66C44.79 51.79 40.62 55.72 36.5 55.83C34.61 "
    "55.87 33.1 54.81 31.74 53.62C31.41 53.33 31.09 53.04 30.8 52.69C30.07 51.79 29.85 50.35 30.3 49.28C30.49 48.83"
    " 30.72 48.46 31.03 48.09C31.4 47.65 31.95 47.34 32.4 46.98C32.96 46.53 33.5 46.05 34.01 45.55C36.5 43.12 40.05"
    " 38.21 39.5 34.5C39.33 33.4 38.75 32.4 37.66 32.01C36.03 31.42 34.2 32.07 32.72 32.79C30 34.1 27.7 36.31 25.87"
    " 38.67C25.43 39.22 24.75 40.39 24.32 40.81C23.82 41.29 23.22 41.7 22.53 41.83C21.73 41.98 20.87 41.95 20.14 41"
    ".55C19.31 41.1 18.26 40.07 17.45 39.45C14.85 37.47 11 35.41 7.64 35.44C3.25 35.48 3.42 39.07 5.18 42.05C6.12 4"
    "3.64 7.38 45.03 8.74 46.27C10.76 48.09 13.09 49.62 15.61 50.65C16.24 50.91 16.89 51.1 17.54 51.32ZM75.04 65.3C"
    "75.02 67 74.24 68.84 72.8 69.8C71.95 70.37 70.98 70.62 69.97 70.48C69.16 70.36 68.43 69.95 67.82 69.41C65.74 6"
    "7.55 65.57 64.14 66.99 61.85C67.51 61.02 68.32 60.29 69.26 59.97C70.58 59.52 71.95 59.8 73.05 60.65C74.45 61.7"
    "3 75.07 63.58 75.04 65.3ZM95.95 9.46C96.1 9.02 95.92 8.53 95.56 8.25C95.13 7.92 94.58 7.68 94.11 7.41C93.83 7."
    "25 93.56 7.06 93.26 6.94C92.58 6.68 92.16 7.14 91.8 7.64C91.56 7.95 91.33 8.26 91.1 8.57C90.1 9.93 89.09 11.29"
    " 88.09 12.65C87.73 13.13 85.01 16.67 85.02 16.89C85.03 17.09 87.04 19.78 87.32 20.16C87.84 20.89 88.37 21.62 8"
    "8.89 22.36C89.04 22.56 89.19 22.77 89.34 22.98C89.46 23.14 89.73 23.62 89.99 23.31C90.08 23.2 90.17 22.91 90.1"
    "8 22.88C90.91 21.2 91.63 19.52 92.35 17.84C93.18 15.92 94 14 94.83 12.07C95.2 11.21 95.63 10.35 95.95 9.46ZM78"
    ".43 25.7C78.37 25.78 78.36 25.88 78.4 25.97C78.55 26.31 79.1 26.97 79.35 27.3C80.19 28.48 81.04 29.66 81.89 30"
    ".84C82.5 31.7 83.12 32.56 83.74 33.42C83.97 33.74 84.2 34.06 84.43 34.38C84.55 34.55 84.82 35.04 85.09 34.72C8"
    "5.26 34.52 86.45 31.57 86.66 31.08C87.02 30.24 87.38 29.41 87.74 28.57C87.98 28.02 87.99 28.13 87.64 27.63C87."
    "48 27.42 87.33 27.21 87.18 27C86.27 25.72 85.35 24.45 84.44 23.18C83.91 22.44 83.37 21.7 82.84 20.95C82.29 20."
    "18 82.25 20.54 81.71 21.27C80.61 22.74 79.51 24.22 78.43 25.7ZM67.91 39.91C67.56 40.38 68.66 40.48 68.87 40.53"
    "C69.32 40.65 69.77 40.77 70.21 40.91C73.49 41.97 76.58 43.6 79.25 45.79C79.44 45.94 79.92 46.55 80.17 46.18C80"
    ".37 45.89 80.52 45.38 80.66 45.05C81.08 44.09 81.49 43.12 81.9 42.16C82.22 41.43 82.53 40.71 82.84 39.99C83.08"
    " 39.42 83.09 39.54 82.73 39.04C82.42 38.61 82.11 38.17 81.8 37.74C80.71 36.22 79.62 34.71 78.53 33.19C77.75 32"
    ".11 76.98 31.02 76.2 29.94C75.78 29.36 75.72 29.35 75.3 29.93C74.99 30.34 74.68 30.76 74.37 31.17C72.22 34.09 "
    "70.05 36.99 67.91 39.91Z"
    "'/></svg>";

// Keep the editor and the video session out of the menu process.
@interface KnurlMenu : NSObject <NSApplicationDelegate, NSMenuDelegate>
@property NSStatusItem *item;
@property NSMenuItem *au, *mx, *camera, *lights, *login, *manager, *restart, *updateItem, *version, *scenesItem, *overlaysItem;
@property NSMenu *sceneMenu, *overlayMenu;
@property NSString *bin, *bundlePath, *config, *runningBuild, *runningVersion;
@property NSTask *session, *editor, *extTask, *previewTask;
@property NSMutableData *pending, *errPending;
@property BOOL restarting, updating, reopenSettings;
@end

static NSString *const kKnurlRelaunchNotification = @"com.github.nicknisi.knurl.relaunch";

static BOOL kn_menu_should_open_settings(NSArray<NSString *> *args) {
    return !(args.count == 3 && [args[1] isEqual:@"menu"]);
}

static NSString *kn_menu_config_arg(NSArray<NSString *> *args, NSString *fallback) {
    if (args.count == 3 && ([args[1] isEqual:@"menu"] || [args[1] isEqual:@"menu-settings"])) {
        return args[2];
    }
    return fallback;
}

static void activateRunningApp(NSRunningApplication *app) {
    if (!app) return;
    if (@available(macOS 14.0, *)) {
        [NSApp yieldActivationToApplication:app];
    }
    [app activateWithOptions:NSApplicationActivateAllWindows];
}

static NSString *buildLabel(NSDictionary *info) {
    NSString *version = info[@"CFBundleShortVersionString"];
    NSString *build = info[@"CFBundleVersion"];
    if (!version.length) return nil;
    return build.length && ![version isEqual:build] ?
        [NSString stringWithFormat:@"%@ (%@)", version, build] : version;
}

@implementation KnurlMenu
- (NSMenuItem *)add:(NSString *)label action:(SEL)action {
    NSMenuItem *item = [self.item.menu addItemWithTitle:label action:action keyEquivalent:@""];
    item.target = self;
    item.enabled = action != NULL;
    return item;
}

- (NSTask *)task:(NSString *)name args:(NSArray *)args {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:[self.bin stringByAppendingPathComponent:name]];
    task.arguments = args;
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    return task;
}

- (void)alert:(NSString *)title message:(NSString *)message {
    NSAlert *alert = [NSAlert new];
    alert.messageText = title;
    alert.informativeText = message;
    [NSApp activate];
    [alert runModal];
}

// These commands have bounded output. Wait off the UI thread, including
// while macOS waits for approval of a System Extension request.
- (void)command:(NSArray *)args done:(void (^)(BOOL, NSString *))done {
    NSTask *task = [self task:@"knurl" args:args];
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        BOOL ok = [task launchAndReturnError:&error];
        NSString *text = error.localizedDescription;
        if (ok) {
            NSData *data = pipe.fileHandleForReading.readDataToEndOfFile;
            [task waitUntilExit];
            text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            ok = task.terminationStatus == 0;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(ok, text ?: @""); });
    });
}

- (void)receive:(NSData *)data {
    [self.pending appendData:data];
    while (self.pending.length) {
        const char *start = self.pending.bytes;
        const char *end = memchr(start, '\n', self.pending.length);
        if (!end) break;
        NSString *line = [[NSString alloc] initWithBytes:start length:end-start encoding:NSUTF8StringEncoding];
        [self.pending replaceBytesInRange:NSMakeRange(0, end-start+1) withBytes:NULL length:0];
        if ([line hasPrefix:@"Camera: "]) self.camera.title = line;
        if ([line hasPrefix:@"AU05: "]) self.au.title = line;
        if ([line hasPrefix:@"MX Master 4: "]) self.mx.title = line;
        if ([line hasPrefix:@"Inputs: "]) {
            self.au.title = @"AU05: inactive";
            self.mx.title = @"MX Master 4: inactive";
        }
    }
}

- (NSString *)installedBuild {
    // NSBundle caches the old plist when Homebrew replaces a running app.
    NSString *path = [self.bin.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"Info.plist"];
    return buildLabel([NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:path] error:NULL]);
}

- (void)refreshCameraMenus {
    if (!self.sceneMenu && !self.overlayMenu) return;
    [self.sceneMenu removeAllItems];
    [self.overlayMenu removeAllItems];
    NSData *data = self.config.length ? [NSData dataWithContentsOfFile:self.config] : nil;
    NSDictionary *root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSDictionary *cam = [root isKindOfClass:NSDictionary.class] && [root[@"camera"] isKindOfClass:NSDictionary.class]
        ? root[@"camera"] : @{};
    NSString *activeScene = [cam[@"active_scene"] isKindOfClass:NSString.class] ? cam[@"active_scene"] : @"";
    NSDictionary *scenes = [cam[@"scenes"] isKindOfClass:NSDictionary.class] ? cam[@"scenes"] : @{};
    NSDictionary *overlays = [cam[@"overlays"] isKindOfClass:NSDictionary.class] ? cam[@"overlays"] : @{};

    if (self.sceneMenu) {
        if (!scenes.count) {
            NSMenuItem *empty = [self.sceneMenu addItemWithTitle:@"No scenes configured" action:NULL keyEquivalent:@""];
            empty.enabled = NO;
        } else {
            NSMenuItem *none = [self.sceneMenu addItemWithTitle:@"None (Default)" action:@selector(selectScene:) keyEquivalent:@""];
            none.target = self;
            none.representedObject = @"none";
            none.state = activeScene.length == 0 ? NSControlStateValueOn : NSControlStateValueOff;
            [self.sceneMenu addItem:NSMenuItem.separatorItem];
            for (NSString *name in [scenes.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
                NSMenuItem *mi = [self.sceneMenu addItemWithTitle:name action:@selector(selectScene:) keyEquivalent:@""];
                mi.target = self;
                mi.representedObject = name;
                mi.state = [name isEqualToString:activeScene] ? NSControlStateValueOn : NSControlStateValueOff;
            }
        }
    }

    if (self.overlayMenu) {
        if (!overlays.count) {
            NSMenuItem *empty = [self.overlayMenu addItemWithTitle:@"No overlays configured" action:NULL keyEquivalent:@""];
            empty.enabled = NO;
        } else {
            NSArray *activeList = nil;
            if (activeScene.length && [scenes[activeScene] isKindOfClass:NSDictionary.class]) {
                id ovs = scenes[activeScene][@"overlays"];
                if ([ovs isKindOfClass:NSArray.class]) activeList = ovs;
            } else if ([cam[@"active_overlays"] isKindOfClass:NSArray.class]) {
                activeList = cam[@"active_overlays"];
            }
            NSSet *activeSet = [NSSet setWithArray:activeList ?: @[]];
            for (NSString *name in [overlays.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
                NSMenuItem *mi = [self.overlayMenu addItemWithTitle:name action:@selector(toggleOverlay:) keyEquivalent:@""];
                mi.target = self;
                mi.representedObject = name;
                mi.state = [activeSet containsObject:name] ? NSControlStateValueOn : NSControlStateValueOff;
            }
            if (activeSet.count) {
                [self.overlayMenu addItem:NSMenuItem.separatorItem];
                NSMenuItem *clr = [self.overlayMenu addItemWithTitle:@"Clear Overlays" action:@selector(clearOverlays:) keyEquivalent:@""];
                clr.target = self;
            }
        }
    }
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    (void)menu;
    NSString *installed = [self installedBuild];
    self.version.title = [NSString stringWithFormat:@"Running: Knurl %@", self.runningBuild];
    self.restart.title = !installed ? @"Restart unavailable: app missing" :
        [installed isEqual:self.runningBuild] ? @"Restart Knurl" :
        [NSString stringWithFormat:@"Restart into Knurl %@", installed];
    self.restart.enabled = installed != nil && !self.restarting && !self.updating;
    self.updateItem.enabled = !self.restarting && !self.updating;
    [self refreshCameraMenus];
}

- (void)relaunch {
    NSWorkspaceOpenConfiguration *options = NSWorkspaceOpenConfiguration.configuration;
    options.createsNewApplicationInstance = YES;
    options.arguments = @[self.reopenSettings ? @"menu-settings" : @"menu", self.config];
    NSURL *url = [NSURL fileURLWithPath:self.bin.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent];
    [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:options
        completionHandler:^(NSRunningApplication *app, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (app) { [NSApp terminate:nil]; return; }
                self.restarting = NO;
                self.reopenSettings = NO;
                self.item.button.enabled = YES;
                [self alert:@"Knurl couldn't restart" message:error.localizedDescription ?: @"Check the installed app, then try Start Manager."];
            });
        }];
}

- (void)beginRestart {
    self.restarting = YES;
    self.item.button.enabled = NO;
    if (self.previewTask.running) [self.previewTask terminate];
    // The manager restores the wheels and releases its lock before the next launch.
    if (!self.session) [self relaunch];
    else if (self.session.running) [self.session terminate];
}

- (void)restartKnurl:(id)sender {
    (void)sender;
    if (self.restarting || self.updating) return;
    if (self.editor.running || self.extTask.running) {
        [self alert:@"Before restarting Knurl" message:self.editor.running ?
            @"Save any edits and close Settings, then restart Knurl." :
            @"Finish camera extension setup before restarting Knurl."];
        return;
    }
    if (![self installedBuild]) {
        [self alert:@"Knurl app not found" message:@"Reinstall Knurl, then reopen it. Your settings are stored separately."];
        return;
    }
    self.reopenSettings = NO;
    [self beginRestart];
}

- (void)handleUpdateRelaunch:(NSNotification *)note {
    (void)note;
    if (self.restarting || self.updating || self.extTask.running) return;
    NSString *installed = [self installedBuild];
    if (!installed || [installed isEqual:self.runningBuild]) return;
    self.reopenSettings = YES;
    [self beginRestart];
}

- (void)checkForUpdates:(id)sender {
    (void)sender;
    if (self.updating || self.restarting) return;
    self.updating = YES;
    self.updateItem.enabled = NO;
    self.updateItem.title = @"Checking for Updates…";
    NSString *appPath = self.bundlePath.length ? self.bundlePath :
        self.bin.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
    kn_update_check(appPath, self.runningVersion, ^(KnUpdateInfo *info) {
        self.updating = NO;
        self.updateItem.enabled = YES;
        self.updateItem.title = @"Check for Updates…";
        if (info.status == KnUpdateStatusError) {
            [self alert:@"Update check failed" message:info.message ?: @"Could not check for updates."];
            return;
        }
        if (info.status == KnUpdateStatusUpToDate) {
            [self alert:@"Knurl is up to date" message:info.message ?: @"You're on the latest version."];
            return;
        }
        NSAlert *prompt = [NSAlert new];
        prompt.messageText = [NSString stringWithFormat:@"Knurl %@ is available", info.latestVersion ?: @""];
        if (info.canInstall) {
            prompt.informativeText = [NSString stringWithFormat:@"You're running Knurl %@. Install the update and restart Knurl?", info.currentVersion ?: self.runningBuild];
            [prompt addButtonWithTitle:@"Install and Restart"];
            [prompt addButtonWithTitle:@"Release Notes"];
            [prompt addButtonWithTitle:@"Later"];
        } else {
            prompt.informativeText = [NSString stringWithFormat:@"You're running Knurl %@.\n\n%@",
                info.currentVersion ?: self.runningBuild, info.message ?: @"Download the latest release from GitHub."];
            [prompt addButtonWithTitle:@"Open Release Page"];
            [prompt addButtonWithTitle:@"Later"];
        }
        [NSApp activate];
        NSModalResponse resp = [prompt runModal];
        if (info.canInstall) {
            if (resp == NSAlertSecondButtonReturn && info.releaseURL.length) {
                [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:info.releaseURL]];
                return;
            }
            if (resp != NSAlertFirstButtonReturn) return;
            if (self.editor.running || self.extTask.running) {
                [self alert:@"Before updating Knurl" message:self.editor.running ?
                    @"Save any edits and close Settings, then check for updates again." :
                    @"Finish camera extension setup before updating Knurl."];
                return;
            }
            self.updating = YES;
            self.updateItem.enabled = NO;
            self.updateItem.title = [NSString stringWithFormat:@"Installing Knurl %@…", info.latestVersion ?: @""];
            kn_update_install(appPath, info, ^(BOOL ok, NSString *errMsg) {
                self.updating = NO;
                self.updateItem.enabled = YES;
                self.updateItem.title = @"Check for Updates…";
                if (!ok) {
                    [self alert:@"Update failed" message:errMsg ?: @"Could not install the update."];
                    return;
                }
                self.reopenSettings = NO;
                [self beginRestart];
            });
        } else if (resp == NSAlertFirstButtonReturn && info.releaseURL.length) {
            [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:info.releaseURL]];
        }
    });
}

- (void)start {
    if (self.session || self.restarting) return;
    NSTask *task = [self task:@"knurl" args:@[@"session", self.config]];
    self.session = task;
    self.pending = [NSMutableData data];
    self.errPending = [NSMutableData data];
    NSPipe *pipe = [NSPipe pipe];
    NSPipe *errPipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = errPipe;
    __weak NSTask *source = task;
    pipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *reader) {
        NSData *bytes = reader.availableData;
        if (!bytes.length) { reader.readabilityHandler = nil; return; }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (source && source == self.session) [self receive:bytes];
        });
    };
    errPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *reader) {
        NSData *bytes = reader.availableData;
        if (!bytes.length) { reader.readabilityHandler = nil; return; }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (source && source == self.session && self.errPending.length < 4096) [self.errPending appendData:bytes];
        });
    };
    task.terminationHandler = ^(NSTask *finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.session != finished) return;
            self.session = nil;
            self.manager.title = @"Start Manager";
            self.au.title = @"Manager stopped";
            self.camera.title = @"Camera: off";
            self.mx.title = @"Inputs: inactive";
            if (self.restarting) { [self relaunch]; return; }
            if (finished.terminationStatus != 0 && finished.terminationReason == NSTaskTerminationReasonExit) {
                NSString *detail = [[NSString alloc] initWithData:self.errPending encoding:NSUTF8StringEncoding];
                detail = [detail stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                NSString *msg = detail.length ? detail :
                    @"Check your configuration, Input Monitoring and Accessibility permissions. Quit any other running Knurl manager first.";
                [self alert:@"Knurl couldn't start" message:msg];
            }
        });
    };
    NSError *error = nil;
    if ([task launchAndReturnError:&error]) self.manager.title = @"Stop Manager";
    else {
        pipe.fileHandleForReading.readabilityHandler = nil;
        errPipe.fileHandleForReading.readabilityHandler = nil;
        self.session = nil;
        [self alert:@"Manager unavailable" message:error.localizedDescription];
    }
}

- (void)toggleManager:(id)sender {
    if (self.session.running) [self.session terminate];
    else if (![[self installedBuild] isEqual:self.runningBuild]) [self restartKnurl:sender];
    else [self start];
}

- (void)settings:(NSMenuItem *)item {
    if (self.editor.running) {
        activateRunningApp([NSRunningApplication runningApplicationWithProcessIdentifier:self.editor.processIdentifier]);
        return;
    }
    NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
    if (bundleID.length && self.bin.length) {
        NSString *guiPath = [[self.bin stringByAppendingPathComponent:@"knurl-gui"] stringByResolvingSymlinksInPath];
        for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleID]) {
            if ([app.executableURL.path.stringByResolvingSymlinksInPath isEqualToString:guiPath]) {
                activateRunningApp(app);
                return;
            }
        }
    }
    NSArray *args = item.tag == 1 ? @[self.config, @"camera"] : @[self.config];
    self.editor = [self task:@"knurl-gui" args:args];
    NSError *error = nil;
    if (![self.editor launchAndReturnError:&error]) {
        [self alert:@"Settings unavailable" message:error.localizedDescription];
        return;
    }
    if (@available(macOS 14.0, *)) {
        if (bundleID.length) [NSApp yieldActivationToApplicationWithBundleIdentifier:bundleID];
    }
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    (void)sender; (void)flag;
    if (!self.restarting) [self settings:nil];
    return NO;
}

- (void)previewCamera:(id)sender {
    (void)sender;
    if (self.previewTask.running) {
        [[NSRunningApplication runningApplicationWithProcessIdentifier:self.previewTask.processIdentifier]
            activateWithOptions:NSApplicationActivateAllWindows];
        return;
    }
    self.previewTask = [self task:@"KnurlDesktop" args:@[@"preview"]];
    NSError *error = nil;
    if (![self.previewTask launchAndReturnError:&error]) {
        self.previewTask = nil;
        [self alert:@"Camera preview unavailable" message:error.localizedDescription ?: @"Could not open camera preview."];
    }
}

- (void)selectScene:(NSMenuItem *)item {
    NSString *name = item.representedObject;
    if (![name isKindOfClass:NSString.class] || !name.length) return;
    [self command:@[@"camera", @"--config", self.config, @"scene", name] done:^(BOOL ok, NSString *text) {
        if (!ok) [self alert:@"Scene switch failed" message:text];
    }];
}

- (void)toggleOverlay:(NSMenuItem *)item {
    NSString *name = item.representedObject;
    if (![name isKindOfClass:NSString.class] || !name.length) return;
    [self command:@[@"camera", @"--config", self.config, @"overlay", @"toggle", name] done:^(BOOL ok, NSString *text) {
        if (!ok) [self alert:@"Overlay toggle failed" message:text];
    }];
}

- (void)clearOverlays:(id)sender {
    (void)sender;
    [self command:@[@"camera", @"--config", self.config, @"overlay", @"clear"] done:^(BOOL ok, NSString *text) {
        if (!ok) [self alert:@"Overlay clear failed" message:text];
    }];
}

- (void)toggleLights:(NSMenuItem *)item {
    item.enabled = NO;
    self.lights.title = @"Lights: updating";
    [self command:@[@"lights", @"--config", self.config, @"toggle"] done:^(BOOL ok, NSString *text) {
        item.enabled = YES;
        NSDictionary *result = [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        if (!ok || ![result isKindOfClass:NSDictionary.class] || !result.count) {
            self.lights.title = @"Lights: check Settings";
            return;
        }
        NSUInteger on = 0;
        for (NSDictionary *light in result.allValues) if ([light[@"on"] boolValue]) ++on;
        self.lights.title = [NSString stringWithFormat:@"Lights: %lu of %lu on", (unsigned long)on, (unsigned long)result.count];
    }];
}

- (void)startup:(NSMenuItem *)item {
    item.enabled = NO;
    NSString *action = item.state == NSControlStateValueOn ? @"off" : @"desktop";
    [self command:@[@"login", action] done:^(BOOL ok, NSString *text) {
        item.enabled = YES;
        if (ok) item.state = [action isEqual:@"desktop"] ? NSControlStateValueOn : NSControlStateValueOff;
        else [self alert:@"Login settings unchanged" message:text];
    }];
}

- (void)extension:(NSMenuItem *)item {
    item.enabled = NO;
    NSTask *task = [self task:@"knurl" args:@[@"camera", item.tag == 1 ? @"uninstall" : @"install"]];
    self.extTask = task;
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        BOOL ok = [task launchAndReturnError:&error];
        NSString *text = error.localizedDescription;
        if (ok) {
            NSData *data = pipe.fileHandleForReading.readDataToEndOfFile;
            [task waitUntilExit];
            text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            ok = task.terminationStatus == 0;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.extTask == task) self.extTask = nil;
            item.enabled = YES;
            if (!ok && task.terminationReason == NSTaskTerminationReasonUncaughtSignal) return;
            [self alert:ok ? @"Knurl Camera" : @"Camera setup failed"
                message:ok && item.tag != 1 ? [(text ?: @"") stringByAppendingString:@"Open Camera Sources to choose your cameras. Changes save automatically."] : (text ?: @"")];
        });
    });
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    (void)note;
    self.bin = NSBundle.mainBundle.executablePath.stringByDeletingLastPathComponent;
    self.bundlePath = self.bin.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.stringByResolvingSymlinksInPath;
    NSArray *args = NSProcessInfo.processInfo.arguments;
    NSString *base = NSProcessInfo.processInfo.environment[@"XDG_CONFIG_HOME"];
    if (!base.isAbsolutePath) base = [NSHomeDirectory() stringByAppendingPathComponent:@".config"];
    self.config = kn_menu_config_arg(args, [base stringByAppendingPathComponent:@"knurl/config.json"]);
    BOOL openSettingsOnLaunch = kn_menu_should_open_settings(args);
    self.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    NSImage *icon = [[NSImage alloc] initWithData:[NSData dataWithBytes:NARWHAL length:sizeof(NARWHAL) - 1]];
    icon.size = NSMakeSize(18, 18);
    icon.template = YES;
    icon.accessibilityDescription = @"Knurl";
    self.item.button.image = icon ?: [NSImage imageWithSystemSymbolName:@"dial.medium" accessibilityDescription:@"Knurl"];
    self.item.button.toolTip = @"Knurl";
    self.item.menu = [NSMenu new];
    self.item.menu.autoenablesItems = NO;
    self.runningBuild = buildLabel(NSBundle.mainBundle.infoDictionary) ?: @"unknown";
    self.runningVersion = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"";
    self.version = [self add:@"" action:NULL];
    self.au = [self add:@"AU05: inactive" action:NULL];
    self.mx = [self add:@"MX Master 4: inactive" action:NULL];
    self.camera = [self add:@"Camera: off" action:NULL];
    self.lights = [self add:@"Lights: on demand" action:NULL];
    [self.item.menu addItem:NSMenuItem.separatorItem];
    [self add:@"Toggle Lights" action:@selector(toggleLights:)];
    [self add:@"Preview Camera…" action:@selector(previewCamera:)];
    self.scenesItem = [self add:@"Scene" action:NULL];
    self.scenesItem.enabled = YES;
    self.sceneMenu = [NSMenu new];
    self.scenesItem.submenu = self.sceneMenu;
    self.overlaysItem = [self add:@"Overlays" action:NULL];
    self.overlaysItem.enabled = YES;
    self.overlayMenu = [NSMenu new];
    self.overlaysItem.submenu = self.overlayMenu;
    [self add:@"Camera Sources…" action:@selector(settings:)].tag = 1;
    [self add:@"Set Up Camera Extension…" action:@selector(extension:)];
    [self add:@"Remove Camera Extension…" action:@selector(extension:)].tag = 1;
    [self.item.menu addItem:NSMenuItem.separatorItem];
    [self add:@"Open Settings…" action:@selector(settings:)].keyEquivalent = @",";
    self.manager = [self add:@"Start Manager" action:@selector(toggleManager:)];
    self.updateItem = [self add:@"Check for Updates…" action:@selector(checkForUpdates:)];
    self.restart = [self add:@"Restart Knurl" action:@selector(restartKnurl:)];
    self.item.menu.delegate = self;
    [self menuNeedsUpdate:self.item.menu];
    self.login = [self add:@"Start at Login" action:@selector(startup:)];
    self.login.enabled = NO;
    [self command:@[@"login", @"status"] done:^(BOOL ok, NSString *text) {
        self.login.enabled = ok;
        self.login.state = [text hasPrefix:@"on:"] ? NSControlStateValueOn : NSControlStateValueOff;
    }];
    [self.item.menu addItem:NSMenuItem.separatorItem];
    [self add:@"Quit Knurl" action:@selector(quit:)].keyEquivalent = @"q";
    [NSDistributedNotificationCenter.defaultCenter addObserver:self
                                                      selector:@selector(handleUpdateRelaunch:)
                                                          name:kKnurlRelaunchNotification
                                                        object:self.bundlePath];
    [self start];
    if (openSettingsOnLaunch) [self settings:nil];
}

- (void)quit:(id)sender { (void)sender; [NSApp terminate:nil]; }
- (void)applicationWillTerminate:(NSNotification *)note {
    (void)note;
    [NSDistributedNotificationCenter.defaultCenter removeObserver:self];
    if (self.session.running) [self.session terminate];
    if (self.extTask.running) [self.extTask terminate];
    if (self.previewTask.running) [self.previewTask terminate];
}
@end

int32_t kn_menu(void) {
    if (![NSBundle.mainBundle.bundlePath hasSuffix:@".app"]) return -1;
    NSApplication *app = NSApplication.sharedApplication;
    [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
    __attribute__((objc_precise_lifetime)) KnurlMenu *delegate = [KnurlMenu new];
    app.delegate = delegate;
    [app run];
    return 0;
}
