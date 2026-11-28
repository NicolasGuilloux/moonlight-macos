//
//  ContainerViewController.m
//  Moonlight for macOS
//
//  Created by Michael Kenny on 23/12/17.
//  Copyright © 2017 Moonlight Stream. All rights reserved.
//

#import "ContainerViewController.h"
#import "NSWindow+Moonlight.h"
#import "Helpers.h"
#import "HostsViewController.h"

@interface ContainerViewController ()
@property (nonatomic, strong) HostsViewController *hostsVC;
@end

@implementation ContainerViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    
    self.view.wantsLayer = YES;
    
    // The hosts controller has no screen: it shows the launcher for the right host as a child of this controller.
    self.hostsVC = [self.storyboard instantiateControllerWithIdentifier:@"hostsVC"];
    [self addChildViewController:self.hostsVC];
    (void)self.hostsVC.view;
    [self.hostsVC start];
}

- (void)viewWillAppear {
    [super viewWillAppear];

    // The launcher draws its own header over the artwork. An empty toolbar keeps the window buttons
    // where they are with a toolbar, and the transparent title bar shows the artwork under them.
    NSWindow *window = self.view.window;
    NSToolbar *emptyToolbar = [[NSToolbar alloc] initWithIdentifier:@"LauncherToolbar"];
    emptyToolbar.allowsUserCustomization = NO;
    window.toolbar = emptyToolbar;
    window.titlebarAppearsTransparent = YES;
    window.titleVisibility = NSWindowTitleHidden;
    if (@available(macOS 11.0, *)) {
        window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    }
}

- (void)viewDidAppear {
    [super viewDidAppear];

    NSWindow *window = self.view.window;

    window.frameAutosaveName = @"Main Window";
    [window moonlight_centerWindowOnFirstRunWithSize:CGSizeMake(852, 566)];
}

- (void)setTitle:(NSString *)title {
    self.view.window.title = title;
}


@end
