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

#import "OFMutableIndexSet.h"
#import "OFData.h"

@implementation OFMutableIndexSet
- (id)copy
{
    return [[OFIndexSet alloc] initWithIndexSet: self];
}

- (void)addIndex: (size_t)idx
{
    [self addIndexesInRange: OFMakeRange(idx, 1)];
}

- (void)addIndexesInRange: (OFRange)range
{
    if (range.length == 0)
        return;

    OFRange *ranges = _ranges.mutableItems;
    size_t count = _ranges.count;
    bool found = false;

    for (size_t i = 0; i < count; i++) {
        OFRange unionRange = OFUnionRange(range, ranges[i]);
        if (unionRange.location == OFNotFound)
            continue;

        found = true;

        _count -= ranges[i].length;
        ranges[i] = unionRange;

        /* Check if we can merge with the previous one. */
        if (i > 0) {
            unionRange = OFUnionRange(unionRange, ranges[i - 1]);

            if (unionRange.location == OFNotFound)
                continue;

            _count -= ranges[i - 1].length;
            ranges[i - 1] = unionRange;

            [_ranges removeItemAtIndex: i];
            ranges = _ranges.mutableItems;
            count--;

            i--;
        }

        _count += unionRange.length;
    }

    if (!found) {
        for (size_t i = 0; i < count; i++) {
            if (OFEndOfRange(range) < ranges[i].location) {
                [_ranges insertItem: &range atIndex: i];
                _count += range.length;
                return;
            }
        }

        [_ranges addItem: &range];
        _count += range.length;
    }
}

- (void)addIndexes: (OFIndexSet *)indexes
{
    if (indexes == self)
        return;

    const OFRange *ranges = indexes->_ranges.items;
    size_t count = indexes->_ranges.count;

    for (size_t i = 0; i < count; i++)
        [self addIndexesInRange: ranges[i]];
}

- (void)removeIndex: (size_t)idx
{
    [self removeIndexesInRange: OFMakeRange(idx, 1)];
}

- (void)removeIndexesInRange: (OFRange)range
{
    if (range.length == 0)
        return;

    OFRange *ranges = _ranges.mutableItems;
    size_t count = _ranges.count;

    for (size_t i = 0; i < count; i++) {
        if (ranges[i].location >= OFEndOfRange(range))
            return;

        OFRange intersection = OFIntersectionRange(range, ranges[i]);
        if (intersection.location == OFNotFound)
            continue;

        /* Range is entirely within range to remove. */
        if (OFEqualRanges(intersection, ranges[i])) {
            _count -= ranges[i].length;

            [_ranges removeItemAtIndex: i];
            ranges = _ranges.mutableItems;
            count--;

            i--;
            continue;
        }

        _count -= intersection.length;

        /* Current range starts at the intersection. */
        if (intersection.location == ranges[i].location) {
            ranges[i].length -= intersection.length;
            ranges[i].location += intersection.length;
            continue;
        }

        /* Current range ends at the intersection. */
        if (OFEndOfRange(intersection) == OFEndOfRange(ranges[i])) {
            ranges[i].length -= intersection.length;
            continue;
        }

        /* Range gets split into two. */
        size_t oldLength = ranges[i].length;
        ranges[i].length = intersection.location - ranges[i].location;

        OFRange secondRange = OFMakeRange(OFEndOfRange(intersection),
          oldLength - ranges[i].length - intersection.length);
        [_ranges insertItem: &secondRange atIndex: i + 1];

        return;
    }
}

- (void)removeIndexes: (OFIndexSet *)indexes
{
    if (indexes == self)
        [self removeAllIndexes];

    const OFRange *ranges = indexes->_ranges.items;
    size_t count = indexes->_ranges.count;

    for (size_t i = 0; i < count; i++)
        [self removeIndexesInRange: ranges[i]];
}

- (void)removeAllIndexes
{
    [_ranges removeAllItems];
    _count = 0;
}
@end
