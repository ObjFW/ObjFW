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
#include <string.h>

#import "OFSubprocess.h"
#import "OFArray.h"
#import "OFData.h"
#import "OFDictionary.h"
#import "OFLocale.h"
#import "OFString.h"
#import "OFSystemInfo.h"

#import "OFCreateSubprocessFailedException.h"
#import "OFNotOpenException.h"
#import "OFOutOfRangeException.h"
#import "OFReadFailedException.h"
#import "OFWriteFailedException.h"

#include <windows.h>

OF_DIRECT_MEMBERS
@interface OFSubprocess ()
- (OFChar16 *)of_wideEnvironmentForDictionary: (OFDictionary *)dictionary;
- (char *)of_environmentForDictionary: (OFDictionary *)environment;
@end

@implementation OFSubprocess
+ (instancetype)subprocessWithProgram: (OFString *)program
{
    return objc_autoreleaseReturnValue([[self alloc] initWithProgram: program]);
}

+ (instancetype)subprocessWithProgram: (OFString *)program
                            arguments: (OFArray *)arguments
{
    return objc_autoreleaseReturnValue(
      [[self alloc] initWithProgram: program
                          arguments: arguments]);
}

+ (instancetype)subprocessWithProgram: (OFString *)program
                          programName: (OFString *)programName
                            arguments: (OFArray *)arguments
{
    return objc_autoreleaseReturnValue(
      [[self alloc] initWithProgram: program
                        programName: programName
                          arguments: arguments]);
}

+ (instancetype)subprocessWithProgram: (OFString *)program
                          programName: (OFString *)programName
                            arguments: (OFArray *)arguments
                          environment: (OFDictionary *)environment
{
    return objc_autoreleaseReturnValue(
      [[self alloc] initWithProgram: program
                        programName: programName
                          arguments: arguments
                        environment: environment]);
}

- (instancetype)init
{
    OF_INVALID_INIT_METHOD
}

- (instancetype)initWithProgram: (OFString *)program
{
    return [self initWithProgram: program
                     programName: program
                       arguments: nil
                     environment: nil];
}

- (instancetype)initWithProgram: (OFString *)program
                      arguments: (OFArray *)arguments
{
    return [self initWithProgram: program
                     programName: program
                       arguments: arguments
                     environment: nil];
}

- (instancetype)initWithProgram: (OFString *)program
                    programName: (OFString *)programName
                      arguments: (OFArray *)arguments
{
    return [self initWithProgram: program
                     programName: program
                       arguments: arguments
                     environment: nil];
}

- (instancetype)initWithProgram: (OFString *)program
                    programName: (OFString *)programName
                      arguments: (OFArray *)arguments
                    environment: (OFDictionary *)environment
{
    self = [super init];

    @try {
        _handle = INVALID_HANDLE_VALUE;
        _readPipe[0] = _writePipe[1] = NULL;

        SECURITY_ATTRIBUTES sa = {
            .nLength = sizeof(sa),
            .bInheritHandle = TRUE,
            .lpSecurityDescriptor = NULL
        };
        if (!CreatePipe(&_readPipe[0], &_readPipe[1], &sa, 0))
            @throw [OFCreateSubprocessFailedException
              exceptionWithProgram: program
                       programName: programName
                         arguments: arguments
                       environment: environment
                             errNo: 0];

        if (!SetHandleInformation(_readPipe[0], HANDLE_FLAG_INHERIT, 0))
            if (GetLastError() != ERROR_CALL_NOT_IMPLEMENTED)
                @throw [OFCreateSubprocessFailedException
                  exceptionWithProgram: program
                           programName: programName
                             arguments: arguments
                           environment: environment
                                 errNo: 0];

        if (!CreatePipe(&_writePipe[0], &_writePipe[1], &sa, 0))
            @throw [OFCreateSubprocessFailedException
              exceptionWithProgram: program
                       programName: programName
                         arguments: arguments
                       environment: environment
                             errNo: 0];

        if (!SetHandleInformation(_writePipe[1], HANDLE_FLAG_INHERIT, 0))
            if (GetLastError() != ERROR_CALL_NOT_IMPLEMENTED)
                @throw [OFCreateSubprocessFailedException
                  exceptionWithProgram: program
                           programName: programName
                             arguments: arguments
                           environment: environment
                                 errNo: 0];

        void *pool = objc_autoreleasePoolPush();

        OFMutableString *argumentsString =
          [OFMutableString stringWithString: program];
        [argumentsString replaceOccurrencesOfString: @"\\\""
                                         withString: @"\\\\\""];
        [argumentsString replaceOccurrencesOfString: @"\"" withString: @"\\\""];

        if ([argumentsString containsString: @" "]) {
            [argumentsString insertString: @"\"" atIndex: 0];
            [argumentsString appendString: @"\""];
        }

        for (OFString *argument in arguments) {
            OFMutableString *tmp = objc_autorelease([argument mutableCopy]);
            bool containsSpaces = [tmp containsString: @" "];

            [argumentsString appendString: @" "];

            if (containsSpaces)
                [argumentsString appendString: @"\""];

            [tmp replaceOccurrencesOfString: @"\\\"" withString: @"\\\\\""];
            [tmp replaceOccurrencesOfString: @"\"" withString: @"\\\""];

            [argumentsString appendString: tmp];

            if (containsSpaces)
                [argumentsString appendString: @"\""];
        }

        PROCESS_INFORMATION pi = { 0 };
        if ([OFSystemInfo isWindowsNT]) {
            size_t length = argumentsString.UTF16StringLength;
            OFChar16 *argumentsCopy =
              OFAllocMemory(length + 1, sizeof(OFChar16));
            @try {
                OFCopyMemory(argumentsCopy, argumentsString.UTF16String,
                  (length + 1) * 2);

                STARTUPINFOW si = {
                    .cb = sizeof(si),
                    .hStdInput = _writePipe[0],
                    .hStdOutput = _readPipe[1],
                    .hStdError = GetStdHandle(STD_ERROR_HANDLE),
                    .dwFlags = STARTF_USESTDHANDLES
                };
                if (!CreateProcessW(NULL, argumentsCopy, NULL, NULL, TRUE,
                  CREATE_UNICODE_ENVIRONMENT,
                  [self of_wideEnvironmentForDictionary: environment], NULL,
                  &si, &pi))
                    @throw [OFCreateSubprocessFailedException
                      exceptionWithProgram: program
                               programName: programName
                                 arguments: arguments
                               environment: environment
                                     errNo: 0];
            } @finally {
                OFFreeMemory(argumentsCopy);
            }
        } else {
            OFStringEncoding encoding = [OFLocale encoding];

            STARTUPINFOA si = {
                .cb = sizeof(si),
                .hStdInput = _writePipe[0],
                .hStdOutput = _readPipe[1],
                .hStdError = GetStdHandle(STD_ERROR_HANDLE),
                .dwFlags = STARTF_USESTDHANDLES
            };
            if (!CreateProcessA(NULL,
              (char *)[argumentsString cStringWithEncoding: encoding], NULL,
              NULL, TRUE, 0, [self of_environmentForDictionary: environment],
              NULL, &si, &pi))
                @throw [OFCreateSubprocessFailedException
                  exceptionWithProgram: program
                           programName: programName
                             arguments: arguments
                           environment: environment
                                 errNo: 0];
        }

        objc_autoreleasePoolPop(pool);

        _handle = pi.hProcess;
        CloseHandle(pi.hThread);

        CloseHandle(_readPipe[1]);
        CloseHandle(_writePipe[0]);
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    if (_readPipe[0] != NULL)
        [self close];

    [super dealloc];
}

- (OFChar16 *)of_wideEnvironmentForDictionary: (OFDictionary *)environment
{
    if (environment == nil)
        return NULL;

    OFMutableData *env = [OFMutableData dataWithItemSize: sizeof(OFChar16)];

    static const OFChar16 zero[2] = { 0, 0 };
    OFEnumerator *keyEnumerator = [environment keyEnumerator];
    OFEnumerator *objectEnumerator = [environment objectEnumerator];
    OFString *key, *object;
    while ((key = [keyEnumerator nextObject]) != nil &&
      (object = [objectEnumerator nextObject]) != nil) {
        [env addItems: key.UTF16String count: key.UTF16StringLength];
        static const OFChar16 equal = '=';
        [env addItems: &equal count: 1];
        [env addItems: object.UTF16String count: object.UTF16StringLength];
        [env addItems: &zero count: 1];
    }
    [env addItems: zero count: 2];

    return env.mutableItems;
}

- (char *)of_environmentForDictionary: (OFDictionary *)environment
{
    if (environment == nil)
        return NULL;

    OFStringEncoding encoding = [OFLocale encoding];
    OFMutableData *env = [OFMutableData data];

    OFEnumerator *keyEnumerator = [environment keyEnumerator];
    OFEnumerator *objectEnumerator = [environment objectEnumerator];
    OFString *key, *object;
    while ((key = [keyEnumerator nextObject]) != nil &&
      (object = [objectEnumerator nextObject]) != nil) {
        [env addItems: [key cStringWithEncoding: encoding]
                count: [key cStringLengthWithEncoding: encoding]];
        [env addItems: "=" count: 1];
        [env addItems: [object cStringWithEncoding: encoding]
                count: [object cStringLengthWithEncoding: encoding]];
        [env addItems: "" count: 1];
    }
    [env addItems: "\0" count: 2];

    return env.mutableItems;
}

- (bool)lowlevelIsAtEndOfStream
{
    if (_readPipe[0] == NULL)
        @throw [OFNotOpenException exceptionWithObject: self];

    return _atEndOfStream;
}

- (size_t)lowlevelReadIntoBuffer: (void *)buffer length: (size_t)length
{
    if (length > UINT32_MAX)
        @throw [OFOutOfRangeException exception];

    if (_readPipe[0] == NULL)
        @throw [OFNotOpenException exceptionWithObject: self];

    DWORD ret;
    if (!ReadFile(_readPipe[0], buffer, (DWORD)length, &ret, NULL)) {
        if (GetLastError() == ERROR_BROKEN_PIPE) {
            _atEndOfStream = true;
            return 0;
        }

        @throw [OFReadFailedException exceptionWithObject: self
                                          requestedLength: length
                                                    errNo: EIO];
    }

    if (ret == 0)
        _atEndOfStream = true;

    return ret;
}

- (size_t)lowlevelWriteBuffer: (const void *)buffer length: (size_t)length
{
    if (length > UINT32_MAX)
        @throw [OFOutOfRangeException exception];

    if (_writePipe[1] == NULL)
        @throw [OFNotOpenException exceptionWithObject: self];

    DWORD bytesWritten = 0;
    if (!WriteFile(_writePipe[1], buffer, (DWORD)length, &bytesWritten, NULL)) {
        int errNo = EIO;

        if (GetLastError() == ERROR_BROKEN_PIPE)
            errNo = EPIPE;

        @throw [OFWriteFailedException exceptionWithObject: self
                                           requestedLength: length
                                              bytesWritten: bytesWritten
                                                     errNo: errNo];
    }

    return (size_t)bytesWritten;
}

- (void)closeForWriting
{
    if (_readPipe[0] == NULL || _writePipe[1] == NULL)
        @throw [OFNotOpenException exceptionWithObject: self];

    CloseHandle(_writePipe[1]);

    _writePipe[1] = NULL;
}

- (void)close
{
    if (_readPipe[0] == NULL)
        @throw [OFNotOpenException exceptionWithObject: self];

    if (_writePipe[1] != NULL)
        [self closeForWriting];

    CloseHandle(_readPipe[0]);

    if (_handle != INVALID_HANDLE_VALUE) {
        TerminateProcess(_handle, 0);
        CloseHandle(_handle);
    }

    _handle = INVALID_HANDLE_VALUE;
    _readPipe[0] = NULL;

    [super close];
}

- (int)waitForTermination
{
    if (_readPipe[0] == NULL)
        @throw [OFNotOpenException exceptionWithObject: self];

    if (_handle != INVALID_HANDLE_VALUE) {
        WaitForSingleObject(_handle, INFINITE);

        DWORD exitCode;
        if (GetExitCodeProcess(_handle, &exitCode))
            _status = exitCode;
        else
            _status = GetLastError();

        CloseHandle(_handle);
        _handle = INVALID_HANDLE_VALUE;
    }

    return _status;
}
@end
