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

#define OF_SEEKABLE_STREAM_M

#include "config.h"

#include <errno.h>
#include <stdlib.h>
#include <stdio.h>

#import "OFSeekableStream.h"

#import "OFSeekFailedException.h"

@implementation OFSeekableStream
- (instancetype)init
{
    if ([self isMemberOfClass: [OFSeekableStream class]]) {
        @try {
            [self doesNotRecognizeSelector: _cmd];
            abort();
        } @catch (id e) {
            objc_release(self);
            @throw e;
        }
    }

    return [super init];
}

- (OFStreamOffset)lowlevelSeekToOffset: (OFStreamOffset)offset
                                whence: (OFSeekWhence)whence
{
    OF_UNRECOGNIZED_SELECTOR
}

- (OFStreamOffset)seekToOffset: (OFStreamOffset)offset
                        whence: (OFSeekWhence)whence
{
    if (whence == OFSeekCurrent)
        offset -= _readBufferLength;

    offset = [self lowlevelSeekToOffset: offset whence: whence];

    OFFreeMemory(_readBufferMemory);
    _readBuffer = _readBufferMemory = NULL;
    _readBufferLength = 0;

    return offset;
}

- (void)writeBuffer: (const void *)buffer length: (size_t)length
{
    if (!_buffersWrites && _readBufferLength > 0) {
        @try {
            /*
             * Seek back to where we are without the read cache and discard the
             * read cache.
             */
            [self seekToOffset: 0 whence: OFSeekCurrent];
        } @catch (OFSeekFailedException *e) {
            /*
             * The file is actually a pipe, so the read end and the write end
             * are separate and we don't need to seek back or discard the read
             * cache.
             */
            if (e.errNo != ESPIPE)
                @throw e;
        }
    }

    [super writeBuffer: buffer length: length];
}

- (bool)flushWriteBuffer
{
    if (_readBufferLength > 0 && _writeBuffer != NULL) {
        @try {
            /*
             * Seek back to where we are without the read cache and discard the
             * read cache.
             */
            [self seekToOffset: 0 whence: OFSeekCurrent];
        } @catch (OFSeekFailedException *e) {
            /*
             * The file is actually a pipe, so the read end and the write end
             * are separate and we don't need to seek back or discard the read
             * cache.
             */
            if (e.errNo != ESPIPE)
                @throw e;
        }
    }

    return [super flushWriteBuffer];
}
@end
