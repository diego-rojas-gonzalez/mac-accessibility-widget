#import <Cocoa/Cocoa.h>

NSString *tr(NSString *key);
/// The app that install.sh puts around TrackpadInverter, or nil when it runs from the project folder.
NSURL *containerApp(void);
NSArray<NSRunningApplication *> *othersRunning(NSString *bundleID);
int command(int argc, char **argv);
