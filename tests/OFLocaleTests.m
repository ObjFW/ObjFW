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

#import "ObjFW.h"
#import "ObjFWTest.h"

@interface OFLocaleTests: OTTestCase
@end

@implementation OFLocaleTests
+ (OFArray OF_GENERIC(OFPair OF_GENERIC(OFString *, id) *) *)summary
{
    OFMutableArray *summary = [OFMutableArray array];

#define ADD(name, value)                                      \
    [summary addObject: [OFPair pairWithFirstObject: name     \
                                       secondObject: value]];

    ADD(@"Language code", [OFLocale languageCode])
    ADD(@"Country code", [OFLocale countryCode])
    ADD(@"Encoding", OFStringEncodingName([OFLocale encoding]))
    ADD(@"Decimal separator", [OFLocale decimalSeparator])

#undef ADD

    return summary;
}
@end
