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

#import "OFSystemInfo.h"
#import "OFSystemInfo+NetworkInterfaces.h"
#import "OFData.h"
#import "OFDictionary.h"
#import "OFLocale.h"
#import "OFNumber.h"
#import "OFSocket.h"
#import "OFSocket+Private.h"
#import "OFString.h"

@implementation OFSystemInfo (NetworkInterfaces)
+ (OFDictionary OF_GENERIC(OFString *, OFNetworkInterface) *)networkInterfaces
{
    if (!_OFSocketInit())
        return nil;

    long hasInterfaceAPI = 0;
    struct TagItem SBTags[] = {
        {
            SBTM_GETREF(SBTC_HAVE_INTERFACE_API),
            (unsigned long)&hasInterfaceAPI
        },
        { TAG_END, 0 }
    };
    if (SocketBaseTagList(SBTags) != 0 || !hasInterfaceAPI)
        return nil;

    struct List *list = ObtainInterfaceList();
    if (list == NULL)
        return nil;

    void *pool = objc_autoreleasePoolPush();

    OFMutableDictionary *ret;
    @try {
        ret = [OFMutableDictionary dictionary];
        OFStringEncoding encoding = [OFLocale encoding];

        for (struct Node *node = list->lh_Head; node->ln_Succ != NULL;
          node = node->ln_Succ) {
            long unit;
            unsigned char HWAddr[16];
            unsigned long HWAddrSize;
            OFSocketAddress address;
            struct TagItem QITags[] = {
                { IFQ_DeviceUnit, (unsigned long)&unit },
                { IFQ_HardwareAddress, (unsigned long)&HWAddr },
                { IFQ_HardwareAddressSize, (unsigned long)&HWAddrSize },
                { IFQ_Address, (unsigned long)&address.sockaddr.in },
                { TAG_END, 0 }
            };
            if (QueryInterfaceTagList(node->ln_Name, QITags) != 0) {
                objc_autoreleasePoolPop(pool);
                return nil;
            }

            OFString *name = [OFString stringWithCString: node->ln_Name
                                                encoding: encoding];
            OFMutableDictionary *interface = [OFMutableDictionary
              dictionaryWithObject: [OFNumber numberWithLong: unit]
                            forKey: OFNetworkInterfaceIndex];

            if (HWAddrSize == 48)
                [interface setObject: [OFData dataWithItems: HWAddr count: 6]
                              forKey: OFNetworkInterfaceHardwareAddress];

            if (address.sockaddr.in.sin_family == AF_INET) {
                address.family = OFSocketAddressFamilyIPv4;
                address.length = sizeof(struct sockaddr_in);
                OFData *data = [OFData dataWithItems: &address
                                               count: 1
                                            itemSize: sizeof(address)];
                [interface setObject: data
                              forKey: OFNetworkInterfaceIPv4Addresses];
            }

            [interface makeImmutable];

            [ret setObject: interface forKey: name];
        }
    } @finally {
        ReleaseInterfaceList(list);
    }

    [ret makeImmutable];
    objc_retain(ret);

    objc_autoreleasePoolPop(pool);

    return objc_autoreleaseReturnValue(ret);
}
@end
