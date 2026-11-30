//
//  StreamViewController.h
//  Moonlight for macOS
//
//  Created by Michael Kenny on 25/12/17.
//  Copyright © 2017 Moonlight Stream. All rights reserved.
//

#import <Cocoa/Cocoa.h>
#import "TemporaryApp.h"
#import "AppsViewControllerDelegate.h"

@protocol KeyboardNotifiableDelegate <NSObject>

- (BOOL)onKeyboardEquivalent:(NSEvent *)event;

@end

struct Resolution {
   int width;
   int height;
};

@class StreamLoadingScreen;

@interface StreamViewController : NSViewController
@property (nonatomic, strong) TemporaryApp *app;
/// Covers the stream until its game is on screen; the host gets no input meanwhile. Set before the view loads.
@property (nonatomic, strong) StreamLoadingScreen *loadingScreen;
@property (nonatomic, weak) id<AppsViewControllerDelegate> delegate;

+ (struct Resolution)getResolution;
@end
