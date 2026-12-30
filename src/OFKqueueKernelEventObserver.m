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

#ifdef HAVE_FCNTL_H
# include <fcntl.h>
#endif
#include "unistd_wrapper.h"

#include <sys/types.h>
#include <sys/event.h>
#include <sys/time.h>

#import "OFKqueueKernelEventObserver.h"
#import "OFSet.h"

#import "OFInitializationFailedException.h"
#import "OFObserveKernelEventsFailedException.h"
#import "OFOutOfRangeException.h"

#define eventListSize 64

@implementation OFKqueueKernelEventObserver
- (instancetype)initWithRunLoopMode: (OFRunLoopMode)runLoopMode
{
    self = [super initWithRunLoopMode: runLoopMode];

    @try {
#ifdef HAVE_KQUEUE1
        _kernelQueue = kqueue1(O_CLOEXEC);
        if (_kernelQueue == -1)
            @throw [OFInitializationFailedException
              exceptionWithClass: self.class];
#else
        _kernelQueue = kqueue();
        if (_kernelQueue == -1)
            @throw [OFInitializationFailedException
              exceptionWithClass: self.class];

        int flags = fcntl(_kernelQueue, F_GETFD, 0);
        if (flags != -1)
            fcntl(_kernelQueue, F_SETFD, flags | FD_CLOEXEC);
#endif

        struct kevent event;
        EV_SET(&event, _cancelFD[0], EVFILT_READ, EV_ADD, 0, 0, 0);

        while (kevent(_kernelQueue, &event, 1, NULL, 0, NULL) != 0)
            if (errno != EINTR)
                @throw [OFInitializationFailedException
                  exceptionWithClass: self.class];
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    close(_kernelQueue);

    [super dealloc];
}

- (void)addObjectForReading: (id <OFReadyForReadingObserving>)object
{
    struct kevent event = {
        .ident = object.fileDescriptorForReading,
        .filter = EVFILT_READ,
        .flags = EV_ADD,
        /*
         * Ugly hack required for NetBSD: NetBSD used `intptr_t` for udata, but
         * switched this to `void *` in NetBSD 10.
         */
        .udata = (__typeof__(event.udata))object
    };

    while (kevent(_kernelQueue, &event, 1, NULL, 0, NULL) != 0)
        if (errno != EINTR)
            @throw [OFObserveKernelEventsFailedException
              exceptionWithObserver: self
                              errNo: errno];

    [super addObjectForReading: object];
}

- (void)addObjectForWriting: (id <OFReadyForWritingObserving>)object
{
    if (![_connectObjects containsObject: (id)object]) {
        struct kevent event = {
            .ident = object.fileDescriptorForWriting,
            .filter = EVFILT_WRITE,
            .flags = EV_ADD,
            /*
             * Ugly hack required for NetBSD: NetBSD used `intptr_t` for udata,
             * but switched this to `void *` in NetBSD 10.
             */
            .udata = (__typeof__(event.udata))object
        };

        while (kevent(_kernelQueue, &event, 1, NULL, 0, NULL) != 0)
            if (errno != EINTR)
                @throw [OFObserveKernelEventsFailedException
                  exceptionWithObserver: self
                                  errNo: errno];
    }

    [super addObjectForWriting: object];
}

- (void)addObjectForConnecting: (id <OFReadyForConnectingObserving>)object
{
    if (![_writeObjects containsObject: (id)object]) {
        struct kevent event = {
            .ident = object.fileDescriptorForConnecting,
            .filter = EVFILT_WRITE,
            .flags = EV_ADD,
            /*
             * Ugly hack required for NetBSD: NetBSD used `intptr_t` for udata,
             * but switched this to `void *` in NetBSD 10.
             */
            .udata = (__typeof__(event.udata))object
        };

        while (kevent(_kernelQueue, &event, 1, NULL, 0, NULL) != 0)
            if (errno != EINTR)
                @throw [OFObserveKernelEventsFailedException
                  exceptionWithObserver: self
                                  errNo: errno];
    }

    [super addObjectForConnecting: object];
}

- (void)removeObjectForReading: (id <OFReadyForReadingObserving>)object
{
    struct kevent event = {
        .ident = object.fileDescriptorForReading,
        .filter = EVFILT_READ,
        .flags = EV_DELETE,
        /*
         * Haiku behaves incompatibly with BSD and overrides udata for the
         * remaining part of the socket with what is passed, resetting it to
         * NULL. So we need to set it on removing, too.
         *
         * The cast is an ugly hack required for NetBSD: NetBSD used `intptr_t`
         * for udata, but switched this to `void *` in NetBSD 10.
         */
        .udata = (__typeof__(event.udata))object
    };

    while (kevent(_kernelQueue, &event, 1, NULL, 0, NULL) != 0)
        if (errno != EINTR)
            @throw [OFObserveKernelEventsFailedException
              exceptionWithObserver: self
                              errNo: errno];

    [super removeObjectForReading: object];
}

- (void)removeObjectForWriting: (id <OFReadyForWritingObserving>)object
{
    if (![_connectObjects containsObject: (id)object]) {
        struct kevent event = {
            .ident = object.fileDescriptorForWriting,
            .filter = EVFILT_WRITE,
            .flags = EV_DELETE,
            /*
             * Haiku behaves incompatibly with BSD and overrides udata for the
             * remaining part of the socket with what is passed, resetting it
             * to NULL. So we need to set it on removing, too.
             *
             * The cast is an ugly hack required for NetBSD: NetBSD used
             * `intptr_t` for udata, but switched this to `void *` in NetBSD
             * 10.
             */
            .udata = (__typeof__(event.udata))object
        };

        while (kevent(_kernelQueue, &event, 1, NULL, 0, NULL) != 0)
            if (errno != EINTR)
                @throw [OFObserveKernelEventsFailedException
                  exceptionWithObserver: self
                                  errNo: errno];
    }

    [super removeObjectForWriting: object];
}

- (void)removeObjectForConnecting: (id <OFReadyForConnectingObserving>)object
{
    if (![_writeObjects containsObject: (id)object]) {
        struct kevent event = {
            .ident = object.fileDescriptorForConnecting,
            .filter = EVFILT_WRITE,
            .flags = EV_DELETE
        };

        while (kevent(_kernelQueue, &event, 1, NULL, 0, NULL) != 0)
            if (errno != EINTR)
                @throw [OFObserveKernelEventsFailedException
                  exceptionWithObserver: self
                                  errNo: errno];
    }

    [super removeObjectForConnecting: object];
}

- (void)observeForTimeInterval: (OFTimeInterval)timeInterval
{
    if ([self processReadBuffers])
        return;

    if (timeInterval < 0.0)
        timeInterval = 0.0;

    struct timespec timeout = {
        .tv_sec = (time_t)floor(timeInterval),
        .tv_nsec = (long)
          ((timeInterval - floor(timeInterval)) * 1000000000.0)
    };

    int events;
    struct kevent eventList[eventListSize];
    while ((events = kevent(_kernelQueue, NULL, 0, eventList, eventListSize,
      (timeInterval != 64060588800.0 ? &timeout : NULL))) < 0)
        if (errno != EINTR)
            @throw [OFObserveKernelEventsFailedException
              exceptionWithObserver: self
                              errNo: errno];

    void *pool = objc_autoreleasePoolPush();

    /*
     * Retain all objects, as a handler might remove an object from the event
     * observer while we're still iterating.
     */
    for (int i = 0; i < events; i++)
        objc_retainAutorelease((id)eventList[i].udata);

    for (int i = 0; i < events; i++) {
        if (eventList[i].flags & EV_ERROR)
            @throw [OFObserveKernelEventsFailedException
              exceptionWithObserver: self
                              errNo: (int)eventList[i].data];

        if (eventList[i].ident == (uintptr_t)_cancelFD[0]) {
            OFAssert(eventList[i].filter == EVFILT_READ);
            char buffer;
            OFEnsure(read(_cancelFD[0], &buffer, 1) == 1);

            continue;
        }

        void *pool2 = objc_autoreleasePoolPush();

        id object = (id)eventList[i].udata;
        switch (eventList[i].filter) {
        case EVFILT_READ:
            if ([_delegate respondsToSelector:
              @selector(objectIsReadyForReading:)])
                [_delegate objectIsReadyForReading: object];
            break;
        case EVFILT_WRITE:
            if ([_connectObjects containsObject: object]) {
                if ([_delegate respondsToSelector:
                  @selector(objectIsReadyForConnecting:)])
                    [_delegate objectIsReadyForConnecting: object];
            } else {
                if ([_delegate respondsToSelector:
                  @selector(objectIsReadyForWriting:)])
                    [_delegate objectIsReadyForWriting: object];
            }
            break;
        default:
            OFAssert(0);
        }

        objc_autoreleasePoolPop(pool2);
    }

    objc_autoreleasePoolPop(pool);
}
@end
