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
#import "OFOnce.h"
#import "OFSocket.h"
#import "OFString.h"

#include <windows.h>
#define interface struct
#include <iphlpapi.h>
#undef interface

static HMODULE iphlpapi;
static WINAPI ULONG (*GetAdaptersAddressesFuncPtr)(ULONG, ULONG, PVOID,
  PIP_ADAPTER_ADDRESSES, PULONG);
static WINAPI ULONG (*GetAdaptersInfoFuncPtr)(PIP_ADAPTER_INFO, PULONG);

OF_DESTRUCTOR()
{
    if (iphlpapi != NULL)
        FreeLibrary(iphlpapi);
}

static void
init(void)
{
    iphlpapi = LoadLibraryA("iphlpapi.dll");
    if (iphlpapi != NULL) {
        GetAdaptersAddressesFuncPtr =
          (WINAPI ULONG (*)(ULONG, ULONG, PVOID, PIP_ADAPTER_ADDRESSES, PULONG))
          GetProcAddress(iphlpapi, "GetAdaptersAddresses");
        GetAdaptersInfoFuncPtr = (WINAPI ULONG (*)(PIP_ADAPTER_INFO,
          PULONG))GetProcAddress(iphlpapi, "GetAdaptersInfo");
    }
}

static OFMutableDictionary OF_GENERIC(OFString *, OFNetworkInterface) *
networkInterfacesFromGetAdaptersAddresses(void)
{
    ULONG adapterAddressesSize = sizeof(IP_ADAPTER_ADDRESSES);
    PIP_ADAPTER_ADDRESSES adapterAddresses = malloc(adapterAddressesSize);
    if (adapterAddresses == NULL)
        return nil;

    OFMutableDictionary *ret = [OFMutableDictionary dictionary];

    @try {
        ULONG error = GetAdaptersAddressesFuncPtr(AF_UNSPEC, 0, NULL,
          adapterAddresses, &adapterAddressesSize);

        if (error == ERROR_BUFFER_OVERFLOW) {
            PIP_ADAPTER_ADDRESSES newAdapterAddresses =
              realloc(adapterAddresses, adapterAddressesSize);
            if (newAdapterAddresses == NULL)
                return nil;

            adapterAddresses = newAdapterAddresses;
            error = GetAdaptersAddressesFuncPtr(AF_UNSPEC, 0, NULL,
              adapterAddresses, &adapterAddressesSize);
        }

        if (error != ERROR_SUCCESS)
            return nil;

        OFStringEncoding encoding = [OFLocale encoding];
        for (PIP_ADAPTER_ADDRESSES iter = adapterAddresses; iter != NULL;
          iter = iter->Next) {
            OFString *name = [OFString stringWithCString: iter->AdapterName
                                                encoding: encoding];
            OFMutableDictionary *interface = [ret objectForKey: name];
            if (interface == nil) {
                interface = [OFMutableDictionary dictionary];
                [ret setObject: interface forKey: name];
            }

            OFNumber *index = [OFNumber numberWithUnsignedInt: iter->IfIndex];
            [interface setObject: index
                          forKey: OFNetworkInterfaceIndex];

            if (iter->PhysicalAddressLength > 0) {
                OFData *address =
                  [OFData dataWithItems: iter->PhysicalAddress
                                  count: iter->PhysicalAddressLength];
                [interface setObject: address
                              forKey: OFNetworkInterfaceHardwareAddress];
            }

            for (__typeof__(iter->FirstUnicastAddress) addrIter =
              iter->FirstUnicastAddress; addrIter != NULL;
              addrIter = addrIter->Next) {
                OFSocketAddress address = { 0 };
                int length = (int)sizeof(address.sockaddr);
                if (length > addrIter->Address.iSockaddrLength)
                    length = addrIter->Address.iSockaddrLength;

                OFCopyMemory(&address.sockaddr, addrIter->Address.lpSockaddr,
                  (size_t)length);

                OFNetworkInterfaceKey key;
                switch (address.sockaddr.in.sin_family) {
                case AF_INET:
                    address.family = OFSocketAddressFamilyIPv4;
                    key = OFNetworkInterfaceIPv4Addresses;
                    break;
                case AF_INET6:
                    address.family = OFSocketAddressFamilyIPv6;
                    key = OFNetworkInterfaceIPv6Addresses;
                    break;
                default:
                    continue;
                }

                OFMutableData *addresses = [interface objectForKey: key];
                if (addresses == nil) {
                    addresses =
                      [OFMutableData dataWithItemSize: sizeof(OFSocketAddress)];
                    [interface setObject: addresses forKey: key];
                }

                [addresses addItem: &address];
            }

            [[interface objectForKey: OFNetworkInterfaceIPv4Addresses]
              makeImmutable];
            [[interface objectForKey: OFNetworkInterfaceIPv6Addresses]
              makeImmutable];
        }
    } @finally {
        free(adapterAddresses);
    }

    return ret;
}

static OFMutableDictionary OF_GENERIC(OFString *, OFNetworkInterface) *
networkInterfacesFromGetAdaptersInfo(void)
{
    ULONG adapterInfoSize = sizeof(IP_ADAPTER_INFO);
    PIP_ADAPTER_INFO adapterInfo = malloc(adapterInfoSize);
    if (adapterInfo == NULL)
        return nil;

    OFMutableDictionary *ret = [OFMutableDictionary dictionary];

    @try {
        ULONG error = GetAdaptersInfoFuncPtr(adapterInfo, &adapterInfoSize);
        if (error == ERROR_BUFFER_OVERFLOW) {
            PIP_ADAPTER_INFO newAdapterInfo =
              realloc(adapterInfo, adapterInfoSize);
            if (newAdapterInfo == NULL)
                return nil;

            adapterInfo = newAdapterInfo;
            error = GetAdaptersInfoFuncPtr(adapterInfo, &adapterInfoSize);
        }

        if (error != ERROR_SUCCESS)
            return nil;

        OFStringEncoding encoding = [OFLocale encoding];
        for (PIP_ADAPTER_INFO iter = adapterInfo; iter != NULL;
          iter = iter->Next) {
            OFString *name = [OFString stringWithFormat: @"%u", iter->Index];
            OFMutableDictionary *interface = [ret objectForKey: name];
            if (interface == nil) {
                interface = [OFMutableDictionary dictionary];
                [ret setObject: interface forKey: name];
            }

            OFNumber *index = [OFNumber numberWithUnsignedInt: iter->Index];
            [interface setObject: index forKey: OFNetworkInterfaceIndex];

            if (iter->AddressLength > 0) {
                OFData *address = [OFData dataWithItems: iter->Address
                                                  count: iter->AddressLength];
                [interface setObject: address
                              forKey: OFNetworkInterfaceHardwareAddress];
            }

            OFString *IPString =
              [OFString stringWithCString: iter->IpAddressList.IpAddress.String
                                 encoding: encoding];
            if ([IPString isEqual: @"0.0.0.0"])
                continue;

            OFSocketAddress IPv4Address = OFSocketAddressParseIPv4(IPString, 0);
            OFData *addresses = [OFData dataWithItems: &IPv4Address
                                                count: 1
                                             itemSize: sizeof(IPv4Address)];
            [interface setObject: addresses
                          forKey: OFNetworkInterfaceIPv4Addresses];
        }
    } @finally {
        free(adapterInfo);
    }

    return ret;
}

@implementation OFSystemInfo (NetworkInterfaces)
+ (OFDictionary OF_GENERIC(OFString *, OFNetworkInterface) *)networkInterfaces
{
    static OFOnceControl onceControl = OFOnceControlInitValue;
    OFOnce(&onceControl, init);

    void *pool = objc_autoreleasePoolPush();

    OFMutableDictionary *ret;
    if (GetAdaptersAddressesFuncPtr != NULL)
        ret = networkInterfacesFromGetAdaptersAddresses();
    else if (GetAdaptersInfoFuncPtr != NULL)
        ret = networkInterfacesFromGetAdaptersInfo();
    else {
        objc_autoreleasePoolPop(pool);
        return [OFDictionary dictionary];
    }

    OFEnumerator *enumerator = [ret objectEnumerator];
    OFMutableDictionary *interface;
    while ((interface = [enumerator nextObject]) != nil)
        [interface makeImmutable];

    [ret makeImmutable];

    objc_retain(ret);

    objc_autoreleasePoolPop(pool);

    return objc_autoreleaseReturnValue(ret);
}
@end
