#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <IOKit/IOKitLib.h>
#import <dlfcn.h>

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

static int deviceKind(CGEventRef e) {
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
    int k = deviceKind(e);
    if (type == kCGEventScrollWheel) {
        if (CGEventGetIntegerValueField(e, kCGScrollWheelEventMomentumPhase) == 0) {
            gScrollIsOurs = k == 1 || (k == -1 && CGEventGetIntegerValueField(e, kCGScrollWheelEventIsContinuous));
        }
        if (gInverted && gScrollIsOurs) invertScroll(e);
        return e;
    }
    if (type == (CGEventType)kGestureEvent) {
        if (gInverted && (k == 1 || (k == -1 && gOurs))) invertSwipe(e);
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
@end
@implementation App
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    NSUserDefaults *u = NSUserDefaults.standardUserDefaults;
    [u registerDefaults:@{@"invertido": @YES}];
    gInverted = [u boolForKey:@"invertido"];
    self.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    self.item.button.image = trackpadIcon();
    self.item.button.target = self;
    self.item.button.action = @selector(clicked);
    [self.item.button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge id)kAXTrustedCheckOptionPrompt: @YES});
    [self start];
}
- (void)start {
    if (AXIsProcessTrusted() && !gTap) {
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
    [self refresh];
    if (!gTap) [self performSelector:@selector(start) withObject:nil afterDelay:2];
}
- (void)refresh {
    self.item.button.appearsDisabled = !gTap;
    self.item.button.toolTip = gTap ? @"Trackpad girado: activo" : @"Falta el permiso de Accesibilidad";
}
- (void)clicked {
    NSEvent *e = NSApp.currentEvent;
    if (e.type != NSEventTypeRightMouseUp && !(e.modifierFlags & NSEventModifierFlagControl)) { [self visual]; return; }
    NSMenu *m = [NSMenu new];
    if (!gTap) [m addItemWithTitle:@"Falta el permiso de Accesibilidad…" action:@selector(permission) keyEquivalent:@""].target = self;
    [m addItemWithTitle:@"Ver indicador visual" action:@selector(visual) keyEquivalent:@""].target = self;
    [m addItem:NSMenuItem.separatorItem];
    [m addItemWithTitle:@"Salir" action:@selector(quit) keyEquivalent:@""].target = self;
    self.item.menu = m;
    [self.item.button performClick:nil];
    self.item.menu = nil;
}
- (void)visual {
    NSURL *u = [NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent
        URLByAppendingPathComponent:@"visual/TrackpadVisual.app"];
    [NSWorkspace.sharedWorkspace openApplicationAtURL:u configuration:NSWorkspaceOpenConfiguration.configuration
        completionHandler:^(NSRunningApplication *a, NSError *e) {
            if (e) dispatch_async(dispatch_get_main_queue(), ^{ [NSApp activateIgnoringOtherApps:YES]; [[NSAlert alertWithError:e] runModal]; });
        }];
}
- (void)permission {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}
- (void)quit { [NSApp terminate:nil]; }
- (void)applicationWillTerminate:(NSNotification *)n { CGAssociateMouseAndMouseCursorPosition(true); }
@end

static int selfTest(void) {
    int bad = 0;
#define CHECK(c) do { BOOL ok = (c); printf("%s  %s\n", ok ? "ok   " : "FALLO", #c); bad += !ok; } while (0)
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
    gLast = CGPointMake(300, 200); gLastTime = CFAbsoluteTimeGetCurrent(); gOurs = YES;
    onEvent(NULL, kCGEventLeftMouseDown, e, NULL);
    CHECK(CGEventGetLocation(e).x == 300 && CGEventGetLocation(e).y == 200);
    CFRelease(e);
    CHECK(motion(100, 100, 1) == 1);
    CHECK(motion(110.4, 100, 10) > 10.3);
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
        if (argc > 2 && !strcmp(argv[1], "--icono")) { iconPreview(argv[2]); return 0; }
        App *d = [App new];
        NSApplication.sharedApplication.delegate = d;
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp run];
    }
}
