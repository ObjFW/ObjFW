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

#ifndef _LARGEFILE64_SOURCE
# define _LARGEFILE64_SOURCE 1
#endif

#include <errno.h>

#ifdef HAVE_FCNTL_H
# include <fcntl.h>
#endif
#include "unistd_wrapper.h"

#ifdef HAVE_SYS_STAT_H
# include <sys/stat.h>
#endif

#import "OFFile.h"
#import "OFFile+Private.h"
#import "OFLocale.h"
#import "OFString.h"
#import "OFSystemInfo.h"

#import "OFInitializationFailedException.h"
#import "OFInvalidArgumentException.h"
#import "OFNotOpenException.h"
#import "OFOpenItemFailedException.h"
#import "OFOutOfMemoryException.h"
#import "OFOutOfRangeException.h"
#import "OFReadFailedException.h"
#import "OFSeekFailedException.h"
#import "OFWriteFailedException.h"

#ifdef OF_WINDOWS
# include <windows.h>
#endif

#ifdef OF_AMIGAOS
# define Class IntuitionClass
# include <proto/exec.h>
# include <proto/dos.h>
# undef Class
# ifdef OF_AMIGAOS4
#  include <dos/obsolete.h>
# endif
#endif

#ifdef OF_WII
# include <fat.h>
#endif

#ifdef OF_NINTENDO_DS
# include <stdbool.h>
# include <filesystem.h>
#endif

#ifdef OF_NINTENDO_SWITCH
# define id nx_id
# include <switch.h>
# undef id
#endif

#ifndef O_BINARY
# define O_BINARY 0
#endif
#ifndef O_CLOEXEC
# define O_CLOEXEC 0
#endif
#ifndef O_EXCL
# define O_EXCL 0
#endif
#ifndef O_EXLOCK
# define O_EXLOCK 0
#endif

#if defined(OF_WINDOWS)
struct _OFFileHandle {
    HANDLE handle;
    bool append;
};

static void
closeHandle(OFFileHandle handle)
{
    CloseHandle(handle->handle);
    OFFreeMemory(handle);
}
#elif defined(OF_AMIGAOS)
static struct _OFFileHandle {
    struct _OFFileHandle *previous, *next;
    BPTR handle;
    bool append;
} *firstHandle = NULL;

static void
closeHandle(OFFileHandle handle)
{
    Close(handle->handle);

    Forbid();

    if (handle->previous != NULL)
        handle->previous->next = handle->next;
    if (handle->next != NULL)
        handle->next->previous = handle->previous;

    if (firstHandle == handle)
        firstHandle = handle->next;

    Permit();

    OFFreeMemory(handle);
}

OF_DESTRUCTOR()
{
    for (OFFileHandle iter = firstHandle; iter != NULL; iter = iter->next)
        Close(iter->handle);
}
#else
# define closeHandle(h) close(h)
#endif

#if defined(OF_WINDOWS)
static bool
parseMode(const char *mode, DWORD *access, DWORD *create, bool *append)
{
    *access = 0;
    *create = 0;
    *append = false;

    switch (*mode) {
    case 'r':
        *access = GENERIC_READ;
        *create = OPEN_EXISTING;
        break;
    case 'w':
        *access = GENERIC_WRITE;
        *create = CREATE_ALWAYS;
        break;
    case 'a':
        *access = GENERIC_WRITE;
        *create = OPEN_ALWAYS;
        *append = true;
        break;
    default:
        return false;
    }

    for (mode++; *mode != '\0'; mode++) {
        switch (*mode) {
        case '+':
            *access = GENERIC_READ | GENERIC_WRITE;
            break;
        case 'x':
            *create = CREATE_NEW;
            break;
        default:
            return false;
        }
    }

    if (*create == CREATE_NEW && !(*access & GENERIC_WRITE))
        *create = OPEN_EXISTING;

    return true;
}

int
_OFFileErrorToErrNo(void)
{
    switch (GetLastError()) {
    case ERROR_INVALID_HANDLE:
        return EBADF;
    case ERROR_FILE_NOT_FOUND:
    case ERROR_PATH_NOT_FOUND:
    case ERROR_INVALID_DRIVE:
    case ERROR_BAD_NET_NAME:
    case ERROR_BAD_PATHNAME:
    case ERROR_BAD_NETPATH:
    case ERROR_NO_MORE_FILES:
        return ENOENT;
    case ERROR_FILE_EXISTS:
    case ERROR_ALREADY_EXISTS:
        return EEXIST;
    case ERROR_DIRECTORY:
        return ENOTDIR;
    case ERROR_DIR_NOT_EMPTY:
        return ENOTEMPTY;
    case ERROR_NOT_SAME_DEVICE:
        return EXDEV;
    case ERROR_ACCESS_DENIED:
    case ERROR_NETWORK_ACCESS_DENIED:
        return EACCES;
    case ERROR_PRIVILEGE_NOT_HELD:
    case ERROR_INVALID_FUNCTION:
        return EPERM;
    case ERROR_INVALID_NAME:
        return EINVAL;
    case ERROR_FILENAME_EXCED_RANGE:
        return ENAMETOOLONG;
    case ERROR_CANT_RESOLVE_FILENAME:
        return ELOOP;
    case ERROR_TOO_MANY_OPEN_FILES:
    case ERROR_NOT_ENOUGH_QUOTA:
        return ENFILE;
    case ERROR_NOT_ENOUGH_MEMORY:
    case ERROR_OUTOFMEMORY:
        return ENOMEM;
    case ERROR_WRITE_PROTECT:
        return EROFS;
    case ERROR_DISK_FULL:
    case ERROR_CANNOT_MAKE:
        return ENOSPC;
    case ERROR_DISK_QUOTA_EXCEEDED:
        return EDQUOT;
    case ERROR_BROKEN_PIPE:
    case ERROR_PIPE_NOT_CONNECTED:
    case ERROR_NO_DATA:
        return EPIPE;
    case ERROR_BUSY:
    case ERROR_NOT_READY:
    case ERROR_SHARING_VIOLATION:
    case ERROR_LOCK_VIOLATION:
    case ERROR_PIPE_BUSY:
        return EBUSY;
    case ERROR_INVALID_PARAMETER:
    case ERROR_SEEK:
    case ERROR_NEGATIVE_SEEK:
        return EINVAL;
    case ERROR_NOACCESS:
    case ERROR_INVALID_ADDRESS:
        return EFAULT;
    default:
        return EIO;
    }
}
#elif defined(OF_AMIGAOS)
static int
parseMode(const char *mode, bool *truncate, bool *failIfExists, bool *append)
{
    int ret = 0;
    *truncate = false;
    *failIfExists = false;
    *append = false;

    switch (*mode) {
    case 'r':
        ret = MODE_OLDFILE;
        break;
    case 'w':
        ret = MODE_READWRITE;
        *truncate = true;
        break;
    case 'a':
        ret = MODE_READWRITE;
        *append = true;
        break;
    default:
        return -1;
    }

    for (mode++; *mode != '\0'; mode++) {
        switch (*mode) {
        case '+':
            break;
        case 'x':
            if (ret != MODE_OLDFILE)
                *failIfExists = true;
            break;
        default:
            return -1;
        }
    }

    return ret;
}

int
_OFFileIoErrToErrNo(void)
{
    switch (IoErr()) {
    case ERROR_OBJECT_IN_USE:
    case ERROR_DISK_NOT_VALIDATED:
        return EBUSY;
    case ERROR_OBJECT_NOT_FOUND:
    case ERROR_DIR_NOT_FOUND:
    case ERROR_NO_MORE_ENTRIES:
        return ENOENT;
    case ERROR_OBJECT_WRONG_TYPE:
        return ENOTDIR;
    case ERROR_NO_DISK:
    case ERROR_DEVICE_NOT_MOUNTED:
    case ERROR_NOT_A_DOS_DISK:
        return ENXIO;
    case ERROR_DISK_WRITE_PROTECTED:
        return EROFS;
    case ERROR_READ_PROTECTED:
    case ERROR_WRITE_PROTECTED:
    case ERROR_DELETE_PROTECTED:
        return EACCES;
    case ERROR_OBJECT_EXISTS:
        return EEXIST;
    case ERROR_NO_FREE_STORE:
        return ENOMEM;
    case ERROR_DISK_FULL:
        return ENOSPC;
    case ERROR_DIRECTORY_NOT_EMPTY:
        return ENOTEMPTY;
    case ERROR_RENAME_ACROSS_DEVICES:
        return EXDEV;
    case ERROR_SEEK_ERROR:
        return EINVAL;
    case ERROR_OBJECT_TOO_LARGE:
        return EOVERFLOW;
    case ERROR_INVALID_COMPONENT_NAME:
        return ENAMETOOLONG;
    case ERROR_TOO_MANY_LEVELS:
        return ELOOP;
    case ERROR_LINE_TOO_LONG:
        return ERANGE;
# ifdef ERROR_IS_PIPE
    case ERROR_IS_PIPE:
        return ESPIPE;
# endif
    case ERROR_NOT_IMPLEMENTED:
    case ERROR_ACTION_NOT_KNOWN:
        return ENOTSUP;
    default:
        return EIO;
    }
}

static int
seekIoErrToErrNo(void)
{
    switch (IoErr()) {
    case ERROR_ACTION_NOT_KNOWN:
        return ESPIPE;
    default:
        return _OFFileIoErrToErrNo();
    }
}
#else
static int
parseMode(const char *mode)
{
    int ret = 0;

    switch (*mode) {
    case 'r':
        ret |= O_RDONLY;
        break;
    case 'w':
        ret |= O_WRONLY | O_CREAT | O_TRUNC;
        break;
    case 'a':
        ret |= O_WRONLY | O_CREAT | O_APPEND;
        break;
    default:
        return -1;
    }

    for (mode++; *mode != '\0'; mode++) {
        switch (*mode) {
        case '+':
            ret &= ~(O_RDONLY | O_WRONLY);
            ret |= O_RDWR;
            break;
        case 'x':
            ret &= ~O_TRUNC;
            ret |= O_EXCL;
            break;
        default:
            return -1;
        }
    }

    return ret;
}
#endif

@implementation OFFile
+ (void)initialize
{
    if (self != [OFFile class])
        return;

#ifdef OF_WII
    if (!fatInitDefault())
        @throw [OFInitializationFailedException exceptionWithClass: self];
#endif

#ifdef OF_NINTENDO_DS
    if (!nitroFSInit(NULL))
        @throw [OFInitializationFailedException exceptionWithClass: self];
#endif

#ifdef OF_NINTENDO_SWITCH
    if (R_SUCCEEDED(romfsInit()))
        /*
         * Errors are intentionally ignored, as it's possible we just have no
         * romfs.
         */
        atexit((void (*)(void))romfsExit);
#endif
}

+ (instancetype)fileWithPath: (OFString *)path mode: (OFString *)mode
{
    return objc_autoreleaseReturnValue([[self alloc] initWithPath: path
                                                             mode: mode]);
}

+ (instancetype)fileWithHandle: (OFFileHandle)handle
{
    return objc_autoreleaseReturnValue([[self alloc] initWithHandle: handle]);
}

- (instancetype)initWithPath: (OFString *)path mode: (OFString *)mode
{
    OFFileHandle handle;
    @try {
        void *pool = objc_autoreleasePoolPush();

#if defined(OF_WINDOWS)
        handle = OFAllocMemory(1, sizeof(*handle));
        @try {
            DWORD access, create;
            if (!parseMode(mode.UTF8String, &access, &create, &handle->append))
                @throw [OFInvalidArgumentException exception];

            int errNo = 0;
            if ([OFSystemInfo isWindowsNT]) {
                const wchar_t *pathUTF16 = path.UTF16String;

                handle->handle = CreateFileW(pathUTF16, access,
                  FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, create,
                  FILE_ATTRIBUTE_NORMAL, NULL);
                if (handle->handle == INVALID_HANDLE_VALUE) {
                    errNo = _OFFileErrorToErrNo();

                    DWORD attributes = GetFileAttributesW(pathUTF16);
                    if (attributes != INVALID_FILE_ATTRIBUTES &&
                      (attributes & FILE_ATTRIBUTE_DIRECTORY))
                        errNo = EISDIR;
                }
            } else {
                const char *pathCStr =
                  [path cStringWithEncoding: [OFLocale encoding]];

                handle->handle = CreateFileA(pathCStr, access,
                  FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, create,
                  FILE_ATTRIBUTE_NORMAL, NULL);
                if (handle->handle == INVALID_HANDLE_VALUE) {
                    errNo = _OFFileErrorToErrNo();

                    DWORD attributes = GetFileAttributesA(pathCStr);
                    if (attributes != INVALID_FILE_ATTRIBUTES &&
                      (attributes & FILE_ATTRIBUTE_DIRECTORY))
                        errNo = EISDIR;
                }
            }

            if (handle->handle == INVALID_HANDLE_VALUE)
                @throw [OFOpenItemFailedException exceptionWithPath: path
                                                               mode: mode
                                                              errNo: errNo];
        } @catch (id e) {
            OFFreeMemory(handle);
            @throw e;
        }
#elif defined(OF_AMIGAOS)
        handle = OFAllocMemory(1, sizeof(*handle));
        @try {
            bool truncate, failIfExists;
            OFString *realPath = path;
            const char *pathCStr =
              [path cStringWithEncoding: [OFLocale encoding]];
            const char *realPathCStr = pathCStr;

            int flags;
            if ((flags = parseMode(mode.UTF8String, &truncate, &failIfExists,
              &handle->append)) == -1)
                @throw [OFInvalidArgumentException exception];

            if (failIfExists) {
                /* Use a 8.3 filename in case we are on a FAT file system. */
find_tmp:;
                OFString *tempName = [OFString stringWithFormat: @"%08X.%03X",
                  OFRandom32(), OFRandom16() & 0xFFF];

                path = [path.stringByDeletingLastPathComponent
                  stringByAppendingPathComponent: tempName];
                pathCStr = [path cStringWithEncoding: [OFLocale encoding]];

                BPTR lock = Lock(pathCStr, SHARED_LOCK);
                if (lock != 0) {
                    UnLock(lock);
                    goto find_tmp;
                }
            }

            if ((handle->handle = Open(pathCStr, flags)) == 0)
                @throw [OFOpenItemFailedException
                  exceptionWithPath: realPath
                               mode: mode
                              errNo: _OFFileIoErrToErrNo()];

            if (failIfExists) {
                if (!Rename(pathCStr, realPathCStr)) {
                    int errNo = _OFFileIoErrToErrNo();

                    Close(handle->handle);
                    DeleteFile(pathCStr);

                    @throw [OFOpenItemFailedException
                      exceptionWithPath: realPath
                                   mode: mode
                                  errNo: errNo];
                }
            } else if (truncate) {
# ifdef OF_AMIGAOS4
                if (!ChangeFileSize(handle->handle, 0, OFFSET_BEGINNING) &&
                  IoErr() != ERROR_IS_PIPE) {
# else
                SetIoErr(0);
                if ((SetFileSize(handle->handle, 0, OFFSET_BEGINNING) == -1 ||
                  IoErr() != 0) && IoErr() != ERROR_ACTION_NOT_KNOWN) {
# endif
                    int errNo = _OFFileIoErrToErrNo();

                    Close(handle->handle);

                    @throw [OFOpenItemFailedException
                      exceptionWithPath: realPath
                                   mode: mode
                                  errNo: errNo];
                }
            }

            Forbid();

            handle->previous = NULL;
            handle->next = firstHandle;

            if (firstHandle != NULL)
                firstHandle->previous = handle;

            firstHandle = handle;

            Permit();
        } @catch (id e) {
            OFFreeMemory(handle);
            @throw e;
        }
#else
        int flags;
        if ((flags = parseMode(mode.UTF8String)) == -1)
            @throw [OFInvalidArgumentException exception];

        flags |= O_BINARY | O_CLOEXEC;

# ifdef HAVE_OPEN64
        handle = open64([path cStringWithEncoding: [OFLocale encoding]], flags,
          0666);
# else
        handle = open([path cStringWithEncoding: [OFLocale encoding]], flags,
          0666);
# endif

        if (handle == -1)
            @throw [OFOpenItemFailedException exceptionWithPath: path
                                                           mode: mode
                                                          errNo: errno];
#endif

        objc_autoreleasePoolPop(pool);
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    @try {
        self = [self initWithHandle: handle];
    } @catch (id e) {
        closeHandle(handle);
        @throw e;
    }

    return self;
}

- (instancetype)initWithHandle: (OFFileHandle)handle
{
    self = [super init];

    _handle = handle;
    _initialized = true;

    return self;
}

- (instancetype)init
{
    OF_INVALID_INIT_METHOD
}

- (bool)lowlevelIsAtEndOfStream
{
    if (_handle == OFInvalidFileHandle)
        @throw [OFNotOpenException exceptionWithObject: self];

    return _atEndOfStream;
}

- (size_t)lowlevelReadIntoBuffer: (void *)buffer length: (size_t)length
{
    if (_handle == OFInvalidFileHandle)
        @throw [OFNotOpenException exceptionWithObject: self];

#if defined(OF_WINDOWS)
    if (length > MAXDWORD || length > SSIZE_MAX)
        @throw [OFOutOfRangeException exception];

    DWORD ret;
    if (!ReadFile(_handle->handle, buffer, (DWORD)length, &ret, NULL)) {
        if (GetLastError() == ERROR_BROKEN_PIPE)
            _atEndOfStream = true;
        else
            @throw [OFReadFailedException
              exceptionWithObject: self
                  requestedLength: length
                            errNo: _OFFileErrorToErrNo()];
    }
#elif defined(OF_AMIGAOS)
    if (length > LONG_MAX)
        @throw [OFOutOfRangeException exception];

    ssize_t ret;
    if ((ret = Read(_handle->handle, buffer, length)) < 0)
        @throw [OFReadFailedException
          exceptionWithObject: self
              requestedLength: length
                        errNo: _OFFileIoErrToErrNo()];
#else
    ssize_t ret;
    if ((ret = read(_handle, buffer, length)) < 0)
        @throw [OFReadFailedException exceptionWithObject: self
                                          requestedLength: length
                                                    errNo: errno];
#endif

    if (ret == 0)
        _atEndOfStream = true;

    return ret;
}

- (size_t)lowlevelWriteBuffer: (const void *)buffer length: (size_t)length
{
    if (_handle == OFInvalidFileHandle)
        @throw [OFNotOpenException exceptionWithObject: self];

#if defined(OF_WINDOWS)
    if (length > MAXDWORD)
        @throw [OFOutOfRangeException exception];

    if (_handle->append && GetFileType(_handle->handle) == FILE_TYPE_DISK) {
        LONG high = 0;
        if (SetFilePointer(_handle->handle, 0, &high, FILE_END) ==
          INVALID_SET_FILE_POINTER && GetLastError() != NO_ERROR)
            @throw [OFWriteFailedException
              exceptionWithObject: self
                  requestedLength: length
                     bytesWritten: 0
                            errNo: _OFFileErrorToErrNo()];
    }

    DWORD bytesWritten;
    if (!WriteFile(_handle->handle, buffer, (DWORD)length, &bytesWritten, NULL))
        if (bytesWritten == 0)
            @throw [OFWriteFailedException
              exceptionWithObject: self
                  requestedLength: length
                     bytesWritten: 0
                            errNo: _OFFileErrorToErrNo()];
#elif defined(OF_AMIGAOS)
    if (length > LONG_MAX)
        @throw [OFOutOfRangeException exception];

# ifdef OF_AMIGAOS4
    /*
     * ChangeFilePosition() can fail and still report success on a file that
     * does not support seeking, so skip it for everything for which
     * IsInteractive() returns true.
     */
    if (_handle->append && !IsInteractive(_handle->handle))
        if (!ChangeFilePosition(_handle->handle, 0, OFFSET_END))
            if (IoErr() != ERROR_IS_PIPE)
                @throw [OFWriteFailedException
                  exceptionWithObject: self
                      requestedLength: length
                         bytesWritten: 0
                                errNo: seekIoErrToErrNo()];
# else
    if (_handle->append) {
        SetIoErr(0);
#  ifdef OF_MORPHOS
        if (Seek64(_handle->handle, 0, OFFSET_END) == -1 || IoErr() != 0)
#  else
        if (Seek(_handle->handle, 0, OFFSET_END) == -1 || IoErr() != 0)
#  endif
            if (IoErr() != ERROR_ACTION_NOT_KNOWN)
                @throw [OFWriteFailedException
                  exceptionWithObject: self
                      requestedLength: length
                         bytesWritten: 0
                                errNo: seekIoErrToErrNo()];
    }
# endif

    LONG bytesWritten;
    if ((bytesWritten = Write(_handle->handle, (void *)buffer, length)) < 0)
        @throw [OFWriteFailedException
          exceptionWithObject: self
              requestedLength: length
                 bytesWritten: 0
                        errNo: _OFFileIoErrToErrNo()];
#else
    ssize_t bytesWritten;

    if (length > SSIZE_MAX)
        @throw [OFOutOfRangeException exception];

    if ((bytesWritten = write(_handle, buffer, length)) < 0)
        @throw [OFWriteFailedException exceptionWithObject: self
                                           requestedLength: length
                                              bytesWritten: 0
                                                     errNo: errno];
#endif

    return (size_t)bytesWritten;
}

- (OFStreamOffset)lowlevelSeekToOffset: (OFStreamOffset)offset
                                whence: (OFSeekWhence)whence
{
    OFStreamOffset ret;

    if (_handle == OFInvalidFileHandle)
        @throw [OFNotOpenException exceptionWithObject: self];

#if defined(OF_WINDOWS)
    if (GetFileType(_handle->handle) != FILE_TYPE_DISK)
        @throw [OFSeekFailedException exceptionWithStream: self
                                                   offset: offset
                                                   whence: whence
                                                    errNo: ESPIPE];

    DWORD translatedWhence;
    switch (whence) {
    case OFSeekSet:
        translatedWhence = FILE_BEGIN;
        break;
    case OFSeekCurrent:
        translatedWhence = FILE_CURRENT;
        break;
    case OFSeekEnd:
        translatedWhence = FILE_END;
        break;
    default:
        @throw [OFSeekFailedException exceptionWithStream: self
                                                   offset: offset
                                                   whence: whence
                                                    errNo: EINVAL];
    }

    union {
        OFStreamOffset offset;
        struct {
            LONG low, high;
        } pair;
    } u;
    OFZeroMemory(&u, sizeof(u));
    u.offset = offset;

    u.pair.low = SetFilePointer(_handle->handle, u.pair.low, &u.pair.high,
      translatedWhence);
    if (u.pair.low == (LONG)INVALID_SET_FILE_POINTER &&
      GetLastError() != NO_ERROR)
        @throw [OFSeekFailedException
          exceptionWithStream: self
                       offset: offset
                       whence: whence
                        errNo: _OFFileErrorToErrNo()];

    ret = u.offset;
#elif defined(OF_AMIGAOS)
# ifdef OF_AMIGAOS4
    if (IsInteractive(_handle->handle))
        @throw [OFSeekFailedException exceptionWithStream: self
                                                   offset: offset
                                                   whence: whence
                                                    errNo: ESPIPE];
# endif

    LONG translatedWhence;
    switch (whence) {
    case OFSeekSet:
        translatedWhence = OFFSET_BEGINNING;
        break;
    case OFSeekCurrent:
        translatedWhence = OFFSET_CURRENT;
        break;
    case OFSeekEnd:
        translatedWhence = OFFSET_END;
        break;
    default:
        @throw [OFSeekFailedException exceptionWithStream: self
                                                   offset: offset
                                                   whence: whence
                                                    errNo: EINVAL];
    }

# ifdef OF_AMIGAOS4
    if (!ChangeFilePosition(_handle->handle, offset, translatedWhence))
# else
    SetIoErr(0);
#  ifdef OF_MORPHOS
    if ((ret = Seek64(_handle->handle, offset, translatedWhence)) == -1 ||
#  else
    if ((ret = Seek(_handle->handle, offset, translatedWhence)) == -1 ||
#  endif
      IoErr() != 0)
# endif
        @throw [OFSeekFailedException exceptionWithStream: self
                                                   offset: offset
                                                   whence: whence
                                                    errNo: seekIoErrToErrNo()];

# ifdef OF_AMIGAOS4
    /* ChangeFilePosition() does not return the new offset. */
    if ((ret = GetFilePosition(_handle->handle)) == -1)
# else
    SetIoErr(0);
#  ifdef OF_MORPHOS
    /*
     * Seek() returns the old offset, not the new. It's easier to just call it
     * with an offset of 0 to get the current one than to handle each type
     * separately.
     */
    if ((ret = Seek64(_handle->handle, 0, OFFSET_CURRENT)) == -1 ||
#  else
    if ((ret = Seek(_handle->handle, 0, OFFSET_CURRENT)) == -1 ||
#  endif
      IoErr() != 0)
# endif
        @throw [OFSeekFailedException exceptionWithStream: self
                                                   offset: offset
                                                   whence: whence
                                                    errNo: seekIoErrToErrNo()];
#else
    int translatedWhence;
    switch (whence) {
    case OFSeekSet:
        translatedWhence = SEEK_SET;
        break;
    case OFSeekCurrent:
        translatedWhence = SEEK_CUR;
        break;
    case OFSeekEnd:
        translatedWhence = SEEK_END;
        break;
    default:
        @throw [OFSeekFailedException exceptionWithStream: self
                                                   offset: offset
                                                   whence: whence
                                                    errNo: EINVAL];
    }

# if defined(HAVE_LSEEK64)
    ret = lseek64(_handle, offset, translatedWhence);
# else
    ret = lseek(_handle, offset, translatedWhence);
# endif

    if (ret == -1)
        @throw [OFSeekFailedException exceptionWithStream: self
                                                   offset: offset
                                                   whence: whence
                                                    errNo: errno];
#endif

    _atEndOfStream = false;

    return ret;
}

#ifdef OF_FILE_HANDLE_IS_FD
- (int)fileDescriptorForReading
{
    return _handle;
}

- (int)fileDescriptorForWriting
{
    return _handle;
}
#endif

- (void)close
{
    if (_handle == OFInvalidFileHandle)
        @throw [OFNotOpenException exceptionWithObject: self];

    closeHandle(_handle);
    _handle = OFInvalidFileHandle;

    [super close];
}

- (void)dealloc
{
    if (_initialized && _handle != OFInvalidFileHandle)
        [self close];

    [super dealloc];
}
@end
