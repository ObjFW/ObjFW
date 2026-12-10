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

#import "OFConcreteMutableArray.h"
#import "OFConcreteArray.h"
#import "OFArray+Private.h"
#import "OFData.h"
#import "OFIndexSet.h"
#import "OFIndexSet+Private.h"

#import "OFEnumerationMutationException.h"
#import "OFInvalidArgumentException.h"
#import "OFOutOfRangeException.h"

@implementation OFConcreteMutableArray
+ (void)initialize
{
    if (self == [OFConcreteMutableArray class])
        [self inheritMethodsFromClass: [OFConcreteArray class]];
}

- (instancetype)initWithCapacity: (size_t)capacity
{
    self = [super init];

    @try {
        _array = [[OFMutableData alloc] initWithItemSize: sizeof(id)
                                                capacity: capacity];
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)addObject: (id)object
{
    if (object == nil || object == self)
        @throw [OFInvalidArgumentException exception];

    [_array addItem: &object];
    objc_retain(object);

    _mutations++;
}

- (void)insertObject: (id)object atIndex: (size_t)idx
{
    if (object == nil || object == self)
        @throw [OFInvalidArgumentException exception];

    [_array insertItem: &object atIndex: idx];

    objc_retain(object);

    _mutations++;
}

- (void)insertObjectsFromArray: (OFArray *)array atIndex: (size_t)idx
{
    id const *objects = array.objects;
    size_t count = array.count;
    bool containsSelf = false;

    for (size_t i = 0; i < count; i++) {
        objc_retain(objects[i]);

        if (objects[i] == self)
            containsSelf = true;
    }

    @try {
        if (containsSelf)
            @throw [OFInvalidArgumentException exception];

        [_array insertItems: objects atIndex: idx count: count];
    } @catch (id e) {
        for (size_t i = 0; i < count; i++)
            objc_release(objects[i]);

        @throw e;
    }

    _mutations++;
}

- (void)insertObjects: (OFArray *)array atIndexes: (OFIndexSet *)indexes
{
    id const *objects = array.objects;
    size_t count = array.count;
    bool containsSelf = false;

    if (indexes.count != count)
        @throw [OFOutOfRangeException exception];

    for (size_t i = 0; i < count; i++) {
        objc_retain(objects[i]);

        if (objects[i] == self)
            containsSelf = true;
    }

    @try {
        if (containsSelf)
            @throw [OFInvalidArgumentException exception];

        [_array insertItems: objects atIndexes: indexes];
    } @catch (id e) {
        for (size_t i = 0; i < count; i++)
            objc_release(objects[i]);

        @throw e;
    }

    _mutations++;
}

- (void)replaceObject: (id)oldObject withObject: (id)newObject
{
    if (oldObject == nil || newObject == nil || newObject == self)
        @throw [OFInvalidArgumentException exception];

    id *objects = _array.mutableItems;
    size_t count = _array.count;

    for (size_t i = 0; i < count; i++) {
        if ([objects[i] isEqual: oldObject]) {
            objc_retain(newObject);
            objc_release(objects[i]);
            objects[i] = newObject;
        }
    }
}

- (void)replaceObjectAtIndex: (size_t)idx withObject: (id)object
{
    if (object == nil || object == self)
        @throw [OFInvalidArgumentException exception];

    if (idx >= _array.count)
        @throw [OFOutOfRangeException exception];

    id *objects = _array.mutableItems;
    id oldObject = objects[idx];
    objects[idx] = objc_retain(object);
    objc_release(oldObject);
}

- (void)replaceObjectIdenticalTo: (id)oldObject withObject: (id)newObject
{
    if (oldObject == nil || newObject == nil || newObject == self)
        @throw [OFInvalidArgumentException exception];

    id *objects = _array.mutableItems;
    size_t count = _array.count;

    for (size_t i = 0; i < count; i++) {
        if (objects[i] == oldObject) {
            objc_retain(newObject);
            objc_release(objects[i]);
            objects[i] = newObject;

            return;
        }
    }
}

- (void)replaceObjectsAtIndexes: (OFIndexSet *)indexes
                    withObjects: (OFArray *)objects
{
    void *pool = objc_autoreleasePoolPush();
    const OFRange *ranges = indexes.of_ranges.items;
    size_t rangeCount = indexes.of_ranges.count;
    id const *objectsObjects = objects.objects;
    size_t objectCount = objects.count;
    size_t objectsIndex = 0;
    id *items = _array.mutableItems;
    size_t count = _array.count;

    if (objectCount != indexes.count)
        @throw [OFOutOfRangeException exception];

    for (size_t i = 0; i < objectCount; i++)
        if (objectsObjects[i] == self)
            @throw [OFInvalidArgumentException exception];

    for (size_t i = 0; i < rangeCount; i++) {
        if (OFEndOfRange(ranges[i]) > count)
            @throw [OFOutOfRangeException exception];

        for (size_t j = ranges[i].location; j < OFEndOfRange(ranges[i]); j++) {
            objc_retain(objectsObjects[objectsIndex]);
            objc_release(items[j]);
            items[j] = objectsObjects[objectsIndex++];
        }
    }

    objc_autoreleasePoolPop(pool);
}

- (void)removeObject: (id)object
{
    if (object == nil)
        @throw [OFInvalidArgumentException exception];

    id const *objects = _array.items;
    size_t count = _array.count;

    for (size_t i = 0; i < count; i++) {
        if ([objects[i] isEqual: object]) {
            id tmp = objects[i];

            [_array removeItemAtIndex: i];
            _mutations++;

            objc_release(tmp);

            objects = _array.items;
            i--;
            count--;
            continue;
        }
    }
}

- (void)removeObjectIdenticalTo: (id)object
{
    if (object == nil)
        @throw [OFInvalidArgumentException exception];

    id const *objects = _array.items;
    size_t count = _array.count;

    for (size_t i = 0; i < count; i++) {
        if (objects[i] == object) {
            [_array removeItemAtIndex: i];
            _mutations++;

            objc_release(object);

            objects = _array.items;
            i--;
            count--;
            continue;
        }
    }
}

- (void)removeObjectAtIndex: (size_t)idx
{
#ifndef __clang_analyzer__
    id object = [self objectAtIndex: idx];
    [_array removeItemAtIndex: idx];
    objc_release(object);

    _mutations++;
#endif
}

- (void)removeAllObjects
{
    id const *objects = _array.items;
    size_t count = _array.count;

    for (size_t i = 0; i < count; i++)
        objc_release(objects[i]);

    [_array removeAllItems];
    _mutations++;
}

- (void)removeObjectsInRange: (OFRange)range
{
    size_t count = _array.count;
    if (OFEndOfRange(range) > count)
        @throw [OFOutOfRangeException exception];

    id const *objects = _array.items;
    id *copy = OFAllocMemory(range.length, sizeof(*copy));
    OFCopyMemory(copy, objects + range.location, range.length * sizeof(*copy));

    @try {
        [_array removeItemsInRange: range];
        _mutations++;

        for (size_t i = 0; i < range.length; i++)
            objc_release(copy[i]);
    } @finally {
        OFFreeMemory(copy);
    }
}

- (void)removeObjectsAtIndexes: (OFIndexSet *)indexes
{
    size_t indexCount = indexes.count;
    const OFRange *ranges = indexes.of_ranges.items;
    size_t rangeCount = indexes.of_ranges.count;
    id const *objects = _array.items;
    size_t count = _array.count;
    size_t copyIndex = 0;

    id *copy = OFAllocMemory(indexCount, sizeof(*copy));
    @try {
        for (size_t i = 0; i < rangeCount; i++) {
            if (OFEndOfRange(ranges[i]) > count)
                @throw [OFOutOfRangeException exception];

            OFCopyMemory(copy + copyIndex, objects + ranges[i].location,
              ranges[i].length * sizeof(*copy));
            copyIndex += ranges[i].length;
        }

        [_array removeItemsAtIndexes: indexes];
        _mutations++;

        for (size_t i = 0; i < indexCount; i++)
            objc_release(copy[i]);
    } @finally {
        OFFreeMemory(copy);
    }
}

- (void)removeLastObject
{
#ifndef __clang_analyzer__
    size_t count = _array.count;
    id object;

    if (count == 0)
        return;

    object = [self objectAtIndex: count - 1];
    [_array removeLastItem];
    objc_release(object);

    _mutations++;
#endif
}

- (void)exchangeObjectAtIndex: (size_t)idx1 withObjectAtIndex: (size_t)idx2
{
    size_t count = _array.count;

    if (idx1 >= count || idx2 >= count)
        @throw [OFOutOfRangeException exception];

    id *objects = _array.mutableItems;
    id tmp = objects[idx1];
    objects[idx1] = objects[idx2];
    objects[idx2] = tmp;
}

- (void)reverse
{
    size_t count = _array.count;
    if (count == 0 || count == 1)
        return;

    id *objects = _array.mutableItems;
    for (size_t i = 0, j = count - 1; i < j; i++, j--) {
        id tmp = objects[i];
        objects[i] = objects[j];
        objects[j] = tmp;
    }
}

- (int)countByEnumeratingWithState: (OFFastEnumerationState *)state
                           objects: (id *)objects
                             count: (int)count_
{
    size_t count = _array.count;

    if (count > INT_MAX) {
        /*
         * Use the implementation from OFArray (OFMutableArray does not have
         * one), which is slower, but can enumerate in chunks, and set the
         * mutations pointer.
         */
        int ret = [super countByEnumeratingWithState: state
                                             objects: objects
                                               count: count_];
        state->mutationsPtr = &_mutations;
        return ret;
    }

    if (state->state >= count)
        return 0;

    state->state = (unsigned long)count;
    state->itemsPtr = (id *)_array.items;
    state->mutationsPtr = &_mutations;

    return (int)count;
}

- (OFEnumerator *)objectEnumerator
{
    return objc_autoreleaseReturnValue(
      [[OFArrayEnumerator alloc] initWithArray: self
                                  mutationsPtr: &_mutations]);
}

#ifdef OF_HAVE_BLOCKS
- (void)enumerateObjectsUsingBlock: (OFArrayEnumerationBlock)block
{
    id const *objects = _array.items;
    size_t count = _array.count;
    bool stop = false;
    unsigned long mutations = _mutations;

    for (size_t i = 0; i < count && !stop; i++) {
        if (_mutations != mutations)
            @throw [OFEnumerationMutationException exceptionWithObject: self];

        block(objects[i], i, &stop);
    }
}

- (void)replaceObjectsUsingBlock: (OFArrayReplaceBlock)block
{
    id *objects = _array.mutableItems;
    size_t count = _array.count;
    unsigned long mutations = _mutations;

    for (size_t i = 0; i < count; i++) {
        id new = block(objects[i], i);

        if (_mutations != mutations)
            @throw [OFEnumerationMutationException exceptionWithObject: self];

        if (new == nil || new == self)
            @throw [OFInvalidArgumentException exception];

        if (new != objects[i]) {
            id old = objects[i];
            objects[i] = objc_retain(new);
            objc_release(old);
        }
    }
}
#endif

- (void)makeImmutable
{
    object_setClass(self, [OFConcreteArray class]);
}
@end
