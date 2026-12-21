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
#include <string.h>

#include "unistd_wrapper.h"

#import "ObjFW.h"
#import "ObjFWTest.h"

@interface OFUNIXStreamSocketTests: OTTestCase
@end

@implementation OFUNIXStreamSocketTests
- (void)testUNIXStreamSocketWithPath: (OFString *)path
{
#ifdef OF_WINDOWS
    if ([OFSystemInfo wineVersion] != nil)
        OTSkip(@"UNIX stream sockets are broken on Wine");
#endif

    OFUNIXStreamSocket *client = [OFUNIXStreamSocket socket];
    OFUNIXStreamSocket *server = [OFUNIXStreamSocket socket];

    @try {
        [server bindToPath: path];
    } @catch (OFBindSocketFailedException *e) {
        switch (e.errNo) {
        case EAFNOSUPPORT:
        case EPERM:
            OTSkip(@"UNIX stream sockets unsupported");
        default:
            @throw e;
        }
    }

    @try {
        [server listen];

        [client connectToPath: path];

        OFUNIXStreamSocket *accepted = [server accept];
        [accepted writeBuffer: "Hello" length: 5];

        char buffer[5];
        OTAssertEqual([client readIntoBuffer: buffer length: 5], 5);
        OTAssertEqual(OFCompareMemory(buffer, "Hello", 5), OFOrderedSame);

        OTAssertEqual(OFSocketAddressUNIXPath(accepted.remoteAddress).length,
          0);

#ifndef OF_WINDOWS
        OFUNIXSocketCredentials peerCredentials = accepted.peerCredentials;

        OFNumber *number =
          [peerCredentials objectForKey: OFUNIXSocketCredentialsUserID];
        if (number != nil)
            OTAssertEqualObjects(number,
              [OFNumber numberWithUnsignedLong: getuid()]);

        number = [peerCredentials objectForKey: OFUNIXSocketCredentialsGroupID];
        if (number != nil)
            OTAssertEqualObjects(number,
              [OFNumber numberWithUnsignedLong: getgid()]);

        number =
          [peerCredentials objectForKey: OFUNIXSocketCredentialsProcessID];
        if (number != nil)
            OTAssertEqualObjects(number,
              [OFNumber numberWithUnsignedLong: getpid()]);
#endif
    } @finally {
#ifdef OF_HAVE_FILES
        if (![path hasPrefix: @"@"])
            [[OFFileManager defaultManager] removeItemAtPath: path];
#endif
    }
}

- (void)testUNIXStreamSocket
{
#if defined(OF_HAVE_FILES) && !defined(OF_IOS)
    OFString *path = [[OFSystemInfo temporaryDirectoryIRI]
      IRIByAppendingPathComponent: [[OFUUID UUID] UUIDString]]
      .fileSystemRepresentation;
#else
    /*
     * We can have sockets, including UNIX sockets, while file support is
     * disabled.
     *
     * We also use this code path for iOS, as the temporaryDirectoryIRI is too
     * long on the iOS simulator.
     */
    OFString *path = [OFString stringWithFormat: @"/tmp/%@",
                                                 [[OFUUID UUID] UUIDString]];
#endif

    OTAssertNotNil(path);

    [self testUNIXStreamSocketWithPath: path];
}

#ifdef OF_LINUX
- (void)testAbstractUNIXStreamSocket
{
    [self testUNIXStreamSocketWithPath:
      [OFString stringWithFormat: @"@/tmp/%@", [[OFUUID UUID] UUIDString]]];
}
#endif
@end
