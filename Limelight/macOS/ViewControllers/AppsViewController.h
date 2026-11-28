//
//  AppsViewController.h
//  Moonlight for macOS
//
//  Created by Michael Kenny on 23/12/17.
//  Copyright © 2017 Moonlight Stream. All rights reserved.
//

#import <Cocoa/Cocoa.h>
#import "TemporaryApp.h"
#import "TemporaryHost.h"
#import "HostsViewController.h"
#import "CollectionView.h"

#define CUSTOM_PRIVATE_GFE_PORT (49999)

@interface AppsViewController : NSViewController
@property (nonatomic, strong) TemporaryHost *host;
@property (nonatomic, strong) HostsViewController *hostsVC;
@property (weak) IBOutlet CollectionView *collectionView;
/// While a stream window is open; the host can't change then.
@property (nonatomic, readonly) BOOL isStreaming;

/// After discovery changed a host's state, or the host list changed.
- (void)hostsDidChange;
/// After a setting that filters the games changed, such as showing hidden games.
- (void)reloadAppList;
/// Fetches the host's games again, after pairing or when the user asks.
- (void)retryLoadingApps;
/// Before the controller is replaced by one for another host.
- (void)tearDown;

@end

extern BOOL usesNewAppCoverArtAspectRatio(void);
