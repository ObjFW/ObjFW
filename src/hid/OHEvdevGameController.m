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

#include <errno.h>
#include <fcntl.h>

#include "unistd_wrapper.h"

#import "OHEvdevGameController.h"

#import "OFArray.h"
#import "OFDictionary.h"
#import "OFFileManager.h"
#import "OFLocale.h"
#import "OFNumber.h"

#import "OH8BitDoPro2Gamepad.h"
#import "OH8BitDoPro2Gamepad+Private.h"
#import "OH8BitDoUltimate2CWirelessGamepad.h"
#import "OH8BitDoUltimate2CWirelessGamepad+Private.h"
#import "OHDualSenseGamepad.h"
#import "OHDualSenseGamepad+Private.h"
#import "OHDualShockGamepad.h"
#import "OHDualShockGamepad+Private.h"
#import "OHDualShock3Gamepad.h"
#import "OHDualShock3Gamepad+Private.h"
#import "OHDualShock4Gamepad.h"
#import "OHDualShock4Gamepad+Private.h"
#import "OHEvdevExtendedGamepad.h"
#import "OHExtendedN64Controller.h"
#import "OHExtendedSNESGamepad.h"
#import "OHGameController.h"
#import "OHGameController+Private.h"
#import "OHGameControllerAxis+Private.h"
#import "OHGameControllerAxis.h"
#import "OHGameControllerButton.h"
#import "OHGameControllerProfile.h"
#import "OHGameCubeController.h"
#import "OHGameCubeController+Private.h"
#import "OHLeftJoyCon.h"
#import "OHLeftJoyCon+Private.h"
#import "OHN64Controller.h"
#import "OHN64Controller+Private.h"
#import "OHNESGamepad.h"
#import "OHNESGamepad+Private.h"
#import "OHRightJoyCon.h"
#import "OHRightJoyCon+Private.h"
#import "OHSNESGamepad.h"
#import "OHSNESGamepad+Private.h"
#import "OHStadiaGamepad.h"
#import "OHStadiaGamepad+Private.h"
#import "OHSwitchProController.h"
#import "OHSwitchProController+Private.h"

#include <sys/ioctl.h>
#include <linux/input.h>

#import "OFInitializationFailedException.h"
#import "OFInvalidArgumentException.h"
#import "OFOpenItemFailedException.h"
#import "OFOutOfRangeException.h"
#import "OFReadFailedException.h"

#import "evdev_compat.h"

const uint16_t _OHEvdevButtonIDs[] = {
    BTN_TRIGGER, BTN_THUMB, BTN_THUMB2, BTN_TOP, BTN_TOP2, BTN_PINKIE,
    BTN_BASE, BTN_BASE2, BTN_BASE3, BTN_BASE4, BTN_BASE5, BTN_BASE6, BTN_A,
    BTN_B, BTN_C, BTN_X, BTN_Y, BTN_Z, BTN_TL, BTN_TR, BTN_TL2, BTN_TR2,
    BTN_SELECT, BTN_START, BTN_MODE, BTN_THUMBL, BTN_THUMBR, BTN_DPAD_UP,
    BTN_DPAD_DOWN, BTN_DPAD_LEFT, BTN_DPAD_RIGHT, BTN_TRIGGER_HAPPY1,
    BTN_TRIGGER_HAPPY2, BTN_TRIGGER_HAPPY3, BTN_TRIGGER_HAPPY4,
    BTN_TRIGGER_HAPPY5, BTN_TRIGGER_HAPPY6, BTN_TRIGGER_HAPPY7,
    BTN_TRIGGER_HAPPY8, BTN_TRIGGER_HAPPY9, BTN_TRIGGER_HAPPY10,
    BTN_TRIGGER_HAPPY11, BTN_TRIGGER_HAPPY12, BTN_TRIGGER_HAPPY13,
    BTN_TRIGGER_HAPPY14, BTN_TRIGGER_HAPPY15, BTN_TRIGGER_HAPPY16,
    BTN_TRIGGER_HAPPY17, BTN_TRIGGER_HAPPY18, BTN_TRIGGER_HAPPY19,
    BTN_TRIGGER_HAPPY20, BTN_TRIGGER_HAPPY21, BTN_TRIGGER_HAPPY22,
    BTN_TRIGGER_HAPPY23, BTN_TRIGGER_HAPPY24, BTN_TRIGGER_HAPPY25,
    BTN_TRIGGER_HAPPY26, BTN_TRIGGER_HAPPY27, BTN_TRIGGER_HAPPY28,
    BTN_TRIGGER_HAPPY29, BTN_TRIGGER_HAPPY30, BTN_TRIGGER_HAPPY31,
    BTN_TRIGGER_HAPPY32, BTN_TRIGGER_HAPPY33, BTN_TRIGGER_HAPPY34,
    BTN_TRIGGER_HAPPY35, BTN_TRIGGER_HAPPY36, BTN_TRIGGER_HAPPY37,
    BTN_TRIGGER_HAPPY38, BTN_TRIGGER_HAPPY39, BTN_TRIGGER_HAPPY40
};
const size_t _OHNumEvdevButtonIDs =
  sizeof(_OHEvdevButtonIDs) / sizeof(*_OHEvdevButtonIDs);
const uint16_t _OHEvdevAxisIDs[] = {
    ABS_X, ABS_Y, ABS_Z, ABS_RX, ABS_RY, ABS_RZ, ABS_THROTTLE, ABS_RUDDER,
    ABS_WHEEL, ABS_GAS, ABS_BRAKE, ABS_HAT0X, ABS_HAT0Y, ABS_HAT1X, ABS_HAT1Y,
    ABS_HAT2X, ABS_HAT2Y, ABS_HAT3X, ABS_HAT3Y
};
const size_t _OHNumEvdevAxisIDs =
  sizeof(_OHEvdevAxisIDs) / sizeof(*_OHEvdevAxisIDs);

static float
scale(float value, float min, float max, bool inverted)
{
    float invert = (inverted ? -1.0f : 1.0f);

    if (value < min)
        value = min;
    if (value > max)
        value = max;

    return (((value - min) / (max - min) * 2) - 1) * invert;
}

@implementation OHEvdevGameController
@synthesize VIDPID = _VIDPID, name = _name, profile = _profile;

+ (OFArray OF_GENERIC(OHGameController *) *)controllers
{
    OFMutableArray *controllers = [OFMutableArray array];

    void *pool = objc_autoreleasePoolPush();

    for (OFString *device in [[OFFileManager defaultManager]
      contentsOfDirectoryAtPath: @"/dev/input"]) {
        if (![device hasPrefix: @"event"])
            continue;

        OFString *path = [@"/dev/input" stringByAppendingPathComponent: device];

        OHGameController *controller;
        @try {
            controller = objc_autorelease(
              [[OHEvdevGameController alloc] oh_initWithPath: path]);
        } @catch (OFOpenItemFailedException *e) {
            if (e.errNo == EACCES)
                continue;

            @throw e;
        } @catch (OFInvalidArgumentException *e) {
            /* Not a game controller. */
            continue;
        }

        [controllers addObject: controller];
    }

    [controllers sort];
    [controllers makeImmutable];

    objc_autoreleasePoolPop(pool);

    return controllers;
}

- (instancetype)oh_init
{
    OF_INVALID_INIT_METHOD
}

- (instancetype)oh_initWithPath: (OFString *)path
{
    self = [super oh_init];

    @try {
        void *pool = objc_autoreleasePoolPush();
        OFStringEncoding encoding = [OFLocale encoding];

        _path = [path copy];

        _fd =
          open([_path cStringWithEncoding: encoding], O_RDONLY | O_NONBLOCK);
        if (_fd == -1)
            @throw [OFOpenItemFailedException exceptionWithPath: _path
                                                           mode: @"r"
                                                          errNo: errno];

        struct input_id inputID;
        if (ioctl(_fd, EVIOCGID, &inputID) == -1)
            @throw [OFInvalidArgumentException exception];

        _VIDPID = (OHVIDPID){ inputID.vendor, inputID.product };

        _evBits = OFAllocZeroedMemory(OFRoundUpToPowerOf2(OF_ULONG_BIT,
          EV_MAX) / OF_ULONG_BIT, sizeof(unsigned long));

        if (ioctl(_fd, EVIOCGBIT(0, OFRoundUpToPowerOf2(OF_ULONG_BIT, EV_MAX) /
          OF_ULONG_BIT * sizeof(unsigned long)), _evBits) == -1)
            @throw [OFInitializationFailedException exception];

        if (!OFBitSetIsSet(_evBits, EV_KEY))
            @throw [OFInvalidArgumentException exception];

        _keyBits = OFAllocZeroedMemory(OFRoundUpToPowerOf2(OF_ULONG_BIT,
          KEY_MAX) / OF_ULONG_BIT, sizeof(unsigned long));

        if (ioctl(_fd, EVIOCGBIT(EV_KEY, OFRoundUpToPowerOf2(OF_ULONG_BIT,
          KEY_MAX) / OF_ULONG_BIT * sizeof(unsigned long)), _keyBits) == -1)
            @throw [OFInitializationFailedException exception];

        if (!OFBitSetIsSet(_keyBits, BTN_GAMEPAD) &&
          !OFBitSetIsSet(_keyBits, BTN_DPAD_UP)) {
            /* These are not reported as gamepads, but are still supported. */
            if (OHEqualVIDPIDs(_VIDPID,
              OHVIDPIDDragonRiseGameCubeControllerAdapter))
                ;
            else if (OHEqualVIDPIDs(_VIDPID,
              OHVIDPIDWiseGroupPlayStationControllerAdapter))
                ;
            else
                @throw [OFInvalidArgumentException exception];
        }

        char name[128];
        if (ioctl(_fd, EVIOCGNAME(sizeof(name)), name) == -1)
            @throw [OFInitializationFailedException exception];

        _name = [[OFString alloc] initWithCString: name encoding: encoding];

        if (OFBitSetIsSet(_evBits, EV_ABS)) {
            _absBits = OFAllocZeroedMemory(OFRoundUpToPowerOf2(OF_ULONG_BIT,
              ABS_MAX) / OF_ULONG_BIT, sizeof(unsigned long));

            if (ioctl(_fd, EVIOCGBIT(EV_ABS, OFRoundUpToPowerOf2(OF_ULONG_BIT,
              ABS_MAX) / OF_ULONG_BIT * sizeof(unsigned long)), _absBits) == -1)
                @throw [OFInitializationFailedException exception];
        }

        if (OHEqualVIDPIDs(_VIDPID, OHVIDPIDSonyDualSense))
            _profile = [[OHDualSenseGamepad alloc] oh_init];
        else if (OHEqualVIDPIDs(_VIDPID, OHVIDPIDSonyDualShock4))
            _profile = [[OHDualShock4Gamepad alloc] oh_init];
        else if (OHEqualVIDPIDs(_VIDPID, OHVIDPIDSonyPlayStation3Controller))
            _profile = [[OHDualShock3Gamepad alloc] oh_init];
        else if (OHEqualVIDPIDs(_VIDPID, OHVIDPIDLeftNintendoJoyCon))
            _profile = [[OHLeftJoyCon alloc] oh_init];
        else if (OHEqualVIDPIDs(_VIDPID, OHVIDPIDRightNintendoJoyCon))
            _profile = [[OHRightJoyCon alloc] oh_init];
        else if (OHEqualVIDPIDs(_VIDPID, OHVIDPIDNintendoSwitchProController))
            _profile = [[OHSwitchProController alloc] oh_init];
        else if (OHEqualVIDPIDs(_VIDPID, OHVIDPIDNintendo64Controller))
            _profile = [[OHExtendedN64Controller alloc] oh_init];
        else if (OHEqualVIDPIDs(_VIDPID, OHVIDPIDSuperNintendoController))
            _profile = [[OHExtendedSNESGamepad alloc] oh_init];
        else if (OHEqualVIDPIDs(_VIDPID, OHVIDPIDStadiaController) ||
          OHEqualVIDPIDs(_VIDPID, OHVIDPIDMocute053X))
            _profile = [[OHStadiaGamepad alloc] oh_initWithVIDPID: _VIDPID];
        else if (OHEqualVIDPIDs(_VIDPID, OHVIDPID8BitDoNES30Gamepad))
            _profile = [[OHNESGamepad alloc] oh_init];
        else if (OHEqualVIDPIDs(_VIDPID, OHVIDPID8BitDoUltimate2CWirelessBT) ||
          OHEqualVIDPIDs(_VIDPID, OHVIDPID8BitDoUltimate2CWirelessUSB))
            _profile = [[OH8BitDoUltimate2CWirelessGamepad alloc]
              oh_initWithVIDPID: _VIDPID];
        else if (OHEqualVIDPIDs(_VIDPID, OHVIDPID8BitDoPro2) ||
          (OHEqualVIDPIDs(_VIDPID, OHVIDPIDXboxOneWirelessController) &&
          [_name isEqual: @"8BitDo Pro 2"]))
            _profile = [[OH8BitDoPro2Gamepad alloc] oh_initWithVIDPID: _VIDPID];
        else if (OHEqualVIDPIDs(_VIDPID,
          OHVIDPIDDragonRiseGameCubeControllerAdapter))
            _profile = [[OHGameCubeController alloc] oh_init];
        else if (OHEqualVIDPIDs(_VIDPID,
          OHVIDPIDWiseGroupPlayStationControllerAdapter))
            _profile = [[OHDualShockGamepad alloc] oh_init];
        else
            _profile = [[OHEvdevExtendedGamepad alloc]
              oh_initWithKeyBits: _keyBits
                          evBits: _evBits
                         absBits: _absBits
                          VIDPID: _VIDPID];

        [self oh_pollState];

        objc_autoreleasePoolPop(pool);
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    objc_release(_path);

    if (_fd != -1)
        close(_fd);

    OFFreeMemory(_evBits);
    OFFreeMemory(_keyBits);
    OFFreeMemory(_absBits);

    objc_release(_name);
    objc_release(_profile);

    [super dealloc];
}

- (void)oh_pollState
{
    unsigned long keyState[OFRoundUpToPowerOf2(OF_ULONG_BIT, KEY_MAX) /
      OF_ULONG_BIT] = { 0 };

    if (ioctl(_fd, EVIOCGKEY(sizeof(keyState)), &keyState) == -1)
        @throw [OFReadFailedException exceptionWithObject: self
                                          requestedLength: sizeof(keyState)
                                                    errNo: errno];

    for (size_t i = 0; i < _OHNumEvdevButtonIDs; i++) {
        if (!OFBitSetIsSet(_keyBits, _OHEvdevButtonIDs[i]))
            continue;

        OHGameControllerButton *button =
          [_profile oh_buttonForEvdevButton: _OHEvdevButtonIDs[i]];
        if (button == nil)
            continue;

        if (OFBitSetIsSet(keyState, _OHEvdevButtonIDs[i]))
            button.value = 1.0f;
        else
            button.value = 0.0f;
    }

    if (OFBitSetIsSet(_evBits, EV_ABS)) {
        for (size_t i = 0; i < _OHNumEvdevAxisIDs; i++) {
            if (!OFBitSetIsSet(_absBits, _OHEvdevAxisIDs[i]))
                continue;

            OHGameControllerAxis *axis =
              [_profile oh_axisForEvdevAxis: _OHEvdevAxisIDs[i]];
            if (axis == nil)
                continue;

            struct input_absinfo info;
            if (ioctl(_fd, EVIOCGABS(_OHEvdevAxisIDs[i]), &info) == -1)
                @throw [OFReadFailedException exceptionWithObject: self
                                                  requestedLength: sizeof(info)
                                                            errNo: errno];

            axis.oh_minRawValue = info.minimum;
            axis.oh_maxRawValue = info.maximum;
            axis.value =
              scale(info.value, info.minimum, info.maximum, axis.oh_inverted);
        }
    }
}

- (void)updateState
{
    void *pool = objc_autoreleasePoolPush();

    for (;;) {
        errno = 0;

        struct input_event event;
        if (read(_fd, &event, sizeof(event)) < (int)sizeof(event)) {
            if (errno == EWOULDBLOCK || errno == EINTR) {
                objc_autoreleasePoolPop(pool);
                return;
            }

            @throw [OFReadFailedException exceptionWithObject: self
                                              requestedLength: sizeof(event)
                                                        errNo: errno];
        }

        if (_discardUntilReport) {
            if (event.type == EV_SYN && event.code == SYN_REPORT) {
                _discardUntilReport = false;
                [self oh_pollState];
            }

            continue;
        }

        switch (event.type) {
        case EV_SYN:
#ifdef SYN_DROPPED
            if (event.code == SYN_DROPPED) {
                _discardUntilReport = true;
                continue;
            }
#endif
            break;
        case EV_KEY:;
            OHGameControllerButton *button =
              [_profile oh_buttonForEvdevButton: event.code];
            if (button == nil)
                continue;

            if (event.value)
                button.value = 1.0f;
            else
                button.value = 0.0f;

            break;
        case EV_ABS:;
            OHGameControllerAxis *axis =
              [_profile oh_axisForEvdevAxis: event.code];
            if (axis == nil)
                continue;

            axis.value = scale(event.value, axis.oh_minRawValue,
              axis.oh_maxRawValue, axis.oh_inverted);

            break;
        }
    }
}

- (OFObject <OHGamepad> *)gamepad
{
    if ([_profile conformsToProtocol: @protocol(OHGamepad)])
        return (OFObject <OHGamepad> *)_profile;

    return nil;
}

- (OFObject <OHExtendedGamepad> *)extendedGamepad
{
    if ([_profile conformsToProtocol: @protocol(OHExtendedGamepad)])
        return (OFObject <OHExtendedGamepad> *)_profile;

    return nil;
}

- (OFComparisonResult)compare: (OHEvdevGameController *)otherController
{
    if (![otherController isKindOfClass: [OHEvdevGameController class]])
        @throw [OFInvalidArgumentException exception];

    unsigned int selfIndex = [_path substringFromIndex: 16].unsignedIntValue;
    unsigned int otherIndex =
      [otherController->_path substringFromIndex: 16].unsignedIntValue;

    if (selfIndex > otherIndex)
        return OFOrderedDescending;
    if (selfIndex < otherIndex)
        return OFOrderedAscending;

    return OFOrderedSame;
}
@end
