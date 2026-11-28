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

@interface AppsViewController () <NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout, AppsViewControllerDelegate, AppAssetCallback, NSMenuItemValidation>
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *cmsIdToId;
@property (nonatomic, strong) NSArray<TemporaryApp *> *apps;
@property (nonatomic, strong) TemporaryApp *runningApp;

@property (nonatomic, strong) NSString *filterText;

@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *appNameToId;

@property (nonatomic, strong) AppAssetManager *appManager;
@property (nonatomic, strong) NSCache *boxArtCache;
@property (nonatomic) CGFloat itemScale;

@property (nonatomic) id windowDidBecomeKeyObserver;
@property (nonatomic, strong) NSWindowController *streamWindowController;

@property (nonatomic, strong) TemporaryApp *currentlyHoveredApp;

// Launcher: details of the focused (selected) game above a horizontal shelf of covers.
@property (nonatomic, strong) GameLauncherPanel *launcherPanel;
@property (nonatomic, strong) NSLayoutConstraint *shelfHeightConstraint;
@property (nonatomic, strong) TemporaryApp *focusedApp;
@property (nonatomic, strong) NSCache<NSString *, NSImage *> *steamGridCoverCache;
/// Covers shown before the artwork changed, kept on screen until their replacement is loaded.
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSImage *> *staleCovers;
/// Incremented when the artwork changes, so cover loads started before are ignored.
@property (nonatomic) NSUInteger coverGeneration;

// Loading the host's games: shown in place of the launcher while there are none to show.
@property (nonatomic) BOOL loadingApps;
@property (nonatomic) BOOL loadFailed;
@property (nonatomic) BOOL loadedApps;
@property (nonatomic) State lastHostState;

@end

const CGFloat scaleBase = 1.125;

@implementation AppsViewController

#pragma mark - Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
    
    self.collectionView.dataSource = self;
    self.collectionView.delegate = self;
    [self.collectionView registerNib:[[NSNib alloc] initWithNibNamed:@"AppCell" bundle:nil] forItemWithIdentifier:@"AppCell"];

    self.apps = @[];
    self.cmsIdToId = [NSMutableDictionary dictionary];
    self.boxArtCache = [[NSCache alloc] init];
    self.steamGridCoverCache = [[NSCache alloc] init];
    self.staleCovers = [NSMutableDictionary dictionary];

    [self setUpLauncher];

    self.itemScale = [[NSUserDefaults standardUserDefaults] floatForKey:@"itemScale"];
    if (self.itemScale == 0) {
        self.itemScale = pow(scaleBase, 2);
    }
    [self updateCollectionViewItemSize];

    [self loadApps];
    
    self.runningApp = [self findRunningApp:self.host];
}

- (void)setUpLauncher {
    // Game launchers are dark, and the details are drawn in white over the artwork.
    self.view.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];

    NSScrollView *shelf = self.collectionView.enclosingScrollView;
    shelf.drawsBackground = NO;
    shelf.contentView.drawsBackground = NO;
    self.collectionView.backgroundColors = @[NSColor.clearColor];

    // The shelf keeps its bottom, leading and trailing constraints; its top is replaced by a height.
    for (NSLayoutConstraint *constraint in [self.view.constraints copy]) {
        if ((constraint.firstItem == shelf && constraint.firstAttribute == NSLayoutAttributeTop) ||
            (constraint.secondItem == shelf && constraint.secondAttribute == NSLayoutAttributeTop)) {
            constraint.active = NO;
        }
    }
    self.shelfHeightConstraint = [shelf.heightAnchor constraintEqualToConstant:220];
    self.shelfHeightConstraint.active = YES;

    NSCollectionViewFlowLayout *flowLayout = (NSCollectionViewFlowLayout *)self.collectionView.collectionViewLayout;
    flowLayout.scrollDirection = NSCollectionViewScrollDirectionHorizontal;
    flowLayout.minimumLineSpacing = 20;
    flowLayout.sectionInset = NSEdgeInsetsMake(26, 40, 30, 40);
    self.collectionView.autoresizingMask = NSViewHeightSizable;

    self.launcherPanel = [[GameLauncherPanel alloc] init];
    NSView *panelView = self.launcherPanel.view;
    [self.view addSubview:panelView positioned:NSWindowBelow relativeTo:shelf];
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
    self.launcherPanel.onQuit = ^(TemporaryApp *app) {
        [weakSelf quitApp:app completion:nil];
    };
    self.launcherPanel.onTogglePin = ^(TemporaryApp *app) {
        [weakSelf togglePinForApp:app];
    };
    self.launcherPanel.onArtworkChanged = ^{
        [weakSelf reloadCovers];
    };
    self.launcherPanel.hostMenuProvider = ^NSMenu *{
        return [weakSelf.hostsVC hostMenu];
    };
    self.launcherPanel.onSettings = ^{
        [NSApp sendAction:NSSelectorFromString(@"showPreferences:") to:nil from:weakSelf];
    };
    self.launcherPanel.onSearch = ^(NSString *text) {
        [weakSelf searchWithText:text];
    };
    self.launcherPanel.onEndSearch = ^{
        [weakSelf.view.window makeFirstResponder:weakSelf.collectionView];
    };
}

- (void)viewWillAppear {
    [super viewWillAppear];
    
    self.parentViewController.title = self.host.name ?: @"Moonlight";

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
        
        [SettingsClass loadMoonlightSettingsFor:weakSelf.host.uuid];
    }];

    dispatch_async(dispatch_get_main_queue(), ^{
        [self selectFocusedAppIfNeeded];
        if (self.view.window.firstResponder == self.view.window) {
            [self.view.window makeFirstResponder:self.collectionView];
        }
    });
}

- (void)viewDidDisappear {
    [super viewDidDisappear];

    [[NSNotificationCenter defaultCenter] removeObserver:self.windowDidBecomeKeyObserver];
    self.windowDidBecomeKeyObserver = nil;
}

- (BOOL)becomeFirstResponder {
    [self.view.window makeFirstResponder:self.collectionView];
    return [super becomeFirstResponder];
}

- (void)tearDown {
    [[NSNotificationCenter defaultCenter] removeObserver:self.windowDidBecomeKeyObserver];
    self.windowDidBecomeKeyObserver = nil;
    [self.appManager stopRetrieving];
}

- (BOOL)isStreaming {
    return self.streamWindowController != nil;
}

- (void)showStreamWindow {
    StreamViewController *streamVC = [self.storyboard instantiateControllerWithIdentifier:@"streamVC"];
    streamVC.app = self.runningApp;

    TemporaryApp *streamedApp = self.runningApp;
    [GameLauncherPanel streamDidStartFor:streamedApp];
    [self.hostsVC streamDidStart];
    streamVC.delegate = self;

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
        [GameLauncherPanel streamDidEndFor:streamedApp];
        [weakSelf.hostsVC streamDidEnd];
        [weakSelf updateLauncherFocus];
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
        return YES;
    }

    // Forward validate to collectionView, because for some reason it doesn't get called
    // automatically by the system when expected (even though it's firstResponder).
    return [self.collectionView validateMenuItem:menuItem];
}


#pragma mark - Actions

- (IBAction)pinAppMenuItemClicked:(NSMenuItem *)item {
    AppCellView *appCellView = (AppCellView *)(item.menu.delegate);
    AppCell *appCell = (AppCell *)(appCellView.delegate);

    [self togglePinForApp:appCell.app];
}

- (void)togglePinForApp:(TemporaryApp *)app {
    NSInteger previousIndex = [self indexPathForApp:app].item;
    
    app.pinned = !app.pinned;
    [self updateCollectionViewWithNewPinnedChangedApp:app newPinnedState:app.pinned previousIndex:previousIndex];
    
    [[[DataManager alloc] init] updateAppsForExistingHost:self.host];
    [self updateLauncherFocus];
}

- (void)customizeAppMenuItemClicked:(NSMenuItem *)item {
    TemporaryApp *app = item.representedObject;
    if (app != nil) {
        [self.launcherPanel customize:app];
    }
}

- (IBAction)hideAppMenuItemClicked:(NSMenuItem *)item {
    AppCellView *appCellView = (AppCellView *)(item.menu.delegate);
    AppCell *appCell = (AppCell *)(appCellView.delegate);
    
    appCell.app.hidden = !appCell.app.hidden;
    [appCell updateAlphaStateWithShouldAnimate:YES];
    
    [[[DataManager alloc] init] updateAppsForExistingHost:self.host];
}

- (IBAction)quitAppMenuItemClicked:(id)sender {
    [self quitApp:self.runningApp completion:nil];
}

- (IBAction)open:(id)sender {
    if (self.collectionView.selectionIndexPaths.count != 0) {
        NSIndexPath *selectedIndex = self.collectionView.selectionIndexPaths.anyObject;
        TemporaryApp *app = [self itemsForSection:selectedIndex.section][selectedIndex.item];
        [self openApp:app];
    }
}

- (void)updateCollectionViewItemSize {
    NSCollectionViewFlowLayout *flowLayout = (NSCollectionViewFlowLayout *)self.collectionView.collectionViewLayout;

    flowLayout.minimumInteritemSpacing = 0;
    flowLayout.itemSize = NSMakeSize((int)(90 * self.itemScale + 6 + 2), (int)(128 * self.itemScale + 6 + 2));
    
    CGSize appArtworkDimensions = [SettingsClass appArtworkDimensionsFor:self.host.uuid];
    CGFloat artworkAspectRatio = appArtworkDimensions.width / appArtworkDimensions.height;

    CGFloat baseHeight = 128.0 * self.itemScale + 6 + 2;
    CGFloat baseWidth = baseHeight * artworkAspectRatio;

    NSSize itemSize = NSMakeSize((int)baseWidth, (int)baseHeight);
    flowLayout.itemSize = itemSize;

    // One row of covers: the shelf is as tall as an item and its insets.
    CGFloat shelfHeight = itemSize.height + flowLayout.sectionInset.top + flowLayout.sectionInset.bottom + 1;
    self.shelfHeightConstraint.constant = shelfHeight;
    self.launcherPanel.shelfHeight = shelfHeight;
    
    [flowLayout invalidateLayout];
    
    [[NSUserDefaults standardUserDefaults] setFloat:self.itemScale forKey:@"itemScale"];
    
    for (AppCell *item in self.collectionView.visibleItems) {
        [item updateShadowPath];
    }
}

- (IBAction)increaseItemSize:(id)sender {
    if (self.itemScale > pow(scaleBase, 7)) {
        return;
    }
    self.itemScale *= scaleBase;
    [self updateCollectionViewItemSize];
}

- (IBAction)decreaseItemSize:(id)sender {
    if (self.itemScale < pow(scaleBase, 0)) {
        return;
    }
    self.itemScale /= scaleBase;
    [self updateCollectionViewItemSize];
}


#pragma mark - NSCollectionViewDataSource

- (void)configureItem:(AppCell *)item atIndexPath:(NSIndexPath * _Nonnull)indexPath {
    TemporaryApp *app = [self itemsForSection:indexPath.section][indexPath.item];
    item.appName.stringValue = [GameLauncherPanel displayNameFor:app];
    item.app = app;
    
    item.runningIconContainer.alphaValue = app != self.runningApp ? 0.0 : 1.0;
    item.runningIconContainer.hidden = app != self.runningApp;
    
    CGSize appArtworkDimensions = [SettingsClass appArtworkDimensionsFor:app.host.uuid];
    CGFloat aspectRatio = appArtworkDimensions.width / appArtworkDimensions.height;
    item.appCoverArt.superview.translatesAutoresizingMaskIntoConstraints = NO;
    [item.appCoverArt.superview.widthAnchor constraintEqualToAnchor:item.appCoverArt.superview.heightAnchor multiplier:aspectRatio].active = YES;

    [item updateSelectedState:NO];
    
    NSImage *steamGridCover = [self.steamGridCoverCache objectForKey:app.id];
    if (steamGridCover == nil) {
        [self loadSteamGridCoverForApp:app];
    }

    NSImage *fastCacheImage = steamGridCover ?: self.staleCovers[app.id] ?: [self.boxArtCache objectForKey:app.id];
    [self showCover:fastCacheImage onItem:item animated:NO];
    if (fastCacheImage == nil) {
        
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0), ^{
            NSImage* cacheImage = [AppsViewController loadBoxArtForCaching:app];
            if (cacheImage != nil) {
                
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self.boxArtCache setObject:cacheImage forKey:app.id];
                    // The cell may show another app by now, and a SteamGridDB cover that arrived first wins.
                    if (item.app == app && [self.steamGridCoverCache objectForKey:app.id] == nil && self.staleCovers[app.id] == nil) {
                        [self showCover:cacheImage onItem:item animated:YES];
                    }
                    if (app == self.focusedApp) {
                        [self updateLauncherFocus];
                    }
                });
            }
        });
    }
}

- (nonnull NSCollectionViewItem *)collectionView:(nonnull NSCollectionView *)collectionView itemForRepresentedObjectAtIndexPath:(nonnull NSIndexPath *)indexPath {
    AppCell *item = [collectionView makeItemWithIdentifier:@"AppCell" forIndexPath:indexPath];
    item.delegate = self;

    [self configureItem:item atIndexPath:indexPath];

    return item;
}

- (NSInteger)collectionView:(nonnull NSCollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return [self itemsForSection:section].count;
}

- (NSInteger)numberOfSectionsInCollectionView:(NSCollectionView *)collectionView {
    return 2;
}

- (NSArray<TemporaryApp *> *)itemsForSection:(NSInteger)section {
    return [[self filteredItems:self.apps forSection:section] sortedArrayUsingSelector:@selector(compareName:)];
}

- (NSArray<TemporaryApp *> *)filteredItems:(NSArray<TemporaryApp *> *)rawItems forSection:(NSInteger)section {
    if (section == 0) {
        return [F filterArray:rawItems withBlock:^BOOL(TemporaryApp *obj) {
            return obj.pinned;
        }];
    } else {
        return [F filterArray:rawItems withBlock:^BOOL(TemporaryApp *obj) {
            return !obj.pinned;
        }];
    }
}


#pragma mark - AppsViewControllerDelegate

- (void)openApp:(TemporaryApp *)app {
    if (self.runningApp != nil && app != self.runningApp) {
        if ([self askWhetherToStopRunningApp:self.runningApp andStartNewApp:app]) {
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
        if (quitResponse.statusCode == 200) {
            ServerInfoResponse *serverInfoResp = [[ServerInfoResponse alloc] init];
            [hMan executeRequestSynchronously:[HttpRequest requestForResponse:serverInfoResp withUrlRequest:[hMan newServerInfoRequest:NO] fallbackError:401 fallbackRequest:[hMan newHttpServerInfoRequest]]];
            if (![serverInfoResp isStatusOk] || [[serverInfoResp getStringTag:@"state"] hasSuffix:@"_SERVER_BUSY"]) {
                // On newer GFE versions, the quit request succeeds even though the app doesn't
                // really quit if another client tries to kill your app. We'll patch the response
                // to look like the old error in that case, so the UI behaves.
                quitResponse.statusCode = 599;
            }
        }
        
        dispatch_async(dispatch_get_main_queue(), ^{
            // If it fails, display an error and stop the current operation
            if (quitResponse.statusCode != 200) {
                [AlertPresenter displayAlert:NSAlertStyleWarning title:@"Failed to quit app" message:@"If this app was started by another device, you'll need to quit from that device." window:self.view.window completionHandler:nil];
                if (completion != nil) {
                    completion(NO);
                }
            } else {
                self.runningApp = nil;
                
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

- (void)didOpenContextMenu:(NSMenu *)menu forApp:(TemporaryApp *)app {
    NSMenuItem *quitAppMenuItem = [HostsViewController getMenuItemForIdentifier:@"quitAppMenuItem" inMenu:menu];
    NSMenuItem *hideAppMenuItem = [HostsViewController getMenuItemForIdentifier:@"hideAppMenuItem" inMenu:menu];
    NSMenuItem *pinAppMenuItem = [HostsViewController getMenuItemForIdentifier:@"pinAppMenuItem" inMenu:menu];
    if (app.pinned) {
        pinAppMenuItem.title = NSLocalizedString(@"Unpin Game", @"Game context menu");
        pinAppMenuItem.image = [NSImage imageWithSystemSymbolName:@"pin.slash" accessibilityDescription:nil];
    } else {
        pinAppMenuItem.title = NSLocalizedString(@"Pin Game", @"Game context menu");
        pinAppMenuItem.image = [NSImage imageWithSystemSymbolName:@"pin" accessibilityDescription:nil];
    }
    if (app.hidden) {
        hideAppMenuItem.title = NSLocalizedString(@"Show Game", @"Game context menu");
        hideAppMenuItem.image = [NSImage imageWithSystemSymbolName:@"eye" accessibilityDescription:nil];
    } else {
        hideAppMenuItem.title = NSLocalizedString(@"Hide Game", @"Game context menu");
        hideAppMenuItem.image = [NSImage imageWithSystemSymbolName:@"eye.slash" accessibilityDescription:nil];
    }

    NSMenuItem *customizeMenuItem = [HostsViewController getMenuItemForIdentifier:@"customizeAppMenuItem" inMenu:menu];
    if (customizeMenuItem == nil) {
        customizeMenuItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Customize…", @"Game context menu") action:@selector(customizeAppMenuItemClicked:) keyEquivalent:@""];
        customizeMenuItem.identifier = @"customizeAppMenuItem";
        customizeMenuItem.image = [NSImage imageWithSystemSymbolName:@"slider.horizontal.3" accessibilityDescription:nil];
        [menu insertItem:customizeMenuItem atIndex:0];
        [menu insertItem:[NSMenuItem separatorItem] atIndex:1];
    }
    customizeMenuItem.target = self;
    customizeMenuItem.representedObject = app;

    quitAppMenuItem.title = NSLocalizedString(@"Quit Game", @"Game context menu");
    quitAppMenuItem.image = [NSImage imageWithSystemSymbolName:@"xmark.circle" accessibilityDescription:nil];
    if (self.runningApp == nil || app != self.runningApp) {
        quitAppMenuItem.hidden = YES;
    }
}

- (void)didHover:(BOOL)hovered forApp:(TemporaryApp *)app {
    AppCell *currentCell = [self cellForApp:self.currentlyHoveredApp];
    AppCell *cell = [self cellForApp:app];
    if (hovered) {
        if (self.currentlyHoveredApp == app) {
            return;
        }

        [currentCell exitHoveredState];
        [cell enterHoveredState];
        
        self.currentlyHoveredApp = app;
    } else {
        [cell exitHoveredState];
        self.currentlyHoveredApp = nil;
    }
}


#pragma mark - Launcher

- (TemporaryApp *)selectedApp {
    NSIndexPath *selectedIndex = self.collectionView.selectionIndexPaths.anyObject;
    if (selectedIndex == nil) {
        return nil;
    }
    NSArray<TemporaryApp *> *items = [self itemsForSection:selectedIndex.section];
    return selectedIndex.item < (NSInteger)items.count ? items[selectedIndex.item] : nil;
}

/// Shows the selected game in the launcher. Without a selection, keeps the last focused game while it's listed.
- (void)updateLauncherFocus {
    TemporaryApp *app = [self selectedApp];
    if (app == nil && [self indexPathForApp:self.focusedApp] != nil) {
        app = self.focusedApp;
    }
    self.focusedApp = app;
    NSImage *hostCover = app != nil ? [self.boxArtCache objectForKey:app.id] : nil;
    [self.launcherPanel show:app running:(app != nil && app == self.runningApp) hostCover:hostCover];
}

/// Selects a game when none is, so the launcher always shows one: the last focused game, the running one, or the first.
- (void)selectFocusedAppIfNeeded {
    if (self.collectionView.selectionIndexPaths.count == 0) {
        NSIndexPath *path = [self indexPathForApp:self.focusedApp] ?: [self indexPathForApp:self.runningApp];
        if (path == nil) {
            for (NSInteger section = 0; section < 2 && path == nil; section++) {
                if ([self itemsForSection:section].count > 0) {
                    path = [NSIndexPath indexPathForItem:0 inSection:section];
                }
            }
        }
        if (path != nil && path.item < [self.collectionView numberOfItemsInSection:path.section]) {
            [self.collectionView selectItemsAtIndexPaths:[NSSet setWithObject:path] scrollPosition:NSCollectionViewScrollPositionCenteredHorizontally];
        }
    }
    [self updateLauncherFocus];
}

#pragma mark - Header

- (TemporaryApp *)desktopApp {
    return [GameLauncherPanel desktopAppIn:self.host.appList.allObjects];
}

- (TemporaryApp *)bigPictureApp {
    return [GameLauncherPanel bigPictureAppIn:self.host.appList.allObjects];
}

/// The header buttons for the desktop and Steam Big Picture, which aren't on the shelf.
- (void)updateSystemApps {
    [self.launcherPanel setSystemAppsWithDesktop:[self desktopApp] bigPicture:[self bigPictureApp] running:self.runningApp];
}

/// Edit > Find focuses the launcher's search field.
- (IBAction)filterList:(id)sender {
    [self.launcherPanel focusSearch];
}

- (void)searchWithText:(NSString *)text {
    self.filterText = text;
    [self reloadAppList];
}

#pragma mark - NSCollectionViewDelegate

- (void)collectionView:(NSCollectionView *)collectionView didSelectItemsAtIndexPaths:(NSSet<NSIndexPath *> *)indexPaths {
    [self updateLauncherFocus];
}

- (void)collectionView:(NSCollectionView *)collectionView didDeselectItemsAtIndexPaths:(NSSet<NSIndexPath *> *)indexPaths {
    [self updateLauncherFocus];
}

- (NSEdgeInsets)collectionView:(NSCollectionView *)collectionView layout:(NSCollectionViewLayout *)collectionViewLayout insetForSectionAtIndex:(NSInteger)section {
    // An empty section (no pinned apps) takes no room on the shelf.
    if ([self itemsForSection:section].count == 0) {
        return NSEdgeInsetsZero;
    }
    NSEdgeInsets insets = ((NSCollectionViewFlowLayout *)collectionViewLayout).sectionInset;
    // Pinned and other apps are separated by one gap, not two.
    if (section == 1 && [self itemsForSection:0].count > 0) {
        insets.left = 0;
    }
    return insets;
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
    TemporaryApp *oldApp = self.runningApp;
    _runningApp = runningApp;
    
    if (runningApp == nil) {
        self.host.currentGame = @"0";
    } else {
        self.host.currentGame = self.runningApp.id;
    }
    
    if (oldApp == runningApp) {
        return;
    }
    
    [self redrawCellAtOldPath:[self indexPathForApp:oldApp]];
    [self redrawCellAtNewPath:[self indexPathForApp:runningApp]];
    [self updateLauncherFocus];
    [self updateSystemApps];
}

static const CGFloat runningAnimationDuration = 1.0;

- (void)redrawCellAtOldPath:(NSIndexPath *)oldPath {
    if (oldPath == nil) {
        return;
    }
    
    AppCell *oldItem = (AppCell *)[self.collectionView itemAtIndexPath:oldPath];

    // Create an NSAnimationContext for smoother animations
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        // Set the duration of the animation
        context.duration = runningAnimationDuration;
        
        // Fade out the runningIconContainer
        oldItem.runningIconContainer.animator.alphaValue = 0.0;
    } completionHandler:^{
        // This block is called when the fade out animation completes
        
        // Update the UI or perform any other necessary tasks
        
        // Update the visibility status and alpha value for the runningIconContainer
        oldItem.runningIconContainer.hidden = YES;
    }];
}

- (void)redrawCellAtNewPath:(NSIndexPath *)newPath {
    if (newPath == nil) {
        return;
    }
        
    AppCell *newItem = (AppCell *)[self.collectionView itemAtIndexPath:newPath];

    // Now, if you want to fade in the runningIconContainer
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        // Set the duration of the animation
        context.duration = runningAnimationDuration;
        
        // Fade in the runningIconContainer
        newItem.runningIconContainer.hidden = NO;
        newItem.runningIconContainer.animator.alphaValue = 1.0;
    } completionHandler:nil];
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

- (NSIndexPath *)indexPathForApp:(TemporaryApp *)app {
    if (app != nil) {
        NSInteger section = app.pinned ? 0 : 1;
        NSUInteger appIndex = [[self itemsForSection:section] indexOfObject:app];
        if (appIndex != NSNotFound) {
            return [NSIndexPath indexPathForItem:appIndex inSection:section];
        }
    }
    
    return nil;
}

- (AppCell *)cellForApp:(TemporaryApp *)app {
    if (app == nil) {
        return nil;
    }
    
    NSIndexPath *indexPath = [self indexPathForApp:app];
    return (AppCell *)[self.collectionView itemAtIndexPath:indexPath];
}

- (BOOL)askWhetherToStopRunningApp:(TemporaryApp *)currentApp andStartNewApp:(TemporaryApp *)newApp {
    NSAlert *alert = [[NSAlert alloc] init];
    
    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = [NSString stringWithFormat:@"%@ is still running.\n\nDo you want to quit %@ and start %@?", currentApp.name, currentApp.name, newApp.name];
    
    [alert addButtonWithTitle:@"Yes"];
    [alert addButtonWithTitle:@"Cancel"];
    
    NSModalResponse response = [alert runModal];
    
    return response == NSAlertFirstButtonReturn;
}

- (NSDictionary *)calculateUpateIndexPathsFromOld:(NSArray<TemporaryApp *> *)old toNew:(NSArray<TemporaryApp *> *)new {
    NSMutableSet<NSIndexPath *> *deletions = [NSMutableSet set];
    NSMutableSet<NSIndexPath *> *insertions = [NSMutableSet set];
    NSMutableSet<NSString *> *alreadyAdded = [NSMutableSet setWithCapacity:new.count];
    
    NSUInteger oldIndex = 0;
    NSUInteger newIndex = 0;
    
    while (oldIndex < old.count || newIndex < new.count) {
        if (oldIndex >= old.count) {
            TemporaryApp *newItem = new[newIndex];
            [insertions addObject:[self indexPathForApp:newItem inApps:new atPos:newIndex]];
            [alreadyAdded addObject:newItem.id];
            newIndex++;
        } else if (newIndex >= new.count) {
            TemporaryApp *oldItem = old[oldIndex];
            [deletions addObject:[self indexPathForApp:oldItem inApps:old atPos:oldIndex]];
            oldIndex++;
        } else {
            TemporaryApp *oldItem = old[oldIndex];
            TemporaryApp *newItem = new[newIndex];
            if ([alreadyAdded containsObject:oldItem.id]) {
                [deletions addObject:[self indexPathForApp:oldItem inApps:old atPos:oldIndex]];
                oldIndex++;
            } else {
                NSComparisonResult comparison = [oldItem compare:newItem];
                if (comparison == NSOrderedSame) {
                    [alreadyAdded addObject:newItem.id];
                    oldIndex++;
                    newIndex++;
                } else if (comparison == NSOrderedAscending) {
                    [deletions addObject:[self indexPathForApp:oldItem inApps:old atPos:oldIndex]];
                    oldIndex++;
                } else if (comparison == NSOrderedDescending) {
                    [insertions addObject:[self indexPathForApp:newItem inApps:new atPos:newIndex]];
                    [alreadyAdded addObject:newItem.id];
                    newIndex++;
                }
            }
        }
    }
    
    return @{@"deletions": deletions, @"insertions": insertions};
}

- (NSIndexPath *)indexPathForApp:(TemporaryApp *)app inApps:(NSArray<TemporaryApp *> *)apps atPos:(NSInteger)pos {
    if (app.pinned) {
        return [NSIndexPath indexPathForItem:pos inSection:0];
    } else {
        NSInteger pinnedAppCount = [apps indexOfObjectPassingTest:^BOOL(TemporaryApp * _Nonnull app, NSUInteger idx, BOOL * _Nonnull stop) {
            if (!app.pinned) {
                *stop = YES;
                return YES;
            } else {
                return NO;
            }
        }];
        return [NSIndexPath indexPathForItem:pos - pinnedAppCount inSection:1];
    }
}

- (void)updateCollectionViewDataWithOld:(NSArray<TemporaryApp *> *)old new:(NSArray<TemporaryApp *> *)new {
    NSDictionary *updates = [self calculateUpateIndexPathsFromOld:old toNew:new];
    NSSet<NSIndexPath *> *deletions = updates[@"deletions"];
    NSSet<NSIndexPath *> *insertions = updates[@"insertions"];
    
    if (deletions.count != 0 || insertions.count != 0) {
        self.apps = [self fetchApps];
        
        [self.collectionView.animator performBatchUpdates:^{
            [self.collectionView deleteItemsAtIndexPaths:deletions];
            [self.collectionView insertItemsAtIndexPaths:insertions];
        } completionHandler:^(BOOL finished) {
            [self selectFocusedAppIfNeeded];
        }];
    }
}

- (void)updateCollectionViewWithNewPinnedChangedApp:(TemporaryApp *)app newPinnedState:(BOOL)newPinnedState previousIndex:(NSInteger)previousIndex {
    NSArray<TemporaryApp *> *apps = [self itemsForSection:newPinnedState == YES ? 0 : 1];
    NSArray<NSString *> *appNames = [F mapArray:apps withBlock:^id(TemporaryApp *obj) {
        return obj.name;
    }];
    NSInteger newIndex = [appNames indexOfObject:app.name inSortedRange:NSMakeRange(0, appNames.count) options:NSBinarySearchingInsertionIndex usingComparator:^NSComparisonResult(NSString * _Nonnull obj1, NSString * _Nonnull obj2) {
        return [obj1 caseInsensitiveCompare:obj2];
    }];

    NSIndexPath *previousIndexPath;
    NSIndexPath *newIndexPath;
    if (newPinnedState == YES) {
        newIndexPath = [NSIndexPath indexPathForItem:newIndex inSection:0];
        previousIndexPath = [NSIndexPath indexPathForItem:previousIndex inSection:1];
    } else {
        previousIndexPath = [NSIndexPath indexPathForItem:previousIndex inSection:0];
        newIndexPath = [NSIndexPath indexPathForItem:newIndex inSection:1];
    }
    
    [self.collectionView.animator performBatchUpdates:^{
        [self.collectionView moveItemAtIndexPath:previousIndexPath toIndexPath:newIndexPath];
    } completionHandler:^(BOOL finished) {
    }];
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
    [self.collectionView reloadData];
    [self selectFocusedAppIfNeeded];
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

/// The host button: the host's name and status.
- (void)updateHostHeader {
    if (self.host == nil) {
        [self.launcherPanel setHostWithName:nil status:@"" online:NO];
        return;
    }
    [self.launcherPanel setHostWithName:self.host.name status:[HostsViewController statusForHost:self.host] online:self.host.state == StateOnline];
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
                                             message:NSLocalizedString(@"Moonlight streams games from a PC running Sunshine or GeForce Experience on your network. If it isn't found automatically, add it by its IP address.", @"Launcher status")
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

    // Games on the shelf, or the desktop and Big Picture buttons, are enough.
    BOOL hasSystemApps = [self desktopApp] != nil || [self bigPictureApp] != nil;
    if (self.apps.count > 0 || (hasSystemApps && self.filterText.length == 0)) {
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
                                         message:self.filterText.length > 0 ? NSLocalizedString(@"No game matches your search.", @"Launcher status") : NSLocalizedString(@"Add games to the host's app list to see them here.", @"Launcher status")
                                    primaryTitle:nil
                                         primary:nil
                                  secondaryTitle:nil
                                       secondary:nil];
    } else {
        [self.launcherPanel clearStatus];
    }
}

- (NSArray<TemporaryApp *> *)fetchApps {
    NSPredicate *predicate;
    if (self.filterText.length != 0) {
        predicate = [NSPredicate predicateWithFormat:@"name CONTAINS[cd] %@", self.filterText];
    } else {
        predicate = [NSPredicate predicateWithValue:YES];
    }
    // The desktop and Steam Big Picture aren't games: they're toolbar buttons, not on the shelf.
    NSArray<TemporaryApp *> *allApps = self.host.appList.allObjects;
    TemporaryApp *desktopApp = [GameLauncherPanel desktopAppIn:allApps];
    TemporaryApp *bigPictureApp = [GameLauncherPanel bigPictureAppIn:allApps];
    NSArray<TemporaryApp *> *games = [F filterArray:allApps withBlock:^BOOL(TemporaryApp *obj) {
        return obj != desktopApp && obj != bigPictureApp;
    }];
    NSArray<TemporaryApp *> *filteredApps = [games filteredArrayUsingPredicate:predicate];
    
    NSArray<TemporaryApp *> *hiddenAwareApps = [F filterArray:filteredApps withBlock:^BOOL(TemporaryApp *obj) {
        if (self.host.showHiddenApps) {
            return YES;
        } else {
            return obj.hidden == NO;
        }
    }];
    
    return [hiddenAwareApps sortedArrayUsingSelector:@selector(compare:)];
}

- (void)displayApps {
    self.apps = [self fetchApps];
}

- (void)discoverAppsForHost:(TemporaryHost *)host {
    self.loadingApps = YES;
    [self updateStatus];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *uniqueId = [IdManager getUniqueId];
        
        AppListResponse* appListResp = [ConnectionHelper getAppListForHostWithHostIP:host.activeAddress serverCert:host.serverCert uniqueID:uniqueId];
        
        if (appListResp == nil || ![appListResp isStatusOk] || [appListResp getAppList] == nil) {
            Log(LOG_W, @"Failed to get applist: %@", appListResp.statusMessage);
            dispatch_async(dispatch_get_main_queue(), ^{
                // The launcher says the host is offline, and tries again when discovery finds it.
                self.loadingApps = NO;
                self.loadFailed = YES;
                host.state = StateOffline;
                self.lastHostState = StateOffline;
                [self hostsDidChange];
            });
        } else {
            NSArray<TemporaryApp *> *oldItems = [self fetchApps];

            [self updateApplist:[appListResp getAppList] forHost:host];
            
            [self.appManager stopRetrieving];
            [self.appManager retrieveAssetsFromHost:self.host];
            
            dispatch_async(dispatch_get_main_queue(), ^{
                NSArray<TemporaryApp *> *newItems = [self fetchApps];
                self.loadingApps = NO;
                self.loadFailed = NO;
                self.loadedApps = YES;
                [self updateCollectionViewDataWithOld:oldItems new:newItems];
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

- (void)updateCellWithImageForApp:(TemporaryApp *)app {
    dispatch_async(dispatch_get_main_queue(), ^{

        if (app == self.focusedApp) {
            [self updateLauncherFocus];
        }
        if ([self.steamGridCoverCache objectForKey:app.id] != nil || self.staleCovers[app.id] != nil) {
            return;
        }
        NSImage* fastCacheImage = [self.boxArtCache objectForKey:app.id];
        if (fastCacheImage != nil) {
            [self transitionCellForApp:app toImage:fastCacheImage];
        }
    });
}

- (void)transitionCellForApp:(TemporaryApp *)app toImage:(NSImage *)image {
    AppCell *item = [self cellForApp:app];
    if (item.app == app) {
        [self showCover:image onItem:item animated:YES];
    }
}

/// Sets a cell's cover in place, fading when animated. Using one image view means the last image set
/// always wins, even when a cell is reused for another app while a fade is running.
- (void)showCover:(NSImage *)image onItem:(AppCell *)item animated:(BOOL)animated {
    if (animated) {
        item.appCoverArt.wantsLayer = YES;
        CATransition *fade = [CATransition animation];
        fade.type = kCATransitionFade;
        fade.duration = 0.3;
        [item.appCoverArt.layer addAnimation:fade forKey:@"coverFade"];
    } else {
        [item.appCoverArt.layer removeAnimationForKey:@"coverFade"];
    }
    item.appCoverArt.image = image;
    item.placeholderView.hidden = image != nil;
}

- (void)loadSteamGridCoverForApp:(TemporaryApp *)app {
    if (!GameLauncherPanel.usesSteamGridDBCovers) {
        return;
    }
    CGSize size = [SettingsClass appArtworkDimensionsFor:app.host.uuid];
    NSUInteger generation = self.coverGeneration;
    [GameLauncherPanel loadCoverFor:app size:size completion:^(NSImage *image) {
        // A load started before the artwork changed would bring back the previous cover.
        if (generation != self.coverGeneration) {
            return;
        }
        if (image == nil) {
            // No SteamGridDB cover anymore: show the host's box art instead of the previous cover.
            if (self.staleCovers[app.id] != nil) {
                [self.staleCovers removeObjectForKey:app.id];
                [self transitionCellForApp:app toImage:[self.boxArtCache objectForKey:app.id]];
            }
            return;
        }
        if ([self.steamGridCoverCache objectForKey:app.id] != nil) {
            return;
        }
        [self.steamGridCoverCache setObject:image forKey:app.id];
        [self.staleCovers removeObjectForKey:app.id];
        [self transitionCellForApp:app toImage:image];
    }];
}

/// After the SteamGridDB key or a game's match changed.
- (void)reloadCovers {
    self.coverGeneration += 1;
    // Keep showing the current covers until the new ones are loaded, rather than flashing the host's box art.
    [self.staleCovers removeAllObjects];
    if (GameLauncherPanel.usesSteamGridDBCovers) {
        for (TemporaryApp *app in self.apps) {
            NSImage *cover = [self.steamGridCoverCache objectForKey:app.id];
            if (cover != nil) {
                self.staleCovers[app.id] = cover;
            }
        }
    }
    [self.steamGridCoverCache removeAllObjects];
    // The default artwork aspect ratio depends on whether covers come from SteamGridDB.
    [self updateCollectionViewItemSize];
    NSSet<NSIndexPath *> *selection = self.collectionView.selectionIndexPaths;
    [self.collectionView reloadData];
    self.collectionView.selectionIndexPaths = selection;
    [self updateLauncherFocus];
}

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
    if ([self.boxArtCache objectForKey:app] == nil) {
        OSImage *image = [AppsViewController loadBoxArtForCaching:app];
        if (image != nil) {
            // Add the image to our cache if it was present
            [self.boxArtCache setObject:image forKey:app.id];
            
            [self updateCellWithImageForApp:app];
        }
    }
}


#pragma mark - AppAssetCallback

- (void)receivedAssetForApp:(TemporaryApp *)app {
    // Update the box art cache now so we don't have to do it
    // on the main thread
    [self updateBoxArtCacheForApp:app];
}

@end
