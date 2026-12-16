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

#include <string.h>

#import "OFBroadcastConditionFailedException.h"
#import "OFString.h"
#import "OFCondition.h"

@implementation OFBroadcastConditionFailedException
@synthesize condition = _condition, errNo = _errNo;

+ (instancetype)exceptionWithCondition: (OFCondition *)condition
                                 errNo: (int)errNo
{
    return objc_autoreleaseReturnValue(
      [[self alloc] initWithCondition: condition
                                errNo: errNo]);
}

+ (instancetype)exception
{
    OF_UNRECOGNIZED_SELECTOR
}

- (instancetype)initWithCondition: (OFCondition *)condition errNo: (int)errNo
{
    self = [super init];

    _condition = objc_retain(condition);
    _errNo = errNo;

    return self;
}

- (instancetype)init
{
    OF_INVALID_INIT_METHOD
}

- (void)dealloc
{
    objc_release(_condition);

    [super dealloc];
}

- (OFString *)description
{
    return [OFString stringWithFormat:
      @"Broadcasting a condition of type %@ failed: %@",
      _condition.class, OFStrError(_errNo)];
}
@end
