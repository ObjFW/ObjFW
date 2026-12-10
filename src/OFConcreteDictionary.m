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

#import "OFConcreteDictionary.h"
#import "OFArray.h"
#import "OFConcreteMutableDictionary.h"
#import "OFMapTable+Private.h"
#import "OFMapTable.h"
#import "OFString.h"

#import "OFEnumerationMutationException.h"
#import "OFInvalidArgumentException.h"
#import "OFInvalidFormatException.h"

static void *
copy(void *object)
{
    return [(id)object copy];
}

static unsigned long
hash(void *object)
{
    return [(id)object hash];
}

static bool
equal(void *object1, void *object2)
{
    return [(id)object1 isEqual: (id)object2];
}

static const OFMapTableFunctions keyFunctions = {
    .retain = copy,
    .release = (void (*)(void *))objc_release,
    .hash = hash,
    .equal = equal
};
static const OFMapTableFunctions objectFunctions = {
    .retain = (void *(*)(void *))objc_retain,
    .release = (void (*)(void *))objc_release,
    .hash = hash,
    .equal = equal
};

@implementation OFConcreteDictionary
- (instancetype)init
{
    return [self initWithCapacity: 0];
}

- (instancetype)initWithCapacity: (size_t)capacity
{
    self = [super init];

    @try {
        _mapTable = [[OFMapTable alloc] initWithKeyFunctions: keyFunctions
                                             objectFunctions: objectFunctions
                                                    capacity: capacity];
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (instancetype)initWithDictionary: (OFDictionary *)dictionary
{
    size_t count;

    if ([dictionary isKindOfClass: [OFConcreteDictionary class]] ||
      [dictionary isKindOfClass: [OFConcreteMutableDictionary class]]) {
        self = [super init];

        @try {
            _mapTable = [((OFConcreteDictionary *)dictionary)->_mapTable copy];
        } @catch (id e) {
            objc_release(self);
            @throw e;
        }

        return self;
    }

    @try {
        if (dictionary == nil)
            @throw [OFInvalidArgumentException exception];

        count = dictionary.count;
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    self = [self initWithCapacity: count];

    @try {
        void *pool = objc_autoreleasePoolPush();

        OFEnumerator *keyEnumerator = [dictionary keyEnumerator];
        OFEnumerator *objectEnumerator = [dictionary objectEnumerator];
        id key, object;
        while ((key = [keyEnumerator nextObject]) != nil &&
          (object = [objectEnumerator nextObject]) != nil)
            [_mapTable setObject: object forKey: key];

        objc_autoreleasePoolPop(pool);
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (instancetype)initWithObject: (id)object forKey: (id)key
{
    self = [self initWithCapacity: 1];

    @try {
        [_mapTable setObject: object forKey: key];
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (instancetype)initWithObjects: (id const *)objects
                        forKeys: (id const *)keys
                          count: (size_t)count
{
    self = [self initWithCapacity: count];

    @try {
        for (size_t i = 0; i < count; i++)
            [_mapTable setObject: objects[i] forKey: keys[i]];
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (instancetype)initWithKey: (id)firstKey arguments: (va_list)arguments
{
    self = [super init];

    @try {
        if (firstKey == nil)
            @throw [OFInvalidArgumentException exception];

        va_list argumentsCopy;
        va_copy(argumentsCopy, arguments);
        id key = firstKey;

        id object;
        if ((object = va_arg(arguments, id)) == nil) {
            va_end(argumentsCopy);
            @throw [OFInvalidArgumentException exception];
        }

        size_t count = 1;
        for (; va_arg(argumentsCopy, id) != nil; count++);
        va_end(argumentsCopy);

        if (count % 2 != 0)
            @throw [OFInvalidArgumentException exception];

        count /= 2;

        _mapTable = [[OFMapTable alloc] initWithKeyFunctions: keyFunctions
                                             objectFunctions: objectFunctions
                                                    capacity: count];

        [_mapTable setObject: object forKey: key];

        for (size_t i = 1; i < count; i++) {
            key = va_arg(arguments, id);
            object = va_arg(arguments, id);

            if (key == nil || object == nil)
                @throw [OFInvalidArgumentException exception];

            [_mapTable setObject: object forKey: key];
        }
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    objc_release(_mapTable);

    [super dealloc];
}

- (id)objectForKey: (id)key
{
    return [_mapTable objectForKey: key];
}

- (size_t)count
{
    return _mapTable.count;
}

- (bool)isEqual: (id)object
{
    if (object == self)
        return true;

    if (![object isKindOfClass: [OFConcreteDictionary class]] &&
      ![object isKindOfClass: [OFConcreteMutableDictionary class]])
        return [super isEqual: object];

    return [((OFConcreteDictionary *)object)->_mapTable isEqual: _mapTable];
}

- (bool)containsObject: (id)object
{
    return [_mapTable containsObject: object];
}

- (bool)containsObjectIdenticalTo: (id)object
{
    return [_mapTable containsObjectIdenticalTo: object];
}

- (OFArray *)allKeys
{
    size_t count = _mapTable.count;
    id *keys = OFAllocMemory(count, sizeof(*keys));

    OFArray *ret;
    @try {
        void *pool = objc_autoreleasePoolPush();

        OFMapTableEnumerator *enumerator = [_mapTable keyEnumerator];
        void **keyPtr;
        size_t i = 0;
        while ((keyPtr = [enumerator nextObject]) != NULL) {
            OFAssert(i < count);

            keys[i++] = (id)*keyPtr;
        }

        objc_autoreleasePoolPop(pool);

        ret = [OFArray arrayWithObjects: keys count: count];
    } @finally {
        OFFreeMemory(keys);
    }

    return ret;
}

- (OFArray *)allObjects
{
    size_t count = _mapTable.count;
    id *objects = OFAllocMemory(count, sizeof(*objects));

    OFArray *ret;
    @try {
        void *pool = objc_autoreleasePoolPush();

        OFMapTableEnumerator *enumerator = [_mapTable objectEnumerator];
        void **objectPtr;
        size_t i = 0;
        while ((objectPtr = [enumerator nextObject]) != NULL) {
            OFAssert(i < count);

            objects[i++] = (id)*objectPtr;
        }

        objc_autoreleasePoolPop(pool);

        ret = [OFArray arrayWithObjects: objects count: count];
    } @finally {
        OFFreeMemory(objects);
    }

    return ret;
}

- (OFEnumerator *)keyEnumerator
{
    return objc_autoreleaseReturnValue([[OFMapTableEnumeratorWrapper alloc]
      initWithEnumerator: [_mapTable keyEnumerator]
                  object: self]);
}

- (OFEnumerator *)objectEnumerator
{
    return objc_autoreleaseReturnValue([[OFMapTableEnumeratorWrapper alloc]
      initWithEnumerator: [_mapTable objectEnumerator]
                  object: self]);
}

- (int)countByEnumeratingWithState: (OFFastEnumerationState *)state
                           objects: (id *)objects
                             count: (int)count
{
    return [_mapTable countByEnumeratingWithState: state
                                          objects: objects
                                            count: count];
}

#ifdef OF_HAVE_BLOCKS
- (void)enumerateKeysAndObjectsUsingBlock: (OFDictionaryEnumerationBlock)block
{
    @try {
        [_mapTable enumerateKeysAndObjectsUsingBlock:
          ^ (void *key, void *object, bool *stop) {
            block(key, object, stop);
        }];
    } @catch (OFEnumerationMutationException *e) {
        @throw [OFEnumerationMutationException exceptionWithObject: self];
    }
}
#endif

- (unsigned long)hash
{
    return _mapTable.hash;
}
@end
