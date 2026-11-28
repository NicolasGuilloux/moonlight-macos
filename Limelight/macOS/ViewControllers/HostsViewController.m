//
//  HostsViewController.m
//  Moonlight for macOS
//
//  Created by Michael Kenny on 22/12/17.
//  Copyright © 2017 Moonlight Stream. All rights reserved.
//

#import "HostsViewController.h"
#import "AppsViewController.h"
#import "AlertPresenter.h"
#import "Helpers.h"
#import "NavigatableAlertView.h"

#import "Moonlight-Swift.h"

#import "CryptoManager.h"
#import "IdManager.h"
#import "DiscoveryManager.h"
#import "TemporaryHost.h"
#import "DataManager.h"
#import "PairManager.h"
#import "WakeOnLanManager.h"

/// Host UUIDs, most recently shown first.
static NSString *const RecentHostsKey = @"recentHostUUIDs";

@interface HostsViewController () <NSControlTextEditingDelegate, DiscoveryCallback, PairCallback>
@property (nonatomic, strong, readwrite) NSArray<TemporaryHost *> *hosts;
@property (nonatomic, strong) TemporaryHost *selectedHost;
@property (nonatomic, strong) NSAlert *pairAlert;
@property (nonatomic, strong) NSAlert *addHostManuallyAlert;

@property (nonatomic, strong) NSOperationQueue *opQueue;
@property (nonatomic, strong) DiscoveryManager *discMan;

@property (nonatomic, strong) AppsViewController *appsVC;
/// Once the user picks a host, the launcher stays on it instead of switching to another available host.
@property (nonatomic) BOOL userChoseHost;
@property (nonatomic) BOOL streaming;
/// Discovery updates host states in place without telling anyone, so they're checked with a timer.
@property (nonatomic, strong) NSTimer *stateTimer;
@property (nonatomic, copy) NSString *stateSignature;

@end

@implementation HostsViewController

#pragma mark - Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];

    self.hosts = [NSArray array];

    [self prepareDiscovery];
}

- (void)start {
    if (self.appsVC != nil) {
        return;
    }
    [self showAppsForHost:[self preferredHostRequiringOnline:NO]];

    [self.discMan startDiscovery];

    __weak typeof(self) weakSelf = self;
    self.stateTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
        [weakSelf checkHostStates];
    }];
}

- (NSWindow *)window {
    return self.parentViewController.view.window;
}

- (void)showAppsForHost:(TemporaryHost *)host {
    NSViewController *container = self.parentViewController;
    AppsViewController *oldAppsVC = self.appsVC;
    if (oldAppsVC != nil && oldAppsVC.host == host) {
        [oldAppsVC retryLoadingApps];
        return;
    }

    if (host != nil) {
        [self rememberHost:host];
        [SettingsClass loadMoonlightSettingsFor:host.uuid];
    }

    AppsViewController *appsVC = [self.storyboard instantiateControllerWithIdentifier:@"appsVC"];
    appsVC.host = host;
    appsVC.hostsVC = self;
    self.appsVC = appsVC;

    [container addChildViewController:appsVC];
    appsVC.view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    appsVC.view.frame = container.view.bounds;

    if (oldAppsVC == nil) {
        [container.view addSubview:appsVC.view];
        [self.window makeFirstResponder:appsVC];
    } else {
        [oldAppsVC tearDown];
        [self.window makeFirstResponder:nil];
        [container transitionFromViewController:oldAppsVC toViewController:appsVC options:NSViewControllerTransitionCrossfade completionHandler:^{
            [oldAppsVC.view removeFromSuperview];
            [oldAppsVC removeFromParentViewController];
            [self.window makeFirstResponder:appsVC];
        }];
    }
}


#pragma mark - Choosing a Host

- (void)rememberHost:(TemporaryHost *)host {
    if (host.uuid.length == 0) {
        return;
    }
    NSMutableArray<NSString *> *uuids = [[[NSUserDefaults standardUserDefaults] stringArrayForKey:RecentHostsKey] mutableCopy] ?: [NSMutableArray array];
    [uuids removeObject:host.uuid];
    [uuids insertObject:host.uuid atIndex:0];
    if (uuids.count > 20) {
        [uuids removeObjectsInRange:NSMakeRange(20, uuids.count - 20)];
    }
    [[NSUserDefaults standardUserDefaults] setObject:uuids forKey:RecentHostsKey];
}

/// Hosts by name, for the menu.
- (NSArray<TemporaryHost *> *)sortedHosts {
    @synchronized (self.hosts) {
        return [self.hosts sortedArrayUsingSelector:@selector(compareName:)];
    }
}

/// The default host chosen in the launcher's settings, then the most recently shown paired host, online if required,
/// falling back to other paired hosts by name.
- (TemporaryHost *)preferredHostRequiringOnline:(BOOL)requireOnline {
    NSMutableArray<NSString *> *recent = [([[NSUserDefaults standardUserDefaults] stringArrayForKey:RecentHostsKey] ?: @[]) mutableCopy];
    NSString *defaultHost = [[NSUserDefaults standardUserDefaults] stringForKey:@"defaultHostUUID"];
    if (defaultHost.length > 0) {
        [recent removeObject:defaultHost];
        [recent insertObject:defaultHost atIndex:0];
    }
    NSArray<TemporaryHost *> *byRecency = [[self sortedHosts] sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(TemporaryHost *a, TemporaryHost *b) {
        NSUInteger indexA = a.uuid != nil ? [recent indexOfObject:a.uuid] : NSNotFound;
        NSUInteger indexB = b.uuid != nil ? [recent indexOfObject:b.uuid] : NSNotFound;
        if (indexA == indexB) {
            return NSOrderedSame;
        }
        return indexA < indexB ? NSOrderedAscending : NSOrderedDescending;
    }];
    for (TemporaryHost *host in byRecency) {
        if (host.pairState == PairStatePaired && (!requireOnline || host.state == StateOnline)) {
            return host;
        }
    }
    return nil;
}

/// Until the user picks a host, moves the launcher to an available host when the shown one is offline.
- (void)autoSelectHostIfNeeded {
    if (self.userChoseHost || self.streaming || self.appsVC.isStreaming) {
        return;
    }
    TemporaryHost *current = self.appsVC.host;
    if (current != nil && current.pairState == PairStatePaired && current.state != StateOffline) {
        return;
    }
    TemporaryHost *candidate = [self preferredHostRequiringOnline:YES];
    if (candidate == nil && current == nil) {
        candidate = [self preferredHostRequiringOnline:NO];
    }
    if (candidate != nil && candidate != current) {
        [self showAppsForHost:candidate];
    }
}

- (void)checkHostStates {
    NSMutableString *signature = [NSMutableString string];
    for (TemporaryHost *host in [self sortedHosts]) {
        [signature appendFormat:@"%@:%d:%d:%@|", host.uuid, host.state, host.pairState, host.activeAddress];
    }
    if ([signature isEqualToString:self.stateSignature ?: @""]) {
        return;
    }
    self.stateSignature = signature;
    [self hostsDidChange];
}

- (void)hostsDidChange {
    [self autoSelectHostIfNeeded];
    [self.appsVC hostsDidChange];
}

/// Opens a host the user picked: shows its games, pairs it, or offers to wake it.
- (void)openHost:(TemporaryHost *)host {
    self.userChoseHost = YES;
    self.selectedHost = host;

    if (host.pairState == PairStatePaired) {
        [self showAppsForHost:host];
    } else if (host.state == StateOnline) {
        [self setupPairing:host];
    } else {
        [self handleOfflineHost:host];
    }
}


#pragma mark - Host Menu

- (NSMenu *)hostMenu {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.autoenablesItems = NO;
    TemporaryHost *current = self.appsVC.host;
    BOOL canSwitch = !self.appsVC.isStreaming;

    NSArray<TemporaryHost *> *hosts = [self sortedHosts];
    if (hosts.count == 0) {
        NSMenuItem *none = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"No Hosts", @"Host menu, when no host was added") action:nil keyEquivalent:@""];
        none.enabled = NO;
        [menu addItem:none];
    }
    for (TemporaryHost *host in hosts) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:host.name action:@selector(hostMenuItemClicked:) keyEquivalent:@""];
        item.target = self;
        item.representedObject = host;
        item.state = host == current ? NSControlStateValueOn : NSControlStateValueOff;
        item.enabled = canSwitch || host == current;
        item.image = [NSImage imageWithSystemSymbolName:host.state == StateOnline ? @"desktopcomputer" : @"moon.zzz" accessibilityDescription:nil];
        NSString *status = [HostsViewController statusForHost:host];
        if (@available(macOS 14.0, *)) {
            item.subtitle = status;
        } else {
            item.title = [NSString stringWithFormat:@"%@ — %@", host.name, status];
        }
        [menu addItem:item];
    }

    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *addItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Add Host…", @"Host menu") action:@selector(addHostMenuItemClicked:) keyEquivalent:@""];
    addItem.target = self;
    addItem.image = [NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:nil];
    [menu addItem:addItem];

    if (current != nil) {
        [menu addItem:[NSMenuItem separatorItem]];

        NSMenuItem *header = [[NSMenuItem alloc] initWithTitle:current.name action:nil keyEquivalent:@""];
        header.enabled = NO;
        if (@available(macOS 14.0, *)) {
            header = [NSMenuItem sectionHeaderWithTitle:current.name];
        }
        [menu addItem:header];

        NSMenuItem *hiddenItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Show Hidden Games", @"Host menu") action:@selector(showHiddenAppsMenuItemClicked:) keyEquivalent:@""];
        hiddenItem.target = self;
        hiddenItem.representedObject = current;
        hiddenItem.state = current.showHiddenApps ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:hiddenItem];

        NSMenuItem *wakeItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Wake Host", @"Host menu") action:@selector(wakeMenuItemClicked:) keyEquivalent:@""];
        wakeItem.target = self;
        wakeItem.representedObject = current;
        wakeItem.enabled = current.state != StateOnline;
        wakeItem.image = [NSImage imageWithSystemSymbolName:@"power" accessibilityDescription:nil];
        [menu addItem:wakeItem];

        NSMenuItem *removeItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Remove Host…", @"Host menu") action:@selector(removeHostMenuItemClicked:) keyEquivalent:@""];
        removeItem.target = self;
        removeItem.representedObject = current;
        removeItem.enabled = canSwitch;
        removeItem.image = [NSImage imageWithSystemSymbolName:@"trash" accessibilityDescription:nil];
        [menu addItem:removeItem];
    }

    return menu;
}

+ (NSString *)statusForHost:(TemporaryHost *)host {
    if (host.state == StateOffline) {
        return NSLocalizedString(@"Offline", @"Host status");
    }
    if (host.state == StateUnknown) {
        return NSLocalizedString(@"Connecting…", @"Host status");
    }
    if (host.pairState != PairStatePaired) {
        return NSLocalizedString(@"Not Paired", @"Host status");
    }
    return host.activeAddress ?: NSLocalizedString(@"Online", @"Host status");
}


#pragma mark - Actions

- (void)hostMenuItemClicked:(NSMenuItem *)sender {
    TemporaryHost *host = sender.representedObject;
    if (host != nil) {
        [self openHost:host];
    }
}

- (void)addHostMenuItemClicked:(NSMenuItem *)sender {
    [self addHost];
}

- (void)wakeMenuItemClicked:(NSMenuItem *)sender {
    [self wakeHost:sender.representedObject];
}

- (void)wakeHost:(TemporaryHost *)host {
    if (host != nil) {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            [WakeOnLanManager wakeHost:host];
        });
    }
}

- (void)removeHostMenuItemClicked:(NSMenuItem *)sender {
    [self confirmRemoveHost:sender.representedObject];
}

- (void)confirmRemoveHost:(TemporaryHost *)host {
    if (host == nil) {
        return;
    }
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"Remove “%@”?", @"Remove host confirmation"), host.name];
    alert.informativeText = NSLocalizedString(@"You'll need to pair with it again to stream from it.", @"Remove host confirmation");
    [alert addButtonWithTitle:NSLocalizedString(@"Remove", @"Remove host confirmation button")];
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", nil)];
    alert.buttons.firstObject.hasDestructiveAction = YES;
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse returnCode) {
        if (returnCode == NSAlertFirstButtonReturn) {
            [self removeHost:host];
        }
    }];
}

- (void)removeHost:(TemporaryHost *)host {
    [self.discMan removeHostFromDiscovery:host];
    DataManager* dataMan = [[DataManager alloc] init];
    [dataMan removeHost:host];
    @synchronized (self.hosts) {
        self.hosts = [self.hosts filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id evaluatedObject, NSDictionary<NSString *,id> *bindings) {
            return evaluatedObject != host;
        }]];
    }
    if (self.appsVC.host == host) {
        // Show another host, as at launch.
        self.userChoseHost = NO;
        [self showAppsForHost:[self preferredHostRequiringOnline:YES] ?: [self preferredHostRequiringOnline:NO]];
    }
    [self hostsDidChange];
}

- (void)showHiddenAppsMenuItemClicked:(NSMenuItem *)sender {
    TemporaryHost *host = sender.representedObject;
    if (host != nil) {
        host.showHiddenApps = !host.showHiddenApps;
        [self.appsVC reloadAppList];
    }
}

- (void)addHost {
    NSAlert *alert = [[NSAlert alloc] init];

    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = NSLocalizedString(@"Add Host Manually", @"Add host alert");
    alert.informativeText = NSLocalizedString(@"If Moonlight doesn't find your gaming PC automatically, enter its IP address.", @"Add host alert");

    NSTextField *inputField = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 200, 24)];
    inputField.identifier = @"addHostField";
    inputField.placeholderString = NSLocalizedString(@"IP address", @"Add host alert");
    inputField.delegate = self;
    [alert setAccessoryView:inputField];

    [alert addButtonWithTitle:NSLocalizedString(@"Add", @"Add host alert button")];
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", nil)];

    alert.buttons.firstObject.enabled = NO;

    NSWindow *window = self.window;
    [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse returnCode) {
        if (returnCode == NSAlertFirstButtonReturn) {
            [self addHostManuallyHandlerWithInputValue:inputField.stringValue];
        }
        self.addHostManuallyAlert = nil;
        [window endSheet:alert.window];
    }];
    [alert.window makeFirstResponder:inputField];

    self.addHostManuallyAlert = alert;
}

- (void)addHostManuallyHandlerWithInputValue:(NSString *)inputValue {
    NSString* hostAddress = [inputValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        [self.discMan discoverHost:hostAddress withCallback:^(TemporaryHost* host, NSString* error){
            dispatch_async(dispatch_get_main_queue(), ^{
                if (host != nil) {
                    DataManager* dataMan = [[DataManager alloc] init];
                    [dataMan updateHost:host];
                    @synchronized (self.hosts) {
                        if (![self.hosts containsObject:host]) {
                            self.hosts = [self.hosts arrayByAddingObject:host];
                        }
                    }
                    [self hostsDidChange];
                    // A new host usually needs pairing.
                    [self openHost:host];
                } else {
                    [AlertPresenter displayAlert:NSAlertStyleWarning title:NSLocalizedString(@"Add Host Manually", @"Add host alert") message:error window:self.window completionHandler:nil];
                }
            });
        }];
    });
}


#pragma mark - NSControlTextEditingDelegate

- (void)controlTextDidChange:(NSNotification *)obj {
    NSControl *control = (NSControl *)(obj.object);
    if ([control.identifier isEqualToString:@"addHostField"]) {
        NSString *value = [control.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        self.addHostManuallyAlert.buttons.firstObject.enabled = value.length != 0;
    }
}


#pragma mark - Helpers

+ (NSMenuItem *)getMenuItemForIdentifier:(NSString *)id inMenu:(NSMenu *)menu {
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.identifier isEqualToString:id]) {
            return item;
        }
    }

    return nil;
}


#pragma mark - Host Discovery

- (void)prepareDiscovery {
    // Set up crypto
    [CryptoManager generateKeyPairUsingSSL];

    self.opQueue = [[NSOperationQueue alloc] init];

    [self retrieveSavedHosts];
    self.discMan = [[DiscoveryManager alloc] initWithHosts:self.hosts andCallback:self];
}

- (void)retrieveSavedHosts {
    DataManager* dataMan = [[DataManager alloc] init];
    NSArray* hosts = [dataMan getHosts];
    @synchronized(self.hosts) {
        self.hosts = [hosts sortedArrayUsingSelector:@selector(compareName:)];

        // Initialize the non-persistent host state
        for (TemporaryHost* host in self.hosts) {
            if (host.activeAddress == nil) {
                host.activeAddress = host.localAddress;
            }
            if (host.activeAddress == nil) {
                host.activeAddress = host.externalAddress;
            }
            if (host.activeAddress == nil) {
                host.activeAddress = host.address;
            }
        }
    }
}

- (void)streamDidStart {
    self.streaming = YES;
    [self.discMan stopDiscovery];
}

- (void)streamDidEnd {
    self.streaming = NO;
    [self.discMan startDiscovery];
}


#pragma mark - Host Operations

- (void)pairHost:(TemporaryHost *)host {
    if (host != nil) {
        self.selectedHost = host;
        [self setupPairing:host];
    }
}

- (void)setupPairing:(TemporaryHost *)host {
    // Polling the server while pairing causes the server to screw up
    [self.discMan stopDiscoveryBlocking];

    NSString *uniqueId = [IdManager getUniqueId];
    NSData *cert = [CryptoManager readCertFromFile];

    HttpManager* hMan = [[HttpManager alloc] initWithHost:host.activeAddress uniqueId:uniqueId serverCert:host.serverCert];
    PairManager* pMan = [[PairManager alloc] initWithManager:hMan clientCert:cert callback:self];
    [self.opQueue addOperation:pMan];
}

- (void)handleOfflineHost:(TemporaryHost *)host {
    NSAlert *alert = [[NSAlert alloc] init];

    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"%@ is offline. Do you want to try to wake it?", @"Offline host alert"), host.name];
    [alert addButtonWithTitle:NSLocalizedString(@"Wake", @"Offline host alert button")];
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", nil)];

    NSView *parentView = self.parentViewController.view;
    NavigatableAlertView *alertView = [[NavigatableAlertView alloc] init];
    alertView.responder = alert.window;
    [parentView addSubview:alertView];
    [self.window makeFirstResponder:alertView];

    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse returnCode) {
        if (returnCode == NSAlertFirstButtonReturn) {
            [self wakeHost:host];
        }
        [alertView removeFromSuperview];
        [self.window makeFirstResponder:self.appsVC];
    }];
}


#pragma mark - DiscoveryCallback

- (void)updateAllHosts:(NSArray<TemporaryHost *> *)hosts {
    dispatch_async(dispatch_get_main_queue(), ^{
        Log(LOG_D, @"New host list:");
        for (TemporaryHost* host in hosts) {
            Log(LOG_D, @"Host: \n{\n\t name:%@ \n\t address:%@ \n\t localAddress:%@ \n\t externalAddress:%@ \n\t uuid:%@ \n\t mac:%@ \n\t pairState:%d \n\t online:%d \n\t activeAddress:%@ \n}", host.name, host.address, host.localAddress, host.externalAddress, host.uuid, host.mac, host.pairState, host.state, host.activeAddress);
        }
        @synchronized(self.hosts) {
            self.hosts = [hosts copy];
        }
        [self hostsDidChange];
    });
}


#pragma mark - PairCallback

- (void)startPairing:(NSString *)PIN {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *title = [NSString stringWithFormat:NSLocalizedString(@"Enter the following PIN on %@: %@", @"Pairing alert"), self.selectedHost.name, PIN];
        self.pairAlert = [AlertPresenter displayAlert:NSAlertStyleInformational title:title message:nil window:self.window completionHandler:nil];
    });
}

- (void)pairSuccessful:(NSData *)serverCert {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.selectedHost.serverCert = serverCert;

        [self.window endSheet:self.pairAlert.window];
        self.pairAlert = nil;
        [self.discMan startDiscovery];
        [self alreadyPaired];
    });
}

- (void)pairFailed:(NSString*)message {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.pairAlert != nil) {
            [self.window endSheet:self.pairAlert.window];
            self.pairAlert = nil;
        }
        [AlertPresenter displayAlert:NSAlertStyleWarning title:NSLocalizedString(@"Pairing Failed", @"Pairing alert") message:message window:self.window completionHandler:nil];
        [self->_discMan startDiscovery];
    });
}

- (void)alreadyPaired {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.selectedHost.pairState = PairStatePaired;
        [self showAppsForHost:self.selectedHost];
        [self hostsDidChange];
    });
}

@end
