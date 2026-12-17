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

#include "unistd_wrapper.h"

#import "OFDNSResolverSettings.h"
#import "OFArray.h"
#import "OFCharacterSet.h"
#import "OFDate.h"
#import "OFDictionary.h"
#ifdef OF_HAVE_FILES
# import "OFFile.h"
# import "OFFileManager.h"
#endif
#import "OFLocale.h"
#import "OFSocket+Private.h"
#import "OFString.h"
#ifdef OF_WINDOWS
# import "OFWindowsRegistryKey.h"
#endif

#import "OFInvalidFormatException.h"
#import "OFOpenItemFailedException.h"
#ifdef OF_WINDOWS
# import "OFOpenWindowsRegistryKeyFailedException.h"
#endif
#import "OFOutOfMemoryException.h"
#import "OFOutOfRangeException.h"
#import "OFUndefinedKeyException.h"

#ifdef OF_WINDOWS
# define interface struct
# include <iphlpapi.h>
# undef interface
#endif

#ifdef OF_NINTENDO_3DS
/* Newer versions of libctru started using id as a parameter name. */
# define id id_3ds
# include <3ds.h>
# undef id
#endif

#if defined(OF_AMIGAOS_M68K) || defined(OF_AMIGAOS4)
# define Class IntuitionClass
# include <proto/dos.h>
# undef Class
#endif
#ifdef OF_MORPHOS
# define __NOLIBBASE__
# include <proto/rexxsyslib.h>
# include <rexx/errors.h>
# include <rexx/storage.h>
# undef __NOLIBBASE__
#endif

#if defined(OF_HAIKU)
# define HOSTS_PATH @"/system/settings/network/hosts"
# define RESOLV_CONF_PATH @"/system/settings/network/resolv.conf"
#elif defined(OF_AMIGAOS4)
# define HOSTS_PATH @"DEVS:Internet/hosts"
# define RESOLV_CONF_PATH @"DEVS:Internet/name_resolution"
#else
# define HOSTS_PATH @"/etc/hosts"
# define RESOLV_CONF_PATH @"/etc/resolv.conf"
#endif

#ifndef HOST_NAME_MAX
# define HOST_NAME_MAX 255
#endif

#ifdef OF_WINDOWS
static HMODULE iphlpapi;
static WINAPI DWORD (*GetNetworkParamsFuncPtr)(PFIXED_INFO, PULONG);

OF_DESTRUCTOR()
{
    if (iphlpapi != NULL)
        FreeLibrary(iphlpapi);
}
#endif

#ifndef OF_WII
static OFString *
domainFromHostname(OFString *hostname)
{
    OFString *ret;

    if (hostname.length == 0)
        return @"";

    @try {
        OFSocketAddressParseIP(hostname, 0);

        /*
         * If we are still here, the host name is a valid IP address. We can't
         * use that as local domain.
         */
        ret = @"";
    } @catch (OFInvalidFormatException *e) {
        /* Not an IP address -> we can use it if it contains a dot. */
        OFRange range = [hostname rangeOfString: @"."];

        if (range.location != OFNotFound)
            ret = [hostname substringFromIndex: range.location + 1];
        else
            ret = @"";
    }

    return ret;
}
#endif

#if !defined(OF_WII) && !defined(OF_MORPHOS)
static OFString *
obtainHostname(void)
{
    char hostname[HOST_NAME_MAX + 1];

    if (gethostname(hostname, HOST_NAME_MAX + 1) != 0)
        return @"";

    return [OFString stringWithCString: hostname encoding: [OFLocale encoding]];
}
#endif

#ifdef OF_AMIGAOS_M68K
static bool
assignExists(const char *assign)
{
    struct DosList *list = LockDosList(LDF_ASSIGNS | LDF_READ);
    bool found = (FindDosEntry(list, assign, LDF_ASSIGNS) != NULL);
    UnLockDosList(LDF_ASSIGNS | LDF_READ);
    return found;
}
#endif

#ifdef OF_MORPHOS
static OFString *
arexxCommand(const char *port, const char *command)
{
    struct Library *RexxSysBase = OpenLibrary("rexxsyslib.library", 36);
    if (RexxSysBase == NULL)
        return @"";

    struct MsgPort *replyPort = NULL;
    struct RexxMsg *msg = NULL;
    @try {
        replyPort = CreateMsgPort();
        if (replyPort == NULL)
            return @"";

        msg = CreateRexxMsg(replyPort, NULL, port);
        if (msg == NULL)
            return @"";

        msg->rm_Action = RXCOMM | RXFF_RESULT;

        msg->rm_Args[0] = (char *)CreateArgstring(command, strlen(command));
        if (msg->rm_Args[0] == NULL)
            return @"";

        Forbid();

        struct MsgPort *rexxPort = FindPort(port);
        if (rexxPort == NULL) {
            Permit();
            return @"";
        }

        PutMsg(rexxPort, &msg->rm_Node);
        Permit();
        WaitPort(replyPort);
        GetMsg(replyPort);

        if (msg->rm_Result1 != RC_OK || msg->rm_Result2 == 0)
            return @"";

        return [OFString stringWithCString: (char *)msg->rm_Result2
                                  encoding: [OFLocale encoding]];
    } @finally {
        if (msg != NULL) {
            if (msg->rm_Args[0] != NULL)
                DeleteArgstring(msg->rm_Args[0]);
            if (msg->rm_Result2 != 0)
                DeleteArgstring((char *)msg->rm_Result2);

            DeleteRexxMsg(msg);
        }

        if (replyPort != NULL)
            DeleteMsgPort(replyPort);

        CloseLibrary(RexxSysBase);
    }
}

static OFArray OF_GENERIC(OFString *) *
parseNetStackArray(OFString *string)
{
    if (![string hasPrefix: @"["] || ![string hasSuffix: @"]"])
        return [OFArray array];

    string = [string substringWithRange: OFMakeRange(1, string.length - 2)];

    if (string.length == 0)
        return [OFArray array];

    return [string componentsSeparatedByString: @"|"];
}
#endif

@implementation OFDNSResolverSettings
#ifdef OF_WINDOWS
+ (void)initialize
{
    if (self != [OFDNSResolverSettings class])
        return;

    iphlpapi = LoadLibraryA("iphlpapi.dll");
    if (iphlpapi != NULL)
        GetNetworkParamsFuncPtr = (WINAPI DWORD (*)(PFIXED_INFO, PULONG))
          GetProcAddress(iphlpapi, "GetNetworkParams");
}
#endif

- (instancetype)init
{
    self = [super init];

    @try {
        _staticHosts = [[OFMutableDictionary alloc] init];
        _nameServers = [[OFMutableArray alloc] init];
        _localDomain = @"";
        _searchDomains = [[OFMutableArray alloc] init];
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    objc_release(_staticHosts);
    objc_release(_nameServers);
    objc_release(_localDomain);
    objc_release(_searchDomains);
    objc_release(_lastConfigReload);

    [super dealloc];
}

- (id)copy
{
    OFDNSResolverSettings *copy = [[OFDNSResolverSettings alloc] init];

    @try {
        void *pool = objc_autoreleasePoolPush();

        [copy->_staticHosts removeAllObjects];

        for (OFString *key in _staticHosts) {
            OFMutableArray *addresses = objc_autorelease(
              [[_staticHosts objectForKey: key] mutableCopy]);
            [copy->_staticHosts setObject: addresses forKey: key];
        }

        [copy->_nameServers removeAllObjects];
        [copy->_nameServers addObjectsFromArray: _nameServers];

        objc_release(copy->_localDomain);
        copy->_localDomain = @"";
        copy->_localDomain = [_localDomain copy];

        [copy->_searchDomains removeAllObjects];
        [copy->_searchDomains addObjectsFromArray: _searchDomains];

        copy->_timeout = _timeout;
        copy->_maxAttempts = _maxAttempts;
        copy->_minNumberOfDotsInAbsoluteName = _minNumberOfDotsInAbsoluteName;
        copy->_forcesTCP = _forcesTCP;
        copy->_configReloadInterval = _configReloadInterval;
        copy->_lastConfigReload = [_lastConfigReload copy];

        objc_autoreleasePoolPop(pool);
    } @catch (id e) {
        objc_release(copy);
        @throw e;
    }

    return copy;
}

- (void)setDefaults
{
    [_staticHosts removeAllObjects];
    [_nameServers removeAllObjects];

    objc_release(_localDomain);
    _localDomain = @"";

    [_searchDomains removeAllObjects];

    _timeout = 2;
    _maxAttempts = 3;
    _minNumberOfDotsInAbsoluteName = 1;
    _forcesTCP = false;
#ifndef OF_NINTENDO_3DS
    _configReloadInterval = 2;
#else
    _configReloadInterval = 0;
#endif
}

#if defined(OF_HAVE_FILES) && !defined(OF_MORPHOS) && !defined(OF_NINTENDO_3DS)
- (void)parseHosts: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();
    OFCharacterSet *whitespaceCharacterSet =
      [OFCharacterSet whitespaceCharacterSet];
    OFCharacterSet *commentCharacters =
      [OFCharacterSet characterSetWithCharactersInString: @"#;"];

    OFFile *file;
    @try {
        file = [OFFile fileWithPath: path mode: @"r"];
    } @catch (OFOpenItemFailedException *e) {
        objc_autoreleasePoolPop(pool);
        return;
    }
    file.encoding = [OFLocale encoding];

    OFString *line;
    while ((line = [file readLine]) != nil) {
        OFRange range = [line rangeOfCharacterFromSet: commentCharacters];
        if (range.location != OFNotFound)
            line = [line substringToIndex: range.location];

        OFArray *components = [line
          componentsSeparatedByCharactersInSet: whitespaceCharacterSet
                                       options: OFStringSkipEmptyComponents];

        if (components.count < 2)
            continue;

        OFString *address = components.firstObject;
        OFArray *hosts = [components objectsInRange:
          OFMakeRange(1, components.count - 1)];

        for (OFString *host in hosts) {
            host = host.lowercaseString;
            OFMutableArray *addresses = [_staticHosts objectForKey: host];

            if (addresses == nil) {
                addresses = [OFMutableArray array];
                [_staticHosts setObject: addresses forKey: host];
            }

            [addresses addObject: address];
        }
    }

    objc_autoreleasePoolPop(pool);
}

# ifndef OF_WINDOWS
- (void)parseResolvConfOption: (OFString *)option
{
    @try {
        if ([option hasPrefix: @"ndots:"]) {
            option = [option substringFromIndex: 6];
            _minNumberOfDotsInAbsoluteName = option.unsignedIntValue;
        } else if ([option hasPrefix: @"timeout:"]) {
            option = [option substringFromIndex: 8];
            _timeout = option.unsignedLongLongValue;
        } else if ([option hasPrefix: @"attempts:"]) {
            option = [option substringFromIndex: 9];
            _maxAttempts = option.unsignedIntValue;
        } else if ([option hasPrefix: @"reload-period:"]) {
            option = [option substringFromIndex: 14];
            _configReloadInterval = option.unsignedLongLongValue;
        } else if ([option isEqual: @"tcp"])
            _forcesTCP = true;
    } @catch (OFInvalidFormatException *e) {
    }
}

- (void)parseResolvConf: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();
    OFCharacterSet *whitespaceCharacterSet =
      [OFCharacterSet whitespaceCharacterSet];
    OFCharacterSet *commentCharacters =
      [OFCharacterSet characterSetWithCharactersInString: @"#;"];

    OFFile *file;
    @try {
        file = [OFFile fileWithPath: path mode: @"r"];
    } @catch (OFOpenItemFailedException *e) {
        objc_autoreleasePoolPop(pool);
        return;
    }
    file.encoding = [OFLocale encoding];

    OFString *line;
    while ((line = [file readLine]) != nil) {
        void *pool2 = objc_autoreleasePoolPush();

        OFRange range = [line rangeOfCharacterFromSet: commentCharacters];
        if (range.location != OFNotFound)
            line = [line substringToIndex: range.location];

        OFArray *components = [line
          componentsSeparatedByCharactersInSet: whitespaceCharacterSet
                                       options: OFStringSkipEmptyComponents];

        if (components.count < 2) {
            objc_autoreleasePoolPop(pool2);
            continue;
        }

        OFString *option = [components.firstObject lowercaseString];
        OFArray *arguments = [components objectsInRange:
          OFMakeRange(1, components.count - 1)];

        if ([option isEqual: @"nameserver"]) {
            if (arguments.count != 1) {
                objc_autoreleasePoolPop(pool2);
                continue;
            }

            [_nameServers addObject: arguments.firstObject];
        } else if ([option isEqual: @"domain"]) {
            if (arguments.count != 1) {
                objc_autoreleasePoolPop(pool2);
                continue;
            }

            objc_release(_localDomain);
            _localDomain = @"";
            _localDomain = [arguments.firstObject copy];
        } else if ([option isEqual: @"search"]) {
            [_searchDomains removeAllObjects];
            [_searchDomains addObjectsFromArray: arguments];
        } else if ([option isEqual: @"options"])
            for (OFString *argument in arguments)
                [self parseResolvConfOption: argument];

        objc_autoreleasePoolPop(pool2);
    }

    objc_autoreleasePoolPop(pool);
}
# endif
#endif

#ifdef OF_WINDOWS
- (void)parseVDHCPResponse: (const unsigned char *)buffer length: (size_t)length
{
    if (length < 4)
        return;

    DWORD numEntries;
    OFCopyMemory(&numEntries, buffer, 4);

    for (DWORD i = 0; i < numEntries; i++) {
        if (length < 4 + ((i + 1) * 44))
            return;

        DWORD DNSLength, DNSOffset;
        OFCopyMemory(&DNSLength, buffer + 4 + i * 44 + 28, 4);
        OFCopyMemory(&DNSOffset, buffer + 4 + i * 44 + 32, 4);

        if (MAXDWORD - DNSOffset < DNSLength || DNSOffset + DNSLength > length)
            continue;

        if (DNSLength % 4 != 0)
            continue;

        for (DWORD j = 0; j < DNSLength; j += 4)
            [_nameServers addObject:
              [OFString stringWithFormat: @"%u.%u.%u.%u",
                                          buffer[DNSOffset + j],
                                          buffer[DNSOffset + j + 1],
                                          buffer[DNSOffset + j + 2],
                                          buffer[DNSOffset + j + 3]]];

        if (_localDomain.length == 0) {
            DWORD domainLength, domainOffset;
            OFCopyMemory(&domainLength, buffer + 4 + i * 44 + 36, 4);
            OFCopyMemory(&domainOffset, buffer + 4 + i * 44 + 40, 4);

            if (MAXDWORD - domainOffset < domainLength ||
              domainOffset + domainLength > length)
                continue;

            if (domainLength > 0)
                _localDomain = [[OFString alloc]
                  initWithCString: (const char *)buffer + domainOffset
                         encoding: [OFLocale encoding]
                           length: domainLength];
        }
    }
}

- (void)obtainWindowsSystemConfig
{
    /*
     * We need more space than FIXED_INFO in case we have more than one name
     * server, but we also want it to be properly aligned, meaning we can't
     * just get a buffer of bytes. Thus, we just get space for 8.
     */
    FIXED_INFO fixedInfo[8];
    ULONG fiLength = sizeof(fixedInfo);
    if (GetNetworkParamsFuncPtr != NULL &&
      GetNetworkParamsFuncPtr(fixedInfo, &fiLength) == ERROR_SUCCESS) {
        OFStringEncoding encoding = [OFLocale encoding];

        PIP_ADDR_STRING iter;
        for (iter = &fixedInfo->DnsServerList; iter != NULL;
          iter = iter->Next) {
            OFString *nameServer =
              [OFString stringWithCString: iter->IpAddress.String
                                 encoding: encoding];

            if (nameServer.length > 0)
                [_nameServers addObject: nameServer];
        }

        if (fixedInfo->DomainName[0] != '\0')
            _localDomain = [[OFString alloc]
              initWithCString: fixedInfo->DomainName
                     encoding: encoding];

        return;
    }

    OFCharacterSet *separatorsCS =
      [OFCharacterSet characterSetWithCharactersInString: @", \t"];

    OFWindowsRegistryKey *key;
    @try {
        key = [[OFWindowsRegistryKey localMachineKey]
          openSubkeyAtPath: @"SYSTEM\\CurrentControlSet\\Services\\Tcpip\\"
                            @"Parameters"
              accessRights: KEY_QUERY_VALUE
                   options: 0];
    } @catch (OFOpenWindowsRegistryKeyFailedException *e) {
        key = nil;
    }

    OFString *nameServers = [key stringForValueNamed: @"NameServer"];
    if (nameServers.length > 0)
        [_nameServers addObjectsFromArray: [nameServers
          componentsSeparatedByCharactersInSet: separatorsCS
                                       options: OFStringSkipEmptyComponents]];

    nameServers = [key stringForValueNamed: @"DhcpNameServer"];
    if (nameServers.length > 0)
        [_nameServers addObjectsFromArray: [nameServers
          componentsSeparatedByCharactersInSet: separatorsCS
                                       options: OFStringSkipEmptyComponents]];

    OFString *localDomain = [key stringForValueNamed: @"Domain"];
    if (localDomain.length > 0)
        _localDomain = [localDomain copy];

    if (_localDomain.length == 0) {
        localDomain = [key stringForValueNamed: @"DhcpDomain"];
        if (localDomain.length > 0)
            _localDomain = [localDomain copy];
    }

    OFString *searchDomains = [key stringForValueNamed: @"SearchList"];
    if (searchDomains.length > 0)
        [_searchDomains addObjectsFromArray: [searchDomains
          componentsSeparatedByCharactersInSet: separatorsCS
                                       options: OFStringSkipEmptyComponents]];

    @try {
        key = [key openSubkeyAtPath: @"Transient"
                       accessRights: KEY_QUERY_VALUE
                            options: 0];
    } @catch (OFOpenWindowsRegistryKeyFailedException *e) {
        key = nil;
    }

    nameServers = [key stringForValueNamed: @"NameServer"];
    if (nameServers.length > 0)
        [_nameServers addObjectsFromArray: [nameServers
          componentsSeparatedByCharactersInSet: separatorsCS
                                       options: OFStringSkipEmptyComponents]];

    @try {
        key = [[OFWindowsRegistryKey localMachineKey]
          openSubkeyAtPath: @"SYSTEM\\CurrentControlSet\\Services\\VxD\\MSTCP"
              accessRights: KEY_QUERY_VALUE
                   options: 0];
    } @catch (OFOpenWindowsRegistryKeyFailedException *e) {
        key = nil;
    }

    nameServers = [key stringForValueNamed: @"NameServer"];
    if (nameServers.length > 0)
        [_nameServers addObjectsFromArray: [nameServers
          componentsSeparatedByCharactersInSet: separatorsCS
                                       options: OFStringSkipEmptyComponents]];

    if (_localDomain.length == 0) {
        localDomain = [key stringForValueNamed: @"Domain"];
        if (localDomain.length > 0)
            _localDomain = [localDomain copy];
    }

    searchDomains = [key stringForValueNamed: @"SearchList"];
    if (searchDomains.length > 0)
        [_searchDomains addObjectsFromArray: [searchDomains
          componentsSeparatedByCharactersInSet: separatorsCS
                                       options: OFStringSkipEmptyComponents]];

    HANDLE vdhcp = CreateFileA("\\\\.\\VDHCP", GENERIC_READ | GENERIC_WRITE,
      FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING,
      FILE_FLAG_DELETE_ON_CLOSE, NULL);
    if (vdhcp == INVALID_HANDLE_VALUE)
        vdhcp = CreateFileA("\\\\.\\VDHCP.VxD", GENERIC_READ | GENERIC_WRITE,
          FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING,
          FILE_FLAG_DELETE_ON_CLOSE, NULL);
    if (vdhcp != INVALID_HANDLE_VALUE) {
        void *buffer = NULL;
        @try {
            DWORD length = 0, bytesReturned;
            if (DeviceIoControl(vdhcp, 1, &length, sizeof(length), &length,
              sizeof(length), &bytesReturned, NULL))
                return;

            if (GetLastError() != ERROR_BUFFER_OVERFLOW || length == 0)
                /*
                 * It is supposed to fail with ERROR_BUFFER_OVERFLOW and give
                 * us the length.
                 */
                return;

            buffer = OFAllocMemory(length, 1);

            if (!DeviceIoControl(vdhcp, 1, buffer, length, buffer, length,
              &bytesReturned, NULL))
                return;

            [self parseVDHCPResponse: buffer length: length];
        } @finally {
            CloseHandle(vdhcp);
            OFFreeMemory(buffer);
        }
    }
}
#endif

#ifdef OF_MORPHOS
- (void)obtainMorphOSSystemConfig
{
    void *pool = objc_autoreleasePoolPush();

    [_nameServers addObjectsFromArray:
      parseNetStackArray(arexxCommand("NETSTACK", "QUERY NAMESERVERS"))];
    _localDomain =
      [domainFromHostname(arexxCommand("NETSTACK", "QUERY HOSTNAME")) copy];
    [_searchDomains addObjectsFromArray:
      parseNetStackArray(arexxCommand("NETSTACK", "QUERY DOMAINS"))];

    for (OFString *entry in parseNetStackArray(arexxCommand("NETSTACK",
      "QUERY HOSTS"))) {
        OFArray *components = [entry componentsSeparatedByString: @" "];
        if (components.count < 2)
            continue;

        OFString *address = components.firstObject;
        OFArray *hosts = [components objectsInRange:
          OFMakeRange(1, components.count - 1)];

        for (OFString *host in hosts) {
            host = host.lowercaseString;
            OFMutableArray *addresses = [_staticHosts objectForKey: host];

            if (addresses == nil) {
                addresses = [OFMutableArray array];
                [_staticHosts setObject: addresses forKey: host];
            }

            [addresses addObject: address];
        }
    }

    objc_autoreleasePoolPop(pool);
}
#endif

#if defined(OF_AMIGAOS_M68K) || defined(OF_AMIGAOS4)
- (bool)obtainRoadshowSystemConfig
{
    long hasDNSAPI = 0;
    struct TagItem tags[] = {
        { SBTM_GETREF(SBTC_HAVE_DNS_API), (unsigned long)&hasDNSAPI },
        { TAG_END, 0 }
    };
    if (SocketBaseTagList(tags) != 0 || !hasDNSAPI)
        return false;

    OFStringEncoding encoding = [OFLocale encoding];

    struct List *nameServerList = ObtainDomainNameServerList();
    if (nameServerList == NULL)
        @throw [OFOutOfMemoryException exception];

    @try {
        struct DomainNameServerNode *iter =
          (struct DomainNameServerNode *)&nameServerList->lh_Head;

        while (iter->dnsn_MinNode.mln_Succ != NULL) {
            if (iter->dnsn_UseCount != 0 && iter->dnsn_Address != NULL) {
                OFString *address = [OFString
                  stringWithCString: iter->dnsn_Address
                           encoding: encoding];

                [_nameServers addObject: address];
            }

            iter = (struct DomainNameServerNode *)iter->dnsn_MinNode.mln_Succ;
        }
    } @finally {
        ReleaseDomainNameServerList(nameServerList);
    }

    char buffer[MAXHOSTNAMELEN];
    if (GetDefaultDomainName(buffer, sizeof(buffer)))
        _localDomain = [[OFString alloc] initWithCString: buffer
                                                encoding: encoding];

    return true;
}
#endif

#ifdef OF_NINTENDO_3DS
- (void)obtainNintendo3DSSytemConfig
{
    union {
        /*
         * For some unknown reason, this needs a 336 bytes buffer and always
         * returns 336 bytes.
         */
        char bytes[336];
        SOCU_DNSTableEntry entries[2];
    } buffer;
    socklen_t optLen = sizeof(buffer);

    if (SOCU_GetNetworkOpt(SOL_CONFIG, NETOPT_DNS_TABLE, &buffer, &optLen) != 0)
        return;

    /*
     * We're fine if this gets smaller in a future release (unlikely), as long
     * as two entries still fit.
     */
    if (optLen < sizeof(buffer.entries))
        return;

    for (uint_fast8_t i = 0; i < 2; i++) {
        uint32_t ip = OFFromBigEndian32(buffer.entries[i].ip.s_addr);

        if (ip == 0)
            continue;

        [_nameServers addObject: [OFString stringWithFormat: @"%u.%u.%u.%u",
          (ip >> 24) & 0xFF, (ip >> 16) & 0xFF, (ip >> 8) & 0xFF, ip & 0xFF]];
    }
}
#endif

- (void)reload
{
    /*
     * TODO: Rather than reparsing every time, check what actually changed
     *       (mtime) and only reset those.
     */

    if (_lastConfigReload != nil && (_configReloadInterval == 0.0 ||
      -_lastConfigReload.timeIntervalSinceNow < _configReloadInterval))
        return;

    void *pool = objc_autoreleasePoolPush();

    [self setDefaults];

#if defined(OF_WINDOWS)
# ifdef OF_HAVE_FILES
    OFString *path = nil;
    @try {
        OFWindowsRegistryKey *key = [[OFWindowsRegistryKey localMachineKey]
          openSubkeyAtPath: @"SYSTEM\\CurrentControlSet\\Services\\Tcpip\\"
                            @"Parameters"
              accessRights: KEY_QUERY_VALUE
                   options: 0];
        path = [[key stringForValueNamed: @"DataBasePath"]
          stringByAppendingPathComponent: @"hosts"]
          .stringByExpandingWindowsEnvironmentStrings;
    } @catch (OFOpenWindowsRegistryKeyFailedException *e) {
        /* Ignore */
    } @catch (OFUndefinedKeyException *e) {
        /* Ignore */
    }

    if (path != nil)
        [self parseHosts: path];
# endif

    [self obtainWindowsSystemConfig];
#elif defined(OF_MORPHOS)
    [self obtainMorphOSSystemConfig];
#elif defined(OF_AMIGAOS_M68K)
# ifdef OF_HAVE_FILES
    if (![self obtainRoadshowSystemConfig])
        if (assignExists("AmiTCP"))
            /*
             * FIXME: The installer puts it there, but theoretically it could
             *        also be in AmiTCP:db/netdb or any of the files included
             *        there.
             */
            [self parseResolvConf: @"AmiTCP:db/netdb-myhost"];

    OFFileManager *fileManager = [OFFileManager defaultManager];
    if ([fileManager fileExistsAtPath: @"DEVS:Internet/hosts"])
        [self parseHosts: @"DEVS:Internet/hosts"];
    else if (assignExists("AmiTCP"))
        [self parseHosts: @"AmiTCP:db/hosts"];
# else
    [self obtainRoadshowSystemConfig];
# endif
#elif defined(OF_NINTENDO_3DS)
    [self obtainNintendo3DSSytemConfig];
#elif defined(OF_HAVE_FILES)
    [self parseHosts: HOSTS_PATH];
    [self parseResolvConf: RESOLV_CONF_PATH];
#endif

    if (_staticHosts.count == 0) {
        OFMutableArray *localhost =
          [OFMutableArray arrayWithObject: @"127.0.0.1"];
#ifdef OF_HAVE_IPV6
        [localhost addObject: @"::1"];
#endif
        [_staticHosts setObject: localhost forKey: @"localhost"];
    }

    if (_nameServers.count == 0) {
        [_nameServers addObject: @"127.0.0.1"];
#ifdef OF_HAVE_IPV6
        [_nameServers addObject: @"::1"];
#endif
    }

#if !defined(OF_WII) && !defined(OF_MORPHOS)
    if (_localDomain.length == 0) {
        objc_release(_localDomain);
        _localDomain = @"";
        _localDomain = [domainFromHostname(obtainHostname()) copy];
    }
#endif

    if (_searchDomains.count == 0 && _localDomain.length > 0)
        [_searchDomains addObject: _localDomain];

    objc_release(_lastConfigReload);
    _lastConfigReload = nil;
    _lastConfigReload = [[OFDate alloc] init];

    objc_autoreleasePoolPop(pool);
}
@end
