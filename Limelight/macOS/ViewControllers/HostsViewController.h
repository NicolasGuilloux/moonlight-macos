//
//  HostsViewController.h
//  Moonlight for macOS
//
//  Created by Michael Kenny on 22/12/17.
//  Copyright © 2017 Moonlight Stream. All rights reserved.
//

#import <Cocoa/Cocoa.h>
#import "CollectionView.h"
#import "TemporaryHost.h"

/// Manages the hosts: discovery, pairing, adding and removing them, and which host the launcher shows.
/// It has no screen of its own: the launcher shows the most recently used available host, and the
/// launcher's host menu (built by -hostMenu) switches hosts.
@interface HostsViewController : NSViewController
@property (weak) IBOutlet CollectionView *collectionView;
@property (nonatomic, readonly) NSArray<TemporaryHost *> *hosts;

/// Called by the container once this controller is its child: shows the launcher and starts looking for hosts.
- (void)start;

+ (NSMenuItem *)getMenuItemForIdentifier:(NSString *)id inMenu:(NSMenu *)menu;

/// The menu under the launcher's host button: the hosts, Add Host…, and actions for the current host.
- (NSMenu *)hostMenu;

/// The host's status for the host menu and button: its address when online, or why it isn't available.
+ (NSString *)statusForHost:(TemporaryHost *)host;

- (void)addHost;
/// Shows the host's games, pairs it, or offers to wake it, after the user picked it.
- (void)openHost:(TemporaryHost *)host;
/// Asks before removing the host.
- (void)confirmRemoveHost:(TemporaryHost *)host;
- (void)pairHost:(TemporaryHost *)host;
- (void)wakeHost:(TemporaryHost *)host;

/// Discovery polls every host; it stops while a stream runs.
- (void)streamDidStart;
- (void)streamDidEnd;
@end
