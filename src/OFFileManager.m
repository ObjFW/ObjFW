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

#define OF_FILE_MANAGER_M

#include <errno.h>
#include <limits.h>
#include "unistd_wrapper.h"

#include "platform.h"

#ifdef OF_DJGPP
# include <syslimits.h>
#endif
#ifdef OF_PSP
# include <sys/syslimits.h>
#endif

#import "OFArray.h"
#import "OFData.h"
#import "OFDate.h"
#import "OFDictionary.h"
#ifdef OF_HAVE_FILES
# import "OFFile.h"
# import "OFFile+Private.h"
#endif
#import "OFFileManager.h"
#import "OFIRI.h"
#import "OFIRIHandler.h"
#import "OFLocale.h"
#import "OFNumber.h"
#import "OFStream.h"
#import "OFString.h"
#import "OFSystemInfo.h"

#import "OFChangeCurrentDirectoryFailedException.h"
#import "OFCopyItemFailedException.h"
#import "OFCreateDirectoryFailedException.h"
#import "OFGetCurrentDirectoryFailedException.h"
#import "OFGetItemAttributesFailedException.h"
#import "OFInitializationFailedException.h"
#import "OFInvalidArgumentException.h"
#import "OFMoveItemFailedException.h"
#import "OFNotImplementedException.h"
#import "OFOutOfMemoryException.h"
#import "OFOutOfRangeException.h"
#import "OFRemoveItemFailedException.h"
#import "OFReplaceItemFailedException.h"
#import "OFUndefinedKeyException.h"
#import "OFUnsupportedProtocolException.h"

#ifdef OF_WINDOWS
# include <windows.h>
# include <direct.h>
# include <ntdef.h>
#endif

#ifdef OF_AMIGAOS
# define Class IntuitionClass
# include <proto/exec.h>
# include <proto/dos.h>
# undef Class
#endif

#ifdef OF_MINT
# include <bits/local_lim.h>
#endif

@interface OFDefaultFileManager: OFFileManager
@end

#ifdef OF_AMIGAOS4
# define CurrentDir(lock) SetCurrentDir(lock)
#endif

#ifdef OF_AMIGAOS
# undef OFFileSize
# undef OFFileType
# undef OFFilePOSIXPermissions
# undef OFFileOwnerAccountID
# undef OFFileGroupOwnerAccountID
# undef OFFileOwnerAccountName
# undef OFFileGroupOwnerAccountName
# undef OFFileLastAccessDate
# undef OFFileModificationDate
# undef OFFileStatusChangeDate
# undef OFFileCreationDate
# undef OFFileSymbolicLinkDestination
# undef OFFileExtendedAttributesNames
# undef OFFileAmigaProtection
# undef OFFileAmigaComment
# undef OFFileMSDOSAttributes
# undef OFFileTypeRegular
# undef OFFileTypeDirectory
# undef OFFileTypeSymbolicLink
# undef OFFileTypeFIFO
# undef OFFileTypeCharacterSpecial
# undef OFFileTypeBlockSpecial
# undef OFFileTypeSocket
# undef OFFileTypeUnknown
#endif

const OFFileAttributeKey OFFileSize = @"OFFileSize";
const OFFileAttributeKey OFFileType = @"OFFileType";
const OFFileAttributeKey OFFilePOSIXPermissions = @"OFFilePOSIXPermissions";
const OFFileAttributeKey OFFileOwnerAccountID = @"OFFileOwnerAccountID";
const OFFileAttributeKey OFFileGroupOwnerAccountID =
  @"OFFileGroupOwnerAccountID";
const OFFileAttributeKey OFFileOwnerAccountName = @"OFFileOwnerAccountName";
const OFFileAttributeKey OFFileGroupOwnerAccountName =
  @"OFFileGroupOwnerAccountName";
const OFFileAttributeKey OFFileLastAccessDate = @"OFFileLastAccessDate";
const OFFileAttributeKey OFFileModificationDate = @"OFFileModificationDate";
const OFFileAttributeKey OFFileStatusChangeDate = @"OFFileStatusChangeDate";
const OFFileAttributeKey OFFileCreationDate = @"OFFileCreationDate";
const OFFileAttributeKey OFFileSymbolicLinkDestination =
  @"OFFileSymbolicLinkDestination";
const OFFileAttributeKey OFFileExtendedAttributesNames =
  @"OFFileExtendedAttributesNames";
const OFFileAttributeKey OFFileAmigaProtection = @"OFFileAmigaProtection";
const OFFileAttributeKey OFFileAmigaComment = @"OFFileAmigaComment";
const OFFileAttributeKey OFFileMSDOSAttributes = @"OFFileMSDOSAttributes";

const OFFileAttributeType OFFileTypeRegular = @"OFFileTypeRegular";
const OFFileAttributeType OFFileTypeDirectory = @"OFFileTypeDirectory";
const OFFileAttributeType OFFileTypeSymbolicLink = @"OFFileTypeSymbolicLink";
const OFFileAttributeType OFFileTypeFIFO = @"OFFileTypeFIFO";
const OFFileAttributeType OFFileTypeCharacterSpecial =
  @"OFFileTypeCharacterSpecial";
const OFFileAttributeType OFFileTypeBlockSpecial = @"OFFileTypeBlockSpecial";
const OFFileAttributeType OFFileTypeSocket = @"OFFileTypeSocket";
const OFFileAttributeType OFFileTypeUnknown = @"OFFileTypeUnknown";

#ifdef OF_AMIGAOS
const OFFileAttributeKey *
OFFileSizeRef(void)
{
    return &OFFileSize;
}

const OFFileAttributeKey *
OFFileTypeRef(void)
{
    return &OFFileType;
}

const OFFileAttributeKey *
OFFilePOSIXPermissionsRef(void)
{
    return &OFFilePOSIXPermissions;
}

const OFFileAttributeKey *
OFFileOwnerAccountIDRef(void)
{
    return &OFFileOwnerAccountID;
}

const OFFileAttributeKey *
OFFileGroupOwnerAccountIDRef(void)
{
    return &OFFileGroupOwnerAccountID;
}

const OFFileAttributeKey *
OFFileOwnerAccountNameRef(void)
{
    return &OFFileOwnerAccountName;
}

const OFFileAttributeKey *
OFFileGroupOwnerAccountNameRef(void)
{
    return &OFFileGroupOwnerAccountName;
}

const OFFileAttributeKey *
OFFileLastAccessDateRef(void)
{
    return &OFFileLastAccessDate;
}

const OFFileAttributeKey *
OFFileModificationDateRef(void)
{
    return &OFFileModificationDate;
}

const OFFileAttributeKey *
OFFileStatusChangeDateRef(void)
{
    return &OFFileStatusChangeDate;
}

const OFFileAttributeKey *
OFFileCreationDateRef(void)
{
    return &OFFileCreationDate;
}

const OFFileAttributeKey *
OFFileSymbolicLinkDestinationRef(void)
{
    return &OFFileSymbolicLinkDestination;
}

const OFFileAttributeKey *
OFFileExtendedAttributesNamesRef(void)
{
    return &OFFileExtendedAttributesNames;
}

const OFFileAttributeKey *
OFFileAmigaProtectionRef(void)
{
    return &OFFileAmigaProtection;
}

const OFFileAttributeKey *
OFFileAmigaCommentRef(void)
{
    return &OFFileAmigaComment;
}

const OFFileAttributeKey *
OFFileMSDOSAttributesRef(void)
{
    return &OFFileMSDOSAttributes;
}

const OFFileAttributeType *
OFFileTypeRegularRef(void)
{
    return &OFFileTypeRegular;
}

const OFFileAttributeType *
OFFileTypeDirectoryRef(void)
{
    return &OFFileTypeDirectory;
}

const OFFileAttributeType *
OFFileTypeSymbolicLinkRef(void)
{
    return &OFFileTypeSymbolicLink;
}

const OFFileAttributeType *
OFFileTypeFIFORef(void)
{
    return &OFFileTypeFIFO;
}

const OFFileAttributeType *
OFFileTypeCharacterSpecialRef(void)
{
    return &OFFileTypeCharacterSpecial;
}

const OFFileAttributeType *
OFFileTypeBlockSpecialRef(void)
{
    return &OFFileTypeBlockSpecial;
}

const OFFileAttributeType *
OFFileTypeSocketRef(void)
{
    return &OFFileTypeSocket;
}

const OFFileAttributeType *
OFFileTypeUnknownRef(void)
{
    return &OFFileTypeUnknown;
}
#endif

static OFFileManager *defaultManager;

#ifdef OF_AMIGAOS
static bool dirChanged = false;
static BPTR originalDirLock = 0;

OF_DESTRUCTOR()
{
    if (dirChanged)
        UnLock(CurrentDir(originalDirLock));
}
#endif

static id
attributeForKeyOrException(OFFileAttributes attributes, OFFileAttributeKey key)
{
    id object = [attributes objectForKey: key];

    if (object == nil)
        @throw [OFUndefinedKeyException exceptionWithObject: attributes
                                                        key: key];

    return object;
}

@implementation OFFileManager
+ (void)initialize
{
    if (self != [OFFileManager class])
        return;

#ifdef OF_HAVE_FILES
    /*
     * Make sure OFFile is initialized.
     * On some systems, this is needed to initialize the file system driver.
     */
    [OFFile class];
#endif

    defaultManager = [[OFDefaultFileManager alloc] init];
}

+ (OFFileManager *)defaultManager
{
    return defaultManager;
}

#ifdef OF_HAVE_FILES
- (OFString *)currentDirectoryPath
{
# if defined(OF_WINDOWS)
    OFString *ret;

    @synchronized ([OFFileManager class]) {
        if ([OFSystemInfo isWindowsNT]) {
            DWORD length, bufferLength;
            wchar_t *buffer = NULL;

            do {
                OFFreeMemory(buffer);

                bufferLength = GetCurrentDirectoryW(0, NULL);
                if (bufferLength > MAXDWORD - 1)
                    @throw [OFOutOfRangeException exception];

                buffer = OFAllocMemory(bufferLength + 1, sizeof(wchar_t));
                length = GetCurrentDirectoryW(bufferLength + 1, buffer);
            } while (length > bufferLength);

            if (length == 0) {
                int errNo = _OFFileErrorToErrNo();

                OFFreeMemory(buffer);

                @throw [OFGetCurrentDirectoryFailedException
                  exceptionWithErrNo: errNo];
            }

            @try {
                ret = [OFString stringWithUTF16String: buffer length: length];
            } @finally {
                OFFreeMemory(buffer);
            }
        } else {
            DWORD length, bufferLength;
            char *buffer = NULL;

            do {
                OFFreeMemory(buffer);

                bufferLength = GetCurrentDirectoryA(0, NULL);
                if (bufferLength > MAXDWORD - 1)
                    @throw [OFOutOfRangeException exception];

                buffer = OFAllocMemory(bufferLength + 1, 1);
                length = GetCurrentDirectoryA(bufferLength + 1, buffer);
            } while (length > bufferLength);

            if (length == 0) {
                int errNo = _OFFileErrorToErrNo();

                OFFreeMemory(buffer);

                @throw [OFGetCurrentDirectoryFailedException
                  exceptionWithErrNo: errNo];
            }

            @try {
                ret = [OFString stringWithCString: buffer
                                         encoding: [OFLocale encoding]
                                           length: length];
            } @finally {
                OFFreeMemory(buffer);
            }
        }
    }

    return ret;
# elif defined(OF_AMIGAOS)
    char buffer[512];

    if (!NameFromLock(((struct Process *)FindTask(NULL))->pr_CurrentDir, buffer,
      512)) {
        if (IoErr() == ERROR_LINE_TOO_LONG)
            @throw [OFOutOfRangeException exception];

        return nil;
    }

    return [OFString stringWithCString: buffer encoding: [OFLocale encoding]];
# elif defined(OF_GLIBC)
    char *buffer = getcwd(NULL, 0);
    if (buffer == NULL)
        @throw [OFGetCurrentDirectoryFailedException exceptionWithErrNo: errno];

    OFString *path;
    @try {
        path = [OFString stringWithCString: buffer
                                  encoding: [OFLocale encoding]];
    } @finally {
        free(buffer);
    }

    return path;
# else
    char buffer[PATH_MAX];

    if ((getcwd(buffer, PATH_MAX)) == NULL)
        @throw [OFGetCurrentDirectoryFailedException exceptionWithErrNo: errno];

#  ifdef OF_DJGPP
    /*
     * For some reason, getcwd() returns forward slashes on DJGPP, even though
     * the native format is to use backwards slashes.
     */
    for (char *tmp = buffer; *tmp != '\0'; tmp++)
        if (*tmp == '/')
            *tmp = '\\';
#  endif

    return [OFString stringWithCString: buffer encoding: [OFLocale encoding]];
# endif
}

- (OFIRI *)currentDirectoryIRI
{
    void *pool = objc_autoreleasePoolPush();

    OFIRI *ret = [OFIRI fileIRIWithPath: self.currentDirectoryPath
                            isDirectory: true];
    ret = objc_retain(ret);

    objc_autoreleasePoolPop(pool);

    return objc_autoreleaseReturnValue(ret);
}
#endif

- (OFFileAttributes)attributesOfItemAtIRI: (OFIRI *)IRI
{
    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    OFIRIHandler *IRIHandler;
    if ((IRIHandler = [OFIRIHandler handlerForIRI: IRI]) == nil)
        @throw [OFUnsupportedProtocolException exceptionWithIRI: IRI];

    return [IRIHandler attributesOfItemAtIRI: IRI];
}

#ifdef OF_HAVE_FILES
- (OFFileAttributes)attributesOfItemAtPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    OFFileAttributes ret =
      objc_retain([self attributesOfItemAtIRI: [OFIRI fileIRIWithPath: path
                                                          isDirectory: false]]);

    objc_autoreleasePoolPop(pool);

    return objc_autoreleaseReturnValue(ret);
}
#endif

- (void)setAttributes: (OFFileAttributes)attributes ofItemAtIRI: (OFIRI *)IRI
{
    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    OFIRIHandler *IRIHandler;
    if ((IRIHandler = [OFIRIHandler handlerForIRI: IRI]) == nil)
        @throw [OFUnsupportedProtocolException exceptionWithIRI: IRI];

    [IRIHandler setAttributes: attributes ofItemAtIRI: IRI];
}

#ifdef OF_HAVE_FILES
- (void)setAttributes: (OFFileAttributes)attributes
         ofItemAtPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    [self setAttributes: attributes
            ofItemAtIRI: [OFIRI fileIRIWithPath: path isDirectory: false]];

    objc_autoreleasePoolPop(pool);
}
#endif

- (bool)fileExistsAtIRI: (OFIRI *)IRI
{
    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    OFIRIHandler *IRIHandler;
    if ((IRIHandler = [OFIRIHandler handlerForIRI: IRI]) == nil)
        @throw [OFUnsupportedProtocolException exceptionWithIRI: IRI];

    return [IRIHandler fileExistsAtIRI: IRI];
}

#ifdef OF_HAVE_FILES
- (bool)fileExistsAtPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    bool ret = [self fileExistsAtIRI: [OFIRI fileIRIWithPath: path
                                                 isDirectory: false]];

    objc_autoreleasePoolPop(pool);

    return ret;
}
#endif

- (bool)directoryExistsAtIRI: (OFIRI *)IRI
{
    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    OFIRIHandler *IRIHandler;
    if ((IRIHandler = [OFIRIHandler handlerForIRI: IRI]) == nil)
        @throw [OFUnsupportedProtocolException exceptionWithIRI: IRI];

    return [IRIHandler directoryExistsAtIRI: IRI];
}

#ifdef OF_HAVE_FILES
- (bool)directoryExistsAtPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    bool ret = [self directoryExistsAtIRI: [OFIRI fileIRIWithPath: path
                                                      isDirectory: true]];

    objc_autoreleasePoolPop(pool);

    return ret;
}
#endif

- (void)createDirectoryAtIRI: (OFIRI *)IRI
{
    void *pool = objc_autoreleasePoolPush();

    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    OFIRIHandler *IRIHandler;
    if ((IRIHandler = [OFIRIHandler handlerForIRI: IRI]) == nil)
        @throw [OFUnsupportedProtocolException exceptionWithIRI: IRI];

    [IRIHandler createDirectoryAtIRI: IRI];

    objc_autoreleasePoolPop(pool);
}

- (void)createDirectoryAtIRI: (OFIRI *)IRI createParents: (bool)createParents
{
    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    if (!createParents) {
        [self createDirectoryAtIRI: IRI];

        objc_autoreleasePoolPop(pool);
        return;
    }

    /*
     * Try blindly creating the directory first.
     *
     * The reason for this is that we might be sandboxed, so attempting to
     * create any of the parent directories will fail, while creating the
     * directory itself will work.
     */

    if ([self directoryExistsAtIRI: IRI]) {
        objc_autoreleasePoolPop(pool);
        return;
    }

    @try {
        [self createDirectoryAtIRI: IRI];

        objc_autoreleasePoolPop(pool);
        return;
    } @catch (OFCreateDirectoryFailedException *e) {
        /*
         * If we didn't fail because any of the parents is missing, there is no
         * point in trying to create the parents.
         */
        if (e.errNo != ENOENT)
            @throw e;
    }

    /*
     * Because we might be sandboxed (and for remote IRIs don't even know
     * anything at all), we generate the IRI for every component. We then
     * iterate them in reverse order until we find the first existing
     * directory, and then create subdirectories from there.
     */
    OFMutableIRI *mutableIRI = objc_autorelease([IRI mutableCopy]);
    mutableIRI.percentEncodedPath = @"/";

    OFArray OF_GENERIC(OFString *) *components = IRI.pathComponents;
    OFMutableArray OF_GENERIC(OFIRI *) *componentIRIs =
      [OFMutableArray arrayWithCapacity: components.count];

    for (OFString *component in components) {
        [mutableIRI appendPathComponent: component];

        if (![mutableIRI.percentEncodedPath isEqual: @"/"])
            [componentIRIs addObject: objc_autorelease([mutableIRI copy])];
    }

    size_t componentIRICount = componentIRIs.count;
    ssize_t i;
    for (i = componentIRICount - 1; i > 0; i--)
        if ([self directoryExistsAtIRI: [componentIRIs objectAtIndex: i]])
            break;

    if (++i == (ssize_t)componentIRICount) {
        /*
         * The IRI exists, even though before we made sure it did not.
         * That means it was created in the meantime by something else, so
         * we're done here.
         */
        objc_autoreleasePoolPop(pool);
        return;
    }

    for (; i < (ssize_t)componentIRICount; i++)
        [self createDirectoryAtIRI: [componentIRIs objectAtIndex: i]];

    objc_autoreleasePoolPop(pool);
}

#ifdef OF_HAVE_FILES
- (void)createDirectoryAtPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    [self createDirectoryAtIRI: [OFIRI fileIRIWithPath: path
                                           isDirectory: true]];

    objc_autoreleasePoolPop(pool);
}

- (void)createDirectoryAtPath: (OFString *)path
                createParents: (bool)createParents
{
    void *pool = objc_autoreleasePoolPush();

    [self createDirectoryAtIRI: [OFIRI fileIRIWithPath: path isDirectory: true]
                 createParents: createParents];

    objc_autoreleasePoolPop(pool);
}
#endif

- (OFArray OF_GENERIC(OFIRI *) *)contentsOfDirectoryAtIRI: (OFIRI *)IRI
{
    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    OFIRIHandler *IRIHandler;
    if ((IRIHandler = [OFIRIHandler handlerForIRI: IRI]) == nil)
        @throw [OFUnsupportedProtocolException exceptionWithIRI: IRI];

    return [IRIHandler contentsOfDirectoryAtIRI: IRI];
}

#ifdef OF_HAVE_FILES
- (OFArray OF_GENERIC(OFString *) *)contentsOfDirectoryAtPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    OFArray OF_GENERIC(OFIRI *) *IRIs = [self contentsOfDirectoryAtIRI:
      [OFIRI fileIRIWithPath: path isDirectory: true]];
    OFMutableArray OF_GENERIC(OFString *) *ret =
      [OFMutableArray arrayWithCapacity: IRIs.count];

    for (OFIRI *IRI in IRIs)
        [ret addObject: IRI.lastPathComponent];

    [ret makeImmutable];
    ret = objc_retain(ret);

    objc_autoreleasePoolPop(pool);

    return objc_autoreleaseReturnValue(ret);
}

- (OFArray OF_GENERIC(OFString *) *)subpathsOfDirectoryAtPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();
    OFMutableArray OF_GENERIC(OFString *) *ret =
      [OFMutableArray arrayWithObject: path];

    for (OFString *subpath in [self contentsOfDirectoryAtPath: path]) {
        void *pool2 = objc_autoreleasePoolPush();
        OFString *fullSubpath = [path stringByAppendingPathComponent: subpath];
        OFFileAttributes attributes =
          [self attributesOfItemAtPath: fullSubpath];

        if ([attributes.fileType isEqual: OFFileTypeDirectory])
            [ret addObjectsFromArray:
              [self subpathsOfDirectoryAtPath: fullSubpath]];
        else
            [ret addObject: fullSubpath];

        objc_autoreleasePoolPop(pool2);
    }

    [ret makeImmutable];
    ret = objc_retain(ret);

    objc_autoreleasePoolPop(pool);

    return objc_autoreleaseReturnValue(ret);
}

- (void)changeCurrentDirectoryPath: (OFString *)path
{
    if (path == nil)
        @throw [OFInvalidArgumentException exception];

# if defined(OF_WINDOWS)
    @synchronized ([OFFileManager class]) {
        bool success;
        if ([OFSystemInfo isWindowsNT])
            success = SetCurrentDirectoryW(path.UTF16String);
        else
            success = SetCurrentDirectoryA(
              [path cStringWithEncoding: [OFLocale encoding]]);

        if (!success)
            @throw [OFChangeCurrentDirectoryFailedException
              exceptionWithPath: path
                          errNo: _OFFileErrorToErrNo()];

        OFString *fullPath = self.currentDirectoryPath;
        if ([fullPath characterAtIndex: 1] == ':') {
            OFString *key = [OFString stringWithFormat: @"=%C:",
              [fullPath characterAtIndex: 0]];

            if ([OFSystemInfo isWindowsNT])
                SetEnvironmentVariableW(key.UTF16String, fullPath.UTF16String);
            else {
                OFStringEncoding encoding = [OFLocale encoding];
                SetEnvironmentVariableA([key cStringWithEncoding: encoding],
                  [fullPath cStringWithEncoding: encoding]);
            }
        }
    }
# elif defined(OF_AMIGAOS)
    BPTR lock, oldLock;

    if ((lock = Lock([path cStringWithEncoding: [OFLocale encoding]],
      SHARED_LOCK)) == 0)
        @throw [OFChangeCurrentDirectoryFailedException
          exceptionWithPath: path
                      errNo: _OFFileIoErrToErrNo()];

    oldLock = CurrentDir(lock);

    if (!dirChanged)
        originalDirLock = oldLock;
    else
        UnLock(oldLock);

    dirChanged = true;
# else
    if (chdir([path cStringWithEncoding: [OFLocale encoding]]) != 0)
        @throw [OFChangeCurrentDirectoryFailedException
          exceptionWithPath: path
                      errNo: errno];
# endif
}

- (void)changeCurrentDirectoryIRI: (OFIRI *)IRI
{
    void *pool = objc_autoreleasePoolPush();

    [self changeCurrentDirectoryPath: IRI.fileSystemRepresentation];

    objc_autoreleasePoolPop(pool);
}

- (void)copyItemAtPath: (OFString *)source toPath: (OFString *)destination
{
    void *pool = objc_autoreleasePoolPush();

    [self copyItemAtIRI: [OFIRI fileIRIWithPath: source isDirectory: false]
                  toIRI: [OFIRI fileIRIWithPath: destination
                                    isDirectory: false]];

    objc_autoreleasePoolPop(pool);
}
#endif

- (void)copyItemAtIRI: (OFIRI *)source toIRI: (OFIRI *)destination
{
    if (source == nil || destination == nil)
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    OFIRIHandler *IRIHandler;
    if ((IRIHandler = [OFIRIHandler handlerForIRI: source]) == nil)
        @throw [OFUnsupportedProtocolException exceptionWithIRI: source];

    if ([IRIHandler copyItemAtIRI: source toIRI: destination]) {
        objc_autoreleasePoolPop(pool);
        return;
    }

    if ([self fileExistsAtIRI: destination])
        @throw [OFCopyItemFailedException exceptionWithSourceIRI: source
                                                  destinationIRI: destination
                                                           errNo: EEXIST];

    OFFileAttributes attributes;
    @try {
        attributes = [self attributesOfItemAtIRI: source];
    } @catch (OFGetItemAttributesFailedException *e) {
        @throw [OFCopyItemFailedException exceptionWithSourceIRI: source
                                                  destinationIRI: destination
                                                           errNo: e.errNo];
    }

    OFFileAttributeType type = attributes.fileType;
    if ([type isEqual: OFFileTypeDirectory]) {
        OFArray OF_GENERIC(OFIRI *) *contents;

        @try {
            [self createDirectoryAtIRI: destination];

            @try {
                OFFileAttributeKey key = OFFilePOSIXPermissions;
                OFNumber *permissions = [attributes objectForKey: key];
                OFFileAttributes destinationAttributes;

                if (permissions != nil) {
                    destinationAttributes = [OFDictionary
                      dictionaryWithObject: permissions
                                    forKey: key];
                    [self setAttributes: destinationAttributes
                            ofItemAtIRI: destination];
                }
            } @catch (OFNotImplementedException *e) {
            }

            contents = [self contentsOfDirectoryAtIRI: source];
        } @catch (id e) {
            /*
             * Only convert exceptions to OFCopyItemFailedException that have
             * an errNo property. This covers all I/O related exceptions from
             * the operations used to copy an item, all others should be left
             * as is.
             */
            if ([e respondsToSelector: @selector(errNo)])
                @throw [OFCopyItemFailedException
                  exceptionWithSourceIRI: source
                          destinationIRI: destination
                                   errNo: [e errNo]];

            @throw e;
        }

        for (OFIRI *item in contents) {
            void *pool2 = objc_autoreleasePoolPush();
            OFIRI *destinationIRI = [destination IRIByAppendingPathComponent:
              item.lastPathComponent];

            [self copyItemAtIRI: item toIRI: destinationIRI];

            objc_autoreleasePoolPop(pool2);
        }
    } else if ([type isEqual: OFFileTypeRegular]) {
        const size_t bufferSize = 16384;

        OFStream *sourceStream = nil;
        OFStream *destinationStream = nil;
        char *buffer = OFAllocMemory(1, bufferSize);
        @try {
            sourceStream = [OFIRIHandler openItemAtIRI: source mode: @"r"];
            destinationStream = [OFIRIHandler openItemAtIRI: destination
                                                       mode: @"w"];

            while (!sourceStream.atEndOfStream) {
                size_t length;

                length = [sourceStream readIntoBuffer: buffer
                                               length: bufferSize];
                [destinationStream writeBuffer: buffer length: length];
            }

            @try {
                OFFileAttributeKey key = OFFilePOSIXPermissions;
                OFNumber *permissions = [attributes objectForKey: key];
                OFFileAttributes destinationAttributes;

                if (permissions != nil) {
                    destinationAttributes = [OFDictionary
                      dictionaryWithObject: permissions
                                    forKey: key];
                    [self setAttributes: destinationAttributes
                            ofItemAtIRI: destination];
                }
            } @catch (OFNotImplementedException *e) {
            }
        } @catch (id e) {
            /*
             * Only convert exceptions to OFCopyItemFailedException that have
             * an errNo property. This covers all I/O related exceptions from
             * the operations used to copy an item, all others should be left
             * as is.
             */
            if ([e respondsToSelector: @selector(errNo)])
                @throw [OFCopyItemFailedException
                  exceptionWithSourceIRI: source
                          destinationIRI: destination
                                   errNo: [e errNo]];

            @throw e;
        } @finally {
            [sourceStream close];
            [destinationStream close];
            OFFreeMemory(buffer);
        }
    } else if ([type isEqual: OFFileTypeSymbolicLink]) {
        @try {
            OFString *linkDestination =
              attributes.fileSymbolicLinkDestination;

            [self createSymbolicLinkAtIRI: destination
                      withDestinationPath: linkDestination];
        } @catch (id e) {
            /*
             * Only convert exceptions to OFCopyItemFailedException that have
             * an errNo property. This covers all I/O related exceptions from
             * the operations used to copy an item, all others should be left
             * as is.
             */
            if ([e respondsToSelector: @selector(errNo)])
                @throw [OFCopyItemFailedException
                  exceptionWithSourceIRI: source
                          destinationIRI: destination
                                   errNo: [e errNo]];

            @throw e;
        }
    } else
        @throw [OFCopyItemFailedException exceptionWithSourceIRI: source
                                                  destinationIRI: destination
                                                           errNo: EINVAL];

    objc_autoreleasePoolPop(pool);
}

#ifdef OF_HAVE_FILES
- (void)moveItemAtPath: (OFString *)source toPath: (OFString *)destination
{
    void *pool = objc_autoreleasePoolPush();

    [self moveItemAtIRI: [OFIRI fileIRIWithPath: source isDirectory: false]
                  toIRI: [OFIRI fileIRIWithPath: destination
                                    isDirectory: false]];

    objc_autoreleasePoolPop(pool);
}
#endif

- (void)moveItemAtIRI: (OFIRI *)source toIRI: (OFIRI *)destination
{
    if (source == nil || destination == nil)
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    OFIRIHandler *IRIHandler;
    if ((IRIHandler = [OFIRIHandler handlerForIRI: source]) == nil)
        @throw [OFUnsupportedProtocolException exceptionWithIRI: source];

    @try {
        if ([IRIHandler moveItemAtIRI: source toIRI: destination]) {
            objc_autoreleasePoolPop(pool);
            return;
        }
    } @catch (OFMoveItemFailedException *e) {
        if (e.errNo != EXDEV)
            @throw e;
    }

    if ([self fileExistsAtIRI: destination])
        @throw [OFMoveItemFailedException exceptionWithSourceIRI: source
                                                  destinationIRI: destination
                                                           errNo: EEXIST];

    @try {
        [self copyItemAtIRI: source toIRI: destination];
    } @catch (OFCopyItemFailedException *e) {
        @try {
            [self removeItemAtIRI: destination];
        } @catch (OFRemoveItemFailedException *innerException) {
            if (innerException.errNo != ENOENT)
                @throw [OFMoveItemFailedException
                  exceptionWithSourceIRI: source
                          destinationIRI: destination
                                   errNo: e.errNo];
        }

        @throw [OFMoveItemFailedException exceptionWithSourceIRI: source
                                                  destinationIRI: destination
                                                           errNo: e.errNo];
    }

    @try {
        [self removeItemAtIRI: source];
    } @catch (OFRemoveItemFailedException *e) {
        @throw [OFMoveItemFailedException exceptionWithSourceIRI: source
                                                  destinationIRI: destination
                                                           errNo: e.errNo];
    }

    objc_autoreleasePoolPop(pool);
}

#ifdef OF_HAVE_FILES
- (void)replaceItemAtPath: (OFString *)destination
           withItemAtPath: (OFString *)source
{
    void *pool = objc_autoreleasePoolPush();

    [self replaceItemAtIRI: [OFIRI fileIRIWithPath: destination
                                       isDirectory: false]
             withItemAtIRI: [OFIRI fileIRIWithPath: source isDirectory: false]];

    objc_autoreleasePoolPop(pool);
}
#endif

- (void)replaceItemAtIRI: (OFIRI *)destination withItemAtIRI: (OFIRI *)source
{
    if (source == nil || destination == nil)
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    OFIRIHandler *IRIHandler;
    if ((IRIHandler = [OFIRIHandler handlerForIRI: source]) == nil)
        @throw [OFUnsupportedProtocolException exceptionWithIRI: source];

    @try {
        if ([IRIHandler replaceItemAtIRI: destination withItemAtIRI: source]) {
            objc_autoreleasePoolPop(pool);
            return;
        }
    } @catch (OFReplaceItemFailedException *e) {
        if (e.errNo != EXDEV)
            @throw e;
    }

    @try {
        [self removeItemAtIRI: destination];
    } @catch (OFRemoveItemFailedException *e) {
        @throw [OFReplaceItemFailedException exceptionWithSourceIRI: source
                                                     destinationIRI: destination
                                                              errNo: e.errNo];
    }

    @try {
        [self moveItemAtIRI: source toIRI: destination];
    } @catch (OFMoveItemFailedException *e) {
        @throw [OFReplaceItemFailedException exceptionWithSourceIRI: source
                                                     destinationIRI: destination
                                                              errNo: e.errNo];
    }

    objc_autoreleasePoolPop(pool);
}

- (void)removeItemAtIRI: (OFIRI *)IRI
{
    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    OFIRIHandler *IRIHandler = [OFIRIHandler handlerForIRI: IRI];
    if (IRIHandler == nil)
        @throw [OFUnsupportedProtocolException exceptionWithIRI: IRI];

    [IRIHandler removeItemAtIRI: IRI];
}

#ifdef OF_HAVE_FILES
- (void)removeItemAtPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    [self removeItemAtIRI: [OFIRI fileIRIWithPath: path isDirectory: false]];

    objc_autoreleasePoolPop(pool);
}
#endif

- (void)linkItemAtIRI: (OFIRI *)source toIRI: (OFIRI *)destination
{
    if (source == nil || destination == nil)
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    if (![destination.scheme isEqual: source.scheme])
        @throw [OFInvalidArgumentException exception];

    OFIRIHandler *IRIHandler = [OFIRIHandler handlerForIRI: source];
    if (IRIHandler == nil)
        @throw [OFUnsupportedProtocolException exceptionWithIRI: source];

    [IRIHandler linkItemAtIRI: source toIRI: destination];

    objc_autoreleasePoolPop(pool);
}

#ifdef OF_FILE_MANAGER_SUPPORTS_LINKS
- (void)linkItemAtPath: (OFString *)source toPath: (OFString *)destination
{
    void *pool = objc_autoreleasePoolPush();

    [self linkItemAtIRI: [OFIRI fileIRIWithPath: source isDirectory: false]
                  toIRI: [OFIRI fileIRIWithPath: destination
                                    isDirectory: false]];

    objc_autoreleasePoolPop(pool);
}
#endif

- (void)createSymbolicLinkAtIRI: (OFIRI *)IRI
            withDestinationPath: (OFString *)target
{
    if (IRI == nil || target == nil)
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    OFIRIHandler *IRIHandler = [OFIRIHandler handlerForIRI: IRI];
    if (IRIHandler == nil)
        @throw [OFUnsupportedProtocolException exceptionWithIRI: IRI];

    [IRIHandler createSymbolicLinkAtIRI: IRI withDestinationPath: target];

    objc_autoreleasePoolPop(pool);
}

#ifdef OF_FILE_MANAGER_SUPPORTS_SYMLINKS
- (void)createSymbolicLinkAtPath: (OFString *)path
             withDestinationPath: (OFString *)target
{
    void *pool = objc_autoreleasePoolPush();

    [self createSymbolicLinkAtIRI: [OFIRI fileIRIWithPath: path
                                              isDirectory: false]
              withDestinationPath: target];

    objc_autoreleasePoolPop(pool);
}
#endif

- (OFData *)extendedAttributeDataForName: (OFString *)name
                             ofItemAtIRI: (OFIRI *)IRI
{
    OFData *data;
    [self getExtendedAttributeData: &data
                           andType: NULL
                           forName: name
                       ofItemAtIRI: IRI];

    return data;
}

- (void)getExtendedAttributeData: (OFData **)data
                         andType: (id *)type
                         forName: (OFString *)name
                     ofItemAtIRI: (OFIRI *)IRI
{
    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    OFIRIHandler *IRIHandler = [OFIRIHandler handlerForIRI: IRI];
    if (IRIHandler == nil)
        @throw [OFUnsupportedProtocolException exceptionWithIRI: IRI];

    [IRIHandler getExtendedAttributeData: data
                                 andType: type
                                 forName: name
                             ofItemAtIRI: IRI];
}

#ifdef OF_FILE_MANAGER_SUPPORTS_EXTENDED_ATTRIBUTES
- (OFData *)extendedAttributeDataForName: (OFString *)name
                            ofItemAtPath: (OFString *)path
{
    OFData *data;
    [self getExtendedAttributeData: &data
                           andType: NULL
                           forName: name
                      ofItemAtPath: path];

    return data;
}

- (void)getExtendedAttributeData: (OFData **)data
                         andType: (id *)type
                         forName: (OFString *)name
                    ofItemAtPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    [self getExtendedAttributeData: data
                           andType: type
                           forName: name
                       ofItemAtIRI: [OFIRI fileIRIWithPath: path
                                               isDirectory: false]];

    objc_retain(*data);
    if (type != NULL)
        objc_retain(*type);

    objc_autoreleasePoolPop(pool);

    objc_autorelease(*data);
    if (type != NULL)
        objc_autorelease(*type);
}
#endif

- (void)setExtendedAttributeData: (OFData *)data
                         forName: (OFString *)name
                     ofItemAtIRI: (OFIRI *)IRI
{
    [self setExtendedAttributeData: data
                           andType: nil
                           forName: name
                       ofItemAtIRI: IRI];
}

- (void)setExtendedAttributeData: (OFData *)data
                         andType: (id)type
                         forName: (OFString *)name
                     ofItemAtIRI: (OFIRI *)IRI
{
    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    OFIRIHandler *IRIHandler = [OFIRIHandler handlerForIRI: IRI];
    if (IRIHandler == nil)
        @throw [OFUnsupportedProtocolException exceptionWithIRI: IRI];

    [IRIHandler setExtendedAttributeData: data
                                 andType: type
                                 forName: name
                             ofItemAtIRI: IRI];
}

#ifdef OF_FILE_MANAGER_SUPPORTS_EXTENDED_ATTRIBUTES
- (void)setExtendedAttributeData: (OFData *)data
                         forName: (OFString *)name
                    ofItemAtPath: (OFString *)path
{
    [self setExtendedAttributeData: data
                           andType: nil
                           forName: name
                      ofItemAtPath: path];
}

- (void)setExtendedAttributeData: (OFData *)data
                         andType: (id)type
                         forName: (OFString *)name
                    ofItemAtPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    [self setExtendedAttributeData: data
                           andType: type
                           forName: name
                       ofItemAtIRI: [OFIRI fileIRIWithPath: path
                                               isDirectory: false]];

    objc_autoreleasePoolPop(pool);
}
#endif

- (void)removeExtendedAttributeForName: (OFString *)name
                           ofItemAtIRI: (OFIRI *)IRI
{
    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    OFIRIHandler *IRIHandler = [OFIRIHandler handlerForIRI: IRI];
    if (IRIHandler == nil)
        @throw [OFUnsupportedProtocolException exceptionWithIRI: IRI];

    [IRIHandler removeExtendedAttributeForName: name ofItemAtIRI: IRI];
}

#ifdef OF_FILE_MANAGER_SUPPORTS_EXTENDED_ATTRIBUTES
- (void)removeExtendedAttributeForName: (OFString *)name
                          ofItemAtPath: (OFString *)path
{
    void *pool = objc_autoreleasePoolPush();

    [self removeExtendedAttributeForName: name
                             ofItemAtIRI: [OFIRI fileIRIWithPath: path
                                                     isDirectory: false]];

    objc_autoreleasePoolPop(pool);
}
#endif
@end

@implementation OFDefaultFileManager
OF_SINGLETON_METHODS
@end

@implementation OFDictionary (FileAttributes)
- (unsigned long long)fileSize
{
    return [attributeForKeyOrException(self, OFFileSize) unsignedLongLongValue];
}

- (OFFileAttributeType)fileType
{
    return attributeForKeyOrException(self, OFFileType);
}

- (unsigned long)filePOSIXPermissions
{
    return [attributeForKeyOrException(self, OFFilePOSIXPermissions)
      unsignedLongValue];
}

- (unsigned long)fileOwnerAccountID
{
    return [attributeForKeyOrException(self, OFFileOwnerAccountID)
      unsignedLongValue];
}

- (unsigned long)fileGroupOwnerAccountID
{
    return [attributeForKeyOrException(self, OFFileGroupOwnerAccountID)
      unsignedLongValue];
}

- (OFString *)fileOwnerAccountName
{
    return attributeForKeyOrException(self, OFFileOwnerAccountName);
}

- (OFString *)fileGroupOwnerAccountName
{
    return attributeForKeyOrException(self, OFFileGroupOwnerAccountName);
}

- (OFDate *)fileLastAccessDate
{
    return attributeForKeyOrException(self, OFFileLastAccessDate);
}

- (OFDate *)fileModificationDate
{
    return attributeForKeyOrException(self, OFFileModificationDate);
}

- (OFDate *)fileStatusChangeDate
{
    return attributeForKeyOrException(self, OFFileStatusChangeDate);
}

- (OFDate *)fileCreationDate
{
    return attributeForKeyOrException(self, OFFileCreationDate);
}

- (OFString *)fileSymbolicLinkDestination
{
    return attributeForKeyOrException(self, OFFileSymbolicLinkDestination);
}

- (OFArray OF_GENERIC(OFString *) *)fileExtendedAttributesNames
{
    return attributeForKeyOrException(self, OFFileExtendedAttributesNames);
}

- (OFFileAmigaProtectionMask)fileAmigaProtection
{
    return [attributeForKeyOrException(self, OFFileAmigaProtection) intValue];
}

- (OFString *)fileAmigaComment
{
    return attributeForKeyOrException(self, OFFileAmigaComment);
}

- (OFFileMSDOSAttributesMask)fileMSDOSAttributes
{
    return [attributeForKeyOrException(self, OFFileMSDOSAttributes) intValue];
}
@end
