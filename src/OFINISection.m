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

#import "OFINISection.h"
#import "OFINISection+Private.h"
#import "OFArray.h"
#import "OFCharacterSet.h"
#import "OFData.h"
#import "OFStream.h"
#import "OFString.h"

#import "OFInvalidArgumentException.h"
#import "OFInvalidFormatException.h"

@interface OFINISectionPair: OFObject
{
@public
    OFString *_key, *_value;
}
@end

@interface OFINISectionComment: OFObject
{
@public
    OFString *_comment;
}
@end

static OFCharacterSet *needsEscapeCharacterSet;

static OFString *
escapeString(OFString *string)
{
    if (![string hasPrefix: @" "] && ![string hasSuffix: @" "] &&
      ![string hasPrefix: @"\t"] && ![string hasSuffix: @"\t"] &&
      [string rangeOfCharacterFromSet: needsEscapeCharacterSet].location ==
      OFNotFound)
        return string;

    OFMutableString *mutableString = objc_autorelease([string mutableCopy]);

    [mutableString replaceOccurrencesOfString: @"\\" withString: @"\\\\"];
    [mutableString replaceOccurrencesOfString: @"\f" withString: @"\\f"];
    [mutableString replaceOccurrencesOfString: @"\r" withString: @"\\r"];
    [mutableString replaceOccurrencesOfString: @"\n" withString: @"\\n"];
    [mutableString replaceOccurrencesOfString: @"\"" withString: @"\\\""];

    [mutableString insertString: @"\"" atIndex: 0];
    [mutableString appendString: @"\""];

    [mutableString makeImmutable];

    return mutableString;
}

@implementation OFINISectionPair
- (void)dealloc
{
    objc_release(_key);
    objc_release(_value);

    [super dealloc];
}

- (OFString *)description
{
    return [OFString stringWithFormat: @"%@ = %@", _key, _value];
}
@end

@implementation OFINISectionComment
- (void)dealloc
{
    objc_release(_comment);

    [super dealloc];
}

- (OFString *)description
{
    return objc_autoreleaseReturnValue([_comment copy]);
}
@end

@implementation OFINISection
@synthesize name = _name;

+ (void)initialize
{
    if (self != [OFINISection class])
        return;

    needsEscapeCharacterSet = [[OFCharacterSet alloc]
      initWithCharactersInString: @"\r\n\f\"\\=;#"];
}

- (instancetype)of_initWithName: (OFString *)name
{
    self = [super init];

    @try {
        _name = [name copy];
        _lines = [[OFMutableArray alloc] init];
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (instancetype)init
{
    OF_INVALID_INIT_METHOD
}

- (void)dealloc
{
    objc_release(_name);
    objc_release(_lines);

    [super dealloc];
}

static void
parseQuoted(const char **cString, const char **start, size_t *length)
{
    (*cString)++;
    *start = *cString;

    bool inEscape = false;
    while (**cString != '\0') {
        if (inEscape)
            inEscape = false;
        else {
            if (**cString == '\\')
                inEscape = true;
            else if (**cString == '"')
                break;
        }
        (*cString)++;
    }
    if (**cString == '\0')
        @throw [OFInvalidFormatException exception];

    *length = *cString - *start;

    (*cString)++;

    while (OFASCIIIsSpace(**cString))
        (*cString)++;
}

static void
unescapeMutableString(OFMutableString *string)
{
    OFMutableData *data = [OFMutableData data];
    const char *UTF8String = string.UTF8String;
    size_t UTF8StringLength = string.UTF8StringLength;

    bool inEscape = false;
    for (size_t i = 0; i < UTF8StringLength; i++) {
        if (inEscape) {
            switch (UTF8String[i]) {
            case 'f':
                [data addItem: "\f"];
                break;
            case 'r':
                [data addItem: "\r"];
                break;
            case 'n':
                [data addItem: "\n"];
                break;
            default:
                [data addItem: &UTF8String[i]];
                break;
            }

            inEscape = false;
        } else {
            if (UTF8String[i] == '\\')
                inEscape = true;
            else
                [data addItem: &UTF8String[i]];
        }
    }
    [data addItem: ""];

    [string deleteCharactersInRange: OFMakeRange(0, string.length)];
    [string appendUTF8String: data.items];
}

- (void)of_parseLine: (OFString *)line
{
    void *pool = objc_autoreleasePoolPush();
    const char *cString = line.UTF8String;

    while (OFASCIIIsSpace(*cString))
        cString++;

    if (*cString == ';' || *cString == '#') {
        OFINISectionComment *comment =
          objc_autorelease([[OFINISectionComment alloc] init]);
        comment->_comment = [line copy];
        [_lines addObject: comment];

        objc_autoreleasePoolPop(pool);

        return;
    }

    const char *keyStart;
    size_t keyLength;
    bool keyIsQuoted = false;
    if (*cString == '"') {
        keyIsQuoted = true;
        parseQuoted(&cString, &keyStart, &keyLength);
    } else {
        keyStart = cString;

        while (*cString != '=' && *cString != '\0')
            cString++;

        keyLength = cString - keyStart;
    }

    if (*cString != '=')
        @throw [OFInvalidFormatException exception];
    cString++;

    while (OFASCIIIsSpace(*cString))
        cString++;

    const char *valueStart;
    size_t valueLength;
    bool valueIsQuoted = false;
    if (*cString == '"') {
        valueIsQuoted = true;
        parseQuoted(&cString, &valueStart, &valueLength);
    } else {
        valueStart = cString;

        while (*cString != '\0')
            cString++;

        valueLength = cString - valueStart;
    }

    while (*cString != '\0') {
        if (!OFASCIIIsSpace(*cString))
            @throw [OFInvalidFormatException exception];

        cString++;
    }

    OFMutableString *key =
      [OFMutableString stringWithUTF8String: keyStart length: keyLength];
    OFMutableString *value =
      [OFMutableString stringWithUTF8String: valueStart length: valueLength];

    if (keyIsQuoted)
        unescapeMutableString(key);
    else
        [key deleteEnclosingWhitespaces];

    if (valueIsQuoted)
        unescapeMutableString(value);
    else
        [value deleteEnclosingWhitespaces];

    [key makeImmutable];
    [value makeImmutable];

    OFINISectionPair *pair = objc_autorelease([[OFINISectionPair alloc] init]);
    pair->_key = [key copy];
    pair->_value = [value copy];
    [_lines addObject: pair];

    objc_autoreleasePoolPop(pool);
}

- (OFArray OF_GENERIC(OFString *) *)allKeys
{
    OFMutableArray *ret = [OFMutableArray arrayWithCapacity: _lines.count];

    for (id line in _lines) {
        if (![line isKindOfClass: [OFINISectionPair class]])
            continue;

        [ret addObject: ((OFINISectionPair *)line)->_key];
    }

    [ret makeImmutable];

    return ret;
}

- (OFString *)stringValueForKey: (OFString *)key
{
    return [self stringValueForKey: key defaultValue: nil];
}

- (OFString *)stringValueForKey: (OFString *)key
                   defaultValue: (OFString *)defaultValue
{
    for (id line in _lines) {
        if (![line isKindOfClass: [OFINISectionPair class]])
            continue;

        OFINISectionPair *pair = line;

        if ([pair->_key isEqual: key])
            return objc_autoreleaseReturnValue([pair->_value copy]);
    }

    return defaultValue;
}

- (long long)longLongValueForKey: (OFString *)key
                    defaultValue: (long long)defaultValue
{
    void *pool = objc_autoreleasePoolPush();
    OFString *value = [self stringValueForKey: key defaultValue: nil];

    long long ret;
    if (value != nil)
        ret = [value longLongValueWithBase: 0];
    else
        ret = defaultValue;

    objc_autoreleasePoolPop(pool);

    return ret;
}

- (unsigned long long)
  unsignedLongLongValueForKey: (OFString *)key
                 defaultValue: (unsigned long long)defaultValue
{
    void *pool = objc_autoreleasePoolPush();
    OFString *value = [self stringValueForKey: key defaultValue: nil];

    unsigned long long ret;
    if (value != nil)
        ret = [value unsignedLongLongValueWithBase: 0];
    else
        ret = defaultValue;

    objc_autoreleasePoolPop(pool);

    return ret;
}

- (bool)boolValueForKey: (OFString *)key defaultValue: (bool)defaultValue
{
    void *pool = objc_autoreleasePoolPush();
    OFString *value = [self stringValueForKey: key defaultValue: nil];

    bool ret;
    if (value != nil) {
        if ([value isEqual: @"true"])
            ret = true;
        else if ([value isEqual: @"false"])
            ret = false;
        else
            @throw [OFInvalidFormatException exception];
    } else
        ret = defaultValue;

    objc_autoreleasePoolPop(pool);

    return ret;
}

- (float)floatValueForKey: (OFString *)key defaultValue: (float)defaultValue
{
    void *pool = objc_autoreleasePoolPush();
    OFString *value = [self stringValueForKey: key defaultValue: nil];

    float ret;
    if (value != nil)
        ret = value.floatValue;
    else
        ret = defaultValue;

    objc_autoreleasePoolPop(pool);

    return ret;
}

- (double)doubleValueForKey: (OFString *)key defaultValue: (double)defaultValue
{
    void *pool = objc_autoreleasePoolPush();
    OFString *value = [self stringValueForKey: key defaultValue: nil];

    double ret;
    if (value != nil)
        ret = value.doubleValue;
    else
        ret = defaultValue;

    objc_autoreleasePoolPop(pool);

    return ret;
}

- (OFArray OF_GENERIC(OFString *) *)arrayValueForKey: (OFString *)key
{
    OFMutableArray *ret = [OFMutableArray array];
    void *pool = objc_autoreleasePoolPush();

    for (id line in _lines) {
        if (![line isKindOfClass: [OFINISectionPair class]])
            continue;

        OFINISectionPair *pair = line;

        if ([pair->_key isEqual: key])
            [ret addObject: objc_autorelease([pair->_value copy])];
    }

    objc_autoreleasePoolPop(pool);

    [ret makeImmutable];

    return ret;
}

- (void)setStringValue: (OFString *)string forKey: (OFString *)key
{
    void *pool = objc_autoreleasePoolPush();

    for (id line in _lines) {
        if (![line isKindOfClass: [OFINISectionPair class]])
            continue;

        OFINISectionPair *pair = line;

        if ([pair->_key isEqual: key]) {
            OFString *old = pair->_value;
            pair->_value = [string copy];
            objc_release(old);

            objc_autoreleasePoolPop(pool);

            return;
        }
    }

    OFINISectionPair *pair = objc_autorelease([[OFINISectionPair alloc] init]);
    pair->_key = nil;
    pair->_value = nil;

    @try {
        pair->_key = [key copy];
        pair->_value = [string copy];
        [_lines addObject: pair];
    } @catch (id e) {
        objc_release(pair->_key);
        objc_release(pair->_value);

        @throw e;
    }

    objc_autoreleasePoolPop(pool);
}

- (void)setLongLongValue: (long long)longLongValue forKey: (OFString *)key
{
    void *pool = objc_autoreleasePoolPush();

    [self setStringValue: [OFString stringWithFormat: @"%lld", longLongValue]
                  forKey: key];

    objc_autoreleasePoolPop(pool);
}

- (void)setUnsignedLongLongValue: (unsigned long long)unsignedLongLongValue
                          forKey: (OFString *)key
{
    void *pool = objc_autoreleasePoolPush();

    [self setStringValue: [OFString stringWithFormat: @"%llu",
                                                      unsignedLongLongValue]
                  forKey: key];

    objc_autoreleasePoolPop(pool);
}

- (void)setBoolValue: (bool)boolValue forKey: (OFString *)key
{
    [self setStringValue: (boolValue ? @"true" : @"false") forKey: key];
}

- (void)setFloatValue: (float)floatValue forKey: (OFString *)key
{
    void *pool = objc_autoreleasePoolPush();

    [self setStringValue: [OFString stringWithFormat: @"%g", floatValue]
                  forKey: key];

    objc_autoreleasePoolPop(pool);
}

- (void)setDoubleValue: (double)doubleValue forKey: (OFString *)key
{
    void *pool = objc_autoreleasePoolPush();

    [self setStringValue: [OFString stringWithFormat: @"%g", doubleValue]
                  forKey: key];

    objc_autoreleasePoolPop(pool);
}

- (void)setArrayValue: (OFArray OF_GENERIC(OFString *) *)arrayValue
               forKey: (OFString *)key
{
    if (arrayValue.count == 0) {
        [self removeValueForKey: key];
        return;
    }

    void *pool = objc_autoreleasePoolPush();
    OFMutableArray *pairs =
      [OFMutableArray arrayWithCapacity: arrayValue.count];

    for (OFString *string in arrayValue) {
        if (![string isKindOfClass: [OFString class]])
            @throw [OFInvalidArgumentException exception];

        OFINISectionPair *pair =
          objc_autorelease([[OFINISectionPair alloc] init]);
        pair->_key = [key copy];
        pair->_value = [string copy];

        [pairs addObject: pair];
    }

    id const *lines = _lines.objects;
    size_t count = _lines.count;
    bool replaced = false;

    for (size_t i = 0; i < count; i++) {
        if (![lines[i] isKindOfClass: [OFINISectionPair class]])
            continue;

        OFINISectionPair *pair = lines[i];

        if ([pair->_key isEqual: key]) {
            if (!replaced) {
                [_lines replaceObjectsInRange: OFMakeRange(i, 1)
                         withObjectsFromArray: pairs];

                replaced = true;
                /* Continue after inserted pairs */
                i += arrayValue.count - 1;
            } else {
                [_lines removeObjectAtIndex: i];
                i--; /* Continue at same position */
            }

            lines = _lines.objects;
            count = _lines.count;

            continue;
        }
    }

    if (!replaced)
        [_lines addObjectsFromArray: pairs];

    objc_autoreleasePoolPop(pool);
}

- (void)removeValueForKey: (OFString *)key
{
    void *pool = objc_autoreleasePoolPush();
    id const *lines = _lines.objects;
    size_t count = _lines.count;

    for (size_t i = 0; i < count; i++) {
        if (![lines[i] isKindOfClass: [OFINISectionPair class]])
            continue;

        OFINISectionPair *pair = lines[i];

        if ([pair->_key isEqual: key]) {
            [_lines removeObjectAtIndex: i];

            lines = _lines.objects;
            count = _lines.count;

            i--; /* Continue at same position */
            continue;
        }
    }

    objc_autoreleasePoolPop(pool);
}

- (bool)of_writeToStream: (OFStream *)stream first: (bool)first
{
    if (_lines.count == 0)
        return false;

    if (_name.length > 0) {
        if (first)
            [stream writeFormat: @"[%@]\r\n", _name];
        else
            [stream writeFormat: @"\r\n[%@]\r\n", _name];
    }

    for (id line in _lines) {
        if ([line isKindOfClass: [OFINISectionComment class]]) {
            OFINISectionComment *comment = line;
            [stream writeFormat: @"%@\r\n", comment->_comment];
        } else if ([line isKindOfClass: [OFINISectionPair class]]) {
            OFINISectionPair *pair = line;
            [stream writeFormat: @"%@=%@\r\n",
              escapeString(pair->_key), escapeString(pair->_value)];
        } else
            @throw [OFInvalidArgumentException exception];
    }

    return true;
}

- (OFString *)description
{
    return [OFString stringWithFormat: @"<%@ \"%@\": %@>",
                                       self.class, _name, _lines];
}
@end
