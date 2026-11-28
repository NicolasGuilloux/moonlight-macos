//
//  AppsViewControllerDelegate.h
//  Moonlight for macOS
//
//  Created by Michael Kenny on 24/12/17.
//  Copyright © 2017 Moonlight Stream. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "TemporaryApp.h"

@protocol AppsViewControllerDelegate <NSObject>

- (void)openApp:(TemporaryApp *)app;

- (void)quitApp:(TemporaryApp *)app completion:(void (^)(BOOL success))completion;

- (void)appDidQuit:(TemporaryApp *)app;

@optional

- (void)didOpenContextMenu:(NSMenu *)menu forApp:(TemporaryApp *)app;

- (void)didHover:(BOOL)hovered forApp:(TemporaryApp *)app;

/// A connection stage started, such as "RTSP handshake". Called on the main queue.
- (void)streamStageDidStart:(NSString *)stageName;

/// The stream's first frame is about to arrive. Called on the main queue.
- (void)streamDidConnect;

@end
