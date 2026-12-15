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

#import "OFString+XMLUnescaping.h"
#import "OFString+Private.h"

#import "OFInvalidFormatException.h"
#import "OFUnknownXMLEntityException.h"

int _OFString_XMLUnescaping_reference;

static OF_INLINE OFString *
parseNumericEntity(const char *entity, size_t length)
{
    if (length == 1 || *entity != '#')
        return nil;

    OFUnichar c = 0;
    entity++;
    length--;

    if (entity[0] == 'x') {
        if (length == 1)
            return nil;

        entity++;
        length--;

        for (size_t i = 0; i < length; i++) {
            if (entity[i] >= '0' && entity[i] <= '9')
                c = (c << 4) | (entity[i] - '0');
            else if (entity[i] >= 'A' && entity[i] <= 'F')
                c = (c << 4) | (entity[i] - 'A' + 10);
            else if (entity[i] >= 'a' && entity[i] <= 'f')
                c = (c << 4) | (entity[i] - 'a' + 10);
            else
                return nil;

            if (c > 0x10FFFF)
                return nil;
        }
    } else {
        for (size_t i = 0; i < length; i++) {
            if (entity[i] >= '0' && entity[i] <= '9')
                c = (c * 10) + (entity[i] - '0');
            else
                return nil;

            if (c > 0x10FFFF)
                return nil;
        }
    }

    if (c == 0 || (c < 0x20 && c != '\t' && c != '\n' && c != '\r') ||
      (c >= 0xD800 && c <= 0xDFFF))
        return nil;

    char buffer[5];
    size_t len = _OFUTF8StringEncode(c, buffer);
    if (len == 0)
        return nil;
    buffer[len] = 0;

    return [OFString stringWithUTF8String: buffer length: len];
}

static OFString *
parseEntities(OFString *self, id (*lookup)(void *, OFString *, OFString *),
  void *context)
{
    OFMutableString *ret = [OFMutableString string];

    void *pool = objc_autoreleasePoolPush();

    const char *string = self.UTF8String;
    size_t length = self.UTF8StringLength;

    size_t last = 0;
    bool inEntity = false;

    size_t i;
    for (i = 0; i < length; i++) {
        if (!inEntity && string[i] == '&') {
            [ret appendUTF8String: string + last length: i - last];
            last = i + 1;
            inEntity = true;
        } else if (inEntity && string[i] == ';') {
            const char *entity = string + last;
            size_t entityLength = i - last;

            if (entityLength == 2 &&
              OFCompareMemory(entity, "lt", 2) == OFOrderedSame)
                [ret appendCString: "<"
                          encoding: OFStringEncodingASCII
                            length: 1];
            else if (entityLength == 2 &&
              OFCompareMemory(entity, "gt", 2) == OFOrderedSame)
                [ret appendCString: ">"
                          encoding: OFStringEncodingASCII
                            length: 1];
            else if (entityLength == 4 &&
              OFCompareMemory(entity, "quot", 4) == OFOrderedSame)
                [ret appendCString: "\""
                          encoding: OFStringEncodingASCII
                            length: 1];
            else if (entityLength == 4 &&
              OFCompareMemory(entity, "apos", 4) == OFOrderedSame)
                [ret appendCString: "'"
                          encoding: OFStringEncodingASCII
                            length: 1];
            else if (entityLength == 3 &&
              OFCompareMemory(entity, "amp", 3) == OFOrderedSame)
                [ret appendCString: "&"
                          encoding: OFStringEncodingASCII
                            length: 1];
            else if (entity[0] == '#') {
                void *pool2 = objc_autoreleasePoolPush();
                OFString *tmp = parseNumericEntity(entity, entityLength);

                if (tmp == nil)
                    @throw [OFInvalidFormatException exception];

                [ret appendString: tmp];

                objc_autoreleasePoolPop(pool2);
            } else {
                void *pool2 = objc_autoreleasePoolPush();

                OFString *name = [OFString stringWithUTF8String: entity
                                                         length: entityLength];
                OFString *tmp = lookup(context, self, name);
                if (tmp == nil)
                    @throw [OFUnknownXMLEntityException
                      exceptionWithEntityName: name];

                [ret appendString: tmp];

                objc_autoreleasePoolPop(pool2);
            }

            last = i + 1;
            inEntity = false;
        }
    }

    if (inEntity)
        @throw [OFInvalidFormatException exception];

    [ret appendUTF8String: string + last length: i - last];
    [ret makeImmutable];

    objc_autoreleasePoolPop(pool);

    return ret;
}

static id
lookupUsingDelegate(void *context, OFString *self, OFString *entity)
{
    id <OFStringXMLUnescapingDelegate> delegate = context;
    if (delegate == nil)
        return nil;

    return [delegate string: self containsUnknownEntityNamed: entity];
}

#ifdef OF_HAVE_BLOCKS
static id
lookupUsingBlock(void *context, OFString *self, OFString *entity)
{
    OFStringXMLUnescapingBlock block = context;
    if (block == NULL)
        return nil;

    return block(self, entity);
}
#endif

@implementation OFString (XMLUnescaping)
- (OFString *)stringByXMLUnescaping
{
    return [self stringByXMLUnescapingWithDelegate: nil];
}

- (OFString *)stringByXMLUnescapingWithDelegate:
  (id <OFStringXMLUnescapingDelegate>)delegate
{
    return parseEntities(self, lookupUsingDelegate, delegate);
}

#ifdef OF_HAVE_BLOCKS
- (OFString *)stringByXMLUnescapingWithBlock: (OFStringXMLUnescapingBlock)block
{
    return parseEntities(self, lookupUsingBlock, block);
}
#endif
@end
