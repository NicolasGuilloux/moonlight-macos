//
//  StreamViewMac.m
//  Moonlight for macOS
//
//  Created by Michael Kenny on 27/12/17.
//  Copyright © 2017 Moonlight Stream. All rights reserved.
//

#import "StreamViewMac.h"

@interface StreamViewMac ()
@property (nonatomic, strong) NSProgressIndicator *spinner;

@end

@implementation StreamViewMac

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super initWithCoder:coder];
    if (self) {
        self.spinner = [[NSProgressIndicator alloc] init];
        self.spinner.style = NSProgressIndicatorStyleSpinning;
        [self.spinner startAnimation:self];
        [self addSubview:self.spinner];
        self.spinner.translatesAutoresizingMaskIntoConstraints = NO;
        [self.spinner.centerXAnchor constraintEqualToAnchor:self.centerXAnchor].active = YES;
        [self.spinner.centerYAnchor constraintEqualToAnchor:self.centerYAnchor].active = YES;
        [self.spinner.widthAnchor constraintEqualToConstant:32].active = YES;
        [self.spinner.heightAnchor constraintEqualToConstant:32].active = YES;
    }
    return self;
}

- (void)setStatusText:(NSString *)statusText {
    if (statusText == nil) {
        [self.spinner stopAnimation:self];
        self.spinner.hidden = YES;
        self.window.title = self.appName;
    } else {
        self.window.title = [[self.appName stringByAppendingString:@" - "] stringByAppendingString:statusText];
    }
}

/// Orders the topmost subview last, and keeps the others in their order.
static NSComparisonResult topmostLast(__kindof NSView *a, __kindof NSView *b, void *context) {
    NSArray<NSView *> *order = (__bridge NSArray<NSView *> *)context;
    NSView *topmost = order.lastObject;
    if (a == b) {
        return NSOrderedSame;
    }
    if (a == topmost) {
        return NSOrderedDescending;
    }
    if (b == topmost) {
        return NSOrderedAscending;
    }
    NSUInteger ia = [order indexOfObjectIdenticalTo:a], ib = [order indexOfObjectIdenticalTo:b];
    return ia < ib ? NSOrderedAscending : (ia > ib ? NSOrderedDescending : NSOrderedSame);
}

- (void)didAddSubview:(NSView *)subview {
    [super didAddSubview:subview];
    NSView *topmost = self.topmostSubview;
    if (topmost != nil && subview != topmost && topmost.superview == self && self.subviews.lastObject != topmost) {
        // Sorting reorders without removing the view, which keeps its constraints.
        NSMutableArray<NSView *> *order = [self.subviews mutableCopy];
        [order removeObjectIdenticalTo:topmost];
        [order addObject:topmost];
        [self sortSubviewsUsingFunction:topmostLast context:(__bridge void *)order];
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    
    [[NSColor blackColor] setFill];
    NSRectFill(dirtyRect);
}

- (void)setHidesCursor:(BOOL)hidesCursor {
    _hidesCursor = hidesCursor;
    [self.window invalidateCursorRectsForView:self];
}

- (void)resetCursorRects {
    [super resetCursorRects];
    if (self.hidesCursor) {
        static NSCursor *blankCursor;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
            blankCursor = [[NSCursor alloc] initWithImage:image hotSpot:NSZeroPoint];
        });
        [self addCursorRect:self.bounds cursor:blankCursor];
    }
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    return [self.keyboardNotifiable onKeyboardEquivalent:event];
}

@end
