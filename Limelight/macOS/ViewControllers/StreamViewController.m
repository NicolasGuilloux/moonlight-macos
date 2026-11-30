//
//  StreamViewController.m
//  Moonlight for macOS
//
//  Created by Michael Kenny on 25/12/17.
//  Copyright © 2017 Moonlight Stream. All rights reserved.
//

#import "StreamViewController.h"
#import "StreamViewMac.h"
#import "AppsViewController.h"
#import "NSWindow+Moonlight.h"
#import "AlertPresenter.h"

#import "Connection.h"
#import "StreamConfiguration.h"
#import "DataManager.h"
#import "ControllerSupport.h"
#import "StreamManager.h"
#import "VideoDecoderRenderer.h"
#import "HIDSupport.h"

#import "Moonlight-Swift.h"

#include "Limelight.h"

@import VideoToolbox;

#import <IOKit/pwr_mgt/IOPMLib.h>
#import <Carbon/Carbon.h>

@interface StreamViewController () <ConnectionCallbacks, KeyboardNotifiableDelegate, InputPresenceDelegate>

@property (nonatomic, strong) ControllerSupport *controllerSupport;
@property (nonatomic, strong) HIDSupport *hidSupport;
@property (nonatomic) BOOL useSystemControllerDriver;
@property (nonatomic, strong) StreamManager *streamMan;
@property (nonatomic, readonly) StreamViewMac *streamView;
@property (nonatomic, strong) id windowDidExitFullScreenNotification;
@property (nonatomic, strong) id windowDidEnterFullScreenNotification;
@property (nonatomic, strong) id windowDidResignKeyNotification;
@property (nonatomic, strong) id windowDidBecomeKeyNotification;
@property (nonatomic, strong) id windowWillCloseNotification;
@property (nonatomic, strong) id firstFrameNotification;
@property (nonatomic) int cursorHiddenCounter;
@property (nonatomic) BOOL coversNotch;
@property (nonatomic, readonly) MoonlightStreamWindow *streamWindow;

@property (nonatomic) IOPMAssertionID powerAssertionID;
/// ⌃⌥ was pressed alone: releasing it releases the mouse and keyboard.
@property (nonatomic) BOOL releaseComboArmed;
/// The key of the last shortcut, whose release isn't sent to the host.
@property (nonatomic) NSInteger shortcutKeyCode;
/// In remote desktop mouse mode, whether the Mac's pointer shows over the stream.
@property (nonatomic) BOOL showsLocalCursor;
/// Statistics over the stream, shown with ⌃⌥⇧S or the Show Stream Statistics setting.
@property (nonatomic, strong) StreamStatsOverlay *statsOverlay;

@end

@implementation StreamViewController

#pragma mark - Lifecycle

- (BOOL)useSystemControllerDriver {
    return [SettingsClass controllerDriverFor:self.app.host.uuid] == 1;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.shortcutKeyCode = -1;
    self.statsOverlay = [[StreamStatsOverlay alloc] initWithFrame:NSZeroRect];
    
    self.cursorHiddenCounter = 0;
    
    __weak typeof(self) weakSelf = self;

    [self installLoadingScreen];
    self.firstFrameNotification = [[NSNotificationCenter defaultCenter] addObserverForName:VideoDecoderRendererFirstFrameNotification object:self.view queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        [weakSelf.loadingScreen firstFrameDidArrive];
    }];

    [self prepareForStreaming];

    self.windowDidExitFullScreenNotification = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowDidExitFullScreenNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        if ([weakSelf isOurWindowTheWindowInNotiifcation:note]) {
            if ([weakSelf.view.window isKeyWindow]) {
                [weakSelf uncaptureMouse];
                [weakSelf captureMouse];
            }
        }
    }];

    self.windowDidEnterFullScreenNotification = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowDidEnterFullScreenNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        if ([weakSelf isOurWindowTheWindowInNotiifcation:note]) {
            if ([weakSelf isWindowInCurrentSpace]) {
                if ([weakSelf isWindowFullscreen]) {
                    if ([weakSelf.view.window isKeyWindow]) {
                        [weakSelf uncaptureMouse];
                        [weakSelf captureMouse];
                    }
                }
            }
        }
    }];
    
    self.windowDidResignKeyNotification = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowDidResignKeyNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        if ([weakSelf isOurWindowTheWindowInNotiifcation:note]) {
            // A window covering the screen stays in the current space when another app becomes active.
            if (![weakSelf isWindowInCurrentSpace] || ![weakSelf isWindowFullscreen] || weakSelf.streamWindow.isCoveringScreen) {
                [weakSelf uncaptureMouse];
            }
        }
    }];
    self.windowDidBecomeKeyNotification = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowDidBecomeKeyNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        if ([weakSelf isOurWindowTheWindowInNotiifcation:note]) {
            if ([weakSelf isWindowInCurrentSpace]) {
                if ([weakSelf isWindowFullscreen]) {
                    if ([weakSelf.view.window isKeyWindow]) {
                        [weakSelf uncaptureMouse];
                        [weakSelf captureMouse];
                    }
                }
            }
        } else {
            [weakSelf uncaptureMouse];
        }
    }];
    
    self.windowWillCloseNotification = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowWillCloseNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        if ([weakSelf isOurWindowTheWindowInNotiifcation:note]) {
            // Tells a launch that failed while the user watched the stream, now that it closes.
            [weakSelf.loadingScreen streamWindowWillClose];
            [weakSelf.statsOverlay stop];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (weakSelf.useSystemControllerDriver) {
                    [weakSelf.controllerSupport cleanup];
                }
                [weakSelf.streamMan stopStream];
            });
        }
    }];
    
}

- (void)viewDidAppear {
    [super viewDidAppear];
    
    self.streamView.keyboardNotifiable = self;
    self.streamView.appName = self.app.name;
    self.streamView.statusText = @"Starting";
    self.view.window.tabbingMode = NSWindowTabbingModeDisallowed;
    [self.view.window makeFirstResponder:self];
    
    self.view.window.contentAspectRatio = NSMakeSize([self.class getResolution].width, [self.class getResolution].height);
    self.view.window.frameAutosaveName = @"Stream Window";
    [self.view.window moonlight_centerWindowOnFirstRunWithSize:CGSizeMake(1008, 595)];
    
    self.view.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameVibrantDark];

    __weak typeof(self) weakSelf = self;
    self.streamWindow.coversNotchInFullScreen = self.coversNotch;
    self.streamWindow.coveringScreenDidChange = ^{
        if ([weakSelf.view.window isKeyWindow]) {
            [weakSelf uncaptureMouse];
            [weakSelf captureMouse];
        }
    };
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self.windowDidExitFullScreenNotification];
    [[NSNotificationCenter defaultCenter] removeObserver:self.windowDidEnterFullScreenNotification];
    [[NSNotificationCenter defaultCenter] removeObserver:self.windowDidResignKeyNotification];
    [[NSNotificationCenter defaultCenter] removeObserver:self.windowDidBecomeKeyNotification];
    [[NSNotificationCenter defaultCenter] removeObserver:self.windowWillCloseNotification];
    [[NSNotificationCenter defaultCenter] removeObserver:self.firstFrameNotification];
    [self.loadingScreen stop];

    [self.hidSupport tearDownHidManager];
    self.hidSupport = nil;
}

- (void)flagsChanged:(NSEvent *)event {
    [self.hidSupport flagsChanged:event];

    // ⌃⌥ pressed and released alone releases the mouse and keyboard. Waiting for the release
    // leaves ⌃⌥⇧ shortcuts and ⌃⌥ shortcuts on the host working.
    const NSEventModifierFlags control = NSEventModifierFlagControl, option = NSEventModifierFlagOption;
    const NSEventModifierFlags flags = event.modifierFlags & (NSEventModifierFlagShift | control | option | NSEventModifierFlagCommand);
    if (flags == (control | option)) {
        self.releaseComboArmed = self.hidSupport.shouldSendInputEvents;
    } else if (flags == 0) {
        if (self.releaseComboArmed) {
            self.releaseComboArmed = NO;
            [self.hidSupport releaseAllModifierKeys];
            [self uncaptureMouse];
        }
    } else if (flags != control && flags != option) {
        self.releaseComboArmed = NO;
    }
}

- (void)keyDown:(NSEvent *)event {
    self.releaseComboArmed = NO;
    if ([self handleStreamShortcut:event]) {
        return;
    }
    // Return is Show Stream on the loading screen, when it offers it.
    if (!self.isStreamRevealed && (event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter)
        && (event.modifierFlags & (NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand)) == 0) {
        (void)[self.loadingScreen showStreamIfOffered];
        return;
    }
    [self.hidSupport keyDown:event];
}

- (void)keyUp:(NSEvent *)event {
    if (event.keyCode == self.shortcutKeyCode) {
        self.shortcutKeyCode = -1;
        return;
    }
    [self.hidSupport keyUp:event];
}


#pragma mark - Stream Shortcuts

typedef NS_ENUM(NSInteger, StreamShortcut) {
    StreamShortcutNone,
    StreamShortcutDisconnect,
    StreamShortcutDisconnectAndExit,
    StreamShortcutToggleCapture,
    StreamShortcutToggleFullScreen,
    StreamShortcutMinimize,
    StreamShortcutPasteText,
    StreamShortcutToggleMouseMode,
    StreamShortcutToggleCursor,
    StreamShortcutToggleStats,
};

/// The ⌃⌥⇧ shortcuts of Moonlight on other computers. The letter is looked up with the Mac's keyboard
/// layout first, then by its position on a US keyboard, so that every layout can reach them.
- (StreamShortcut)streamShortcutForEvent:(NSEvent *)event {
    const NSEventModifierFlags flags = event.modifierFlags & (NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand);
    if (flags != (NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagOption)) {
        return StreamShortcutNone;
    }
    static const struct { unichar letter; unsigned short keyCode; StreamShortcut shortcut; } shortcuts[] = {
        {'q', kVK_ANSI_Q, StreamShortcutDisconnect},
        {'e', kVK_ANSI_E, StreamShortcutDisconnectAndExit},
        {'z', kVK_ANSI_Z, StreamShortcutToggleCapture},
        {'x', kVK_ANSI_X, StreamShortcutToggleFullScreen},
        {'d', kVK_ANSI_D, StreamShortcutMinimize},
        {'v', kVK_ANSI_V, StreamShortcutPasteText},
        {'m', kVK_ANSI_M, StreamShortcutToggleMouseMode},
        {'c', kVK_ANSI_C, StreamShortcutToggleCursor},
        {'s', kVK_ANSI_S, StreamShortcutToggleStats},
    };
    const size_t count = sizeof(shortcuts) / sizeof(shortcuts[0]);
    unichar letter = [HIDSupport layoutCharacterForKeyCode:event.keyCode];
    for (size_t i = 0; i < count; i++) {
        if (shortcuts[i].letter == letter) {
            return shortcuts[i].shortcut;
        }
    }
    for (size_t i = 0; i < count; i++) {
        if (shortcuts[i].keyCode == event.keyCode) {
            return shortcuts[i].shortcut;
        }
    }
    return StreamShortcutNone;
}

- (BOOL)handleStreamShortcut:(NSEvent *)event {
    StreamShortcut shortcut = [self streamShortcutForEvent:event];
    if (shortcut == StreamShortcutNone) {
        return NO;
    }
    self.shortcutKeyCode = event.keyCode;
    if (event.isARepeat) {
        return YES;
    }

    switch (shortcut) {
        case StreamShortcutDisconnect:
            [self performCloseStreamWindow:nil];
            break;

        case StreamShortcutDisconnectAndExit:
            [self performCloseStreamWindow:nil];
            // Leaves time for the stream to stop, which starts 0.25 s after the window closes.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [NSApp terminate:nil];
            });
            break;

        case StreamShortcutToggleCapture:
            [self.hidSupport releaseAllModifierKeys];
            if (self.hidSupport.shouldSendInputEvents) {
                [self uncaptureMouse];
            } else {
                [self captureMouse];
            }
            break;

        case StreamShortcutToggleFullScreen:
            [self.hidSupport releaseAllModifierKeys];
            [self.view.window toggleFullScreen:self];
            break;

        case StreamShortcutMinimize:
            [self.hidSupport releaseAllModifierKeys];
            [self uncaptureMouse];
            if ([self isWindowFullscreen]) {
                // A full screen window can't go to the Dock: leave full screen first.
                [self.view.window toggleFullScreen:self];
                __weak typeof(self) weakSelf = self;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [weakSelf.view.window miniaturize:nil];
                });
            } else {
                [self.view.window miniaturize:self];
            }
            break;

        case StreamShortcutPasteText: {
            [self.hidSupport releaseAllModifierKeys];
            NSString *text = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
            if (text.length > 0) {
                [self.hidSupport sendText:text];
            }
            break;
        }

        case StreamShortcutToggleMouseMode: {
            BOOL captured = self.hidSupport.shouldSendInputEvents;
            [self uncaptureMouse];
            self.hidSupport.absoluteMouseMode = !self.hidSupport.absoluteMouseMode;
            if (captured) {
                [self captureMouse];
            }
            break;
        }

        case StreamShortcutToggleCursor:
            // Like Moonlight elsewhere, only in remote desktop mouse mode.
            if (self.hidSupport.absoluteMouseMode) {
                self.showsLocalCursor = !self.showsLocalCursor;
                self.streamView.hidesCursor = self.hidSupport.shouldSendInputEvents && !self.showsLocalCursor;
            }
            break;

        case StreamShortcutToggleStats:
            [self.statsOverlay attachTo:self.view];
            self.statsOverlay.isShown = !self.statsOverlay.isShown;
            break;

        case StreamShortcutNone:
            break;
    }
    return YES;
}

/// In remote desktop mouse mode, sends where the pointer is over the picture, which keeps its aspect ratio.
- (void)sendMousePositionForEvent:(NSEvent *)event {
    CGFloat streamWidth = [self.class getResolution].width, streamHeight = [self.class getResolution].height;
    NSRect bounds = self.view.bounds;
    if (streamWidth <= 0 || streamHeight <= 0 || NSIsEmptyRect(bounds)) {
        return;
    }
    CGFloat scale = MIN(bounds.size.width / streamWidth, bounds.size.height / streamHeight);
    CGFloat width = floor(streamWidth * scale), height = floor(streamHeight * scale);
    CGFloat left = (bounds.size.width - width) / 2, top = (bounds.size.height - height) / 2;

    NSPoint point = [self.view convertPoint:event.locationInWindow fromView:nil];
    CGFloat yFromTop = self.view.isFlipped ? point.y : bounds.size.height - point.y;
    CGFloat x = MIN(MAX(point.x - left, 0), width - 1);
    CGFloat y = MIN(MAX(yFromTop - top, 0), height - 1);
    [self.hidSupport sendMousePositionX:(short)x y:(short)y width:(short)width height:(short)height];
}


- (void)mouseDown:(NSEvent *)event {
    if (self.hidSupport.absoluteMouseMode) {
        [self sendMousePositionForEvent:event];
    }
    [self.hidSupport mouseDown:event withButton:BUTTON_LEFT];
    [self captureMouse];
}

- (void)mouseUp:(NSEvent *)event {
    [self.hidSupport mouseUp:event withButton:BUTTON_LEFT];
}

- (void)rightMouseDown:(NSEvent *)event {
    [self.hidSupport mouseDown:event withButton:BUTTON_RIGHT];
}

- (void)rightMouseUp:(NSEvent *)event {
    [self.hidSupport mouseUp:event withButton:BUTTON_RIGHT];
}

- (void)otherMouseDown:(NSEvent *)event {
    int button = [self getMouseButtonFromEvent:event];
    if (button == 0) {
        return;
    }
    [self.hidSupport mouseDown:event withButton:button];
}

- (void)otherMouseUp:(NSEvent *)event {
    int button = [self getMouseButtonFromEvent:event];
    if (button == 0) {
        return;
    }
    [self.hidSupport mouseUp:event withButton:button];
}

- (void)mouseMoved:(NSEvent *)event {
    if (self.hidSupport.absoluteMouseMode) {
        [self sendMousePositionForEvent:event];
    } else {
        [self.hidSupport mouseMoved:event];
    }
}

- (void)mouseDragged:(NSEvent *)event {
    if (self.hidSupport.absoluteMouseMode) {
        [self sendMousePositionForEvent:event];
    } else {
        [self.hidSupport mouseMoved:event];
    }
}

- (void)rightMouseDragged:(NSEvent *)event {
    if (self.hidSupport.absoluteMouseMode) {
        [self sendMousePositionForEvent:event];
    } else {
        [self.hidSupport mouseMoved:event];
    }
}

- (void)otherMouseDragged:(NSEvent *)event {
    if (self.hidSupport.absoluteMouseMode) {
        [self sendMousePositionForEvent:event];
    } else {
        [self.hidSupport mouseMoved:event];
    }
}

- (void)scrollWheel:(NSEvent *)event {
    [self.hidSupport scrollWheel:event];
}

- (int)getMouseButtonFromEvent:(NSEvent *)event {
    int button;
    switch (event.buttonNumber) {
        case 2:
            button = BUTTON_MIDDLE;
            break;
        case 3:
            button = BUTTON_X1;
            break;
        case 4:
            button = BUTTON_X2;
            break;
        default:
            return 0;
            break;
    }
    
    return button;
}


#pragma mark - KeyboardNotifiable

- (BOOL)onKeyboardEquivalent:(NSEvent *)event {
    self.releaseComboArmed = NO;
    if ([self handleStreamShortcut:event]) {
        return YES;
    }

    const NSEventModifierFlags modifierFlags = NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand | NSEventModifierFlagFunction;
    const NSEventModifierFlags eventModifierFlags = event.modifierFlags & modifierFlags;
    
    if (event.keyCode == kVK_ANSI_1 && eventModifierFlags == NSEventModifierFlagCommand) {
        [self.hidSupport releaseAllModifierKeys];
        return NO;
    }
    
    if ((event.keyCode == kVK_ANSI_Grave && eventModifierFlags == NSEventModifierFlagCommand)
        || (event.keyCode == kVK_ANSI_H && eventModifierFlags == NSEventModifierFlagCommand)
        ) {
        if (![self isWindowFullscreen]) {
            [self.hidSupport releaseAllModifierKeys];
            return NO;
        }
    }
    
    if ((event.keyCode == kVK_ANSI_F && eventModifierFlags == (NSEventModifierFlagControl | NSEventModifierFlagCommand))
        || (event.keyCode == kVK_ANSI_F && eventModifierFlags == NSEventModifierFlagFunction)
        || (event.keyCode == kVK_ANSI_W && eventModifierFlags == (NSEventModifierFlagOption | NSEventModifierFlagControl))
        || (event.keyCode == kVK_ANSI_W && eventModifierFlags == (NSEventModifierFlagShift | NSEventModifierFlagControl))
        || (event.keyCode == kVK_ANSI_W && eventModifierFlags == NSEventModifierFlagCommand)
        ) {
        [self.hidSupport releaseAllModifierKeys];
        return NO;
    }
    
    [self.hidSupport keyDown:event];
    [self.hidSupport keyUp:event];
    
    return YES;
}


#pragma mark - Actions


- (IBAction)performClose:(id)sender {
    [self uncaptureMouse];
    
    NSAlert *alert = [[NSAlert alloc] init];
    
    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = @"Disconnect from Stream, or Close and Quit App?";

    [alert addButtonWithTitle:@"Disconnect from Stream"];
    [alert addButtonWithTitle:@"Close and Quit App"];
    [alert addButtonWithTitle:@"Cancel"];

    NSModalResponse response = [alert runModal];
    switch (response) {
        case NSAlertFirstButtonReturn:
            [self doCommandBySelector:@selector(performCloseStreamWindow:)];
            break;
            
        case NSAlertSecondButtonReturn:
            [self doCommandBySelector:@selector(performCloseAndQuitApp:)];
            break;

        default:
            break;
    }
}

- (IBAction)performCloseStreamWindow:(id)sender {
    [self.hidSupport releaseAllModifierKeys];
    [self uncaptureMouse];
    // Closing the window stops the stream. The window itself is closed: passing performClose: up the
    // responder chain didn't reach it, and a borderless full screen window has no close button to simulate.
    [self.view.window close];
}

- (IBAction)performCloseAndQuitApp:(id)sender {
    [self.delegate quitApp:self.app completion:nil];
}

- (IBAction)resizeWindowToActualResulution:(id)sender {
    CGFloat screenScale = [NSScreen mainScreen].backingScaleFactor;
    CGFloat width = (CGFloat)[self.class getResolution].width / screenScale;
    CGFloat height = (CGFloat)[self.class getResolution].height / screenScale;
    [self.view.window setContentSize:NSMakeSize(width, height)];
}


#pragma mark - Helpers

- (void)enableMenuItems:(BOOL)enable {
    NSMenu *appMenu = [[NSApplication sharedApplication].mainMenu itemWithTag:1000].submenu;
    appMenu.autoenablesItems = enable;
    [self itemWithMenu:appMenu andAction:@selector(terminate:)].enabled = enable;
}

- (void)captureMouse {
    if (!self.isStreamRevealed) {
        // Behind the loading screen, keys and clicks would reach the desktop or a launcher, not the game.
        return;
    }
    if (self.hidSupport.absoluteMouseMode) {
        // Remote desktop mouse mode: the pointer moves freely, and is hidden over the stream only.
        self.streamView.hidesCursor = !self.showsLocalCursor;
    } else {
        CGAssociateMouseAndMouseCursorPosition(NO);
        if (self.cursorHiddenCounter == 0) {
            [NSCursor hide];
            self.cursorHiddenCounter ++;
        }

        CGRect rectInWindow = [self.view convertRect:self.view.bounds toView:nil];
        CGRect rectInScreen = [self.view.window convertRectToScreen:rectInWindow];
        CGFloat screenHeight = self.view.window.screen.frame.size.height;
        CGPoint cursorPoint = CGPointMake(CGRectGetMidX(rectInScreen), screenHeight - CGRectGetMidY(rectInScreen));
        CGWarpMouseCursorPosition(cursorPoint);
    }
    
    [self enableMenuItems:NO];
    
    [self disallowDisplaySleep];
    
    self.hidSupport.shouldSendInputEvents = YES;
    self.controllerSupport.shouldSendInputEvents = YES;
    self.view.window.acceptsMouseMovedEvents = YES;
}

- (void)uncaptureMouse {
    CGAssociateMouseAndMouseCursorPosition(YES);
    if (self.cursorHiddenCounter != 0) {
        [NSCursor unhide];
        self.cursorHiddenCounter --;
    }
    self.streamView.hidesCursor = NO;
    
    [self enableMenuItems:YES];
    
    [self allowDisplaySleep];
    
    self.hidSupport.shouldSendInputEvents = NO;
    self.controllerSupport.shouldSendInputEvents = NO;
    self.view.window.acceptsMouseMovedEvents = NO;
}

- (BOOL)isWindowInCurrentSpace {
    BOOL found = NO;
    CFArrayRef windowsInSpace = CGWindowListCopyWindowInfo(kCGWindowListOptionAll | kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
    for (NSDictionary *thisWindow in (__bridge NSArray *)windowsInSpace) {
        NSNumber *thisWindowNumber = (NSNumber *)thisWindow[(__bridge NSString *)kCGWindowNumber];
        if (self.view.window.windowNumber == thisWindowNumber.integerValue) {
            found = YES;
            break;
        }
    }
    if (windowsInSpace != NULL) {
        CFRelease(windowsInSpace);
    }
    return found;
}

- (BOOL)isWindowFullscreen {
    return ([self.view.window styleMask] & NSWindowStyleMaskFullScreen) || self.streamWindow.isCoveringScreen;
}

- (MoonlightStreamWindow *)streamWindow {
    return [self.view.window isKindOfClass:[MoonlightStreamWindow class]] ? (MoonlightStreamWindow *)self.view.window : nil;
}

- (BOOL)isOurWindowTheWindowInNotiifcation:(NSNotification *)note {
    return ((NSWindow *)note.object) == self.view.window;
}

- (NSMenuItem *)itemWithMenu:(NSMenu *)menu andAction:(SEL)action {
    return [menu itemAtIndex:[menu indexOfItemWithTarget:nil andAction:action]];
}


- (void)disallowDisplaySleep {
    if (self.powerAssertionID != 0) {
        return;
    }
    
    CFStringRef reasonForActivity= CFSTR("Moonshine streaming");
    
    IOPMAssertionID assertionID;
    IOReturn success = IOPMAssertionCreateWithName(kIOPMAssertionTypeNoDisplaySleep, kIOPMAssertionLevelOn, reasonForActivity, &assertionID);
    
    if (success == kIOReturnSuccess) {
        self.powerAssertionID = assertionID;
    } else {
        self.powerAssertionID = 0;
    }
}

- (void)allowDisplaySleep {
    if (self.powerAssertionID != 0) {
        IOPMAssertionRelease(self.powerAssertionID);
        self.powerAssertionID = 0;
    }
}

- (void)closeWindowFromMainQueueWithMessage:(NSString *)message {
    [self closeWindowFromMainQueueWithMessage:message reportingTo:nil];
}

/// Closes the window; `report` then tells the launcher why, which shows it over its own window.
- (void)closeWindowFromMainQueueWithMessage:(NSString *)message reportingTo:(void (^)(id<AppsViewControllerDelegate> delegate, TemporaryApp *app))report {
    [self.hidSupport releaseAllModifierKeys];
    
    dispatch_async(dispatch_get_main_queue(), ^{
        [self uncaptureMouse];

        [self.delegate appDidQuit:self.app];
        if (report != nil) {
            id<AppsViewControllerDelegate> delegate = self.delegate;
            TemporaryApp *app = self.app;
            [self.view.window close];
            report(delegate, app);
        } else if (message != nil) {
            [AlertPresenter displayAlert:NSAlertStyleWarning title:@"Connection Failed" message:message window:self.view.window completionHandler:^(NSModalResponse returnCode) {
                [self.view.window close];
            }];
        } else {
            [self.view.window close];
        }
    });
}

- (StreamViewMac *)streamView {
    return (StreamViewMac *)self.view;
}


#pragma mark - Loading Screen

/// Whether the stream shows: no loading screen, or it faded out.
- (BOOL)isStreamRevealed {
    return self.loadingScreen == nil || self.loadingScreen.isRevealed;
}

- (void)installLoadingScreen {
    StreamLoadingScreen *loadingScreen = self.loadingScreen;
    if (loadingScreen == nil) {
        return;
    }
    NSView *overlay = loadingScreen.view;
    [self.view addSubview:overlay];
    [NSLayoutConstraint activateConstraints:@[
        [overlay.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [overlay.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [overlay.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [overlay.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
    ]];
    // The renderer adds its layer once the video starts: the loading screen stays above it.
    self.streamView.topmostSubview = overlay;

    __weak typeof(self) weakSelf = self;
    loadingScreen.onReveal = ^{
        // The input capture held back while loading, as the connection or full screen would have done it.
        if ([weakSelf.view.window isKeyWindow]) {
            [weakSelf uncaptureMouse];
            [weakSelf captureMouse];
        }
    };
    // The game ended before it was on screen: the launcher then says why.
    loadingScreen.onClose = ^{
        [weakSelf closeWindowFromMainQueueWithMessage:nil];
    };
    // Shown with Show Stream, the launch failed: the stream stays open with this banner at its top.
    loadingScreen.onShowBanner = ^(NSView *banner) {
        typeof(self) strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        [strongSelf.view addSubview:banner];
        [NSLayoutConstraint activateConstraints:@[
            [banner.topAnchor constraintEqualToAnchor:strongSelf.view.topAnchor constant:18],
            [banner.centerXAnchor constraintEqualToAnchor:strongSelf.view.centerXAnchor],
        ]];
        strongSelf.streamView.topmostSubview = banner;
    };
    [loadingScreen start];
}


#pragma mark - Streaming Operations

- (void)prepareForStreaming {
    // Resolve the display profile against the screen that is the main screen right now.
    [SettingsClass loadMoonlightSettingsFor:self.app.host.uuid];
    self.coversNotch = [SettingsClass coversNotchFor:self.app.host.uuid];

    StreamConfiguration *streamConfig = [[StreamConfiguration alloc] init];
    
    streamConfig.host = self.app.host.activeAddress;
    streamConfig.appID = self.app.id;
    streamConfig.appName = self.app.name;
    streamConfig.serverCert = self.app.host.serverCert;
    
    DataManager* dataMan = [[DataManager alloc] init];
    TemporarySettings* streamSettings = [dataMan getSettings];
    
    streamConfig.width = [self.class getResolution].width;
    streamConfig.height = [self.class getResolution].height;

    streamConfig.frameRate = [streamSettings.framerate intValue];
    streamConfig.bitRate = [streamSettings.bitrate intValue];
    streamConfig.optimizeGameSettings = streamSettings.optimizeGames;
    streamConfig.playAudioOnPC = streamSettings.playAudioOnPC;
    streamConfig.allowHevc = streamSettings.useHevc;
    streamConfig.enableHdr = streamSettings.useHevc && VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) ? streamSettings.enableHdr : NO;

    streamConfig.multiController = streamSettings.multiController;
    streamConfig.gamepadMask = self.useSystemControllerDriver ? [ControllerSupport getConnectedGamepadMask:streamConfig] : 1;
    
    streamConfig.audioConfiguration = AUDIO_CONFIGURATION_STEREO;

    if (self.useSystemControllerDriver) {
        if (@available(iOS 13, tvOS 13, macOS 10.15, *)) {
            self.controllerSupport = [[ControllerSupport alloc] initWithConfig:streamConfig presenceDelegate:self];
        }
    }
    self.hidSupport = [[HIDSupport alloc] init:self.app.host];
    
    self.streamMan = [[StreamManager alloc] initWithConfig:streamConfig renderView:self.view connectionCallbacks:self];
    NSOperationQueue* opQueue = [[NSOperationQueue alloc] init];
    [opQueue addOperation:self.streamMan];
}


#pragma mark - Resolution

+ (struct Resolution)getResolution {
    DataManager* dataMan = [[DataManager alloc] init];
    TemporarySettings* streamSettings = [dataMan getSettings];

    struct Resolution resolution;
    
    resolution.width = [streamSettings.width intValue];
    resolution.height = [streamSettings.height intValue];

    return resolution;
}


#pragma mark - ConnectionCallbacks

- (void)stageStarting:(const char *)stageName {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *stage = [NSString stringWithUTF8String:stageName];
        if ([self.delegate respondsToSelector:@selector(streamStageDidStart:)]) {
            [self.delegate streamStageDidStart:stage];
        }
        NSString *lowerCase = [NSString stringWithFormat:@"%@ in progress...", stage];
        NSString *titleCase = [[[lowerCase substringToIndex:1] uppercaseString] stringByAppendingString:[lowerCase substringFromIndex:1]];
        self.streamView.statusText = titleCase;
    });
}

- (void)stageComplete:(const char *)stageName {
}

- (void)connectionStarted {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.loadingScreen streamDidConnect];
        self.streamView.statusText = nil;
        [self.statsOverlay attachTo:self.view];
        self.statsOverlay.isShown = StreamStatsOverlay.showsByDefault;
        if ([self.delegate respondsToSelector:@selector(streamDidConnect)]) {
            [self.delegate streamDidConnect];
        }
        
        if ([SettingsClass autoFullscreenFor:self.app.host.uuid]) {
            if (![self isWindowFullscreen]) {
                [self.view.window toggleFullScreen:self];
            }
        } else {
            [self captureMouse];
        }
    });
}

- (void)connectionTerminated:(int)errorCode {
    Log(LOG_I, @"Connection terminated: %ld", errorCode);
    dispatch_async(dispatch_get_main_queue(), ^{
        StreamLoadingScreen *loadingScreen = self.loadingScreen;
        if (loadingScreen == nil) {
            [self closeWindowFromMainQueueWithMessage:nil];
            return;
        }
        // Sunshine ends the stream when the game fails to start: Sunlight may say why, which closes the window
        // with the reason. The loading screen answers at once when it no longer waits for the game.
        [loadingScreen streamDidEndWhileWaiting:^(BOOL failed) {
            if (!failed) {
                [self closeWindowFromMainQueueWithMessage:nil];
            }
        }];
    });
}

- (void)stageFailed:(const char *)stageName withError:(int)errorCode {
    Log(LOG_I, @"Stage %s failed: %ld", stageName, errorCode);
    NSString *stage = [NSString stringWithUTF8String:stageName] ?: @"?";
    NSString *message = [NSString stringWithFormat:@"%@ failed with error %d", stage, errorCode];
    if (![self.delegate respondsToSelector:@selector(streamStage:didFailWithError:forApp:)]) {
        [self closeWindowFromMainQueueWithMessage:message];
        return;
    }
    [self closeWindowFromMainQueueWithMessage:message reportingTo:^(id<AppsViewControllerDelegate> delegate, TemporaryApp *app) {
        [delegate streamStage:stage didFailWithError:errorCode forApp:app];
    }];
}

- (void)launchFailed:(NSString *)message {
    // Never closes without a reason.
    [self closeWindowFromMainQueueWithMessage:message.length > 0 ? message : NSLocalizedString(@"Sunshine sent an invalid response", @"GameStream reply that isn't XML")];
}

- (void)launchFailedWithDiagnosis:(GameStreamDiagnosis *)diagnosis {
    if (![self.delegate respondsToSelector:@selector(streamLaunchDidFail:forApp:)]) {
        [self launchFailed:diagnosis.summary];
        return;
    }
    [self closeWindowFromMainQueueWithMessage:diagnosis.summary reportingTo:^(id<AppsViewControllerDelegate> delegate, TemporaryApp *app) {
        [delegate streamLaunchDidFail:diagnosis forApp:app];
    }];
}

- (void)rumble:(unsigned short)controllerNumber lowFreqMotor:(unsigned short)lowFreqMotor highFreqMotor:(unsigned short)highFreqMotor {
    if ([SettingsClass rumbleFor:self.app.host.uuid]) {
        if (self.hidSupport.shouldSendInputEvents) {
            if (self.controllerSupport != nil) {
                [self.controllerSupport rumble:controllerNumber lowFreqMotor:lowFreqMotor highFreqMotor:highFreqMotor];
            } else {
                [self.hidSupport rumbleLowFreqMotor:lowFreqMotor highFreqMotor:highFreqMotor];
            }
        }
    }
}

- (void)connectionStatusUpdate:(int)status {
}


#pragma mark - InputPresenceDelegate

- (void)gamepadPresenceChanged {
}

- (void)mousePresenceChanged {
}

@end
