//
//  AppsViewController.m
//  Moonlight for macOS
//
//  Created by Michael Kenny on 23/12/17.
//  Copyright © 2017 Moonlight Stream. All rights reserved.
//

#import "AppsViewController.h"
#import <QuartzCore/QuartzCore.h>
#import "AppsViewControllerDelegate.h"
#import "AppCell.h"
#import "AppCellView.h"
#import "AlertPresenter.h"
#import "StreamViewController.h"
#import "NSWindow+Moonlight.h"
#import "NSCollectionView+Moonlight.h"
#import "NSApplication+Moonlight.h"
#import "NSView+Moonlight.h"

#import "Moonlight-Swift.h"

#import "F.h"

#import "HttpManager.h"
#import "IdManager.h"
#import "CryptoManager.h"
#import "AppListResponse.h"
#import "AppAssetManager.h"
#import "DataManager.h"
#import "ServerInfoResponse.h"
#import "DiscoveryWorker.h"
#import "ConnectionHelper.h"

@interface AppsViewController () <AppsViewControllerDelegate, AppAssetCallback, NSMenuItemValidation>
@property (nonatomic, strong) NSArray<TemporaryApp *> *apps;
@property (nonatomic, strong) TemporaryApp *runningApp;

@property (nonatomic, strong) AppAssetManager *appManager;
@property (nonatomic, strong) NSCache *boxArtCache;
/// Apps whose box art was read from disk or is being read, so it's read once.
@property (nonatomic, strong) NSMutableSet<NSString *> *requestedBoxArt;

@property (nonatomic) id windowDidBecomeKeyObserver;
@property (nonatomic, strong) NSWindowController *streamWindowController;

/// The launcher, in SwiftUI: the library, a game's page and the panels over them.
@property (nonatomic, strong) GameLauncherPanel *launcherPanel;

// Loading the host's games: shown in place of the launcher while there are none to show.
@property (nonatomic) BOOL loadingApps;
@property (nonatomic) BOOL loadFailed;
/// The game list couldn't be read though the PC answered (Sunshine's malformed reply, a status code…).
@property (nonatomic) BOOL gameListBroken;
@property (nonatomic) BOOL loadedApps;
@property (nonatomic) State lastHostState;

@end

@implementation AppsViewController

#pragma mark - Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];

    self.apps = @[];
    self.boxArtCache = [[NSCache alloc] init];
    self.requestedBoxArt = [NSMutableSet set];

    [self setUpLauncher];

    [self loadApps];

    self.runningApp = [self findRunningApp:self.host];
}

- (void)setUpLauncher {
    // Game launchers are dark, and the details are drawn in white over the artwork.
    self.view.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];

    // The storyboard's shelf of covers is replaced by the SwiftUI launcher.
    self.collectionView.enclosingScrollView.hidden = YES;

    self.launcherPanel = [[GameLauncherPanel alloc] init];
    NSView *panelView = self.launcherPanel.view;
    [self.view addSubview:panelView];
    [NSLayoutConstraint activateConstraints:@[
        [panelView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [panelView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [panelView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [panelView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
    ]];

    __weak typeof(self) weakSelf = self;
    self.launcherPanel.onPlay = ^(TemporaryApp *app) {
        [weakSelf openApp:app];
    };
    self.launcherPanel.onPlaySunlight = ^(TemporaryApp *app, BOOL restart) {
        [weakSelf openApp:app restart:restart];
    };
    self.launcherPanel.onQuit = ^(TemporaryApp *app) {
        [weakSelf quitApp:app completion:nil];
    };
    self.launcherPanel.onTogglePin = ^(TemporaryApp *app) {
        [weakSelf togglePinForApp:app];
    };
    self.launcherPanel.onToggleHidden = ^(TemporaryApp *app) {
        [weakSelf toggleHiddenForApp:app];
    };
    self.launcherPanel.onSelectHost = ^(TemporaryHost *host) {
        [weakSelf.hostsVC openHost:host];
    };
    self.launcherPanel.onWakeHost = ^(TemporaryHost *host) {
        [weakSelf.hostsVC wakeHost:host];
    };
    self.launcherPanel.onRemoveHost = ^(TemporaryHost *host) {
        [weakSelf.hostsVC confirmRemoveHost:host];
    };
    self.launcherPanel.onAddHost = ^{
        [weakSelf.hostsVC addHost];
    };
    self.launcherPanel.onRefresh = ^{
        if (!weakSelf.isStreaming) {
            [weakSelf retryLoadingApps];
        }
        [weakSelf.launcherPanel refreshCompanion];
    };
    self.launcherPanel.onSunlightGameEnded = ^{
        // Sunshine sees Sunlight's app exit a moment after the game ends.
        for (NSNumber *delay in @[@2, @6]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (weakSelf.host != nil && !weakSelf.isStreaming) {
                    [weakSelf updateRunningAppState];
                }
            });
        }
    };
    self.launcherPanel.onShowHiddenGames = ^(BOOL show) {
        weakSelf.host.showHiddenApps = show;
        [weakSelf reloadAppList];
    };
    self.launcherPanel.onStreamSettings = ^{
        [NSApp sendAction:NSSelectorFromString(@"showPreferences:") to:nil from:weakSelf];
    };
    self.launcherPanel.onCancelLaunch = ^{
        [weakSelf.streamWindowController close];
    };
    self.launcherPanel.onPanelClosed = ^{
        [weakSelf restoreFocus];
    };
}

- (void)viewWillAppear {
    [super viewWillAppear];

    self.parentViewController.title = self.host.name ?: @"Moonshine";

    [self updateHostHeader];
    [self updateSystemApps];
}

- (void)viewDidAppear {
    [super viewDidAppear];

    __weak typeof(self) weakSelf = self;
    self.windowDidBecomeKeyObserver = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowDidBecomeKeyNotification object:self.view.window queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        if (weakSelf.host == nil) {
            return;
        }
        [weakSelf updateRunningAppState];
        [weakSelf restoreFocus];

        [SettingsClass loadMoonlightSettingsFor:weakSelf.host.uuid];
    }];

    dispatch_async(dispatch_get_main_queue(), ^{
        [self restoreFocus];
    });
}

- (void)viewDidDisappear {
    [super viewDidDisappear];

    [[NSNotificationCenter defaultCenter] removeObserver:self.windowDidBecomeKeyObserver];
    self.windowDidBecomeKeyObserver = nil;
}

/// The controller takes the keyboard focus itself, so the menu's Open and Find reach it.
- (BOOL)acceptsFirstResponder {
    return YES;
}

/// After a panel with a text field closed, the window is left without a first responder.
- (void)restoreFocus {
    NSWindow *window = self.view.window;
    if (window != nil && (window.firstResponder == nil || window.firstResponder == window)) {
        [window makeFirstResponder:self];
    }
}

- (void)keyDown:(NSEvent *)event {
    // Keys the launcher doesn't use don't beep.
}

- (void)tearDown {
    [[NSNotificationCenter defaultCenter] removeObserver:self.windowDidBecomeKeyObserver];
    self.windowDidBecomeKeyObserver = nil;
    [self.appManager stopRetrieving];
    [self.launcherPanel tearDown];
}

- (BOOL)isStreaming {
    return self.streamWindowController != nil;
}

- (void)showStreamWindow {
    StreamViewController *streamVC = [self.storyboard instantiateControllerWithIdentifier:@"streamVC"];
    streamVC.app = self.runningApp;

    TemporaryApp *streamedApp = self.runningApp;
    [self.launcherPanel streamDidStartFor:streamedApp];
    [self.hostsVC streamDidStart];
    [self.launcherPanel launchDidStartFor:streamedApp];
    streamVC.delegate = self;
    // Covers the stream until the game is on screen, so the PC's desktop never shows.
    streamVC.loadingScreen = [self.launcherPanel loadingScreenFor:streamedApp];

    // MoonlightStreamWindow can cover the notch area in full screen, which native full screen can't.
    MoonlightStreamWindow *window = [MoonlightStreamWindow windowWithContentViewController:streamVC];
    window.releasedWhenClosed = NO;
    NSWindowController *windowController = [[NSWindowController alloc] initWithWindow:window];
    self.streamWindowController = windowController;

    // Release the stream controllers once the window closes, so they tear down HID input as before.
    // StreamViewController stops the stream 0.25 s after the window closes, so keep it alive past that.
    __weak typeof(self) weakSelf = self;
    __block id closeObserver = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowWillCloseNotification object:window queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        [[NSNotificationCenter defaultCenter] removeObserver:closeObserver];
        closeObserver = nil;
        [weakSelf.launcherPanel streamDidEndFor:streamedApp];
        [weakSelf.hostsVC streamDidEnd];
        [weakSelf.launcherPanel launchDidEnd];
        // The play time changed.
        [weakSelf pushGames];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (weakSelf.streamWindowController == windowController) {
                weakSelf.streamWindowController = nil;
            }
        });
    }];

    [windowController showWindow:nil];
}


#pragma mark - NSResponder

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (menuItem.action == @selector(filterList:)) {
        return self.host != nil;
    }
    if (menuItem.action == @selector(open:)) {
        return self.launcherPanel.canPerformDefaultAction;
    }
    return YES;
}


#pragma mark - Actions

/// Return plays the selected game.
- (IBAction)open:(id)sender {
    [self.launcherPanel performDefaultAction];
}

/// Edit > Find opens the launcher's search.
- (IBAction)filterList:(id)sender {
    [self.launcherPanel focusSearch];
}

- (void)togglePinForApp:(TemporaryApp *)app {
    app.pinned = !app.pinned;
    [[[DataManager alloc] init] updateAppsForExistingHost:self.host];
    [self pushGames];
}

- (void)toggleHiddenForApp:(TemporaryApp *)app {
    app.hidden = !app.hidden;
    [[[DataManager alloc] init] updateAppsForExistingHost:self.host];
    [self reloadAppList];
    if (app.hidden && !self.host.showHiddenApps) {
        [self.launcherPanel showToast:[NSString stringWithFormat:NSLocalizedString(@"%@ is hidden. Show hidden games in the launcher's Settings › Library.", @"Toast after hiding a game"), [GameLauncherPanel displayNameFor:app]]];
    }
}


#pragma mark - AppsViewControllerDelegate

- (void)openApp:(TemporaryApp *)app {
    [self openApp:app restart:NO];
}

/// Restart: the app runs, but for another game, as Sunlight's app does after Sunlight queued a new game.
- (void)openApp:(TemporaryApp *)app restart:(BOOL)restart {
    if (!restart && self.isStreaming && app == self.runningApp) {
        // Already streaming: bring the stream back.
        [self.streamWindowController.window makeKeyAndOrderFront:nil];
        return;
    }
    if (self.runningApp != nil && (app != self.runningApp || restart)) {
        if (GameLauncherPanel.quitsRunningGameWithoutAsking || [self askWhetherToStopRunningApp:self.runningApp andStartNewApp:app]) {
            [self quitApp:self.runningApp completion:^(BOOL success) {
                if (success) {
                    self.runningApp = app;
                    [self showStreamWindow];
                }
            }];
        }
    } else {
        self.runningApp = app;
        [self showStreamWindow];
    }
}

- (void)quitApp:(TemporaryApp *)app completion:(void (^)(BOOL success))completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *uniqueId = [IdManager getUniqueId];

        HttpManager *hMan = [[HttpManager alloc] initWithHost:app.host.activeAddress uniqueId:uniqueId serverCert:app.host.serverCert];
        HttpResponse *quitResponse = [[HttpResponse alloc] init];
        HttpRequest *quitRequest = [HttpRequest requestForResponse:quitResponse withUrlRequest:[hMan newQuitAppRequest]];

        [hMan executeRequestSynchronously:quitRequest];
        GameStreamDiagnosis *failure = quitResponse.statusCode == 200 ? nil : [GameStreamDiagnosis failureOf:quitResponse.diagnosis request:@"/cancel" missing:nil];
        if (quitResponse.statusCode == 200) {
            ServerInfoResponse *serverInfoResp = [[ServerInfoResponse alloc] init];
            [hMan executeRequestSynchronously:[HttpRequest requestForResponse:serverInfoResp withUrlRequest:[hMan newServerInfoRequest:NO] fallbackError:401 fallbackRequest:[hMan newHttpServerInfoRequest]]];
            if (![serverInfoResp isStatusOk] || [[serverInfoResp getStringTag:@"state"] hasSuffix:@"_SERVER_BUSY"]) {
                // On newer GFE versions, the quit request succeeds even though the app doesn't
                // really quit if another client tries to kill your app. We'll patch the response
                // to look like the old error in that case, so the UI behaves.
                quitResponse.statusCode = 599;
                failure = [serverInfoResp isStatusOk] ? [GameStreamDiagnosis quitRefused:quitResponse.diagnosis]
                                                      : [GameStreamDiagnosis failureOf:serverInfoResp.diagnosis request:@"/serverinfo" missing:nil];
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            // If it fails, display an error and stop the current operation
            if (quitResponse.statusCode != 200) {
                // Why: Sunshine's reply, the network, or a game started from another device.
                __weak typeof(self) weakSelf = self;
                [self.launcherPanel quitDidFail:failure ?: [GameStreamDiagnosis quitRefused:quitResponse.diagnosis] app:app retry:^{
                    [weakSelf quitApp:app completion:nil];
                }];
                if (completion != nil) {
                    completion(NO);
                }
            } else {
                self.runningApp = nil;
                if (completion == nil) {
                    [self.launcherPanel showToast:[NSString stringWithFormat:NSLocalizedString(@"%1$@ was closed on %2$@", @"Toast after quitting a game"), [GameLauncherPanel displayNameFor:app], self.host.name ?: @""]];
                }

                if (completion != nil) {
                    completion(YES);
                }
            }
        });
    });
}

- (void)appDidQuit:(TemporaryApp *)app {
    self.runningApp = nil;
    [self updateRunningAppState];
}

- (void)streamStageDidStart:(NSString *)stageName {
    [self.launcherPanel launchDidReachStage:stageName];
}

- (void)streamDidConnect {
    [self.launcherPanel launchDidConnect];
}

- (void)streamLaunchDidFail:(GameStreamDiagnosis *)diagnosis forApp:(TemporaryApp *)app {
    [self.launcherPanel launchDidFail:diagnosis app:app];
}

- (void)streamStage:(NSString *)stageName didFailWithError:(int)errorCode forApp:(TemporaryApp *)app {
    [self.launcherPanel streamStageDidFail:stageName code:errorCode app:app];
}


#pragma mark - Launcher

/// Gives the launcher the games to show, and reads the host's box art of new ones.
- (void)pushGames {
    [self.launcherPanel setGames:self.apps];
    for (TemporaryApp *app in self.apps) {
        [self loadBoxArtForAppIfNeeded:app];
    }
}

- (void)loadBoxArtForAppIfNeeded:(TemporaryApp *)app {
    if (app.id == nil || [self.requestedBoxArt containsObject:app.id]) {
        return;
    }
    [self.requestedBoxArt addObject:app.id];
    NSImage *cached = [self.boxArtCache objectForKey:app.id];
    if (cached != nil) {
        [self.launcherPanel setHostCover:cached forApp:app];
        return;
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0), ^{
        NSImage *image = [AppsViewController loadBoxArtForCaching:app];
        if (image != nil) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self.boxArtCache setObject:image forKey:app.id];
                [self.launcherPanel setHostCover:image forApp:app];
            });
        }
    });
}

- (TemporaryApp *)desktopApp {
    return [GameLauncherPanel desktopAppIn:self.host.appList.allObjects];
}

- (TemporaryApp *)bigPictureApp {
    return [GameLauncherPanel bigPictureAppIn:self.host.appList.allObjects];
}

/// The top bar buttons for the desktop and Steam Big Picture, which aren't games, and Sunlight's app,
/// which starts the games of the host's Sunlight companion.
- (void)updateSystemApps {
    [self.launcherPanel setSystemAppsWithDesktop:[self desktopApp] bigPicture:[self bigPictureApp] sunlight:[GameLauncherPanel sunlightAppIn:self.host.appList.allObjects]];
}


#pragma mark - Running App State

- (TemporaryApp*)findRunningApp:(TemporaryHost*)host {
    for (TemporaryApp* app in host.appList) {
        if ([app.id isEqualToString:host.currentGame]) {
            return app;
        }
    }

    return nil;
}

- (void)setRunningApp:(TemporaryApp *)runningApp {
    _runningApp = runningApp;

    if (runningApp == nil) {
        self.host.currentGame = @"0";
    } else {
        self.host.currentGame = self.runningApp.id;
    }

    [self.launcherPanel setRunningApp:runningApp];
}

- (void)updateRunningAppState {
    __weak typeof(self) weakSelf = self;
    NSOperation *operation = [NSBlockOperation blockOperationWithBlock:^{
        DiscoveryWorker *worker = [[DiscoveryWorker alloc] initWithHost:weakSelf.host uniqueId:[IdManager getUniqueId]];
        [worker discoverHost];
        dispatch_async(dispatch_get_main_queue(), ^{
            TemporaryApp *runningApp = [weakSelf findRunningApp:weakSelf.host];
            [weakSelf setRunningApp:runningApp];
        });
    }];
    NSOperationQueue *queue = [[NSOperationQueue alloc] init];
    [queue addOperation:operation];
}


#pragma mark - Helpers

- (BOOL)askWhetherToStopRunningApp:(TemporaryApp *)currentApp andStartNewApp:(TemporaryApp *)newApp {
    NSString *current = [self.launcherPanel runningGameNameFor:currentApp];
    NSString *next = [self.launcherPanel launchingGameNameFor:newApp];
    NSAlert *alert = [[NSAlert alloc] init];

    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"%@ is still running.", @"Switching games"), current];
    alert.informativeText = [NSString stringWithFormat:NSLocalizedString(@"Do you want to quit %1$@ and start %2$@?", @"Switching games"), current, next];

    [alert addButtonWithTitle:NSLocalizedString(@"Quit and Start", @"Switching games")];
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", nil)];

    NSModalResponse response = [alert runModal];

    return response == NSAlertFirstButtonReturn;
}


#pragma mark - App Discovery

- (void)loadApps {
    self.appManager = [[AppAssetManager alloc] initWithCallback:self];
    self.lastHostState = self.host.state;

    if (self.host == nil) {
        [self updateStatus];
        return;
    }
    if (self.host.appList.count > 0) {
        [self displayApps];
    }
    [self discoverAppsForHost:self.host];
}

- (void)retryLoadingApps {
    if (self.host != nil && !self.loadingApps) {
        [self discoverAppsForHost:self.host];
    }
}

- (void)reloadAppList {
    [self displayApps];
    [self updateHostHeader];
    [self updateStatus];
}

- (void)hostsDidChange {
    [self updateHostHeader];

    State state = self.host.state;
    State previousState = self.lastHostState;
    self.lastHostState = state;
    // Try again once the host is back online.
    if (self.host != nil && self.loadFailed && state == StateOnline && previousState != StateOnline) {
        [self retryLoadingApps];
    }
    [self updateStatus];
}

/// The host button and the machines panel.
- (void)updateHostHeader {
    [self.launcherPanel setHost:self.host hosts:self.hostsVC.hosts ?: @[]];
}

/// What the launcher shows instead of a game: no host, loading, offline, not paired or no games.
- (void)updateStatus {
    __weak typeof(self) weakSelf = self;
    TemporaryHost *host = self.host;
    NSArray<TemporaryHost *> *hosts = self.hostsVC.hosts;

    if (host == nil) {
        if (hosts.count == 0) {
            [self.launcherPanel showStatusWithSymbol:@"desktopcomputer"
                                               title:NSLocalizedString(@"Add a Host", @"Launcher status")
                                             message:NSLocalizedString(@"Moonshine streams games from a PC running Sunshine or GeForce Experience on your network. If it isn't found automatically, add it by its IP address.", @"Launcher status")
                                        primaryTitle:NSLocalizedString(@"Add Host…", @"Launcher status button")
                                             primary:^{ [weakSelf.hostsVC addHost]; }
                                      secondaryTitle:nil
                                           secondary:nil];
            return;
        }
        TemporaryHost *unpaired = nil;
        for (TemporaryHost *candidate in hosts) {
            if (candidate.state == StateOnline && candidate.pairState != PairStatePaired) {
                unpaired = candidate;
                break;
            }
        }
        if (unpaired != nil) {
            [self.launcherPanel showStatusWithSymbol:@"link"
                                               title:[NSString stringWithFormat:NSLocalizedString(@"Pair with %@", @"Launcher status"), unpaired.name]
                                             message:NSLocalizedString(@"Pairing lets this Mac stream from the host. You'll enter a PIN on the host.", @"Launcher status")
                                        primaryTitle:NSLocalizedString(@"Pair", @"Launcher status button")
                                             primary:^{ [weakSelf.hostsVC pairHost:unpaired]; }
                                      secondaryTitle:NSLocalizedString(@"Add Host…", @"Launcher status button")
                                           secondary:^{ [weakSelf.hostsVC addHost]; }];
            return;
        }
        [self.launcherPanel showStatusWithSymbol:@""
                                           title:NSLocalizedString(@"Looking for Hosts…", @"Launcher status")
                                         message:NSLocalizedString(@"Choose a host from the menu at the top left, or add one.", @"Launcher status")
                                    primaryTitle:NSLocalizedString(@"Add Host…", @"Launcher status button")
                                         primary:^{ [weakSelf.hostsVC addHost]; }
                                  secondaryTitle:nil
                                       secondary:nil];
        return;
    }

    // Games, or the desktop and Big Picture buttons, are enough.
    BOOL hasSystemApps = [self desktopApp] != nil || [self bigPictureApp] != nil;
    if (self.apps.count > 0 || hasSystemApps) {
        [self.launcherPanel clearStatus];
        return;
    }

    if (host.pairState != PairStatePaired && host.state == StateOnline) {
        [self.launcherPanel showStatusWithSymbol:@"link"
                                           title:[NSString stringWithFormat:NSLocalizedString(@"%@ Isn't Paired", @"Launcher status"), host.name]
                                         message:NSLocalizedString(@"Pairing lets this Mac stream from the host. You'll enter a PIN on the host.", @"Launcher status")
                                    primaryTitle:NSLocalizedString(@"Pair", @"Launcher status button")
                                         primary:^{ [weakSelf.hostsVC pairHost:host]; }
                                  secondaryTitle:nil
                                       secondary:nil];
    } else if (self.gameListBroken && host.state != StateOffline && !self.loadingApps) {
        [self.launcherPanel showGameListFailureStatus];
    } else if (self.loadingApps) {
        [self.launcherPanel showStatusWithSymbol:@""
                                           title:NSLocalizedString(@"Loading Games…", @"Launcher status")
                                         message:nil
                                    primaryTitle:nil
                                         primary:nil
                                  secondaryTitle:nil
                                       secondary:nil];
    } else if (self.loadFailed || host.state == StateOffline) {
        [self.launcherPanel showStatusWithSymbol:@"moon.zzz"
                                           title:[NSString stringWithFormat:NSLocalizedString(@"%@ Is Offline", @"Launcher status"), host.name]
                                         message:NSLocalizedString(@"Its games will appear when it's back online. If it's asleep, try waking it.", @"Launcher status")
                                    primaryTitle:NSLocalizedString(@"Wake", @"Launcher status button")
                                         primary:^{ [weakSelf.hostsVC wakeHost:host]; }
                                  secondaryTitle:NSLocalizedString(@"Try Again", @"Launcher status button")
                                       secondary:^{ [weakSelf retryLoadingApps]; }];
    } else if (self.loadedApps) {
        [self.launcherPanel showStatusWithSymbol:@"square.grid.2x2"
                                           title:NSLocalizedString(@"No Games", @"Launcher status")
                                         message:NSLocalizedString(@"Add games to the host's app list to see them here.", @"Launcher status")
                                    primaryTitle:nil
                                         primary:nil
                                  secondaryTitle:nil
                                       secondary:nil];
    } else {
        [self.launcherPanel clearStatus];
    }
}

- (NSArray<TemporaryApp *> *)fetchApps {
    // The desktop and Steam Big Picture aren't games: they're top bar buttons.
    NSArray<TemporaryApp *> *allApps = self.host.appList.allObjects;
    TemporaryApp *desktopApp = [GameLauncherPanel desktopAppIn:allApps];
    TemporaryApp *bigPictureApp = [GameLauncherPanel bigPictureAppIn:allApps];
    BOOL showHidden = self.host.showHiddenApps;
    NSArray<TemporaryApp *> *games = [F filterArray:allApps withBlock:^BOOL(TemporaryApp *obj) {
        return obj != desktopApp && obj != bigPictureApp && (showHidden || !obj.hidden);
    }];
    return [games sortedArrayUsingSelector:@selector(compare:)];
}

- (void)displayApps {
    self.apps = [self fetchApps];
    [self pushGames];
}

- (void)discoverAppsForHost:(TemporaryHost *)host {
    self.loadingApps = YES;
    [self updateStatus];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *uniqueId = [IdManager getUniqueId];
        
        AppListResponse* appListResp = [ConnectionHelper getAppListForHostWithHostIP:host.activeAddress serverCert:host.serverCert uniqueID:uniqueId];
        
        if (appListResp == nil || ![appListResp isStatusOk] || [appListResp getAppList] == nil) {
            GameStreamDiagnosis *failure = [GameStreamDiagnosis failureOf:appListResp.diagnosis request:@"/applist" missing:@"App"];
            Log(LOG_W, @"Failed to get applist: %@ (%@)", appListResp.statusMessage, failure.summary);
            dispatch_async(dispatch_get_main_queue(), ^{
                self.loadingApps = NO;
                self.loadFailed = YES;
                if (failure.isOffline) {
                    // The launcher says the host is offline, and tries again when discovery finds it.
                    self.gameListBroken = NO;
                    [self.launcherPanel setGameListFailure:nil retry:nil];
                    host.state = StateOffline;
                    self.lastHostState = StateOffline;
                } else {
                    // The PC answers but its game list is broken: said, over the games already known.
                    __weak typeof(self) weakSelf = self;
                    self.gameListBroken = YES;
                    [self.launcherPanel setGameListFailure:failure retry:^{
                        [weakSelf retryLoadingApps];
                    }];
                }
                [self hostsDidChange];
            });
        } else {
            [self updateApplist:[appListResp getAppList] forHost:host];
            
            [self.appManager stopRetrieving];
            [self.appManager retrieveAssetsFromHost:self.host];
            
            dispatch_async(dispatch_get_main_queue(), ^{
                self.loadingApps = NO;
                self.loadFailed = NO;
                self.gameListBroken = NO;
                [self.launcherPanel setGameListFailure:nil retry:nil];
                self.loadedApps = YES;
                [self displayApps];
                if (!self.isStreaming) {
                    self.runningApp = [self findRunningApp:self.host];
                }
                [self.launcherPanel gameListDidLoad];
                [self updateSystemApps];
                [self updateStatus];
            });
        }
    });
}

- (void) updateApplist:(NSSet*) newList forHost:(TemporaryHost*)host {
    DataManager *database = [[DataManager alloc] init];
    NSMutableSet *newHostAppList = [NSMutableSet setWithSet:host.appList];
    
    for (TemporaryApp* app in newList) {
        BOOL appAlreadyInList = NO;
        for (TemporaryApp* savedApp in newHostAppList) {
            if ([app.id isEqualToString:savedApp.id]) {
                savedApp.name = app.name;
                appAlreadyInList = YES;
                break;
            }
        }
        if (!appAlreadyInList) {
            app.host = host;
            [newHostAppList addObject:app];
        }
    }
    
    BOOL appWasRemoved;
    do {
        appWasRemoved = NO;
        
        for (TemporaryApp* app in newHostAppList) {
            appWasRemoved = YES;
            for (TemporaryApp* mergedApp in newList) {
                if ([mergedApp.id isEqualToString:app.id]) {
                    appWasRemoved = NO;
                    break;
                }
            }
            if (appWasRemoved) {
                // Removing the app mutates the list we're iterating (which isn't legal).
                // We need to jump out of this loop and restart enumeration.
                
                [newHostAppList removeObject:app];
                
                // It's important to remove the app record from the database
                // since we'll have a constraint violation now that appList
                // doesn't have this app in it.
                [database removeApp:app];
                
                break;
            }
        }
        
        // Keep looping until the list is no longer being mutated
    } while (appWasRemoved);
    
    host.appList = [newHostAppList copy];
    
    [database updateAppsForExistingHost:host];
}


#pragma mark - Image Loading

// This function forces immediate decoding of the UIImage, rather
// than the default lazy decoding that results in janky scrolling.
+ (OSImage *)loadBoxArtForCaching:(TemporaryApp *)app {
    OSImage *boxArt;
    
    NSData* imageData = [NSData dataWithContentsOfFile:[AppAssetManager boxArtPathForApp:app]];
    if (imageData == nil) {
        // No box art on disk
        return nil;
    }
    
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)imageData, NULL);
    CGImageRef cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil);
    
    size_t width = CGImageGetWidth(cgImage);
    size_t height = CGImageGetHeight(cgImage);
    
    CGSize appArtworkDimensions = [SettingsClass appArtworkDimensionsFor:app.host.uuid];
    CGFloat targetWidth = appArtworkDimensions.width;
    CGFloat targetHeight = appArtworkDimensions.height;
    CGFloat targetAspect = targetWidth / targetHeight;
    CGFloat drawAspect = (CGFloat)width / (CGFloat)height;
    
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef imageContext =  CGBitmapContextCreate(NULL, targetWidth, targetHeight, 8, targetWidth * 4, colorSpace,
                                                       kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(colorSpace);

    if (targetAspect >= drawAspect) {
        CGFloat drawHeight = targetWidth / drawAspect;
        CGFloat yOffset = (targetHeight - drawHeight) / 2.0;
        CGContextDrawImage(imageContext, CGRectMake(0, yOffset, targetWidth, drawHeight), cgImage);
    } else {
        CGFloat drawWidth = targetHeight * drawAspect;
        CGFloat xOffset = (targetWidth - drawWidth) / 2.0;
        CGContextDrawImage(imageContext, CGRectMake(xOffset, 0, drawWidth, targetHeight), cgImage);
    }
    
    CGImageRef outputImage = CGBitmapContextCreateImage(imageContext);

#if TARGET_OS_IPHONE
    boxArt = [UIImage imageWithCGImage:outputImage];
#else
    boxArt = [[NSImage alloc] initWithCGImage:outputImage size:NSMakeSize(targetWidth, targetHeight)];
#endif

    CGImageRelease(outputImage);
    CGContextRelease(imageContext);
    
    CGImageRelease(cgImage);
    CFRelease(source);
    
    return boxArt;
}

- (void)updateBoxArtCacheForApp:(TemporaryApp *)app {
    // Called on the asset manager's queue once the host's box art is on disk.
    OSImage *image = [AppsViewController loadBoxArtForCaching:app];
    if (image != nil) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.boxArtCache setObject:image forKey:app.id];
            [self.launcherPanel setHostCover:image forApp:app];
        });
    }
}


#pragma mark - AppAssetCallback

- (void)receivedAssetForApp:(TemporaryApp *)app {
    // Update the box art cache now so we don't have to do it
    // on the main thread
    [self updateBoxArtCacheForApp:app];
}

@end
