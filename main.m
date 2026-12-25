#import "shared.h"
#import <ApplicationServices/ApplicationServices.h>
#import <IOKit/IOKitLib.h>
#import <dlfcn.h>
#import <stdatomic.h>

static BOOL gInverted = YES, gScrollIsOurs = NO;
static BOOL gOurs = NO;
static CFMachPortRef gTap;
static CGPoint gLast;
static CFAbsoluteTime gLastTime;

static double motion(double loc, double prev, double delta) {
    double d = loc - prev;
    if (d == 0) return delta;
    return fabs(d - delta) <= 1.5 ? d : delta;
}

static CGPoint clampTo(CGPoint p, const CGRect *r, int n) {
    CGPoint best = p; double bestD = INFINITY;
    for (int i = 0; i < n; i++) {
        CGPoint q = { fmin(fmax(p.x, CGRectGetMinX(r[i])), CGRectGetMaxX(r[i]) - 1),
                      fmin(fmax(p.y, CGRectGetMinY(r[i])), CGRectGetMaxY(r[i]) - 1) };
        double d = hypot(q.x - p.x, q.y - p.y);
        if (d < bestD) { bestD = d; best = q; }
    }
    return best;
}

static CGPoint target(CGPoint prev, double mx, double my) { return CGPointMake(prev.x - mx, prev.y - my); }

static CGPoint clampToScreens(CGPoint p) {
    CGDirectDisplayID ids[16]; uint32_t n = 0; CGRect r[16];
    if (CGGetActiveDisplayList(16, ids, &n) != kCGErrorSuccess) return p;
    for (uint32_t i = 0; i < n; i++) r[i] = CGDisplayBounds(ids[i]);
    return clampTo(p, r, (int)n);
}

static long regInt(io_service_t s, CFStringRef key) {
    long v = -1;
    CFTypeRef t = IORegistryEntrySearchCFProperty(s, kIOServicePlane, key, NULL,
        kIORegistryIterateRecursively | kIORegistryIterateParents);
    if (t) { if (CFGetTypeID(t) == CFNumberGetTypeID()) CFNumberGetValue(t, kCFNumberLongType, &v); CFRelease(t); }
    return v;
}

static BOOL isMagicTrackpad(long vendor, long product) {
    return (vendor == 0x4c || vendor == 0x5ac) && (product == 0x30e || product == 0x265 || product == 0x324);
}

static int hidKind(CGEventRef e) {
    static CFTypeRef (*copyHID)(CGEventRef); static uint64_t (*senderID)(CFTypeRef);
    static NSMutableDictionary *cache; static dispatch_once_t once;
    dispatch_once(&once, ^{
        copyHID = dlsym(RTLD_DEFAULT, "CGEventCopyIOHIDEvent");
        senderID = dlsym(RTLD_DEFAULT, "IOHIDEventGetSenderID");
        cache = [NSMutableDictionary new];
    });
    if (!copyHID || !senderID) return -1;
    CFTypeRef h = copyHID(e);
    if (!h) return -1;
    uint64_t sid = senderID(h); CFRelease(h);
    if (!sid) return -1;
    NSNumber *c = cache[@(sid)];
    if (c) return c.intValue;
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(sid));
    if (!s) return -1;
    long v = regInt(s, CFSTR("VendorID")), p = regInt(s, CFSTR("ProductID"));
    IOObjectRelease(s);
    int kind = isMagicTrackpad(v, p);
    cache[@(sid)] = @(kind);
    return kind;
}

typedef struct { int frame; double time; int id, state, finger, hand; float x, y, vx, vy, size; int z; float r[7]; int z2[2]; float density; } Touch;
typedef struct { _Atomic double time, speed; } Pad;
static Pad gMagic, gOther;

static void touched(Pad *p, Touch *t, int n) {
    double v = 0; int on = 0;
    for (int i = 0; i < n; i++) if (t[i].state >= 3 && t[i].state <= 5) { on = 1; v = fmax(v, hypot(t[i].vx, t[i].vy)); }
    if (on) { p->time = CFAbsoluteTimeGetCurrent(); p->speed = v; }
}
static int onMagic(void *d, Touch *t, int n, double ts, int f) { touched(&gMagic, t, n); return 0; }
static int onOther(void *d, Touch *t, int n, double ts, int f) { touched(&gOther, t, n); return 0; }

// The Magic Trackpad can rotate its own surface by 180 degrees. It then reports every touch already
// turned, so macOS never moves the cursor the wrong way. Models that keep refusing use the event tap.
enum { kOrientationReport = 0xDC, kUpright = 0, kTurned = 2 };
static _Atomic BOOL gNeedsTap = NO;
static NSMutableDictionary *gPads;
static BOOL gTesting; // the tests must not turn a trackpad that is in use
// A trackpad that is waking up or reconnecting may not answer yet, so one failure means nothing.
enum { kTriesBeforeTap = 10 };
static int gTries;

static dispatch_queue_t padQueue(void) {
    static dispatch_queue_t q; static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("pads", DISPATCH_QUEUE_SERIAL); });
    return q;
}
static BOOL orient(const void *d, int to, BOOL verify) {
    int (*set)(const void *, int) = dlsym(RTLD_DEFAULT, "MTDeviceSetSurfaceOrientation");
    int (*get)(const void *, int, void *, int, int *) = dlsym(RTLD_DEFAULT, "MTDeviceGetReport");
    if (!set || !get || set(d, to)) return NO;
    if (!verify) return YES;
    uint8_t b[64] = { 0xff }; int n = 0;
    return !get(d, kOrientationReport, b, sizeof b, &n) && n > 0 && b[0] == to;
}
static BOOL (*gOrient)(const void *, int, BOOL) = orient;
static void publish(BOOL turned) {
    [NSUserDefaults.standardUserDefaults setBool:turned forKey:@"turned"];
    [NSUserDefaults.standardUserDefaults setBool:gNeedsTap forKey:@"needsAccessibility"];
    [NSUserDefaults.standardUserDefaults setBool:gPads.count > 0 forKey:@"connected"];
    [NSUserDefaults.standardUserDefaults setBool:gTries == 0 || gNeedsTap forKey:@"settled"];
}
static void orientPads(void);
static void retryLater(double seconds) {
    if (gTesting) return;
    static int latest; int mine = ++latest;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), padQueue(), ^{ if (mine == latest) orientPads(); });
}
// Runs on padQueue.
static void orientPads(void) {
    BOOL all = gInverted;
    if (gInverted) for (id d in gPads.allValues) all = all && gOrient((__bridge const void *)d, kTurned, YES);
    if (!all) for (id d in gPads.allValues) gOrient((__bridge const void *)d, kUpright, NO);
    if (all || !gInverted) { gTries = 0; gNeedsTap = NO; }
    else {
        if (gTries < kTriesBeforeTap) gTries++;
        gNeedsTap = gTries >= kTriesBeforeTap;
        retryLater(gNeedsTap ? 30 : 1);
    }
    publish(all && gPads.count);
}
static void usePads(NSMutableDictionary *pads) { gPads = pads; gTries = 0; gNeedsTap = NO; orientPads(); }

static int listenToPads(BOOL again) {
    static NSMutableSet *known; if (!known || again) known = [NSMutableSet new];
    static NSSet *used;
    void *h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW);
    if (!h) return 0;
    CFArrayRef (*list)(void) = dlsym(h, "MTDeviceCreateList");
    bool (*builtIn)(const void *) = dlsym(h, "MTDeviceIsBuiltIn");
    int (*family)(const void *, int *) = dlsym(h, "MTDeviceGetFamilyID");
    io_service_t (*service)(const void *) = dlsym(h, "MTDeviceGetService");
    void (*reg)(const void *, void *) = dlsym(h, "MTRegisterContactFrameCallback");
    int (*start)(const void *, int) = dlsym(h, "MTDeviceStart");
    if (!list || !builtIn || !family || !service || !reg || !start) return 0;
    CFArrayRef a = list(); if (!a) return 0;
    int magic = 0, added = 0; NSMutableDictionary *pads = [NSMutableDictionary new];
    for (CFIndex i = 0; i < CFArrayGetCount(a); i++) {
        const void *d = CFArrayGetValueAtIndex(a, i);
        int f = 0; family(d, &f);
        BOOL m = !builtIn(d) && f != 0x70;
        magic += m;
        uint64_t id = 0; IORegistryEntryGetRegistryEntryID(service(d), &id);
        if (m) pads[@(id)] = (__bridge NSObject *)d;
        if ([known containsObject:@(id)]) continue;
        [known addObject:@(id)];
        CFRetain(d);
        reg(d, m ? (void *)onMagic : (void *)onOther); start(d, 0); added++;
    }
    CFRelease(a);
    // Also when one disconnects: a trackpad that is off must not count as one that refuses.
    NSSet *ids = [NSSet setWithArray:pads.allKeys];
    if ((again || ![ids isEqual:used]) && !gTesting) { used = ids; dispatch_async(padQueue(), ^{ usePads(pads); }); }
    if (added) NSLog(@"new trackpads: %d, Magic Trackpad: %d", added, magic);
    return magic;
}

static int decide(int hid, double now, double tm, double vm, double to, double vo) {
    if (hid >= 0) return hid;
    BOOL m = now - tm < 0.25, o = now - to < 0.25;
    if (m && o) return vm > vo;
    return m;
}
static int gSeen[3], gUsed[2];
static int deviceKind(CGEventRef e) {
    int h = hidKind(e), k = decide(h, CFAbsoluteTimeGetCurrent(), gMagic.time, gMagic.speed, gOther.time, gOther.speed);
    gSeen[h + 1]++; gUsed[k]++;
    return k;
}

static void invertScroll(CGEventRef e) {
    int64_t d = CGEventGetIntegerValueField(e, kCGScrollWheelEventDeltaAxis1);
    int64_t p = CGEventGetIntegerValueField(e, kCGScrollWheelEventPointDeltaAxis1);
    double f = CGEventGetDoubleValueField(e, kCGScrollWheelEventFixedPtDeltaAxis1);
    CGEventSetIntegerValueField(e, kCGScrollWheelEventDeltaAxis1, -d);
    CGEventSetDoubleValueField(e, kCGScrollWheelEventFixedPtDeltaAxis1, -f);
    CGEventSetIntegerValueField(e, kCGScrollWheelEventPointDeltaAxis1, -p);
}

enum { kGestureEvent = 30, kGestureType = 110, kDockSwipe = 23, kSwipeAxis = 123,
       kSwipeProgress = 124, kSwipeVelX = 129, kSwipeVelY = 130, kSwipeProgressBits = 135 };

static void invertSwipe(CGEventRef e) {
    if (CGEventGetIntegerValueField(e, kGestureType) != kDockSwipe) return;
    int64_t axis = CGEventGetIntegerValueField(e, kSwipeAxis);
    if (axis != 1 && axis != 2) return;
    double p = CGEventGetDoubleValueField(e, kSwipeProgress);
    double vx = CGEventGetDoubleValueField(e, kSwipeVelX), vy = CGEventGetDoubleValueField(e, kSwipeVelY);
    int32_t bits = (int32_t)CGEventGetIntegerValueField(e, kSwipeProgressBits);
    float q; memcpy(&q, &bits, 4); q = -q; memcpy(&bits, &q, 4);
    CGEventSetDoubleValueField(e, kSwipeProgress, -p);
    CGEventSetDoubleValueField(e, kSwipeVelX, -vx);
    CGEventSetDoubleValueField(e, kSwipeVelY, -vy);
    CGEventSetIntegerValueField(e, kSwipeProgressBits, bits);
}

static BOOL isClick(CGEventType t) {
    return t == kCGEventLeftMouseDown || t == kCGEventLeftMouseUp || t == kCGEventRightMouseDown ||
           t == kCGEventRightMouseUp || t == kCGEventOtherMouseDown || t == kCGEventOtherMouseUp;
}

static CGEventRef onEvent(CGEventTapProxy proxy, CGEventType type, CGEventRef e, void *ctx) {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (gTap) CGEventTapEnable(gTap, true);
        return e;
    }
    if (!gNeedsTap) return e;
    int k = deviceKind(e);
    if (type == kCGEventScrollWheel) {
        if (CGEventGetIntegerValueField(e, kCGScrollWheelEventMomentumPhase) == 0) {
            gScrollIsOurs = k == 1;
        }
        if (gInverted && gScrollIsOurs) invertScroll(e);
        return e;
    }
    if (type == (CGEventType)kGestureEvent) {
        if (gInverted && k == 1) invertSwipe(e);
        return e;
    }
    if (isClick(type)) {
        if (gInverted && k != 0 && gOurs && CFAbsoluteTimeGetCurrent() - gLastTime < 1) CGEventSetLocation(e, gLast);
        return e;
    }
    gOurs = k != 0;
    if (!gInverted || k == 0) return e;

    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    CGPoint prev = gLast;
    if (now - gLastTime > 0.05) {
        CGEventRef cur = CGEventCreate(NULL);
        prev = CGEventGetLocation(cur); CFRelease(cur);
    }
    CGPoint loc = CGEventGetLocation(e);
    double dx = CGEventGetDoubleValueField(e, kCGMouseEventDeltaX);
    double dy = CGEventGetDoubleValueField(e, kCGMouseEventDeltaY);
    double mx = motion(loc.x, prev.x, dx);
    double my = motion(loc.y, prev.y, dy);
    CGPoint to = clampToScreens(target(prev, mx, my));
    CGWarpMouseCursorPosition(to);
    CGAssociateMouseAndMouseCursorPosition(true);
    CGEventSetLocation(e, to);
    CGEventSetDoubleValueField(e, kCGMouseEventDeltaX, -dx);
    CGEventSetDoubleValueField(e, kCGMouseEventDeltaY, -dy);
    gLast = to; gLastTime = now;
    return e;
}

// The language is chosen in the window. English is in the code; the others live in <code>.lproj.
NSString *tr(NSString *key) {
    NSString *code = [NSUserDefaults.standardUserDefaults stringForKey:@"language"] ?: @"en";
    NSString *path = [NSBundle.mainBundle pathForResource:code ofType:@"lproj"];
    return path ? [[NSBundle bundleWithPath:path] localizedStringForKey:key value:key table:nil] : key;
}

static NSImage *trackpadIcon(void) {
    NSImage *i = [NSImage imageWithSize:NSMakeSize(22, 18) flipped:NO drawingHandler:^BOOL(NSRect r) {
        NSString *a = [NSAppearance.currentDrawingAppearance bestMatchFromAppearancesWithNames:
            @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
        BOOL dark = [a isEqualToString:NSAppearanceNameDarkAqua];
        NSColor *body = dark ? NSColor.whiteColor : NSColor.blackColor;
        NSColor *edge = dark ? NSColor.blackColor : NSColor.whiteColor;
        [edge set];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(1, 1.5, 20, 15) xRadius:4 yRadius:4] fill];
        [body set];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(2, 2.5, 18, 13) xRadius:3 yRadius:3] fill];
        [edge set];
        NSRectFill(NSMakeRect(3.5, 5.5, 15, 1));
        NSRectFill(NSMakeRect(8.5, 3.5, 5, 1));
        return YES;
    }];
    i.accessibilityDescription = @"Trackpad";
    return i;
}

static void iconPreview(const char *path) {
    NSImage *sheet = [NSImage imageWithSize:NSMakeSize(600, 200) flipped:NO drawingHandler:^BOOL(NSRect r) {
        NSArray *bg = @[[NSColor colorWithWhite:0.13 alpha:1], [NSColor colorWithWhite:0.93 alpha:1], NSColor.systemTealColor];
        NSArray *ap = @[NSAppearanceNameDarkAqua, NSAppearanceNameAqua, NSAppearanceNameDarkAqua];
        for (int k = 0; k < 3; k++) {
            [(NSColor *)bg[k] set]; NSRectFill(NSMakeRect(k * 200, 0, 200, 200));
            [[NSAppearance appearanceNamed:ap[k]] performAsCurrentDrawingAppearance:^{
                [trackpadIcon() drawInRect:NSMakeRect(k * 200 + 34, 70, 132, 108)];
                [trackpadIcon() drawInRect:NSMakeRect(k * 200 + 89, 25, 22, 18)];
            }];
        }
        return YES;
    }];
    NSBitmapImageRep *b = [NSBitmapImageRep imageRepWithData:sheet.TIFFRepresentation];
    [[b representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(path) atomically:YES];
}

@interface App : NSObject <NSApplicationDelegate>
@property NSStatusItem *item;
@property dispatch_source_t term;
@end
@implementation App
// The window and the `trackpad` command change the mode without restarting the app.
- (void)modeChanged:(NSNotification *)n {
    CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication);
    gInverted = [NSUserDefaults.standardUserDefaults boolForKey:@"inverted"];
    dispatch_async(padQueue(), ^{ gTries = 0; orientPads(); });
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    // Two copies would undo each other's work, so the newest one stays.
    NSString *me = NSBundle.mainBundle.bundleIdentifier;
    for (NSRunningApplication *r in othersRunning(me)) [r terminate];
    for (int i = 0; i < 50 && othersRunning(me).count; i++) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    [NSDistributedNotificationCenter.defaultCenter addObserver:self selector:@selector(modeChanged:)
        name:[me stringByAppendingString:@".changed"] object:nil suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    NSUserDefaults *u = NSUserDefaults.standardUserDefaults;
    [u registerDefaults:@{@"inverted": @YES}];
    gInverted = [u boolForKey:@"inverted"];
    signal(SIGTERM, SIG_IGN);
    self.term = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(self.term, ^{ [NSApp terminate:nil]; });
    dispatch_resume(self.term);
    self.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    self.item.button.image = trackpadIcon();
    self.item.button.target = self;
    self.item.button.action = @selector(clicked);
    [self.item.button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    listenToPads(NO);
    [NSTimer scheduledTimerWithTimeInterval:3 repeats:YES block:^(NSTimer *t) {
        listenToPads(NO);
        static int last = -1;
        int sum = gUsed[0] + gUsed[1];
        if (sum == last) return;
        last = sum;
        [NSUserDefaults.standardUserDefaults setObject:[NSString stringWithFormat:@"events: unidentified %d, other %d, magic %d | inverted %d, untouched %d",
            gSeen[0], gSeen[1], gSeen[2], gUsed[1], gUsed[0]] forKey:@"diagnostics"];
    }];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidWakeNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *x) { listenToPads(YES); }];
    [self start];
}
- (void)start {
    static BOOL asked;
    if (gNeedsTap && !gTap && !asked) {
        asked = YES;
        AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge id)kAXTrustedCheckOptionPrompt: @YES});
    }
    if (gNeedsTap && AXIsProcessTrusted() && !gTap) {
        CGEventMask m = CGEventMaskBit(kCGEventMouseMoved) | CGEventMaskBit(kCGEventLeftMouseDragged) |
            CGEventMaskBit(kCGEventRightMouseDragged) | CGEventMaskBit(kCGEventOtherMouseDragged) |
            CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventLeftMouseUp) |
            CGEventMaskBit(kCGEventRightMouseDown) | CGEventMaskBit(kCGEventRightMouseUp) |
            CGEventMaskBit(kCGEventOtherMouseDown) | CGEventMaskBit(kCGEventOtherMouseUp) |
            CGEventMaskBit(kGestureEvent) | CGEventMaskBit(kCGEventScrollWheel);
        gTap = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, m, onEvent, NULL);
        if (gTap) {
            CFRunLoopSourceRef s = CFMachPortCreateRunLoopSource(NULL, gTap, 0);
            CFRunLoopAddSource(CFRunLoopGetMain(), s, kCFRunLoopCommonModes);
            CFRelease(s);
        }
    }
    static int allowed = -1;
    if (allowed != (gTap != NULL)) [NSUserDefaults.standardUserDefaults setBool:(allowed = gTap != NULL) forKey:@"permission"];
    [self refresh];
    [self performSelector:@selector(start) withObject:nil afterDelay:2];
}
- (void)refresh {
    self.item.button.appearsDisabled = gNeedsTap && !gTap;
    self.item.button.toolTip = !gNeedsTap || gTap ? tr(@"Rotated trackpad: active") : tr(@"Accessibility permission missing");
}
- (void)clicked {
    NSEvent *e = NSApp.currentEvent;
    if (e.type != NSEventTypeRightMouseUp && !(e.modifierFlags & NSEventModifierFlagControl)) { [self visual]; return; }
    NSMenu *m = [NSMenu new];
    if (gNeedsTap && !gTap) [m addItemWithTitle:tr(@"Accessibility permission missing…") action:@selector(permission) keyEquivalent:@""].target = self;
    [m addItemWithTitle:tr(@"Open Mac Accessibility Widget") action:@selector(visual) keyEquivalent:@""].target = self;
    [m addItem:NSMenuItem.separatorItem];
    [m addItemWithTitle:tr(@"Quit") action:@selector(quit) keyEquivalent:@""].target = self;
    self.item.menu = m;
    [self.item.button performClick:nil];
    self.item.menu = nil;
}
- (void)visual {
    NSURL *u = containerApp() ?: [NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent
        URLByAppendingPathComponent:@"visual/Mac Accessibility Widget.app"];
    [NSWorkspace.sharedWorkspace openApplicationAtURL:u configuration:NSWorkspaceOpenConfiguration.configuration
        completionHandler:^(NSRunningApplication *a, NSError *e) {
            if (e) dispatch_async(dispatch_get_main_queue(), ^{ [NSApp activateIgnoringOtherApps:YES]; [[NSAlert alertWithError:e] runModal]; });
        }];
}
- (void)permission {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}
- (void)quit { [NSApp terminate:nil]; }
- (void)applicationWillTerminate:(NSNotification *)n {
    CGAssociateMouseAndMouseCursorPosition(true);
    dispatch_sync(padQueue(), ^{ gInverted = NO; orientPads(); });
}
@end

static int gAnswersAfter;
static BOOL fakeOrient(const void *d, int to, BOOL verify) { return to != kTurned || gAnswersAfter-- <= 0; }

static int selfTest(void) {
    gTesting = YES;
    int bad = 0;
#define CHECK(c) do { BOOL ok = (c); printf("%s  %s\n", ok ? "ok   " : "FAIL ", #c); bad += !ok; } while (0)
    CGEventRef e = CGEventCreate(NULL);
    CGEventSetType(e, (CGEventType)kGestureEvent);
    CGEventSetIntegerValueField(e, kGestureType, kDockSwipe);
    CGEventSetIntegerValueField(e, kSwipeAxis, 1);
    CGEventSetDoubleValueField(e, kSwipeProgress, 0.5);
    CGEventSetDoubleValueField(e, kSwipeVelX, 3);
    float q = 0.5; int32_t b; memcpy(&b, &q, 4);
    CGEventSetIntegerValueField(e, kSwipeProgressBits, b);
    invertSwipe(e);
    CHECK(CGEventGetDoubleValueField(e, kSwipeProgress) == -0.5);
    CHECK(CGEventGetDoubleValueField(e, kSwipeVelX) == -3);
    b = (int32_t)CGEventGetIntegerValueField(e, kSwipeProgressBits); memcpy(&q, &b, 4);
    CHECK(q == -0.5f);
    CGEventSetIntegerValueField(e, kSwipeAxis, 3);
    invertSwipe(e);
    CHECK(CGEventGetDoubleValueField(e, kSwipeProgress) == -0.5);
    CFRelease(e);
    e = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseDown, CGPointMake(10, 10), kCGMouseButtonLeft);
    gNeedsTap = YES;
    gMagic.time = CFAbsoluteTimeGetCurrent(); gLast = CGPointMake(300, 200); gLastTime = CFAbsoluteTimeGetCurrent(); gOurs = YES;
    onEvent(NULL, kCGEventLeftMouseDown, e, NULL);
    CHECK(CGEventGetLocation(e).x == 300 && CGEventGetLocation(e).y == 200);
    CGEventSetLocation(e, CGPointMake(10, 10)); gNeedsTap = NO;
    onEvent(NULL, kCGEventLeftMouseDown, e, NULL);
    CHECK(CGEventGetLocation(e).x == 10);
    CFRelease(e);
    CHECK(motion(100, 100, 1) == 1);
    CHECK(motion(110.4, 100, 10) > 10.3);
    CHECK(sizeof(Touch) == 96);
    CHECK(decide(-1, 10, 9.9, 1, 0, 0) == 1);
    CHECK(decide(-1, 10, 0, 0, 9.9, 1) == 0);
    CHECK(decide(-1, 10, 0, 0, 0, 0) == 0);
    CHECK(decide(-1, 10, 9.9, 0, 9.9, 1) == 0);
    CHECK(decide(-1, 10, 9.9, 1, 9.9, 0) == 1);
    CHECK(decide(0, 10, 9.9, 1, 0, 0) == 0);
    CHECK(listenToPads(NO) == 1);
    NSDictionary *saved = [NSUserDefaults.standardUserDefaults dictionaryWithValuesForKeys:@[@"turned", @"needsAccessibility", @"connected", @"settled"]];
    gOrient = fakeOrient; gInverted = YES;
    gAnswersAfter = 3; usePads([@{@1: NSObject.new} mutableCopy]);
    CHECK(!gNeedsTap); // still waking up
    for (int i = 0; i < 3; i++) orientPads();
    CHECK(!gNeedsTap && gTries == 0); // it answered
    gAnswersAfter = 1000; for (int i = 0; i < kTriesBeforeTap - 1; i++) orientPads();
    CHECK(!gNeedsTap);
    orientPads();
    CHECK(gNeedsTap); // it keeps refusing
    gAnswersAfter = 0; orientPads();
    CHECK(!gNeedsTap); // and it can recover
    gAnswersAfter = 1000; usePads([NSMutableDictionary new]);
    CHECK(!gNeedsTap); // no trackpad, nothing to ask for
    for (NSString *k in saved) {
        if (saved[k] == NSNull.null) [NSUserDefaults.standardUserDefaults removeObjectForKey:k];
        else [NSUserDefaults.standardUserDefaults setObject:saved[k] forKey:k];
    }
    CGPoint o = { 100, 100 };
    CHECK(target(o, 10, 5).x == 90 && target(o, 10, 5).y == 95);
    e = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, 30, -20);
    invertScroll(e);
    CHECK(CGEventGetIntegerValueField(e, kCGScrollWheelEventPointDeltaAxis1) == -30);
    CHECK(CGEventGetIntegerValueField(e, kCGScrollWheelEventPointDeltaAxis2) == -20);
    CFRelease(e);
    return bad;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 1 && !strcmp(argv[1], "--test")) return selfTest();
        if (argc > 2 && !strcmp(argv[1], "--icon")) { iconPreview(argv[2]); return 0; }
        if (argc > 1 && argv[1][0] != '-') return command(argc, argv);
        App *d = [App new];
        NSApplication.sharedApplication.delegate = d;
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp run];
    }
}
