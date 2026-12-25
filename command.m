// The `trackpad` command: TrackpadInverter run from the terminal with an argument.
// The menu bar app does the work; this only changes its settings, tells it, and reads what it publishes.
#import "shared.h"

static NSString *engineID(void) { return NSBundle.mainBundle.bundleIdentifier; }

NSURL *containerApp(void) {
    NSArray *p = NSBundle.mainBundle.bundleURL.pathComponents;
    NSUInteger n = p.count;
    if (n < 6 || ![[p subarrayWithRange:NSMakeRange(n - 4, 3)] isEqual:@[@"Contents", @"Library", @"LoginItems"]]) return nil;
    return [NSURL fileURLWithPathComponents:[p subarrayWithRange:NSMakeRange(0, n - 4)]];
}

NSArray<NSRunningApplication *> *othersRunning(NSString *bundleID) {
    NSMutableArray *a = [NSMutableArray new];
    for (NSRunningApplication *r in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleID])
        if (r.processIdentifier != getpid() && !r.terminated) [a addObject:r];
    return a;
}

static void say(NSString *s) { printf("%s\n", s.UTF8String); }
static void sayf(NSString *key, NSString *value) { say([tr(key) stringByReplacingOccurrencesOfString:@"%@" withString:value]); }

static BOOL waitFor(double seconds, BOOL (^done)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (end.timeIntervalSinceNow > 0) {
        if (done()) return YES;
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        usleep(50000);
    }
    return done();
}

static id setting(NSString *key) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)engineID());
    return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)engineID()));
}
static BOOL flag(NSString *key) { return [setting(key) boolValue]; }
static BOOL inverted(void) { id v = setting(@"inverted"); return v ? [v boolValue] : YES; }
static void set(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, (__bridge CFStringRef)engineID());
    CFPreferencesAppSynchronize((__bridge CFStringRef)engineID());
}

static int run(NSString *tool, NSArray *args) {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:tool]; t.arguments = args;
    t.standardOutput = t.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![t launchAndReturnError:nil]) return -1;
    [t waitUntilExit];
    return t.terminationStatus;
}

static BOOL engineRunning(void) { return othersRunning(engineID()).count > 0; }
static BOOL quitAll(NSString *bundleID) {
    for (NSRunningApplication *r in othersRunning(bundleID)) [r terminate];
    return waitFor(8, ^{ return (BOOL)(othersRunning(bundleID).count == 0); });
}
static BOOL startEngine(void) {
    if (engineRunning()) return YES;
    for (NSString *k in @[@"turned", @"connected", @"needsAccessibility", @"permission", @"settled"]) set(k, nil);
    run(@"/usr/bin/open", @[@"-g", NSBundle.mainBundle.bundlePath]);
    return waitFor(8, ^{ return engineRunning(); });
}
// "settled" turns to YES when the trackpad answers, or when the engine stops waiting for it.
static void waitUntilSettled(void) { waitFor(20, ^{ return flag(@"settled"); }); }

static NSURL *loginItem(void) {
    return [[NSURL fileURLWithPath:NSHomeDirectory()] URLByAppendingPathComponent:
        [NSString stringWithFormat:@"Library/LaunchAgents/%@.plist", engineID()]];
}
static BOOL opensAtLogin(void) { return [NSFileManager.defaultManager fileExistsAtPath:loginItem().path]; }

static int status(void) {
    BOOL on = engineRunning(), missing = NO;
    sayf(@"Mode:        %@", inverted() ? tr(@"inverted (USB towards you)") : tr(@"normal (USB away from you)"));
    sayf(@"App:         %@", on ? tr(@"open") : tr(@"closed, so the trackpad works as usual"));
    if (on) {
        BOOL needs = flag(@"needsAccessibility"), allowed = flag(@"permission");
        missing = needs && !allowed;
        sayf(@"Trackpad:    %@", !flag(@"connected") ? tr(@"not connected") : !flag(@"settled") ? tr(@"not answering yet, trying again")
             : flag(@"turned") ? tr(@"connected, turned 180°") : tr(@"connected"));
        sayf(@"Permission:  %@", !needs ? tr(@"not needed") : allowed ? tr(@"granted") : tr(@"missing, run: trackpad setup"));
    }
    sayf(@"At login:    %@", opensAtLogin() ? tr(@"opens by itself") : tr(@"does not open"));
    return missing;
}

static int turn(BOOL on) {
    BOOL running = engineRunning();
    if (running) set(@"settled", @NO);
    set(@"inverted", @(on));
    if (running) {
        [NSDistributedNotificationCenter.defaultCenter postNotificationName:[engineID() stringByAppendingString:@".changed"]
            object:nil userInfo:nil deliverImmediately:YES];
    } else if (!on) {
        say(tr(@"Normal. The app is closed, so there was nothing to turn back."));
        return 0;
    } else if (!startEngine()) {
        say(tr(@"The app did not open."));
        return 1;
    }
    waitUntilSettled();
    if (!on && !flag(@"turned") && flag(@"settled")) { say(tr(@"Normal: the USB port goes away from you.")); return 0; }
    if (on && !flag(@"connected")) { say(tr(@"Saved. The trackpad will turn when you connect it.")); return 0; }
    if (on && (flag(@"turned") || (flag(@"needsAccessibility") && flag(@"permission")))) {
        say(tr(@"Inverted: the USB port goes towards you."));
        return 0;
    }
    say(on && flag(@"needsAccessibility") ? tr(@"This trackpad needs a permission. Run: trackpad setup")
                                          : tr(@"The trackpad did not answer. Quit the app and try again."));
    return 1;
}

static int setup(void) {
    if (!inverted()) { say(tr(@"The mode is normal, so no permission is needed. To invert it, run: trackpad on")); return 0; }
    if (!startEngine()) { say(tr(@"The app did not open.")); return 1; }
    waitUntilSettled();
    if (!flag(@"connected")) { say(tr(@"Connect your Magic Trackpad and run this again.")); return 1; }
    if (!flag(@"needsAccessibility")) { say(tr(@"All set: your trackpad does not need any permission.")); return 0; }
    if (flag(@"permission")) { say(tr(@"All set: the permission is already granted.")); return 0; }
    // macOS ties the permission to the exact build, so one given to a previous build only gets in the way.
    quitAll(engineID());
    run(@"/usr/bin/tccutil", @[@"reset", @"Accessibility", engineID()]);
    if (!startEngine()) { say(tr(@"The app did not open.")); return 1; }
    say(tr(@"Only you can grant this permission. In the window that opens, turn on TrackpadInverter."));
    waitUntilSettled();
    run(@"/usr/bin/open", @[@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]);
    if (waitFor(180, ^{ return flag(@"permission"); })) { say(tr(@"All set: permission granted.")); return 0; }
    say(tr(@"Still missing. When you turn it on, the app will notice by itself."));
    return 1;
}

static int login(BOOL on) {
    NSFileManager *f = NSFileManager.defaultManager;
    if (!on) {
        if (opensAtLogin() && ![f removeItemAtURL:loginItem() error:nil]) { say(tr(@"Could not change it.")); return 1; }
        say(tr(@"The app will not open at login."));
        return 0;
    }
    [f createDirectoryAtURL:loginItem().URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    NSDictionary *d = @{@"Label": engineID(), @"RunAtLoad": @YES,
                        @"ProgramArguments": @[@"/usr/bin/open", @"-g", NSBundle.mainBundle.bundlePath]};
    if (![d writeToURL:loginItem() error:nil]) { say(tr(@"Could not change it.")); return 1; }
    say(tr(@"The app will open at login."));
    return 0;
}

static int quit(void) {
    NSURL *app = containerApp();
    NSString *window = app ? [NSBundle bundleWithURL:app].bundleIdentifier : nil;
    BOOL closed = !window || quitAll(window);
    return quitAll(engineID()) && closed ? 0 : 1;
}

static int uninstall(BOOL sure) {
    NSURL *app = containerApp();
    if (!app) { say(tr(@"This copy was not installed with install.sh. Quit the app and delete its folder.")); return 1; }
    if (!sure) {
        printf("%s ", [tr(@"Move %@ to the Trash and delete its settings? [y/N]")
            stringByReplacingOccurrencesOfString:@"%@" withString:app.path].UTF8String);
        fflush(stdout);
        int c = getchar();
        if (c != 'y' && c != 'Y' && c != 's' && c != 'S') { say(tr(@"Nothing was changed.")); return 1; }
    }
    // Read before the translations and the settings go away.
    NSString *open = tr(@"The app is still open. Quit it and try again."), *kept = tr(@"Could not move the app to the Trash."),
             *done = tr(@"Uninstalled. The trackpad works as usual again.");
    NSString *engine = engineID(), *window = [NSBundle bundleWithURL:app].bundleIdentifier;
    NSURL *atLogin = loginItem();
    if (quit()) { say(open); return 1; } // quitting is what turns the trackpad back
    NSFileManager *f = NSFileManager.defaultManager;
    if (![f trashItemAtURL:app resultingItemURL:nil error:nil]) { say(kept); return 1; }
    [f removeItemAtURL:atLogin error:nil];
    run(@"/usr/bin/tccutil", @[@"reset", @"Accessibility", engine]);
    for (NSString *d in @[engine, window]) run(@"/usr/bin/defaults", @[@"delete", d]);
    NSString *script = NSProcessInfo.processInfo.environment[@"TRACKPAD_COMMAND"];
    NSString *text = script ? [NSString stringWithContentsOfFile:script encoding:NSUTF8StringEncoding error:nil] : nil;
    if ([text containsString:@"TRACKPAD_COMMAND"]) [f removeItemAtPath:script error:nil];
    say(done);
    return 0;
}

static int help(int code) {
    say(tr(@"Usage: trackpad <command>"));
    NSArray *rows = @[@[@"on", tr(@"invert the trackpad (USB towards you)")],
                      @[@"off", tr(@"back to normal (USB away from you)")],
                      @[@"status", tr(@"show the mode, the trackpad and the permission")],
                      @[@"setup", tr(@"check the permission, and ask for it only if your trackpad needs it")],
                      @[@"login on|off", tr(@"open the app at login, or not")],
                      @[@"uninstall", tr(@"remove the app, its settings and its permission")]];
    for (NSArray *r in rows) printf("  %-14s %s\n", [r[0] UTF8String], [r[1] UTF8String]);
    return code;
}

int command(int argc, char **argv) {
    NSString *a = @(argv[1]), *b = argc > 2 ? @(argv[2]) : @"";
    if ([a isEqual:@"on"] || [a isEqual:@"off"]) return turn([a isEqual:@"on"]);
    if ([a isEqual:@"status"]) return status();
    if ([a isEqual:@"setup"]) return setup();
    if ([a isEqual:@"login"] && ([b isEqual:@"on"] || [b isEqual:@"off"])) return login([b isEqual:@"on"]);
    if ([a isEqual:@"uninstall"]) return uninstall([b isEqual:@"--yes"]);
    if ([a isEqual:@"quit"]) return quit();                  // for install.sh
    if ([a isEqual:@"start"]) return startEngine() ? 0 : 1;  // for install.sh
    return help([a isEqual:@"help"] ? 0 : 2);
}
