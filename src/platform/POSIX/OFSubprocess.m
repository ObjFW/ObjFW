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

#include <signal.h>

#ifdef HAVE_SYS_WAIT_H
# include <sys/wait.h>
#endif

#include "unistd_wrapper.h"
#ifdef HAVE_SPAWN_H
# include <spawn.h>
#endif

#import "OFSubprocess.h"
#import "OFString.h"
#import "OFArray.h"
#import "OFDictionary.h"
#import "OFLocale.h"

#import "OFCreateSubprocessFailedException.h"
#import "OFNotOpenException.h"
#import "OFOutOfRangeException.h"
#import "OFReadFailedException.h"
#import "OFWriteFailedException.h"

#ifndef OF_MACOS
extern char **environ;
#else
# include <crt_externs.h>
# define environ (*_NSGetEnviron())
#endif

OF_DIRECT_MEMBERS
@interface OFSubprocess ()
- (void)of_getArgv: (char ***)argv
    forProgramName: (OFString *)programName
      andArguments: (OFArray *)arguments;
- (char **)of_environmentForDictionary: (OFDictionary *)dictionary;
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
        void *pool = objc_autoreleasePoolPush();

        _pid = -1;
        _readPipe[0] = _readPipe[1] = -1;
        _writePipe[0] = _writePipe[1] = -1;

        char **argv = NULL, **env = NULL;
        @try {
            if (pipe(_readPipe) != 0 || pipe(_writePipe) != 0)
                @throw [OFCreateSubprocessFailedException
                  exceptionWithProgram: program
                           programName: programName
                             arguments: arguments
                           environment: environment
                                 errNo: errno];

            const char *path = [program
              cStringWithEncoding: [OFLocale encoding]];
            [self of_getArgv: &argv
              forProgramName: programName
                andArguments: arguments];

            env = [self of_environmentForDictionary: environment];
#if defined(HAVE_POSIX_SPAWNP) && defined(HAVE_SPAWN_H)
            posix_spawn_file_actions_t actions;
            if (posix_spawn_file_actions_init(&actions) != 0)
                @throw [OFCreateSubprocessFailedException
                  exceptionWithProgram: program
                           programName: programName
                             arguments: arguments
                           environment: environment
                                 errNo: errno];

            posix_spawnattr_t attr;
            if (posix_spawnattr_init(&attr) != 0) {
                posix_spawn_file_actions_destroy(&actions);

                @throw [OFCreateSubprocessFailedException
                  exceptionWithProgram: program
                           programName: programName
                             arguments: arguments
                           environment: environment
                                 errNo: errno];
            }

            @try {
                if (posix_spawn_file_actions_addclose(&actions,
                  _readPipe[0]) != 0 ||
                  posix_spawn_file_actions_addclose(&actions,
                  _writePipe[1]) != 0 ||
                  posix_spawn_file_actions_adddup2(&actions,
                  _writePipe[0], 0) != 0 ||
                  posix_spawn_file_actions_adddup2(&actions,
                  _readPipe[1], 1) != 0)
                    @throw [OFCreateSubprocessFailedException
                      exceptionWithProgram: program
                               programName: programName
                                 arguments: arguments
                               environment: environment
                                     errNo: errno];

# ifdef POSIX_SPAWN_CLOEXEC_DEFAULT
                if (posix_spawnattr_setflags(&attr,
                  POSIX_SPAWN_CLOEXEC_DEFAULT) != 0)
                    @throw [OFCreateSubprocessFailedException
                      exceptionWithProgram: program
                               programName: programName
                                 arguments: arguments
                               environment: environment
                                     errNo: errno];
# endif

                if (posix_spawnp(&_pid, path, &actions, &attr, argv,
                  (env != NULL ? env : environ)) != 0)
                    @throw [OFCreateSubprocessFailedException
                      exceptionWithProgram: program
                               programName: programName
                                 arguments: arguments
                               environment: environment
                                     errNo: errno];
            } @finally {
                posix_spawn_file_actions_destroy(&actions);
                posix_spawnattr_destroy(&attr);
            }
#else
            _pid = vfork();
            if (_pid == 0) {
                if (env != NULL)
                    environ = env;

                close(_readPipe[0]);
                close(_writePipe[1]);
                dup2(_writePipe[0], 0);
                dup2(_readPipe[1], 1);
                execvp(path, argv);

                _exit(EXIT_FAILURE);
            }

            if (_pid == -1)
                @throw [OFCreateSubprocessFailedException
                  exceptionWithProgram: program
                           programName: programName
                             arguments: arguments
                           environment: environment
                                 errNo: errno];
#endif
        } @finally {
            if (_readPipe[1] != -1)
                close(_readPipe[1]);
            if (_writePipe[0] != -1)
                close(_writePipe[0]);
            OFFreeMemory(argv);

            if (env != NULL)
                for (char **iter = env; *iter != NULL; iter++)
                    OFFreeMemory(*iter);

            OFFreeMemory(env);
        }

        objc_autoreleasePoolPop(pool);
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    if (_readPipe[0] != -1)
        [self close];

    [super dealloc];
}

- (void)of_getArgv: (char ***)argv
    forProgramName: (OFString *)programName
      andArguments: (OFArray *)arguments
{
    OFStringEncoding encoding = [OFLocale encoding];
    OFString *const *objects = arguments.objects;
    size_t count = arguments.count;

    *argv = OFAllocMemory(count + 2, sizeof(char *));
    @try {
        (*argv)[0] = (char *)[programName cStringWithEncoding: encoding];

        size_t i;
        for (i = 0; i < count; i++)
            (*argv)[i + 1] = (char *)[objects[i] cStringWithEncoding: encoding];

        (*argv)[i + 1] = NULL;
    } @catch (id e) {
        OFFreeMemory(*argv);
        @throw e;
    }
}

- (char **)of_environmentForDictionary: (OFDictionary *)environment
{
    if (environment == nil)
        return NULL;

    OFStringEncoding encoding = [OFLocale encoding];
    size_t count = environment.count;

    char **envp = OFAllocZeroedMemory(count + 1, sizeof(char *));
    @try {
        OFEnumerator *keyEnumerator = [environment keyEnumerator];
        OFEnumerator *objectEnumerator = [environment objectEnumerator];

        for (size_t i = 0; i < count; i++) {
            OFString *key = [keyEnumerator nextObject];
            OFString *object = [objectEnumerator nextObject];

            size_t keyLen = [key cStringLengthWithEncoding: encoding];
            size_t objectLen = [object cStringLengthWithEncoding: encoding];

            envp[i] = OFAllocMemory(keyLen + objectLen + 2, 1);

            OFCopyMemory(envp[i], [key cStringWithEncoding: encoding], keyLen);
            envp[i][keyLen] = '=';
            OFCopyMemory(envp[i] + keyLen + 1,
              [object cStringWithEncoding: encoding], objectLen);
            envp[i][keyLen + objectLen + 1] = '\0';
        }
    } @catch (id e) {
        for (size_t i = 0; i < count; i++)
            OFFreeMemory(envp[i]);

        OFFreeMemory(envp);

        @throw e;
    }

    return envp;
}

- (bool)lowlevelIsAtEndOfStream
{
    if (_readPipe[0] == -1)
        @throw [OFNotOpenException exceptionWithObject: self];

    return _atEndOfStream;
}

- (size_t)lowlevelReadIntoBuffer: (void *)buffer length: (size_t)length
{
    if (_readPipe[0] == -1)
        @throw [OFNotOpenException exceptionWithObject: self];

    ssize_t ret = read(_readPipe[0], buffer, length);
    if (ret < 0)
        @throw [OFReadFailedException exceptionWithObject: self
                                          requestedLength: length
                                                    errNo: errno];

    if (ret == 0)
        _atEndOfStream = true;

    return ret;
}

- (size_t)lowlevelWriteBuffer: (const void *)buffer length: (size_t)length
{
    if (_writePipe[1] == -1)
        @throw [OFNotOpenException exceptionWithObject: self];

    if (length > SSIZE_MAX)
        @throw [OFOutOfRangeException exception];

    ssize_t bytesWritten = write(_writePipe[1], buffer, length);
    if (bytesWritten < 0)
        @throw [OFWriteFailedException exceptionWithObject: self
                                           requestedLength: length
                                              bytesWritten: 0
                                                     errNo: errno];

    return (size_t)bytesWritten;
}

- (int)fileDescriptorForReading
{
    return _readPipe[0];
}

- (int)fileDescriptorForWriting
{
    return _writePipe[1];
}

- (void)closeForWriting
{
    if (_readPipe[0] == -1 || _writePipe[1] == -1)
        @throw [OFNotOpenException exceptionWithObject: self];

    close(_writePipe[1]);

    _writePipe[1] = -1;
}

- (void)close
{
    if (_readPipe[0] == -1)
        @throw [OFNotOpenException exceptionWithObject: self];

    if (_writePipe[1] != -1)
        [self closeForWriting];

    close(_readPipe[0]);

    if (_pid != -1) {
        kill(_pid, SIGTERM);
        waitpid(_pid, &_status, WNOHANG);
    }

    _pid = -1;
    _readPipe[0] = -1;

    [super close];
}

- (int)waitForTermination
{
    if (_readPipe[0] == -1)
        @throw [OFNotOpenException exceptionWithObject: self];

    if (_pid != -1) {
        waitpid(_pid, &_status, 0);
        _pid = -1;
    }

    int status = _status;
    return WEXITSTATUS(status);
}
@end
