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

@interface OFHTTPCookieManagerTests: OTTestCase
@end

@implementation OFHTTPCookieManagerTests
- (void)testCookieManager
{
    OFHTTPCookieManager *manager = [OFHTTPCookieManager manager];

    OFIRI *IRI1 = [OFIRI IRIWithString: @"http://nil.im/foo"];
    OFIRI *IRI2 = [OFIRI IRIWithString: @"https://nil.im/foo/bar"];
    OFIRI *IRI3 = [OFIRI IRIWithString: @"https://test.nil.im/foo/bar"];
    OFIRI *IRI4 = [OFIRI IRIWithString: @"http://webkeks.org/foo/bar"];
    OFIRI *IRI5 = [OFIRI IRIWithString: @"https://nil.im/foo/bar/"];

    OFHTTPCookie *cookie1 = [OFHTTPCookie cookieWithName: @"test"
                                                   value: @"1"
                                                  domain: @"nil.im"
                                                    path: @"/foo"];
    [manager addCookie: cookie1 forIRI: IRI1];
    OTAssertEqualObjects([manager cookiesForIRI: IRI1],
      [OFArray arrayWithObject: cookie1]);

    OFHTTPCookie *cookie2 = [OFHTTPCookie cookieWithName: @"test"
                                                   value: @"2"
                                                  domain: @"webkeks.org"
                                                    path: @"/foo"];
    [manager addCookie: cookie2 forIRI: IRI1];
    OTAssertEqualObjects([manager cookiesForIRI: IRI1],
      [OFArray arrayWithObject: cookie1]);
    OTAssertEqualObjects([manager cookiesForIRI: IRI4], [OFArray array]);

    OFHTTPCookie *cookie3 = [OFHTTPCookie cookieWithName: @"test"
                                                   value: @"3"
                                                  domain: @"nil.im"
                                                    path: @"/foo"];
    cookie3.secure = true;
    [manager addCookie: cookie3 forIRI: IRI2];
    OTAssertEqualObjects([manager cookiesForIRI: IRI2],
      [OFArray arrayWithObject: cookie3]);
    OTAssertEqualObjects([manager cookiesForIRI: IRI1], [OFArray array]);

    cookie3.expires = [OFDate dateWithTimeIntervalSinceNow: -1];
    OFHTTPCookie *cookie4 = [OFHTTPCookie cookieWithName: @"test"
                                                   value: @"4"
                                                  domain: @".nil.im"
                                                    path: @"/"];
    [manager addCookie: cookie4 forIRI: IRI2];
    OTAssertEqualObjects([manager cookiesForIRI: IRI2],
      [OFArray arrayWithObject: cookie4]);
    OTAssertEqualObjects([manager cookiesForIRI: IRI3],
      [OFArray arrayWithObject: cookie4]);

    OFHTTPCookie *cookie5 = [OFHTTPCookie cookieWithName: @"bar"
                                                   value: @"5"
                                                  domain: @"test.nil.im"
                                                    path: @"/foo"];
    [manager addCookie: cookie5 forIRI: IRI1];
    OTAssertEqualObjects([manager cookiesForIRI: IRI1],
      [OFArray arrayWithObject: cookie4]);
    OTAssertEqualObjects([manager cookiesForIRI: IRI3],
      [OFArray arrayWithObject: cookie4]);
    [manager addCookie: cookie5 forIRI: IRI3];
    OTAssertEqualObjects([manager cookiesForIRI: IRI1],
      [OFArray arrayWithObject: cookie4]);
    OTAssertEqualObjects([manager cookiesForIRI: IRI3],
      ([OFArray arrayWithObjects: cookie4, cookie5, nil]));

    OFHTTPCookie *cookie6 = [OFHTTPCookie cookieWithName: @"blub"
                                                   value: @"6"
                                                  domain: @"nil.im"
                                                    path: @"/foo/bar"];
    [manager addCookie: cookie6 forIRI: IRI5];
    OTAssertEqualObjects([manager cookiesForIRI: IRI1],
      [OFArray arrayWithObject: cookie4]);
    OTAssertEqualObjects([manager cookiesForIRI: IRI5],
      ([OFArray arrayWithObjects: cookie4, cookie6, nil]));

    OTAssertEqualObjects(manager.cookies,
      ([OFArray arrayWithObjects: cookie3, cookie4, cookie5, cookie6, nil]));
    [manager purgeExpiredCookies];
    OTAssertEqualObjects(manager.cookies,
      ([OFArray arrayWithObjects: cookie4, cookie5, cookie6, nil]));
}
@end
