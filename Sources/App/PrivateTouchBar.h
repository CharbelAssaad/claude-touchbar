#import <AppKit/AppKit.h>

// AppKit's private Touch Bar API, the one MTMR and Pock use: an item of our own in the Control Strip (the right
// end of the Touch Bar, beside volume and brightness), and a system-modal bar that takes the whole Touch Bar over
// whichever app is in front. Declarations only; the methods exist in AppKit at run time.

@interface NSTouchBarItem (ClaudeTouchBarPrivate)
+ (void)addSystemTrayItem:(NSTouchBarItem *)item;
+ (void)removeSystemTrayItem:(NSTouchBarItem *)item;
@end

@interface NSTouchBar (ClaudeTouchBarPrivate)
+ (void)presentSystemModalTouchBar:(NSTouchBar *)touchBar placement:(long long)placement systemTrayItemIdentifier:(NSTouchBarItemIdentifier)identifier;
+ (void)dismissSystemModalTouchBar:(NSTouchBar *)touchBar;
+ (void)minimizeSystemModalTouchBar:(NSTouchBar *)touchBar;
@end
