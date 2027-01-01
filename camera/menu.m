#import <AppKit/AppKit.h>

// Keep the editor and the video session out of the menu process.
@interface KnurlMenu : NSObject <NSApplicationDelegate>
@property NSStatusItem *item;
@property NSMenuItem *au, *mx, *camera, *lights, *login, *manager;
@property NSString *bin, *config;
@property NSTask *session, *editor, *extTask;
@property NSMutableData *pending, *errPending;
@end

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

- (void)start {
    if (self.session.running) return;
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
    else [self start];
}

- (void)settings:(NSMenuItem *)item {
    if (self.editor.running) {
        [[NSRunningApplication runningApplicationWithProcessIdentifier:self.editor.processIdentifier]
            activateWithOptions:NSApplicationActivateAllWindows];
        return;
    }
    NSArray *args = item.tag == 1 ? @[self.config, @"camera"] : @[self.config];
    self.editor = [self task:@"knurl-gui" args:args];
    NSError *error = nil;
    if (![self.editor launchAndReturnError:&error]) [self alert:@"Settings unavailable" message:error.localizedDescription];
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
                message:ok ? [(text ?: @"") stringByAppendingString:@"Open Camera Sources and save to apply your selection."] : (text ?: @"")];
        });
    });
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    self.bin = NSBundle.mainBundle.executablePath.stringByDeletingLastPathComponent;
    NSArray *args = NSProcessInfo.processInfo.arguments;
    NSString *base = NSProcessInfo.processInfo.environment[@"XDG_CONFIG_HOME"];
    if (!base.isAbsolutePath) base = [NSHomeDirectory() stringByAppendingPathComponent:@".config"];
    self.config = args.count == 3 && [args[1] isEqual:@"menu"] ? args[2] :
        [base stringByAppendingPathComponent:@"knurl/config.json"];
    self.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    self.item.button.image = [NSImage imageWithSystemSymbolName:@"dial.medium" accessibilityDescription:@"Knurl"];
    self.item.button.toolTip = @"Knurl";
    self.item.menu = [NSMenu new];
    self.item.menu.autoenablesItems = NO;
    self.au = [self add:@"AU05: inactive" action:NULL];
    self.mx = [self add:@"MX Master 4: inactive" action:NULL];
    self.camera = [self add:@"Camera: off" action:NULL];
    self.lights = [self add:@"Lights: on demand" action:NULL];
    [self.item.menu addItem:NSMenuItem.separatorItem];
    [self add:@"Toggle Lights" action:@selector(toggleLights:)];
    [self add:@"Camera Sources…" action:@selector(settings:)].tag = 1;
    [self add:@"Set Up Camera Extension…" action:@selector(extension:)];
    [self add:@"Remove Camera Extension…" action:@selector(extension:)].tag = 1;
    [self.item.menu addItem:NSMenuItem.separatorItem];
    [self add:@"Open Settings…" action:@selector(settings:)].keyEquivalent = @",";
    self.manager = [self add:@"Start Manager" action:@selector(toggleManager:)];
    self.login = [self add:@"Start at Login" action:@selector(startup:)];
    self.login.enabled = NO;
    [self command:@[@"login", @"status"] done:^(BOOL ok, NSString *text) {
        self.login.enabled = ok;
        self.login.state = [text hasPrefix:@"on:"] ? NSControlStateValueOn : NSControlStateValueOff;
    }];
    [self.item.menu addItem:NSMenuItem.separatorItem];
    [self add:@"Quit Knurl" action:@selector(quit:)].keyEquivalent = @"q";
    [self start];
}

- (void)quit:(id)sender { [NSApp terminate:nil]; }
- (void)applicationWillTerminate:(NSNotification *)note {
    if (self.session.running) [self.session terminate];
    if (self.extTask.running) [self.extTask terminate];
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
