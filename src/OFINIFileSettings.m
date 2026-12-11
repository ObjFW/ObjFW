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

#import "OFINIFileSettings.h"
#import "OFArray.h"
#import "OFINIFile.h"
#import "OFIRI.h"
#import "OFString.h"
#import "OFSystemInfo.h"

@implementation OFINIFileSettings
- (instancetype)initWithApplicationName: (OFString *)applicationName
{
    self = [super initWithApplicationName: applicationName];

    @try {
        void *pool = objc_autoreleasePoolPush();

        OFString *fileName = [applicationName stringByAppendingString: @".ini"];
        _fileIRI = [[[OFSystemInfo userConfigIRI]
          IRIByAppendingPathComponent: fileName] copy];
        _INIFile = [[OFINIFile alloc] initWithIRI: _fileIRI];

        objc_autoreleasePoolPop(pool);
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    objc_release(_fileIRI);
    objc_release(_INIFile);

    [super dealloc];
}

- (void)of_getSection: (OFString **)section
               andKey: (OFString **)key
              forPath: (OFString *)path OF_DIRECT
{
    size_t pos = [path rangeOfString: @"."
                             options: OFStringSearchBackwards].location;

    if (pos == OFNotFound) {
        *section = @"";
        *key = path;
        return;
    }

    *section = [path substringToIndex: pos];
    *key = [path substringFromIndex: pos + 1];
}

- (void)setString: (OFString *)string forPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    OFString *section, *key;
    [self of_getSection: &section andKey: &key forPath: path];

    [[_INIFile sectionForName: section] setStringValue: string forKey: key];

    objc_autoreleasePoolPop(pool);
}

- (void)setLongLong: (long long)longLong forPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    OFString *section, *key;
    [self of_getSection: &section andKey: &key forPath: path];

    [[_INIFile sectionForName: section] setLongLongValue: longLong
                       forKey: key];

    objc_autoreleasePoolPop(pool);
}

- (void)setUnsignedLongLong: (unsigned long long)unsignedLongLong
                    forPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    OFString *section, *key;
    [self of_getSection: &section andKey: &key forPath: path];

    [[_INIFile sectionForName: section]
      setUnsignedLongLongValue: unsignedLongLong forKey: key];

    objc_autoreleasePoolPop(pool);
}

- (void)setBool: (bool)bool_ forPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    OFString *section, *key;
    [self of_getSection: &section andKey: &key forPath: path];

    [[_INIFile sectionForName: section] setBoolValue: bool_ forKey: key];

    objc_autoreleasePoolPop(pool);
}

- (void)setFloat: (float)float_ forPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    OFString *section, *key;
    [self of_getSection: &section andKey: &key forPath: path];

    [[_INIFile sectionForName: section] setFloatValue: float_ forKey: key];

    objc_autoreleasePoolPop(pool);
}

- (void)setDouble: (double)double_ forPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    OFString *section, *key;
    [self of_getSection: &section andKey: &key forPath: path];

    [[_INIFile sectionForName: section] setDoubleValue: double_ forKey: key];

    objc_autoreleasePoolPop(pool);
}

- (void)setStringArray: (OFArray OF_GENERIC(OFString *) *)array
               forPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    OFString *section, *key;
    [self of_getSection: &section andKey: &key forPath: path];

    [[_INIFile sectionForName: section] setArrayValue: array forKey: key];

    objc_autoreleasePoolPop(pool);
}

- (OFString *)stringForPath: (OFString *)path
               defaultValue: (OFString *)defaultValue
{
    void *pool = objc_autoreleasePoolPush();

    OFString *section, *key;
    [self of_getSection: &section andKey: &key forPath: path];

    OFString *ret = objc_retain([[_INIFile sectionForName: section]
      stringValueForKey: key defaultValue: defaultValue]);

    objc_autoreleasePoolPop(pool);

    return objc_autoreleaseReturnValue(ret);
}

- (long long)longLongForPath: (OFString *)path
                defaultValue: (long long)defaultValue
{
    void *pool = objc_autoreleasePoolPush();

    OFString *section, *key;
    [self of_getSection: &section andKey: &key forPath: path];

    long long ret = [[_INIFile sectionForName: section]
      longLongValueForKey: key defaultValue: defaultValue];

    objc_autoreleasePoolPop(pool);

    return ret;
}

- (unsigned long long)unsignedLongLongForPath: (OFString *)path
                                 defaultValue: (unsigned long long)defaultValue
{
    void *pool = objc_autoreleasePoolPush();

    OFString *section, *key;
    [self of_getSection: &section andKey: &key forPath: path];

    unsigned long long ret = [[_INIFile sectionForName: section]
      unsignedLongLongValueForKey: key defaultValue: defaultValue];

    objc_autoreleasePoolPop(pool);

    return ret;
}

- (bool)boolForPath: (OFString *)path defaultValue: (bool)defaultValue
{
    void *pool = objc_autoreleasePoolPush();

    OFString *section, *key;
    [self of_getSection: &section andKey: &key forPath: path];
    bool ret = [[_INIFile sectionForName: section]
      boolValueForKey: key defaultValue: defaultValue];

    objc_autoreleasePoolPop(pool);

    return ret;
}

- (float)floatForPath: (OFString *)path defaultValue: (float)defaultValue
{
    void *pool = objc_autoreleasePoolPush();

    OFString *section, *key;
    [self of_getSection: &section andKey: &key forPath: path];

    float ret = [[_INIFile sectionForName: section]
      floatValueForKey: key defaultValue: defaultValue];

    objc_autoreleasePoolPop(pool);

    return ret;
}

- (double)doubleForPath: (OFString *)path defaultValue: (double)defaultValue
{
    void *pool = objc_autoreleasePoolPush();

    OFString *section, *key;
    [self of_getSection: &section andKey: &key forPath: path];

    double ret = [[_INIFile sectionForName: section]
      doubleValueForKey: key defaultValue: defaultValue];

    objc_autoreleasePoolPop(pool);

    return ret;
}

- (OFArray OF_GENERIC(OFString *) *)stringArrayForPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    OFString *section, *key;
    [self of_getSection: &section andKey: &key forPath: path];

    OFArray *ret = objc_retain(
      [[_INIFile sectionForName: section] arrayValueForKey: key]);

    objc_autoreleasePoolPop(pool);

    return objc_autoreleaseReturnValue(ret);
}

- (void)removeValueForPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    OFString *section, *key;
    [self of_getSection: &section andKey: &key forPath: path];

    [[_INIFile sectionForName: section] removeValueForKey: key];

    objc_autoreleasePoolPop(pool);
}

- (void)save
{
    [_INIFile writeToIRI: _fileIRI];
}
@end
