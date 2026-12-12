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

#include <errno.h>

#ifdef HAVE_POLL_H
# include <poll.h>
#endif

#import "OFPollKernelEventObserver.h"
#import "OFArray.h"
#import "OFData.h"
#import "OFNull.h"
#import "OFSet.h"
#import "OFSocket.h"
#import "OFSocket+Private.h"

#import "OFObserveKernelEventsFailedException.h"
#import "OFOutOfRangeException.h"

#ifdef OF_WII
# define pollfd pollsd
# define fd socket
#endif

@implementation OFPollKernelEventObserver
- (instancetype)initWithRunLoopMode: (OFRunLoopMode)runLoopMode
{
    self = [super initWithRunLoopMode: runLoopMode];

    @try {
        struct pollfd p = { _cancelFD[0], POLLIN, 0 };

        _FDs = [[OFMutableData alloc] initWithItemSize: sizeof(struct pollfd)];
        [_FDs addItem: &p];

        _objects = [[OFMutableArray alloc] initWithObject: [OFNull null]];
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    objc_release(_FDs);
    objc_release(_objects);

    [super dealloc];
}

static void
addObject(OFPollKernelEventObserver *self, id object, int fd, short events)
{
    if (fd < 0)
        @throw [OFObserveKernelEventsFailedException
          exceptionWithObserver: self
                          errNo: EBADF];

    struct pollfd *FDs = self->_FDs.mutableItems;
    size_t count = self->_FDs.count;

    for (size_t i = 0; i < count; i++) {
        if (FDs[i].fd == fd) {
            FDs[i].events |= events;
            return;
        }
    }

    struct pollfd p = { fd, events, 0 };
    [self->_FDs addItem: &p];
    [self->_objects addObject: object];
}

static void
removeObject(OFPollKernelEventObserver *self, id object, int fd, short events)
{
    if (fd < 0)
        @throw [OFObserveKernelEventsFailedException
          exceptionWithObserver: self
                          errNo: EBADF];

    struct pollfd *FDs = self->_FDs.mutableItems;
    size_t count = self->_FDs.count;

    for (size_t i = 0; i < count; i++) {
        if (FDs[i].fd == fd) {
            FDs[i].events &= ~events;

            if (FDs[i].events == 0) {
                [self->_FDs removeItemAtIndex: i];
                [self->_objects removeObjectAtIndex: i];
            }

            break;
        }
    }
}

- (void)addObjectForReading: (id <OFReadyForReadingObserving>)object
{
    addObject(self, object, object.fileDescriptorForReading, POLLIN);

    [super addObjectForReading: object];
}

- (void)addObjectForWriting: (id <OFReadyForWritingObserving>)object
{
    if (![_connectObjects containsObject: (id)object])
        addObject(self, object, object.fileDescriptorForWriting, POLLOUT);

    [super addObjectForWriting: object];
}

- (void)addObjectForConnecting: (id <OFReadyForConnectingObserving>)object
{
    if (![_writeObjects containsObject: (id)object])
        addObject(self, object, object.fileDescriptorForConnecting, POLLOUT);

    [super addObjectForConnecting: object];
}

- (void)removeObjectForReading: (id <OFReadyForReadingObserving>)object
{
    removeObject(self, object, object.fileDescriptorForReading, POLLIN);

    [super removeObjectForReading: object];
}

- (void)removeObjectForWriting: (id <OFReadyForWritingObserving>)object
{
    if (![_connectObjects containsObject: (id)object])
        removeObject(self, object, object.fileDescriptorForWriting, POLLOUT);

    [super removeObjectForWriting: object];
}

- (void)removeObjectForConnecting: (id <OFReadyForConnectingObserving>)object
{
    if (![_writeObjects containsObject: (id)object])
        removeObject(self, object, object.fileDescriptorForConnecting, POLLOUT);

    [super removeObjectForConnecting: object];
}

- (void)observeForTimeInterval: (OFTimeInterval)timeInterval
{
    if ([self processReadBuffers])
        return;

    if (timeInterval < 0.0)
        timeInterval = 0.0;
    if (timeInterval * 1000.0 > INT_MAX &&  timeInterval != 64060588800.0)
        timeInterval = INT_MAX / 1000.0;

    void *pool = objc_autoreleasePoolPush();

    struct pollfd *FDs = [objc_autorelease([_FDs mutableCopy]) mutableItems];
    OFArray *objects = objc_autorelease([_objects copy]);
    size_t count = _FDs.count;

    OFAssert(objects.count == count);

#ifdef OPEN_MAX
    if (count > OPEN_MAX)
        @throw [OFOutOfRangeException exception];
#endif

    while (poll(FDs, (nfds_t)count,
      (timeInterval != 64060588800.0 ? (int)(timeInterval * 1000.0) : -1)) <
      0) {
        int errNo = _OFSocketErrNo();

        if (errNo != EINTR)
            @throw [OFObserveKernelEventsFailedException
              exceptionWithObserver: self
                              errNo: errNo];
    }

    for (size_t i = 0; i < count; i++) {
        if (FDs[i].revents & (POLLERR | POLLHUP)) {
            void *pool2 = objc_autoreleasePoolPush();
            id object = [objects objectAtIndex: i];

            if ([_readObjects containsObject: object])
                if ([_delegate respondsToSelector:
                  @selector(objectIsReadyForReading:)])
                    [_delegate objectIsReadyForReading: object];

            if ([_connectObjects containsObject: object]) {
                if ([_delegate respondsToSelector:
                  @selector(objectIsReadyForWriting:)])
                    [_delegate objectIsReadyForConnecting: object];
            } else {
                if ([_delegate respondsToSelector:
                  @selector(objectIsReadyForWriting:)])
                    [_delegate objectIsReadyForWriting: object];
            }

            objc_autoreleasePoolPop(pool2);

            continue;
        }

        if (FDs[i].revents & POLLIN) {
            if (FDs[i].fd == _cancelFD[0]) {
                char buffer;
#ifdef OF_HAVE_PIPE
                OFEnsure(read(_cancelFD[0], &buffer, 1) == 1);
#else
                OFEnsure(recvfrom(_cancelFD[0], &buffer, 1, 0, NULL, NULL) ==
                  1);
#endif
                FDs[i].revents = 0;

                continue;
            }

            void *pool2 = objc_autoreleasePoolPush();

            if ([_delegate respondsToSelector:
              @selector(objectIsReadyForReading:)])
                [_delegate objectIsReadyForReading: [objects objectAtIndex: i]];

            objc_autoreleasePoolPop(pool2);
        }

        if (FDs[i].revents & POLLOUT) {
            void *pool2 = objc_autoreleasePoolPush();
            id object = [objects objectAtIndex: i];

            if ([_connectObjects containsObject: object]) {
                if ([_delegate respondsToSelector:
                  @selector(objectIsReadyForWriting:)])
                    [_delegate objectIsReadyForConnecting: object];
            } else {
                if ([_delegate respondsToSelector:
                  @selector(objectIsReadyForWriting:)])
                    [_delegate objectIsReadyForWriting: object];
            }

            objc_autoreleasePoolPop(pool2);
        }
    }

    objc_autoreleasePoolPop(pool);
}
@end
