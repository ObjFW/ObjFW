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

#import "ObjFW.h"
#import "ObjFWTest.h"

@interface OFSPXSocketTests: OTTestCase
{
    OFSPXSocket *_sockServer;
    OFSocketAddress _addrServer;
}
@end

@interface SPXSocketDelegate: OFObject <OFSPXSocketDelegate>
{
@public
    OFSequencedPacketSocket *_expectedServerSocket;
    OFSPXSocket *_expectedClientSocket;
    unsigned char _expectedNode[IPX_NODE_LEN];
    uint32_t _expectedNetwork;
    uint16_t _expectedPort;
    bool _accepted;
    bool _connected;
}
@end

@implementation OFSPXSocketTests
- (void)setUp
{
    _sockServer = [[OFSPXSocket alloc] init];

    @try {
        const unsigned char zeroNode[IPX_NODE_LEN] = { 0 };
        _addrServer = [_sockServer bindToNetwork: 0 node: zeroNode port: 0];
    } @catch (OFBindSocketFailedException *e) {
        switch (e.errNo) {
        case EAFNOSUPPORT:
            OTSkip(@"IPX unsupported");
        case ESOCKTNOSUPPORT:
            OTSkip(@"SPX unsupported");
        case EADDRNOTAVAIL:
            OTSkip(@"IPX not configured");
        default:
            @throw e;
        }
    }
}

- (void)dealloc
{
    objc_release(_sockServer);

    [super dealloc];
}

- (void)testSPXSocket
{
    OFSPXSocket *sockClient = [OFSPXSocket socket];

    uint32_t network = OFSocketAddressIPXNetwork(&_addrServer);
    unsigned char node[IPX_NODE_LEN];
    OFSocketAddressGetIPXNode(&_addrServer, node);
    uint16_t port = OFSocketAddressIPXPort(&_addrServer);

    [_sockServer listen];

    /*
     * Find any network interface with IPX and send to it. Any should be fine
     * since we bound to 0.0.
     */
    OFDictionary *networkInterfaces = [OFSystemInfo networkInterfaces];
    for (OFString *name in networkInterfaces) {
        OFNetworkInterface interface = [networkInterfaces objectForKey: name];
        OFData *addresses =
          [interface objectForKey: OFNetworkInterfaceIPXAddresses];

        if (addresses.count == 0)
            continue;

        network = OFSocketAddressIPXNetwork([addresses itemAtIndex: 0]);
        OFSocketAddressGetIPXNode([addresses itemAtIndex: 0], node);
    }

    [sockClient connectToNetwork: network node: node port: port];

    OFSPXSocket *sockAccepted = [_sockServer accept];
    [sockAccepted sendBuffer: "Hello" length: 5];

    char buffer[5];
    OTAssertEqual([sockClient receiveIntoBuffer: buffer length: 5], 5);
    OTAssertEqual(OFCompareMemory(buffer, "Hello", 5), OFOrderedSame);

    const OFSocketAddress *addrAccepted = sockAccepted.remoteAddress;
    unsigned char node2[IPX_NODE_LEN];
    OFSocketAddressGetIPXNode(addrAccepted, node2);
    OTAssertEqual(OFCompareMemory(node, node2, IPX_NODE_LEN), OFOrderedSame);
}

- (void)testAsyncSPXSocket
{
    SPXSocketDelegate *delegate =
      objc_autorelease([[SPXSocketDelegate alloc] init]);
    delegate->_expectedServerSocket = _sockServer;
    _sockServer.delegate = delegate;

    OFSPXSocket *sockClient = [OFSPXSocket socket];
    delegate->_expectedClientSocket = sockClient;
    sockClient.delegate = delegate;

    [_sockServer listen];
    [_sockServer asyncAccept];

    uint32_t network = OFSocketAddressIPXNetwork(&_addrServer);
    unsigned char node[IPX_NODE_LEN];
    OFSocketAddressGetIPXNode(&_addrServer, node);
    uint16_t port = OFSocketAddressIPXPort(&_addrServer);

    /*
     * Find any network interface with IPX and send to it. Any should be fine
     * since we bound to 0.0.
     */
    OFDictionary *networkInterfaces = [OFSystemInfo networkInterfaces];
    for (OFString *name in networkInterfaces) {
        OFNetworkInterface interface = [networkInterfaces objectForKey: name];
        OFData *addresses =
          [interface objectForKey: OFNetworkInterfaceIPXAddresses];

        if (addresses.count == 0)
            continue;

        network = OFSocketAddressIPXNetwork([addresses itemAtIndex: 0]);
        OFSocketAddressGetIPXNode([addresses itemAtIndex: 0], node);
    }

    delegate->_expectedNetwork = network =
      OFSocketAddressIPXNetwork(&_addrServer);
    OFSocketAddressGetIPXNode(&_addrServer, node);
    OFCopyMemory(delegate->_expectedNode, node, IPX_NODE_LEN);
    delegate->_expectedPort = port = OFSocketAddressIPXPort(&_addrServer);

    @try {
        [sockClient asyncConnectToNetwork: network node: node port: port];

        [[OFRunLoop mainRunLoop] runUntilDate:
          [OFDate dateWithTimeIntervalSinceNow: 2]];

        OTAssertTrue(delegate->_accepted);
        OTAssertTrue(delegate->_connected);
    } @catch (OFObserveKernelEventsFailedException *e) {
        /*
         * Make sure it doesn't stay in the run loop and throws again next time
         * we run the run loop.
         */
        [sockClient cancelAsyncRequests];
        [_sockServer cancelAsyncRequests];

        switch (e.errNo) {
        case ENOTSOCK:
            OTSkip(@"select() not supported for SPX");
        default:
            @throw e;
        }
    }
}
@end

@implementation SPXSocketDelegate
-    (bool)socket: (OFSequencedPacketSocket *)sock
  didAcceptSocket: (OFSequencedPacketSocket *)accepted
        exception: (id)exception
{
    OTAssertFalse(_accepted);

    _accepted = (sock == _expectedServerSocket && accepted != nil &&
      exception == nil);

    if (_accepted && _connected)
        [[OFRunLoop mainRunLoop] stop];

    return false;
}

-        (void)socket: (OFSPXSocket *)sock
  didConnectToNetwork: (uint32_t)network
                 node: (const unsigned char [IPX_NODE_LEN])node
                 port: (uint16_t)port
            exception: (id)exception
{
    OTAssertFalse(_connected);

    _connected = (sock == _expectedClientSocket &&
      network == _expectedNetwork &&
      OFCompareMemory(node, _expectedNode, IPX_NODE_LEN) == OFOrderedSame &&
      port == _expectedPort && exception == nil);

    if (_accepted && _connected)
        [[OFRunLoop mainRunLoop] stop];
}
@end
