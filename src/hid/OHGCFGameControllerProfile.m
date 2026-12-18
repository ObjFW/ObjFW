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

#import "OHGCFGameControllerProfile.h"
#import "NSString+OFObject.h"
#import "OFDictionary.h"
#import "OFString+NSObject.h"
#import "OHGameControllerDirectionalPad+Private.h"
#import "OHGameControllerDirectionalPad.h"
#import "OHGameControllerElement+Private.h"
#import "OHGameControllerElement.h"

@implementation OHGCFGameControllerProfile
@synthesize buttons = _buttons, axes = _axes;
@synthesize directionalPads = _directionalPads, oh_buttonsMap = _buttonsMap;
@synthesize oh_axesMap = _axesMap, oh_directionalPadsMap = _directionalPadsMap;

- (instancetype)init
{
    OF_INVALID_INIT_METHOD
}

- (instancetype)oh_initWithLiveInput: (GCControllerLiveInput *)liveInput
{
    self = [super init];

    @try {
        void *pool = objc_autoreleasePoolPush();

        OFMutableDictionary *buttons = [OFMutableDictionary dictionary];
        OFMutableDictionary *axes = [OFMutableDictionary dictionary];
        OFMutableDictionary *directionalPads = [OFMutableDictionary dictionary];
        OFMutableDictionary *buttonsMap = [OFMutableDictionary dictionary];
        OFMutableDictionary *axesMap = [OFMutableDictionary dictionary];
        OFMutableDictionary *directionalPadsMap =
          [OFMutableDictionary dictionary];

        for (id <GCPhysicalInputElement> element in liveInput.elements) {
            NSArray<NSString *> *aliases = [element.aliases.allObjects
              sortedArrayUsingSelector: @selector(compare:)];

            NSString *nameGC = nil;
            if (aliases.count > 1) {
                /* Pick the first that doesn't end in "Button". */
                for (NSString *alias in aliases) {
                    if (![alias hasSuffix: @" Button".NSObject]) {
                        nameGC = alias;
                        break;
                    }
                }
            }

            /*
             * If we only have one or if all of them end in "Button", pick the
             * first.
             */
            if (nameGC == nil)
                nameGC = aliases[0];

            OFString *name = nameGC.OFObject;

            /*
             * GameController.framework likes to use "Button" as a prefix or
             * suffix, which we don't.
             */
            if ([name hasPrefix: @"Button "])
                name = [name substringFromIndex: 7];
            if ([name hasSuffix: @" Button"])
                name = [name substringToIndex: name.length - 7];

            if ([element conformsToProtocol: @protocol(GCButtonElement)]) {
                bool analog =
                  ((id <GCButtonElement>)element).pressedInput.analog;
                OHGameControllerButton *button =
                  [OHGameControllerButton oh_elementWithName: name
                                                      analog: analog];

                buttons[name] = button;
                buttonsMap[name] = nameGC;
            }

            if ([element conformsToProtocol: @protocol(GCAxisElement)]) {
                bool analog =
                  ((id <GCAxisElement>)element).absoluteInput.analog;
                OHGameControllerAxis *axis =
                  [OHGameControllerAxis oh_elementWithName: name
                                                    analog: analog];

                axes[name] = axis;
                axesMap[name] = nameGC;
            }

            if ([element conformsToProtocol:
              @protocol(GCDirectionPadElement)]) {
                id <GCDirectionPadElement> padGC =
                  (id <GCDirectionPadElement>)element;
                OFString *xAxisName = [name stringByAppendingString: @" X"];
                OFString *yAxisName = [name stringByAppendingString: @" Y"];
                OHGameControllerAxis *xAxis =
                  [OHGameControllerAxis oh_elementWithName: xAxisName
                                                    analog: padGC.xAxis.analog];
                OHGameControllerAxis *yAxis =
                  [OHGameControllerAxis oh_elementWithName: yAxisName
                                                    analog: padGC.yAxis.analog];
                OHGameControllerDirectionalPad *pad =
                  [OHGameControllerDirectionalPad
                  oh_padWithName: name
                           xAxis: xAxis
                           yAxis: yAxis
                          analog: padGC.xAxis.analog || padGC.yAxis.analog];

                directionalPads[name] = pad;
                directionalPadsMap[name] = nameGC;
            }
        }

        [buttonsMap makeImmutable];
        [axesMap makeImmutable];
        [directionalPadsMap makeImmutable];
        [buttons makeImmutable];
        [axes makeImmutable];
        [directionalPads makeImmutable];

        _buttons = [buttons copy];
        _axes = [axes copy];
        _directionalPads = [directionalPads copy];
        _buttonsMap = [buttonsMap copy];
        _axesMap = [axesMap copy];
        _directionalPadsMap = [directionalPadsMap copy];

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
    objc_release(_axes);
    objc_release(_directionalPads);
    objc_release(_buttonsMap);
    objc_release(_axesMap);
    objc_release(_directionalPadsMap);

    [super dealloc];
}
@end
