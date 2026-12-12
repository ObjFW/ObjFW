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

#include <stdarg.h>
#include <stdlib.h>
#include <string.h>

#import "OFMutableUTF8String.h"
#import "OFASPrintF.h"
#import "OFString.h"
#import "OFString+Private.h"
#import "OFUTF8String.h"
#import "OFUTF8String+Private.h"

#import "OFInvalidArgumentException.h"
#import "OFInvalidEncodingException.h"
#import "OFInvalidFormatException.h"
#import "OFOutOfMemoryException.h"
#import "OFOutOfRangeException.h"

#import "unicode.h"

@implementation OFMutableUTF8String
+ (void)initialize
{
    if (self == [OFMutableUTF8String class])
        [self inheritMethodsFromClass: [OFUTF8String class]];
}

- (instancetype)initWithUTF8StringNoCopy: (char *)UTF8String
                            freeWhenDone: (bool)freeWhenDone
{
    self = [self initWithUTF8String: UTF8String];

    if (freeWhenDone)
        OFFreeMemory(UTF8String);

    return self;
}

- (instancetype)initWithUTF8StringNoCopy: (char *)UTF8String
                                  length: (size_t)UTF8StringLength
                            freeWhenDone: (bool)freeWhenDone
{
    self = [self initWithUTF8String: UTF8String length: UTF8StringLength];

    if (freeWhenDone)
        OFFreeMemory(UTF8String);

    return self;
}

- (OFData *)dataWithEncoding: (OFStringEncoding)encoding
{
    return [super dataWithEncoding: encoding];
}

#ifdef OF_HAVE_UNICODE_TABLES
- (void)of_convertWithWordStartTable: (const OFUnichar *const [])startTable
                     wordMiddleTable: (const OFUnichar *const [])middleTable
                  wordStartTableSize: (size_t)startTableSize
                 wordMiddleTableSize: (size_t)middleTableSize
{
    if (!_s->isUTF8) {
        OFAssert(startTableSize >= 1 && middleTableSize >= 1);

        _s->hasHash = false;

        bool isStart = true;
        for (size_t i = 0; i < _s->cStringLength; i++) {
            const OFUnichar *const *table;
            if (isStart)
                table = startTable;
            else
                table = middleTable;

            isStart = OFASCIIIsSpace(_s->cString[i]);

            uint8_t c = table[0][(uint8_t)_s->cString[i]];
            if (c != 0)
                _s->cString[i] = c;
        }

        return;
    }

    size_t unicodeLen = self.length;
    OFUnichar *unicodeString = OFAllocMemory(unicodeLen, sizeof(OFUnichar));

    size_t i = 0, j = 0;
    size_t newCStringLength = 0;

    bool isStart = true;
    while (i < _s->cStringLength) {
        const OFUnichar *const *table;
        size_t tableSize;
        if (isStart) {
            table = startTable;
            tableSize = startTableSize;
        } else {
            table = middleTable;
            tableSize = middleTableSize;
        }

        OFUnichar c;
        ssize_t cLen = _OFUTF8StringDecode(_s->cString + i,
          _s->cStringLength - i, &c);

        if (cLen <= 0 || c > 0x10FFFF) {
            OFFreeMemory(unicodeString);
            @throw [OFInvalidEncodingException exception];
        }

        isStart = OFASCIIIsSpace(c);

        if (c >> 8 < tableSize) {
            OFUnichar tc = table[c >> 8][c & 0xFF];

            if (tc)
                c = tc;
        }
        unicodeString[j++] = c;

        if (c < 0x80)
            newCStringLength++;
        else if (c < 0x800)
            newCStringLength += 2;
        else if (c < 0x10000)
            newCStringLength += 3;
        else if (c < 0x110000)
            newCStringLength += 4;
        else {
            OFFreeMemory(unicodeString);
            @throw [OFInvalidEncodingException exception];
        }

        i += cLen;
    }

    char *newCString;
    @try {
        newCString = OFAllocMemory(newCStringLength + 1, 1);
    } @catch (id e) {
        OFFreeMemory(unicodeString);
        @throw e;
    }

    j = 0;

    for (i = 0; i < unicodeLen; i++) {
        size_t encLen = _OFUTF8StringEncode(unicodeString[i], newCString + j);
        if (encLen == 0) {
            OFFreeMemory(unicodeString);
            OFFreeMemory(newCString);
            @throw [OFInvalidEncodingException exception];
        }

        j += encLen;
    }

    OFAssert(j == newCStringLength);
    newCString[j] = 0;
    OFFreeMemory(unicodeString);

    OFFreeMemory(_s->cString);
    _s->hasHash = false;
    _s->cString = newCString;
    _s->cStringLength = newCStringLength;

    /*
     * Even though cStringLength can change, length cannot, therefore no need
     * to change it.
     */
}
#endif

- (void)setCharacter: (OFUnichar)character atIndex: (size_t)idx
{
    if (_s->isUTF8)
        idx = _OFUTF8StringIndexToPosition(_s->cString, idx, _s->cStringLength);

    if (idx >= _s->cStringLength)
        @throw [OFOutOfRangeException exception];

    if (character == 0)
        _s->containsNull = true;

    /* Shortcut if old and new character both are ASCII */
    if (character < 0x80 && !(_s->cString[idx] & 0x80)) {
        _s->hasHash = false;
        _s->cString[idx] = character;
        return;
    }

    char buffer[4];
    size_t lenNew = _OFUTF8StringEncode(character, buffer);
    if (lenNew == 0)
        @throw [OFInvalidEncodingException exception];

    OFUnichar c;
    ssize_t lenOld =
      _OFUTF8StringDecode(_s->cString + idx, _s->cStringLength - idx, &c);
    if (lenOld <= 0)
        @throw [OFInvalidEncodingException exception];

    _s->hasHash = false;

    if (lenNew == (size_t)lenOld)
        OFCopyMemory(_s->cString + idx, buffer, lenNew);
    else if (lenNew > (size_t)lenOld) {
        _s->cString = OFResizeMemory(_s->cString,
          _s->cStringLength - lenOld + lenNew + 1, 1);

        OFMoveMemory(_s->cString + idx + lenNew, _s->cString + idx + lenOld,
          _s->cStringLength - idx - lenOld);
        OFCopyMemory(_s->cString + idx, buffer, lenNew);

        _s->cStringLength -= lenOld;
        _s->cStringLength += lenNew;
        _s->cString[_s->cStringLength] = '\0';

        if (character >= 0x80)
            _s->isUTF8 = true;
    } else if (lenNew < (size_t)lenOld) {
        OFMoveMemory(_s->cString + idx + lenNew, _s->cString + idx + lenOld,
          _s->cStringLength - idx - lenOld);
        OFCopyMemory(_s->cString + idx, buffer, lenNew);

        _s->cStringLength -= lenOld;
        _s->cStringLength += lenNew;
        _s->cString[_s->cStringLength] = '\0';

        if (character >= 0x80)
            _s->isUTF8 = true;

        @try {
            _s->cString = OFResizeMemory(_s->cString, _s->cStringLength + 1, 1);
        } @catch (OFOutOfMemoryException *e) {
            /* We don't really care, as we only made it smaller */
        }
    }
}

- (void)appendUTF8String: (const char *)UTF8String
{
    size_t UTF8StringLength = strlen(UTF8String);

    size_t length;
    bool containsNull;
    switch (_OFUTF8StringCheck(UTF8String, UTF8StringLength, &length,
      &containsNull)) {
    case 1:
        _s->isUTF8 = true;
        break;
    case -1:
        @throw [OFInvalidEncodingException exception];
    }

    _s->hasHash = false;
    _s->cString = OFResizeMemory(_s->cString,
      _s->cStringLength + UTF8StringLength + 1, 1);
    OFCopyMemory(_s->cString + _s->cStringLength, UTF8String,
      UTF8StringLength + 1);

    _s->cStringLength += UTF8StringLength;
    _s->length += length;

    if (containsNull)
        _s->containsNull = containsNull;
}

- (void)appendUTF8String: (const char *)UTF8String
                  length: (size_t)UTF8StringLength
{
    size_t length;
    bool containsNull;
    switch (_OFUTF8StringCheck(UTF8String, UTF8StringLength, &length,
      &containsNull)) {
    case 1:
        _s->isUTF8 = true;
        break;
    case -1:
        @throw [OFInvalidEncodingException exception];
    }

    _s->hasHash = false;
    _s->cString = OFResizeMemory(_s->cString,
      _s->cStringLength + UTF8StringLength + 1, 1);
    OFCopyMemory(_s->cString + _s->cStringLength, UTF8String, UTF8StringLength);

    _s->cStringLength += UTF8StringLength;
    _s->length += length;

    _s->cString[_s->cStringLength] = 0;

    if (containsNull)
        _s->containsNull = true;
}

- (void)appendCString: (const char *)cString
             encoding: (OFStringEncoding)encoding
{
    [self appendCString: cString encoding: encoding length: strlen(cString)];
}

- (void)appendCString: (const char *)cString
             encoding: (OFStringEncoding)encoding
               length: (size_t)cStringLength
{
    if (encoding == OFStringEncodingUTF8)
        [self appendUTF8String: cString length: cStringLength];
    else {
        void *pool = objc_autoreleasePoolPush();

        [self appendString: [OFString stringWithCString: cString
                                               encoding: encoding
                                                 length: cStringLength]];

        objc_autoreleasePoolPop(pool);
    }
}

- (void)appendString: (OFString *)string
{
    if (string == nil)
        @throw [OFInvalidArgumentException exception];

    size_t UTF8StringLength = string.UTF8StringLength;

    _s->hasHash = false;
    _s->cString = OFResizeMemory(_s->cString,
      _s->cStringLength + UTF8StringLength + 1, 1);

    void *pool = objc_autoreleasePoolPush();
    const char *UTF8String =
      [string insecureCStringWithEncoding: OFStringEncodingUTF8];

    if ([string isKindOfClass: [OFUTF8String class]] ||
      [string isKindOfClass: [OFMutableUTF8String class]]) {
        if (((OFMutableUTF8String *)string)->_s->isUTF8)
            _s->isUTF8 = true;

        if (((OFMutableUTF8String *)string)->_s->containsNull)
            _s->containsNull = true;
    } else {
        bool containsNull;

        switch (_OFUTF8StringCheck(UTF8String, UTF8StringLength, NULL,
          &containsNull)) {
        case 1:
            _s->isUTF8 = true;
            break;
        case -1:
            @throw [OFInvalidEncodingException exception];
        }

        if (containsNull)
            _s->containsNull = true;
    }

    OFCopyMemory(_s->cString + _s->cStringLength, UTF8String, UTF8StringLength);

    _s->cStringLength += UTF8StringLength;
    _s->length += string.length;

    _s->cString[_s->cStringLength] = 0;

    objc_autoreleasePoolPop(pool);
}

- (void)appendCharacters: (const OFUnichar *)characters length: (size_t)length
{
    if (length > SIZE_MAX / 4)
        @throw [OFOutOfRangeException exception];

    char *tmp = OFAllocMemory(length * 4 + 1, 1);
    @try {
        size_t j = 0;
        bool isUTF8 = false, containsNull = false;

        for (size_t i = 0; i < length; i++) {
            size_t len = _OFUTF8StringEncode(characters[i], tmp + j);

            if (len == 0)
                @throw [OFInvalidEncodingException exception];

            if (len > 1)
                isUTF8 = true;

            if (characters[i] == 0)
                containsNull = true;

            j += len;
        }

        tmp[j] = '\0';

        _s->hasHash = false;
        _s->cString = OFResizeMemory(_s->cString, _s->cStringLength + j + 1, 1);
        OFCopyMemory(_s->cString + _s->cStringLength, tmp, j + 1);

        _s->cStringLength += j;
        _s->length += length;

        if (isUTF8)
            _s->isUTF8 = true;

        if (containsNull)
            _s->containsNull = true;
    } @finally {
        OFFreeMemory(tmp);
    }
}

- (void)appendFormat: (OFConstantString *)format arguments: (va_list)arguments
{
    if (format == nil)
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    char *UTF8String;
    int UTF8StringLength =
      _OFVASPrintF(&UTF8String, format.UTF8String, arguments);
    if (UTF8StringLength == -1)
        @throw [OFInvalidFormatException exception];

    objc_autoreleasePoolPop(pool);

    @try {
        [self appendUTF8String: UTF8String length: UTF8StringLength];
    } @finally {
        free(UTF8String);
    }
}

- (void)insertString: (OFString *)string atIndex: (size_t)idx
{
    if (idx > _s->length)
        @throw [OFOutOfRangeException exception];

    if (_s->isUTF8)
        idx = _OFUTF8StringIndexToPosition(_s->cString, idx, _s->cStringLength);

    size_t UTF8StringLength = string.UTF8StringLength;

    size_t newCStringLength = _s->cStringLength + UTF8StringLength;
    _s->hasHash = false;
    _s->cString = OFResizeMemory(_s->cString, newCStringLength + 1, 1);

    void *pool = objc_autoreleasePoolPush();
    const char *UTF8String =
      [string insecureCStringWithEncoding: OFStringEncodingUTF8];

    OFMoveMemory(_s->cString + idx + UTF8StringLength, _s->cString + idx,
      _s->cStringLength - idx);
    OFMoveMemory(_s->cString + idx, UTF8String, UTF8StringLength);
    _s->cString[newCStringLength] = '\0';

    _s->cStringLength = newCStringLength;
    _s->length += string.length;

    if ([string isKindOfClass: [OFUTF8String class]] ||
      [string isKindOfClass: [OFMutableUTF8String class]]) {
        if (((OFMutableUTF8String *)string)->_s->isUTF8)
            _s->isUTF8 = true;

        if (((OFMutableUTF8String *)string)->_s->containsNull)
            _s->containsNull = true;
    } else {
        bool containsNull;

        switch (_OFUTF8StringCheck(UTF8String, UTF8StringLength, NULL,
          &containsNull)) {
        case 1:
            _s->isUTF8 = true;
            break;
        case -1:
            @throw [OFInvalidEncodingException exception];
        }

        if (containsNull)
            _s->containsNull = true;
    }

    objc_autoreleasePoolPop(pool);
}

- (void)deleteCharactersInRange: (OFRange)range
{
    size_t start = range.location;
    size_t end = OFEndOfRange(range);

    if (range.length > SIZE_MAX - range.location || end > _s->length)
        @throw [OFOutOfRangeException exception];

    if (_s->isUTF8) {
        start = _OFUTF8StringIndexToPosition(_s->cString, start,
          _s->cStringLength);
        end = _OFUTF8StringIndexToPosition(_s->cString, end, _s->cStringLength);
    }

    OFMoveMemory(_s->cString + start, _s->cString + end,
      _s->cStringLength - end);
    _s->hasHash = false;
    _s->length -= range.length;
    _s->cStringLength -= end - start;
    _s->cString[_s->cStringLength] = 0;

    if (_s->containsNull) {
        _s->containsNull = false;

        for (size_t i = 0; i < _s->cStringLength; i++)
            if (_s->cString[i] == '\0')
                _s->containsNull = true;
    }

    @try {
        _s->cString = OFResizeMemory(_s->cString, _s->cStringLength + 1, 1);
    } @catch (OFOutOfMemoryException *e) {
        /* We don't really care, as we only made it smaller */
    }
}

- (void)replaceCharactersInRange: (OFRange)range
                      withString: (OFString *)replacement
{
    size_t start = range.location;
    size_t end = OFEndOfRange(range);

    if (replacement == nil)
        @throw [OFInvalidArgumentException exception];

    if (range.length > SIZE_MAX - range.location || end > _s->length)
        @throw [OFOutOfRangeException exception];

    size_t newLength = _s->length - range.length + replacement.length;

    if (_s->isUTF8) {
        start = _OFUTF8StringIndexToPosition(_s->cString, start,
          _s->cStringLength);
        end = _OFUTF8StringIndexToPosition(_s->cString, end, _s->cStringLength);
    }

    size_t replacementLength = replacement.UTF8StringLength;
    size_t newCStringLength =
      _s->cStringLength - (end - start) + replacementLength;

    _s->hasHash = false;

    /*
     * If the new string is bigger, we need to resize it first so we can
     * OFMoveMemory() the rest of the string to the end.
     *
     * We must not resize the string if the new string is smaller, because then
     * we can't OFMoveMemory() the rest of the string forward as the rest is
     * lost due to the resize!
     */
    if (newCStringLength > _s->cStringLength)
        _s->cString = OFResizeMemory(_s->cString, newCStringLength + 1, 1);

    void *pool = objc_autoreleasePoolPush();
    const char *replacementString =
      [replacement insecureCStringWithEncoding: OFStringEncodingUTF8];

    OFMoveMemory(_s->cString + start + replacementLength, _s->cString + end,
      _s->cStringLength - end);
    OFMoveMemory(_s->cString + start, replacementString, replacementLength);
    _s->cString[newCStringLength] = '\0';

    /*
     * If the new string is smaller, we can safely resize it now as we're done
     * with OFMoveMemory().
     */
    if (newCStringLength < _s->cStringLength)
        _s->cString = OFResizeMemory(_s->cString, newCStringLength + 1, 1);

    _s->cStringLength = newCStringLength;
    _s->length = newLength;

    if ([replacement isKindOfClass: [OFUTF8String class]] ||
      [replacement isKindOfClass: [OFMutableUTF8String class]]) {
        if (((OFMutableUTF8String *)replacement)->_s->isUTF8)
            _s->isUTF8 = true;

        if (((OFMutableUTF8String *)replacement)->_s->containsNull)
            _s->containsNull = true;
    } else {
        bool containsNull;

        switch (_OFUTF8StringCheck(replacementString, replacementLength, NULL,
          &containsNull)) {
        case 1:
            _s->isUTF8 = true;
            break;
        case -1:
            @throw [OFInvalidEncodingException exception];
        }

        if (containsNull)
            _s->containsNull = containsNull;
    }

    if (_s->containsNull) {
        _s->containsNull = false;

        for (size_t i = 0; i < _s->cStringLength; i++)
            if (_s->cString[i] == '\0')
                _s->containsNull = true;
    }

    objc_autoreleasePoolPop(pool);
}

- (void)replaceOccurrencesOfString: (OFString *)string
                        withString: (OFString *)replacement
                           options: (int)options
                             range: (OFRange)range
{
    if (string.length == 0 || replacement == nil)
        @throw [OFInvalidArgumentException exception];

    if (OFEndOfRange(range) > self.length)
        @throw [OFOutOfRangeException exception];

    if (_s->isUTF8) {
        range.location = _OFUTF8StringIndexToPosition(_s->cString,
          range.location, _s->cStringLength);
        range.length = _OFUTF8StringIndexToPosition(
          _s->cString + range.location, range.length,
          _s->cStringLength - range.location);
    }

    if (string.UTF8StringLength > range.length)
        return;

    char *newCString = NULL;
    size_t newCStringLength = 0;
    size_t newLength = _s->length;
    size_t last = 0;

    void *pool = objc_autoreleasePoolPush();

    const char *searchString =
      [string insecureCStringWithEncoding: OFStringEncodingUTF8];
    size_t searchLength = string.UTF8StringLength;
    const char *replacementString =
      [replacement insecureCStringWithEncoding: OFStringEncodingUTF8];
    size_t replacementLength = replacement.UTF8StringLength;

    for (size_t i = range.location; i <= OFEndOfRange(range) - searchLength;
      i++) {
        if (OFCompareMemory(_s->cString + i, searchString, searchLength) !=
          OFOrderedSame)
            continue;

        @try {
            newCString = OFResizeMemory(newCString,
              newCStringLength + i - last + replacementLength + 1, 1);
        } @catch (id e) {
            OFFreeMemory(newCString);
            @throw e;
        }
        OFCopyMemory(newCString + newCStringLength, _s->cString + last,
          i - last);
        OFCopyMemory(newCString + newCStringLength + i - last,
          replacementString, replacementLength);

        newCStringLength += i - last + replacementLength;
        newLength = newLength - string.length + replacement.length;

        i += searchLength - 1;
        last = i + 1;
    }

    @try {
        newCString = OFResizeMemory(newCString,
          newCStringLength + _s->cStringLength - last + 1, 1);
    } @catch (id e) {
        OFFreeMemory(newCString);
        @throw e;
    }
    OFCopyMemory(newCString + newCStringLength, _s->cString + last,
      _s->cStringLength - last);
    newCStringLength += _s->cStringLength - last;
    newCString[newCStringLength] = 0;

    OFFreeMemory(_s->cString);
    _s->hasHash = false;
    _s->cString = newCString;
    _s->cStringLength = newCStringLength;
    _s->length = newLength;

    if ([replacement isKindOfClass: [OFUTF8String class]] ||
      [replacement isKindOfClass: [OFMutableUTF8String class]]) {
        if (((OFMutableUTF8String *)replacement)->_s->isUTF8)
            _s->isUTF8 = true;

        if (((OFMutableUTF8String *)replacement)->_s->containsNull)
            _s->containsNull = true;
    } else {
        bool containsNull;

        switch (_OFUTF8StringCheck(replacementString, replacementLength, NULL,
          &containsNull)) {
        case 1:
            _s->isUTF8 = true;
            break;
        case -1:
            @throw [OFInvalidEncodingException exception];
        }

        if (containsNull)
            _s->containsNull = true;
    }

    if (_s->containsNull) {
        _s->containsNull = false;

        for (size_t i = 0; i < _s->cStringLength; i++)
            if (_s->cString[i] == '\0')
                _s->containsNull = true;
    }

    objc_autoreleasePoolPop(pool);
}

- (void)deleteLeadingWhitespaces
{
    size_t i;
    for (i = 0; i < _s->cStringLength; i++)
        if (!OFASCIIIsSpace(_s->cString[i]))
            break;

    _s->hasHash = false;
    _s->cStringLength -= i;
    _s->length -= i;

    OFMoveMemory(_s->cString, _s->cString + i, _s->cStringLength);
    _s->cString[_s->cStringLength] = '\0';

    @try {
        _s->cString = OFResizeMemory(_s->cString, _s->cStringLength + 1, 1);
    } @catch (OFOutOfMemoryException *e) {
        /* We don't really care, as we only made it smaller */
    }
}

- (void)deleteTrailingWhitespaces
{
    if (_s->cStringLength == 0)
        return;

    _s->hasHash = false;

    size_t delete = 0;
    for (char *iter = _s->cString + _s->cStringLength - 1; iter >= _s->cString;
      iter--) {
        if (!OFASCIIIsSpace(*iter))
            break;

        *iter = '\0';
        delete++;
    }

    _s->cStringLength -= delete;
    _s->length -= delete;

    @try {
        _s->cString = OFResizeMemory(_s->cString, _s->cStringLength + 1, 1);
    } @catch (OFOutOfMemoryException *e) {
        /* We don't really care, as we only made it smaller */
    }
}

- (void)deleteEnclosingWhitespaces
{
    if (_s->cStringLength == 0)
        return;

    _s->hasHash = false;

    size_t delete = 0;
    for (char *iter = _s->cString + _s->cStringLength - 1; iter >= _s->cString;
      iter--) {
        if (!OFASCIIIsSpace(*iter))
            break;

        *iter = '\0';
        delete++;
    }

    _s->cStringLength -= delete;
    _s->length -= delete;

    size_t i;
    for (i = 0; i < _s->cStringLength; i++)
        if (!OFASCIIIsSpace(_s->cString[i]))
            break;

    _s->cStringLength -= i;
    _s->length -= i;

    OFMoveMemory(_s->cString, _s->cString + i, _s->cStringLength);
    _s->cString[_s->cStringLength] = '\0';

    @try {
        _s->cString = OFResizeMemory(_s->cString, _s->cStringLength + 1, 1);
    } @catch (OFOutOfMemoryException *e) {
        /* We don't really care, as we only made it smaller */
    }
}

- (void)makeImmutable
{
    object_setClass(self, [OFUTF8String class]);
}
@end
