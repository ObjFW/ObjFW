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

#include <sys/epoll.h>

#import "OFEpollKernelEventObserver.h"
#import "OFMapTable.h"
#import "OFNull.h"
#import "OFSet.h"

#import "OFInitializationFailedException.h"
#import "OFObserveKernelEventsFailedException.h"

#define eventListSize 64

static const OFMapTableFunctions mapFunctions = { NULL };

@implementation OFEpollKernelEventObserver
- (instancetype)initWithRunLoopMode: (OFRunLoopMode)runLoopMode
{
    self = [super initWithRunLoopMode: runLoopMode];

    @try {
#ifdef HAVE_EPOLL_CREATE1
        _epfd = epoll_create1(EPOLL_CLOEXEC);
        if (_epfd == -1)
            @throw [OFInitializationFailedException
              exceptionWithClass: self.class];
#else
        _epfd = epoll_create(1);
        if (_epfd == -1)
            @throw [OFInitializationFailedException
              exceptionWithClass: self.class];

        int flags = fcntl(_epfd, F_GETFD, 0);
        if (flags != -1)
            fcntl(_epfd, F_SETFD, flags | FD_CLOEXEC);
#endif

        _FDToEvents = [[OFMapTable alloc] initWithKeyFunctions: mapFunctions
                                               objectFunctions: mapFunctions];

        struct epoll_event event = {
            .events = EPOLLIN,
            .data.ptr = [OFNull null]
        };
        if (epoll_ctl(_epfd, EPOLL_CTL_ADD, _cancelFD[0], &event) == -1)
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
    close(_epfd);

    objc_release(_FDToEvents);

    [super dealloc];
}

- (void)of_addObject: (id)object
      fileDescriptor: (int)fd
              events: (int)addEvents OF_DIRECT
{
    intptr_t events = (intptr_t)
      [_FDToEvents objectForKey: (void *)((intptr_t)fd + 1)];

    struct epoll_event event = {
        .events = (int)events | addEvents,
        .data.ptr = object
    };
    if (epoll_ctl(_epfd, (events == 0 ? EPOLL_CTL_ADD : EPOLL_CTL_MOD), fd,
      &event) == -1)
        @throw [OFObserveKernelEventsFailedException
          exceptionWithObserver: self
                          errNo: errno];

    [_FDToEvents setObject: (void *)(events | addEvents)
                    forKey: (void *)((intptr_t)fd + 1)];
}

- (void)of_removeObject: (id)object
         fileDescriptor: (int)fd
                 events: (int)removeEvents OF_DIRECT
{
    intptr_t events = (intptr_t)
      [_FDToEvents objectForKey: (void *)((intptr_t)fd + 1)];
    events &= ~removeEvents;

    if (events == 0) {
        if (epoll_ctl(_epfd, EPOLL_CTL_DEL, fd, NULL) == -1)
            /*
             * When an async connect fails, it seems the socket is automatically
             * removed from epoll, meaning ENOENT is returned when we try to
             * remove it after it failed.
             */
            if (errno != ENOENT)
                @throw [OFObserveKernelEventsFailedException
                  exceptionWithObserver: self
                                  errNo: errno];

        [_FDToEvents removeObjectForKey: (void *)((intptr_t)fd + 1)];
    } else {
        struct epoll_event event = {
            .events = (int)events,
            .data.ptr = object
        };
        if (epoll_ctl(_epfd, EPOLL_CTL_MOD, fd, &event) == -1)
            @throw [OFObserveKernelEventsFailedException
              exceptionWithObserver: self
                              errNo: errno];

        [_FDToEvents setObject: (void *)events
                        forKey: (void *)((intptr_t)fd + 1)];
    }
}

- (void)addObjectForReading: (id <OFReadyForReadingObserving>)object
{
    [self of_addObject: object
        fileDescriptor: object.fileDescriptorForReading
                events: EPOLLIN];

    [super addObjectForReading: object];
}

- (void)addObjectForWriting: (id <OFReadyForWritingObserving>)object
{
    if (![_connectObjects containsObject: (id)object])
        [self of_addObject: object
            fileDescriptor: object.fileDescriptorForWriting
                    events: EPOLLOUT];

    [super addObjectForWriting: object];
}

- (void)addObjectForConnecting: (id <OFReadyForConnectingObserving>)object
{
    if (![_writeObjects containsObject: (id)object])
        [self of_addObject: object
            fileDescriptor: object.fileDescriptorForConnecting
                    events: EPOLLOUT];

    [super addObjectForConnecting: object];
}

- (void)removeObjectForReading: (id <OFReadyForReadingObserving>)object
{
    [self of_removeObject: object
           fileDescriptor: object.fileDescriptorForReading
                   events: EPOLLIN];

    [super removeObjectForReading: object];
}

- (void)removeObjectForWriting: (id <OFReadyForWritingObserving>)object
{
    if (![_connectObjects containsObject: (id)object])
        [self of_removeObject: object
               fileDescriptor: object.fileDescriptorForWriting
                       events: EPOLLOUT];

    [super removeObjectForWriting: object];
}

- (void)removeObjectForConnecting: (id <OFReadyForConnectingObserving>)object
{
    if (![_writeObjects containsObject: (id)object])
        [self of_removeObject: object
               fileDescriptor: object.fileDescriptorForConnecting
                       events: EPOLLOUT];

    [super removeObjectForConnecting: object];
}

- (void)observeForTimeInterval: (OFTimeInterval)timeInterval
{
    if ([self processReadBuffers])
        return;

    if (timeInterval < 0.0)
        timeInterval = 0.0;
    if (timeInterval * 1000.0 > INT_MAX && timeInterval != 64060588800.0)
        timeInterval = INT_MAX / 1000.0;

    int events;
    struct epoll_event eventList[eventListSize];
    while ((events = epoll_wait(_epfd, eventList, eventListSize,
      (timeInterval != 64060588800.0 ? (int)(timeInterval * 1000.0) : -1))) < 0)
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
        objc_retainAutorelease(eventList[i].data.ptr);

    OFNull *nullObject = [OFNull null];
    for (int i = 0; i < events; i++) {
        if (eventList[i].events & (EPOLLERR | EPOLLHUP)) {
            void *pool2 = objc_autoreleasePoolPush();
            id object = eventList[i].data.ptr;

            if ([_readObjects containsObject: object] && [_delegate
              respondsToSelector: @selector(objectIsReadyForReading:)])
                [_delegate objectIsReadyForReading: eventList[i].data.ptr];

            if ([_connectObjects containsObject: object]) {
                if ([_delegate respondsToSelector:
                  @selector(objectIsReadyForConnecting:)])
                    [_delegate objectIsReadyForConnecting: object];
            } else if ([_writeObjects containsObject: object]) {
                if ([_delegate respondsToSelector:
                  @selector(objectIsReadyForWriting:)])
                    [_delegate objectIsReadyForWriting: object];
            }

            objc_autoreleasePoolPop(pool2);

            continue;
        }

        if (eventList[i].events & EPOLLIN) {
            if (eventList[i].data.ptr == nullObject) {
                char buffer;
                OFEnsure(read(_cancelFD[0], &buffer, 1) == 1);
                continue;
            }

            void *pool2 = objc_autoreleasePoolPush();

            if ([_delegate respondsToSelector:
              @selector(objectIsReadyForReading:)])
                [_delegate objectIsReadyForReading: eventList[i].data.ptr];

            objc_autoreleasePoolPop(pool2);
        }

        if (eventList[i].events & EPOLLOUT) {
            void *pool2 = objc_autoreleasePoolPush();
            id object = eventList[i].data.ptr;

            if ([_connectObjects containsObject: object]) {
                if ([_delegate respondsToSelector:
                  @selector(objectIsReadyForConnecting:)])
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
