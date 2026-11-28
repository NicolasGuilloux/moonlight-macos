//
//  HIDSupport.h
//  Moonlight for macOS
//
//  Created by Michael Kenny on 26/12/17.
//  Copyright © 2017 Moonlight Stream. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "TemporaryHost.h"

@interface HIDSupport : NSObject
@property (atomic) BOOL shouldSendInputEvents;
@property (atomic) TemporaryHost *host;
/// Remote desktop mouse mode: the pointer's position is sent instead of its movement.
@property (atomic) BOOL absoluteMouseMode;

- (instancetype)init:(TemporaryHost *)host;

- (void)flagsChanged:(NSEvent *)event;
- (void)keyDown:(NSEvent *)event;
- (void)keyUp:(NSEvent *)event;

- (void)releaseAllModifierKeys;

- (void)mouseDown:(NSEvent *)event withButton:(int)button;
- (void)mouseUp:(NSEvent *)event withButton:(int)button;
- (void)mouseMoved:(NSEvent *)event;
- (void)scrollWheel:(NSEvent *)event;
/// Sends the pointer's position in a reference area, in remote desktop mouse mode.
- (void)sendMousePositionX:(short)x y:(short)y width:(short)width height:(short)height;
/// Types text on the host, independently of its keyboard layout.
- (void)sendText:(NSString *)text;

/// The character the key types with this Mac's keyboard layout and no modifier, or 0.
+ (unichar)layoutCharacterForKeyCode:(unsigned short)keyCode;

- (void)rumbleLowFreqMotor:(unsigned short)lowFreqMotor highFreqMotor:(unsigned short)highFreqMotor;

- (void)tearDownHidManager;

@end
