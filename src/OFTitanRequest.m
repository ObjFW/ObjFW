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

#import "OFTitanRequest.h"
#import "OFArray.h"
#import "OFCharacterSet.h"
#import "OFIRI.h"

#import "OFInvalidArgumentException.h"

@interface OFTitanPathAllowedCharacterSet: OFCharacterSet
{
    OFCharacterSet *_characterSet;
    bool (*_characterIsMember)(id, SEL, OFUnichar);
}
@end

static OFCharacterSet *pathAllowedCharacters;

static OFString *
parameterForName(OFString *path, OFString *name)
{
    name = [name stringByAddingPercentEncodingWithAllowedCharacters:
      pathAllowedCharacters];

    OFArray *components = [path componentsSeparatedByString: @";"];
    size_t count = components.count;
    if (count == 1)
        return nil;

    OFString *prefix = [name stringByAppendingString: @"="];
    for (size_t i = 1; i < count; i++) {
        OFString *component = [components objectAtIndex: i];

        if ([component hasPrefix: prefix])
            return [component substringFromIndex: prefix.length]
              .stringByRemovingPercentEncoding;
    }

    return nil;
}

static OFString *
setParameter(OFString *path, OFString *name, OFString *value)
{
    name = [name stringByAddingPercentEncodingWithAllowedCharacters:
      pathAllowedCharacters];
    value = [value stringByAddingPercentEncodingWithAllowedCharacters:
      pathAllowedCharacters];

    OFMutableArray *components =
      objc_autorelease([[path componentsSeparatedByString: @";"] mutableCopy]);
    size_t count = components.count;
    if (count == 1)
        return [path stringByAppendingFormat: @";%@=%@", name, value];

    OFString *prefix = [name stringByAppendingString: @"="];

    bool found = false;
    for (size_t i = 1; i < count; i++) {
        OFString *component = [components objectAtIndex: i];
        if (![component hasPrefix: prefix])
            continue;

        if (value != nil) {
            component = [OFString stringWithFormat: @"%@=%@", name, value];
            [components replaceObjectAtIndex: i withObject: component];
        } else
            [components removeObjectAtIndex: i];

        found = true;
        break;
    }

    if (!found && value != nil)
        [components addObject:
          [OFString stringWithFormat: @"%@=%@", name, value]];

    return [components componentsJoinedByString: @";"];
}

@implementation OFTitanRequest
+ (void)initialize
{
    if (self != [OFTitanRequest class])
        return;

    pathAllowedCharacters = [[OFTitanPathAllowedCharacterSet alloc] init];
}

- (OFString *)uploadPath
{
    if (![_IRI.scheme isEqual: @"titan"])
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    OFString *path = _IRI.percentEncodedPath;

    size_t pos = [path rangeOfString: @";"].location;
    OFString *ret;
    if (pos != OFNotFound)
        ret = [path substringToIndex: pos];
    else
        ret = path;

    ret = objc_retain(ret.stringByRemovingPercentEncoding);

    objc_autoreleasePoolPop(pool);

    return objc_autoreleaseReturnValue(ret);
}

- (void)setUploadPath: (OFString *)uploadPath
{
    if (![_IRI.scheme isEqual: @"titan"])
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    OFString *path = _IRI.percentEncodedPath;

    size_t pos = [path rangeOfString: @";"].location;
    OFString *params = nil;
    if (pos != OFNotFound)
        params = [path substringFromIndex: pos + 1];

    uploadPath = [uploadPath stringByAddingPercentEncodingWithAllowedCharacters:
      pathAllowedCharacters];

    OFMutableIRI *IRI = objc_autorelease([_IRI mutableCopy]);
    if (params != nil)
        IRI.percentEncodedPath = [OFString stringWithFormat: @"%@;%@",
          uploadPath, params];
    else
        IRI.percentEncodedPath = uploadPath;

    [IRI makeImmutable];
    self.IRI = IRI;

    objc_autoreleasePoolPop(pool);
}

- (unsigned long long)uploadSize
{
    if (![_IRI.scheme isEqual: @"titan"])
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    OFString *uploadSize = parameterForName(_IRI.percentEncodedPath, @"size");
    if (uploadSize == nil)
        @throw [OFInvalidArgumentException exception];

    unsigned long long ret = uploadSize.unsignedLongLongValue;

    objc_autoreleasePoolPop(pool);

    return ret;
}

- (void)setUploadSize: (unsigned long long)uploadSize
{
    if (![_IRI.scheme isEqual: @"titan"])
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    OFMutableIRI *IRI = objc_autorelease([_IRI mutableCopy]);
    IRI.percentEncodedPath = setParameter(IRI.percentEncodedPath, @"size",
      [OFString stringWithFormat: @"%llu", uploadSize]);
    [IRI makeImmutable];
    self.IRI = IRI;

    objc_autoreleasePoolPop(pool);
}

- (OFString *)uploadMIMEType
{
    if (![_IRI.scheme isEqual: @"titan"])
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    OFString *ret =
      objc_retain(parameterForName(_IRI.percentEncodedPath, @"mime"));

    objc_autoreleasePoolPop(pool);

    return objc_autoreleaseReturnValue(ret);
}

- (void)setUploadMIMEType: (OFString *)uploadMIMEType
{
    if (![_IRI.scheme isEqual: @"titan"])
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    OFMutableIRI *IRI = objc_autorelease([_IRI mutableCopy]);
    IRI.percentEncodedPath = setParameter(IRI.percentEncodedPath, @"mime",
      uploadMIMEType);
    [IRI makeImmutable];
    self.IRI = IRI;

    objc_autoreleasePoolPop(pool);
}

- (OFString *)uploadToken
{
    if (![_IRI.scheme isEqual: @"titan"])
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    OFString *ret =
      objc_retain(parameterForName(_IRI.percentEncodedPath, @"token"));

    objc_autoreleasePoolPop(pool);

    return objc_autoreleaseReturnValue(ret);
}

- (void)setUploadToken: (OFString *)uploadToken
{
    if (![_IRI.scheme isEqual: @"titan"])
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    OFMutableIRI *IRI = objc_autorelease([_IRI mutableCopy]);
    IRI.percentEncodedPath = setParameter(IRI.percentEncodedPath, @"token",
      uploadToken);
    [IRI makeImmutable];
    self.IRI = IRI;

    objc_autoreleasePoolPop(pool);
}
@end

@implementation OFTitanPathAllowedCharacterSet
- (instancetype)init
{
    self = [super init];

    @try {
        _characterSet =
          objc_retain([OFCharacterSet IRIPathAllowedCharacterSet]);
        _characterIsMember = (bool (*)(id, SEL, OFUnichar))
          [_characterSet methodForSelector: @selector(characterIsMember:)];
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    objc_release(_characterSet);

    [super dealloc];
}

- (bool)characterIsMember: (OFUnichar)character
{
    return (character != ';' && _characterIsMember(_characterSet,
      @selector(characterIsMember:), character));
}
@end
