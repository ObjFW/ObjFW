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

#import "OTTestSkippedException.h"

@implementation OTTestSkippedException
@synthesize message = _message;

+ (instancetype)exceptionWithMessage: (OFString *)message
{
    return objc_autoreleaseReturnValue([[self alloc] initWithMessage: message]);
}

+ (instancetype)exception
{
    OF_UNRECOGNIZED_SELECTOR
}

- (instancetype)initWithMessage: (OFString *)message
{
    self = [super init];

    @try {
        _message = [message copy];
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (instancetype)init
{
    OF_INVALID_INIT_METHOD
}

- (void)dealloc
{
    objc_release(_message);

    [super dealloc];
}

- (OFString *)description
{
    if (_message != nil)
        return [OFString stringWithFormat: @"Test skipped: %@", _message];
    else
        return @"Test skipped: OTSkip() called";
}
@end
