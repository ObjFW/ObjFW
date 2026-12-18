/*
 * Copyright (c) 2008-2026 Jonathan Schleifer <js@nil.im>
 *
 * All rights reserved.
 *
 * This program is free software: you can redistribute it and/or modify it
 * under the terms of the GNU Lesser General Public License version 3.0 only,
 * as published by the Free Software Foundation.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT
 * ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
 * FITNESS FOR A PARTICULAR PURPOSE. See the GNU Lesser General Public License
 * version 3.0 for more details.
 *
 * You should have received a copy of the GNU Lesser General Public License
 * version 3.0 along with this program. If not, see
 * <https://www.gnu.org/licenses/>.
 */

#include "config.h"

#import "OHSwitchProController.h"
#import "OHSwitchProController+Private.h"
#import "OFDictionary.h"
#ifdef OF_HAVE_GCF
# import "OFString+NSObject.h"
#endif
#import "OHGameControllerAxis.h"
#import "OHGameControllerButton.h"
#import "OHGameControllerDirectionalPad.h"
#import "OHGameControllerDirectionalPad+Private.h"
#import "OHGameControllerElement.h"
#import "OHGameControllerElement+Private.h"

#if defined(OF_LINUX) && defined(OF_HAVE_FILES)
# include <linux/input.h>
# import "evdev_compat.h"
#endif

static OFString *const buttonNames[] = {
    @"A", @"B", @"X", @"Y", @"L", @"R", @"ZL", @"ZR", @"Left Thumbstick",
    @"Right Thumbstick", @"+", @"-", @"Home", @"Capture"
};
static const size_t numButtons = sizeof(buttonNames) / sizeof(*buttonNames);

#ifdef OF_HAVE_GCF
static OFDictionary<OFString *, NSString *> *buttonsMap;
static OFDictionary<OFString *, NSString *> *directionalPadsMap;
#endif

@implementation OHSwitchProController
@synthesize buttons = _buttons, directionalPads = _directionalPads;

#ifdef OF_HAVE_GCF
+ (void)initialize
{
    if (self != [OHSwitchProController class])
        return;

    void *pool = objc_autoreleasePoolPush();

    buttonsMap = [[OFDictionary alloc] initWithKeysAndObjects:
      @"A", @"Button A".NSObject,
      @"B", @"Button B".NSObject,
      @"X", @"Button X".NSObject,
      @"Y", @"Button Y".NSObject,
      @"L", @"Left Shoulder".NSObject,
      @"R", @"Right Shoulder".NSObject,
      @"ZL", @"Left Trigger".NSObject,
      @"ZR", @"Right Trigger".NSObject,
      @"Left Thumbstick", @"Left Thumbstick".NSObject,
      @"Right Thumbstick", @"Right Thumbstick".NSObject,
      @"+", @"Button Menu".NSObject,
      @"-", @"Button Options".NSObject,
      @"Home", @"Button Home".NSObject,
      @"Capture", @"Button Share".NSObject,
      nil];
    directionalPadsMap = [[OFDictionary alloc] initWithKeysAndObjects:
      @"Left Thumbstick", @"Left Thumbstick".NSObject,
      @"Right Thumbstick", @"Right Thumbstick".NSObject,
      @"D-Pad", @"Direction Pad".NSObject,
      nil];

    objc_autoreleasePoolPop(pool);
}
#endif

- (instancetype)init
{
    OF_INVALID_INIT_METHOD
}

- (instancetype)oh_init
{
    self = [super init];

    @try {
        OHGameControllerButton *button;
        OHGameControllerAxis *xAxis, *yAxis;
        OHGameControllerDirectionalPad *directionalPad;

        void *pool = objc_autoreleasePoolPush();

        OFMutableDictionary *buttons =
          [OFMutableDictionary dictionaryWithCapacity: numButtons];

        for (size_t i = 0; i < numButtons; i++) {
            button = [OHGameControllerButton oh_elementWithName: buttonNames[i]
                                                         analog: false];
            [buttons setObject: button forKey: buttonNames[i]];
        }
        [buttons makeImmutable];
        _buttons = [buttons copy];

        OFMutableDictionary *directionalPads =
          [OFMutableDictionary dictionaryWithCapacity: 3];

        xAxis = [OHGameControllerAxis oh_elementWithName: @"Left Thumbstick X"
                                                  analog: true];
        yAxis = [OHGameControllerAxis oh_elementWithName: @"Left Thumbstick Y"
                                                  analog: true];
        directionalPad = [OHGameControllerDirectionalPad
          oh_padWithName: @"Left Thumbstick"
                   xAxis: xAxis
                   yAxis: yAxis
                  analog: true];
        [directionalPads setObject: directionalPad forKey: @"Left Thumbstick"];

        xAxis = [OHGameControllerAxis oh_elementWithName: @"Right Thumbstick X"
                                                  analog: true];
        yAxis = [OHGameControllerAxis oh_elementWithName: @"Right Thumbstick Y"
                                                  analog: true];
        directionalPad = [OHGameControllerDirectionalPad
          oh_padWithName: @"Right Thumbstick"
                   xAxis: xAxis
                   yAxis: yAxis
                  analog: true];
        [directionalPads setObject: directionalPad forKey: @"Right Thumbstick"];

        xAxis = [OHGameControllerAxis oh_elementWithName: @"D-Pad X"
                                                  analog: false];
        yAxis = [OHGameControllerAxis oh_elementWithName: @"D-Pad Y"
                                                  analog: false];
        directionalPad = [OHGameControllerDirectionalPad
          oh_padWithName: @"D-Pad"
                   xAxis: xAxis
                   yAxis: yAxis
                  analog: false];
        [directionalPads setObject: directionalPad forKey: @"D-Pad"];

        [directionalPads makeImmutable];
        _directionalPads = [directionalPads copy];

        objc_autoreleasePoolPop(pool);
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    objc_release(_buttons);
    objc_release(_directionalPads);

    [super dealloc];
}

- (OFDictionary OF_GENERIC(OFString *, OHGameControllerAxis *) *)axes
{
    return [OFDictionary dictionary];
}

- (OHGameControllerButton *)northButton
{
    return [_buttons objectForKey: @"X"];
}

- (OHGameControllerButton *)southButton
{
    return [_buttons objectForKey: @"B"];
}

- (OHGameControllerButton *)westButton
{
    return [_buttons objectForKey: @"Y"];
}

- (OHGameControllerButton *)eastButton
{
    return [_buttons objectForKey: @"A"];
}

- (OHGameControllerButton *)leftShoulderButton
{
    return [_buttons objectForKey: @"L"];
}

- (OHGameControllerButton *)rightShoulderButton
{
    return [_buttons objectForKey: @"R"];
}

- (OHGameControllerButton *)leftTriggerButton
{
    return [_buttons objectForKey: @"ZL"];
}

- (OHGameControllerButton *)rightTriggerButton
{
    return [_buttons objectForKey: @"ZR"];
}

- (OHGameControllerButton *)leftThumbstickButton
{
    return [_buttons objectForKey: @"Left Thumbstick"];
}

- (OHGameControllerButton *)rightThumbstickButton
{
    return [_buttons objectForKey: @"Right Thumbstick"];
}

- (OHGameControllerButton *)menuButton
{
    return [_buttons objectForKey: @"+"];
}

- (OHGameControllerButton *)optionsButton
{
    return [_buttons objectForKey: @"-"];
}

- (OHGameControllerButton *)homeButton
{
    return [_buttons objectForKey: @"Home"];
}

- (OHGameControllerDirectionalPad *)leftThumbstick
{
    return [_directionalPads objectForKey: @"Left Thumbstick"];
}

- (OHGameControllerDirectionalPad *)rightThumbstick
{
    return [_directionalPads objectForKey: @"Right Thumbstick"];
}

- (OHGameControllerDirectionalPad *)dPad
{
    return [_directionalPads objectForKey: @"D-Pad"];
}

#if defined(OF_LINUX) && defined(OF_HAVE_FILES)
- (OHGameControllerButton *)oh_buttonForEvdevButton: (uint16_t)button
{
    OFString *name;
    switch (button) {
    case BTN_NORTH:
        name = @"X";
        break;
    case BTN_SOUTH:
        name = @"B";
        break;
    case BTN_WEST:
        name = @"Y";
        break;
    case BTN_EAST:
        name = @"A";
        break;
    case BTN_TL2:
        name = @"ZL";
        break;
    case BTN_TR2:
        name = @"ZR";
        break;
    case BTN_TL:
        name = @"L";
        break;
    case BTN_TR:
        name = @"R";
        break;
    case BTN_THUMBL:
        name = @"Left Thumbstick";
        break;
    case BTN_THUMBR:
        name = @"Right Thumbstick";
        break;
    case BTN_START:
        name = @"+";
        break;
    case BTN_SELECT:
        name = @"-";
        break;
    case BTN_MODE:
        name = @"Home";
        break;
    case BTN_Z:
        name = @"Capture";
        break;
    default:
        return nil;
    }

    return [_buttons objectForKey: name];
}

- (OHGameControllerAxis *)oh_axisForEvdevAxis: (uint16_t)axis
{
    switch (axis) {
    case ABS_X:
        return [[_directionalPads objectForKey: @"Left Thumbstick"] xAxis];
    case ABS_Y:
        return [[_directionalPads objectForKey: @"Left Thumbstick"] yAxis];
    case ABS_RX:
        return [[_directionalPads objectForKey: @"Right Thumbstick"] xAxis];
    case ABS_RY:
        return [[_directionalPads objectForKey: @"Right Thumbstick"] yAxis];
    case ABS_HAT0X:
        return [[_directionalPads objectForKey: @"D-Pad"] xAxis];
    case ABS_HAT0Y:
        return [[_directionalPads objectForKey: @"D-Pad"] yAxis];
    default:
        return nil;
    }
}
#endif

#ifdef OF_HAVE_GCF
- (OFDictionary<OFString *, NSString *> *)oh_buttonsMap
{
    return buttonsMap;
}

- (OFDictionary<OFString *, NSString *> *)oh_axesMap
{
    return [OFDictionary dictionary];
}

- (OFDictionary<OFString *, NSString *> *)oh_directionalPadsMap
{
    return directionalPadsMap;
}
#endif
@end
