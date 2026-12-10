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
#include <math.h>

#ifdef HAVE_DIRENT_H
# include <dirent.h>
#endif
#include "unistd_wrapper.h"

#include "platform.h"
#ifdef HAVE_SYS_STAT_H
# include <sys/stat.h>
#endif
#include <sys/time.h>
#if defined(OF_LINUX) || defined(OF_MACOS)
# include <sys/xattr.h>
#endif
#if defined(OF_FREEBSD) || defined(OF_NETBSD)
# include <sys/extattr.h>
#endif
#ifdef OF_HAIKU
# include <TypeConstants.h>
# include <kernel/fs_attr.h>
#endif
#ifdef OF_DJGPP
# include <syslimits.h>
#endif

#ifdef HAVE_FCNTL_H
# include <fcntl.h>
#endif
#ifdef HAVE_PWD_H
# include <pwd.h>
#endif
#ifdef HAVE_GRP_H
# include <grp.h>
#endif

#import "OFFileIRIHandler.h"
#import "OFArray.h"
#import "OFData.h"
#import "OFDate.h"
#import "OFFile.h"
#import "OFFile+Private.h"
#import "OFFileManager.h"
#import "OFIRI.h"
#import "OFLocale.h"
#import "OFNumber.h"
#import "OFSystemInfo.h"

#ifdef OF_HAVE_THREADS
# import "OFMutex.h"
#endif

#import "OFCreateDirectoryFailedException.h"
#import "OFCreateSymbolicLinkFailedException.h"
#import "OFGetItemAttributesFailedException.h"
#import "OFInitializationFailedException.h"
#import "OFInvalidArgumentException.h"
#import "OFLinkItemFailedException.h"
#import "OFMoveItemFailedException.h"
#import "OFNotImplementedException.h"
#import "OFOpenItemFailedException.h"
#import "OFOutOfRangeException.h"
#import "OFReadFailedException.h"
#import "OFRemoveItemFailedException.h"
#import "OFReplaceItemFailedException.h"
#import "OFSetItemAttributesFailedException.h"

#ifdef OF_WINDOWS
# define COMPILE_NEWAPIS_STUBS
# define WANT_GETFILEATTRIBUTESEX_WRAPPER
# include <windows.h>
# include <newapis.h>
# include <direct.h>
# include <ntdef.h>
# include <wchar.h>
#endif

#ifdef OF_AMIGAOS
# define Class IntuitionClass
# include <proto/exec.h>
# include <proto/dos.h>
# include <proto/locale.h>
# undef Class
# ifdef OF_AMIGAOS4
#  include <dos/obsolete.h>
# endif
#endif

#ifdef OF_MORPHOS
# include <dos/dostags.h>
#endif

#ifdef DJGPP
# include <io.h>
#endif

#if defined(OF_WINDOWS) || defined(OF_AMIGAOS)
# ifdef st_atime
#  undef st_atime
# endif
# ifdef st_mtime
#  undef st_mtime
# endif
# ifdef st_ctime
#  undef st_ctime
# endif
# ifdef HAVE_STRUCT_STAT_ST_ATIM
#  undef HAVE_STRUCT_STAT_ST_ATIM
# endif
# ifdef HAVE_STRUCT_STAT_ST_MTIM
#  undef HAVE_STRUCT_STAT_ST_MTIM
# endif
# ifdef HAVE_STRUCT_STAT_ST_CTIM
#  undef HAVE_STRUCT_STAT_ST_CTIM
# endif
typedef struct {
    OFStreamOffset st_size;
    unsigned int st_mode;
    OFTimeInterval st_atime, st_mtime, st_ctime;
# ifdef OF_WINDOWS
#  define HAVE_STRUCT_STAT_ST_BIRTHTIME
    OFTimeInterval st_birthtime;
    DWORD fileAttributes;
# endif
# ifdef OF_AMIGAOS
    uint32_t st_uid, st_gid, protection;
    /* TODO: Allow more on AmigaOS 4? */
    char comment[80];
# endif
} Stat;
#elif defined(HAVE_STAT64)
typedef struct stat64 Stat;
#else
typedef struct stat Stat;
#endif

#ifdef OF_WINDOWS
# define S_IFLNK 0x10000
# define S_ISLNK(mode) (mode & S_IFLNK)
#endif

#if !defined(HAVE_STRUCT_STAT_ST_ATIM) && defined(HAVE_STRUCT_STAT_ST_ATIMESPEC)
# define st_atim st_atimespec
#endif
#if !defined(HAVE_STRUCT_STAT_ST_MTIM) && defined(HAVE_STRUCT_STAT_ST_MTIMESPEC)
# define st_mtim st_mtimespec
#endif
#if !defined(HAVE_STRUCT_STAT_ST_CTIM) && defined(HAVE_STRUCT_STAT_ST_CTIMESPEC)
# define st_ctim st_ctimespec
#endif

#ifndef UID_MAX
# define UID_MAX ((unsigned long)~(uid_t)0)
#endif
#ifndef GID_MAX
# define GID_MAX ((unsigned long)~(gid_t)0)
#endif

#if defined(OF_FILE_MANAGER_SUPPORTS_OWNER) && defined(OF_HAVE_THREADS)
static OFMutex *passwdMutex;

OF_DESTRUCTOR()
{
    objc_release(passwdMutex);
}
#endif
#if defined(OF_HAVE_THREADS) && !defined(__GLIBC__) && !defined(OF_WINDOWS)
static OFMutex *readdirMutex;

OF_DESTRUCTOR()
{
    objc_release(readdirMutex);
}
#endif

#ifdef OF_WINDOWS
static WINAPI BOOLEAN (*CreateSymbolicLinkWFuncPtr)(LPCWSTR, LPCWSTR, DWORD);
static WINAPI BOOLEAN (*CreateHardLinkWFuncPtr)(LPCWSTR, LPCWSTR,
  LPSECURITY_ATTRIBUTES);
static WINAPI BOOLEAN (*GetFileAttributesExWFuncPtr)(LPCWSTR,
  GET_FILEEX_INFO_LEVELS, LPVOID);
# ifdef OF_X86
static WINAPI DWORD (*VxDCall2FuncPtr)(DWORD, DWORD, DWORD);
# endif
#endif

#ifdef OF_FREEBSD
static const char *namespaces[] = EXTATTR_NAMESPACE_NAMES;
static int numNamespaces = sizeof(namespaces) / sizeof(*namespaces);
#endif

#ifdef OF_WINDOWS
static OFTimeInterval
filetimeToTimeInterval(const FILETIME *filetime)
{
    return (double)((int64_t)filetime->dwHighDateTime << 32 |
      filetime->dwLowDateTime) / 10000000.0 - 11644473600.0;
}

static FILETIME
timeIntervalToFiletime(OFTimeInterval timeInterval)
{
    uint64_t timestamp =
      (uint64_t)((timeInterval + 11644473600.0) * 10000000.0);
    FILETIME filetime = {
        .dwHighDateTime = timestamp >> 32,
        .dwLowDateTime = timestamp & 0xFFFFFFFF
    };

    return filetime;
}
#endif

static int
statWrapper(OFString *path, Stat *buffer)
{
#if defined(OF_WINDOWS)
    bool success;
    WIN32_FILE_ATTRIBUTE_DATA data;
    if (GetFileAttributesExWFuncPtr != NULL && [OFSystemInfo isWindowsNT])
        success = GetFileAttributesExWFuncPtr(path.UTF16String,
          GetFileExInfoStandard, &data);
    else
        success = GetFileAttributesEx(
          [path cStringWithEncoding: [OFLocale encoding]],
          GetFileExInfoStandard, &data);

    if (!success)
        return _OFFileErrorToErrNo();

    buffer->st_size = (uint64_t)data.nFileSizeHigh << 32 | data.nFileSizeLow;

    if (data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)
        buffer->st_mode = S_IFDIR;
    else if (data.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) {
        /*
         * No need to use A functions in this branch: This is only available on
         * NTFS (and hence Windows NT) anyway.
         */
        WIN32_FIND_DATAW findData;
        HANDLE findHandle = FindFirstFileW(path.UTF16String, &findData);
        if (findHandle == INVALID_HANDLE_VALUE)
            return _OFFileErrorToErrNo();

        @try {
            if (!(findData.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT))
                /* Race? Indicate to try again. */
                return EAGAIN;

            buffer->st_mode = (findData.dwReserved0 == IO_REPARSE_TAG_SYMLINK
              ? S_IFLNK : S_IFREG);
        } @finally {
            FindClose(findHandle);
        }
    } else
        buffer->st_mode = S_IFREG;

    buffer->st_mode |= (data.dwFileAttributes & FILE_ATTRIBUTE_READONLY
      ? (S_IRUSR | S_IXUSR) : (S_IRUSR | S_IWUSR | S_IXUSR));

    buffer->st_atime = filetimeToTimeInterval(&data.ftLastAccessTime);
    buffer->st_mtime = filetimeToTimeInterval(&data.ftLastWriteTime);
    buffer->st_ctime = buffer->st_birthtime =
      filetimeToTimeInterval(&data.ftCreationTime);
    buffer->fileAttributes = data.dwFileAttributes;

    return 0;
#elif defined(OF_AMIGAOS)
    BPTR lock;
# ifdef OF_AMIGAOS4
    struct ExamineData *ed;
# else
    struct FileInfoBlock fib;
# endif
    OFTimeInterval timeInterval;
    struct Locale *locale;
    struct DateStamp *date;

    if ((lock = Lock([path cStringWithEncoding: [OFLocale encoding]],
      SHARED_LOCK)) == 0)
        return _OFFileIoErrToErrNo();

# if defined(OF_MORPHOS)
    struct TagItem tags[] = {
#  ifdef EX64TAG_PosixDate
        { EX64TAG_PosixDate, TRUE },
#  endif
        { TAG_END, 0 }
    };

#  ifdef FIBEXTF_POSIXDATE
    fib.fib_ActExtFlags = 0;
#  endif

    if (!Examine64(lock, &fib, tags)) {
# elif defined(OF_AMIGAOS4)
    if ((ed = ExamineObjectTags(EX_FileLockInput, lock, TAG_END)) == NULL) {
# else
    if (!Examine(lock, &fib)) {
# endif
        int errNo = _OFFileIoErrToErrNo();
        UnLock(lock);
        return errNo;
    }

    UnLock(lock);

# if defined(OF_MORPHOS)
    buffer->st_size = fib.fib_Size64;
# elif defined(OF_AMIGAOS4)
    buffer->st_size = (ed->FileSize != -1 ? ed->FileSize : 0);
# else
    buffer->st_size = fib.fib_Size;
# endif
# ifdef OF_AMIGAOS4
    buffer->st_mode = (EXD_IS_DIRECTORY(ed) ? S_IFDIR : S_IFREG);
# else
    buffer->st_mode = (fib.fib_DirEntryType > 0 ? S_IFDIR : S_IFREG);
# endif

# ifdef OF_AMIGAOS4
    buffer->st_uid = ed->OwnerUID;
    buffer->st_gid = ed->OwnerGID;
    buffer->protection = ed->Protection;

    if (ed->CommentSize > 80) {
        OFCopyMemory(buffer->comment, ed->Comment, 79);
        buffer->comment[79] = '\0';
    } else
        OFCopyMemory(buffer->comment, ed->Comment, ed->CommentSize);
# else
    buffer->st_uid = fib.fib_OwnerUID;
    buffer->st_gid = fib.fib_OwnerGID;
    buffer->protection = fib.fib_Protection;
    OFCopyMemory(buffer->comment, fib.fib_Comment, sizeof(buffer->comment));
# endif

    if (!(buffer->protection & FIBF_READ))
        buffer->st_mode |= 0400;
    if (!(buffer->protection & FIBF_WRITE))
        buffer->st_mode |= 0200;
    if (!(buffer->protection & FIBF_EXECUTE))
        buffer->st_mode |= 0100;
    if (buffer->protection & FIBF_GRP_READ)
        buffer->st_mode |= 0040;
    if (buffer->protection & FIBF_GRP_WRITE)
        buffer->st_mode |= 0020;
    if (buffer->protection & FIBF_GRP_EXECUTE)
        buffer->st_mode |= 0010;
    if (buffer->protection & FIBF_OTR_READ)
        buffer->st_mode |= 0004;
    if (buffer->protection & FIBF_OTR_WRITE)
        buffer->st_mode |= 0002;
    if (buffer->protection & FIBF_OTR_EXECUTE)
        buffer->st_mode |= 0001;

# if defined(OF_MORPHOS) && defined(FIBEXTF_POSIXDATE)
    if (fib.fib_ActExtFlags & FIBEXTF_POSIXDATE)
        timeInterval = fib.fib_PosixDate.pds_Sec;
    else {
# endif
        timeInterval = 252460800; /* 1978-01-01 */

        locale = OpenLocale(NULL);
        /*
         * FIXME: This does not take DST into account. But unfortunately, there
         *        is no way to figure out if DST was in effect when the file
         *        was modified.
         */
        timeInterval += locale->loc_GMTOffset * 60.0;
        CloseLocale(locale);

# ifdef OF_AMIGAOS4
        date = &ed->Date;
# else
        date = &fib.fib_Date;
# endif
        timeInterval += date->ds_Days * 86400.0;
        timeInterval += date->ds_Minute * 60.0;
        timeInterval += date->ds_Tick / (OFTimeInterval)TICKS_PER_SECOND;
# if defined(OF_MORPHOS) && defined(FIBEXTF_POSIXDATE)
    }
# endif

    buffer->st_atime = buffer->st_mtime = buffer->st_ctime = timeInterval;

# ifdef OF_AMIGAOS4
    FreeDosObject(DOS_EXAMINEDATA, ed);
# endif

    return 0;
#elif defined(HAVE_STAT64)
    if (stat64([path cStringWithEncoding: [OFLocale encoding]], buffer) != 0)
        return errno;

    return 0;
#else
    if (stat([path cStringWithEncoding: [OFLocale encoding]], buffer) != 0)
        return errno;

    return 0;
#endif
}

static int
lstatWrapper(OFString *path, Stat *buffer)
{
#if defined(HAVE_LSTAT) && !defined(OF_WINDOWS) && !defined(OF_AMIGAOS) && \
  !defined(OF_NINTENDO_3DS) && !defined(OF_WII)
# ifdef HAVE_LSTAT64
    if (lstat64([path cStringWithEncoding: [OFLocale encoding]], buffer) != 0)
        return errno;
# else
    if (lstat([path cStringWithEncoding: [OFLocale encoding]], buffer) != 0)
        return errno;
# endif

    return 0;
#else
    return statWrapper(path, buffer);
#endif
}

#if defined(OF_FREEBSD) || defined(OF_NETBSD)
static void
parseAttributeName(OFString **name, int *namespace)
{
    size_t pos = [*name rangeOfString: @"."].location;
    if (pos == OFNotFound)
        @throw [OFInvalidArgumentException exception];

    OFString *namespaceName = [*name substringToIndex: pos];
    const char *cNamespace =
      [namespaceName cStringWithEncoding: [OFLocale encoding]];

    *name = [*name substringFromIndex: pos + 1];

# if defined(OF_FREEBSD)
    for (int i = 0; i < numNamespaces; i++) {
        if (strcmp(namespaces[i], cNamespace) == 0) {
            *namespace = i;
            return;
        }
    }

    @throw [OFInvalidArgumentException exception];
# elif defined(OF_NETBSD)
    if (extattr_string_to_namespace(cNamespace, namespace) == -1)
        @throw [OFInvalidArgumentException exception];
# endif
}
#endif

static void
setTypeAttribute(OFMutableFileAttributes attributes, Stat *s)
{
    if (S_ISREG(s->st_mode))
        [attributes setObject: OFFileTypeRegular forKey: OFFileType];
    else if (S_ISDIR(s->st_mode))
        [attributes setObject: OFFileTypeDirectory forKey: OFFileType];
#ifdef S_ISLNK
    else if (S_ISLNK(s->st_mode))
        [attributes setObject: OFFileTypeSymbolicLink forKey: OFFileType];
#endif
#ifdef S_ISFIFO
    else if (S_ISFIFO(s->st_mode))
        [attributes setObject: OFFileTypeFIFO forKey: OFFileType];
#endif
#ifdef S_ISCHR
    else if (S_ISCHR(s->st_mode))
        [attributes setObject: OFFileTypeCharacterSpecial forKey: OFFileType];
#endif
#ifdef S_ISBLK
    else if (S_ISBLK(s->st_mode))
        [attributes setObject: OFFileTypeBlockSpecial forKey: OFFileType];
#endif
#ifdef S_ISSOCK
    else if (S_ISSOCK(s->st_mode))
        [attributes setObject: OFFileTypeSocket forKey: OFFileType];
#endif
    else
        [attributes setObject: OFFileTypeUnknown forKey: OFFileType];
}

static void
setDateAttributes(OFMutableFileAttributes attributes, Stat *s)
{
#ifdef HAVE_STRUCT_STAT_ST_ATIM
    OFDate *date = [OFDate dateWithTimeIntervalSince1970:
      s->st_atim.tv_sec + s->st_atim.tv_nsec / 1000000000.0];
#else
    OFDate *date = [OFDate dateWithTimeIntervalSince1970: s->st_atime];
#endif
    [attributes setObject: date forKey: OFFileLastAccessDate];

#ifdef HAVE_STRUCT_STAT_ST_MTIM
    date = [OFDate dateWithTimeIntervalSince1970:
      s->st_mtim.tv_sec + s->st_mtim.tv_nsec / 1000000000.0];
#else
    date = [OFDate dateWithTimeIntervalSince1970: s->st_mtime];
#endif
    [attributes setObject: date forKey: OFFileModificationDate];

#ifdef HAVE_STRUCT_STAT_ST_CTIM
    date = [OFDate dateWithTimeIntervalSince1970:
      s->st_ctim.tv_sec + s->st_ctim.tv_nsec / 1000000000.0];
#else
    date = [OFDate dateWithTimeIntervalSince1970: s->st_ctime];
#endif
    [attributes setObject: date forKey: OFFileStatusChangeDate];

#if defined(HAVE_STRUCT_STAT_ST_BIRTHTIMESPEC)
    date = [OFDate dateWithTimeIntervalSince1970:
      s->st_birthtimespec.tv_sec + s->st_birthtimespec.tv_nsec / 1000000000.0];
    [attributes setObject: date forKey: OFFileCreationDate];
#elif defined(HAVE_STRUCT_STAT_ST_BIRTHTIME)
    [attributes
      setObject: [OFDate dateWithTimeIntervalSince1970: s->st_birthtime]
         forKey: OFFileCreationDate];
#endif
}

static void
setOwnerAndGroupAttributes(OFMutableFileAttributes attributes, Stat *s)
{
#ifdef OF_FILE_MANAGER_SUPPORTS_OWNER
    [attributes setObject: [OFNumber numberWithUnsignedLong: s->st_uid]
                   forKey: OFFileOwnerAccountID];
    [attributes setObject: [OFNumber numberWithUnsignedLong: s->st_gid]
                   forKey: OFFileGroupOwnerAccountID];

# ifndef OF_AMIGAOS
#  ifdef OF_HAVE_THREADS
    [passwdMutex lock];
    @try {
#  endif
        OFStringEncoding encoding = [OFLocale encoding];
        struct passwd *passwd = getpwuid(s->st_uid);
        struct group *group_ = getgrgid(s->st_gid);

        if (passwd != NULL) {
            OFString *owner = [OFString stringWithCString: passwd->pw_name
                                                 encoding: encoding];
            [attributes setObject: owner forKey: OFFileOwnerAccountName];
        }

        if (group_ != NULL) {
            OFString *group = [OFString stringWithCString: group_->gr_name
                                                 encoding: encoding];
            [attributes setObject: group forKey: OFFileGroupOwnerAccountName];
        }
#  ifdef OF_HAVE_THREADS
    } @finally {
        [passwdMutex unlock];
    }
#  endif
# endif
#endif
}

#ifdef OF_FILE_MANAGER_SUPPORTS_SYMLINKS
static void
setSymbolicLinkDestinationAttribute(OFMutableFileAttributes attributes,
  OFIRI *IRI)
{
    OFString *path = IRI.fileSystemRepresentation;
# ifdef OF_WINDOWS
    if (CreateSymbolicLinkWFuncPtr == NULL)
        return;

    HANDLE handle;
    if ((handle = CreateFileW(path.UTF16String, 0, (FILE_SHARE_READ |
      FILE_SHARE_WRITE), NULL, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT,
      NULL)) == INVALID_HANDLE_VALUE)
        @throw [OFGetItemAttributesFailedException
          exceptionWithIRI: IRI
                     errNo: _OFFileErrorToErrNo()];

    @try {
        union {
            char bytes[MAXIMUM_REPARSE_DATA_BUFFER_SIZE];
            REPARSE_DATA_BUFFER data;
        } buffer;
        DWORD size;
        wchar_t *tmp;

        if (!DeviceIoControl(handle, FSCTL_GET_REPARSE_POINT, NULL, 0,
          buffer.bytes, MAXIMUM_REPARSE_DATA_BUFFER_SIZE, &size, NULL))
            @throw [OFGetItemAttributesFailedException
              exceptionWithIRI: IRI
                         errNo: _OFFileErrorToErrNo()];

        if (buffer.data.ReparseTag != IO_REPARSE_TAG_SYMLINK)
            @throw [OFGetItemAttributesFailedException
              exceptionWithIRI: IRI
                         errNo: _OFFileErrorToErrNo()];

#  define slrb buffer.data.SymbolicLinkReparseBuffer
        tmp = slrb.PathBuffer + (slrb.SubstituteNameOffset / sizeof(wchar_t));

        OFString *destination = [OFString
          stringWithUTF16String: tmp
                         length: slrb.SubstituteNameLength / sizeof(wchar_t)];

        [attributes setObject: OFFileTypeSymbolicLink forKey: OFFileType];
        [attributes setObject: destination
                       forKey: OFFileSymbolicLinkDestination];
#  undef slrb
    } @finally {
        CloseHandle(handle);
    }
# elif defined(OF_HURD)
    OFStringEncoding encoding = [OFLocale encoding];

    int fd = open([path cStringWithEncoding: encoding], O_RDONLY | O_NOLINK);
    if (fd == -1)
        @throw [OFGetItemAttributesFailedException exceptionWithIRI: IRI
                                                              errNo: errno];

    OFMutableData *destinationData;
    @try {
        destinationData = [OFMutableData data];

        ssize_t length;
        char buffer[512];
        while ((length = read(fd, buffer, 512)) > 0)
            [destinationData addItems: buffer count: length];
    } @finally {
        close(fd);
    }

    OFString *destination = [OFString stringWithCString: destinationData.items
                                               encoding: encoding
                                                 length: destinationData.count];
    [attributes setObject: destination forKey: OFFileSymbolicLinkDestination];
# else
    OFStringEncoding encoding = [OFLocale encoding];

    char destinationC[PATH_MAX];
    ssize_t length = readlink([path cStringWithEncoding: encoding],
      destinationC, PATH_MAX);
    if (length < 0)
        @throw [OFGetItemAttributesFailedException exceptionWithIRI: IRI
                                                              errNo: errno];

    OFString *destination = [OFString stringWithCString: destinationC
                                               encoding: encoding
                                                 length: length];
    [attributes setObject: destination forKey: OFFileSymbolicLinkDestination];
# endif
}
#endif

#ifdef OF_FILE_MANAGER_SUPPORTS_EXTENDED_ATTRIBUTES
static void
setExtendedAttributes(OFMutableFileAttributes attributes, OFIRI *IRI)
{
    OFString *path = IRI.fileSystemRepresentation;
    OFStringEncoding encoding = [OFLocale encoding];
    const char *cPath = [path cStringWithEncoding: encoding];
    OFMutableArray *names = nil;
# if defined(OF_LINUX) || defined(OF_MACOS)
#  if defined(OF_LINUX)
    ssize_t size = llistxattr(cPath, NULL, 0);
#  elif defined(OF_MACOS)
    ssize_t size = listxattr(cPath, NULL, 0, XATTR_NOFOLLOW);
#  endif

    if (size < 0)
        return;

    char *list = OFAllocMemory(1, size);
    @try {
#  if defined(OF_LINUX)
        if ((size = llistxattr(cPath, list, size)) < 0)
#  elif defined(OF_MACOS)
        if ((size = listxattr(cPath, list, size, XATTR_NOFOLLOW)) < 0)
#  endif
            return;

        names = [OFMutableArray array];

        char *name = list;
        while (size > 0) {
            size_t length = strlen(name);

            [names addObject: [OFString stringWithCString: name
                                                 encoding: encoding
                                                   length: length]];

            name += length + 1;
            size -= length + 1;
        }
    } @finally {
        OFFreeMemory(list);
    }
# elif defined(OF_FREEBSD) || defined(OF_NETBSD)
    names = [OFMutableArray array];

#  if defined(OF_FREEBSD)
    for (int i = 0; i < numNamespaces; i++) {
        int namespace = i;
        const char *cNamespace = namespaces[i];
#  elif defined(OF_NETBSD)
    for (size_t i = 0; extattr_namespaces[i] != 0; i++) {
        int namespace = extattr_namespaces[i];
        char *cNamespace;
#  endif

        ssize_t size;
        if ((size = extattr_list_link(cPath, namespace, NULL, 0)) < 0)
            continue;

        char *list = OFAllocMemory(1, size);
        @try {
            if ((size = extattr_list_link(cPath, namespace, list, size)) < 0)
                continue;

#  ifdef OF_NETBSD
            if (extattr_namespace_to_string(namespace, &cNamespace) == -1)
                continue;
#  endif

            OFString *namespaceName = [OFString stringWithCString: cNamespace
                                                         encoding: encoding];

            char *iter = list;
            while (size > 0) {
                ssize_t length = *(unsigned char *)iter;

                iter++;
                size--;

                if (length > size)
                    @throw [OFOutOfRangeException exception];

                OFString *name = [OFString stringWithCString: iter
                                                    encoding: encoding
                                                      length: length];
                name = [OFString stringWithFormat: @"%@.%@",
                                                   namespaceName, name];

                [names addObject: name];

                iter += length;
                size -= length;
            }
        } @finally {
            OFFreeMemory(list);
        }
    }
# elif defined(OF_HAIKU)
    DIR *dir = fs_open_attr_dir(cPath);

    if (dir == NULL)
        return;

    @try {
        names = [OFMutableArray array];

        struct dirent *dirent;
        while ((dirent = fs_read_attr_dir(dir)) != NULL)
            [names addObject: [OFString stringWithCString: dirent->d_name
                                                 encoding: encoding]];
    } @finally {
        fs_close_attr_dir(dir);
    }
# elif defined(OF_SOLARIS)
    int fd;
    if ((fd = attropen(cPath, ".", O_RDONLY)) == -1)
        return;

    DIR *dir;
    if ((dir = fdopendir(fd)) == NULL) {
        close(fd);
        return;
    }

#  ifdef OF_HAVE_THREADS
    @try {
        [readdirMutex lock];
    } @catch (id e) {
        closedir(dir);
        close(fd);
        @throw e;
    }
#  endif

    @try {
        names = [OFMutableArray array];

        for (;;) {
            errno = 0;
            struct dirent *dirent;
            if ((dirent = readdir(dir)) == NULL) {
                if (errno == 0)
                    break;
                else
                    return;
            }

            if (strcmp(dirent->d_name, ".") == 0 ||
              strcmp(dirent->d_name, "..") == 0)
                continue;

            OFString *name = [[OFString alloc] initWithCString: dirent->d_name
                                                      encoding: encoding];
            @try {
                [names addObject: name];
            } @finally {
                objc_release(name);
            }
        }
    } @finally {
#  ifdef OF_HAVE_THREADS
        [readdirMutex unlock];
#  endif
        closedir(dir);
        close(fd);
    }
# endif

    [names makeImmutable];
    [attributes setObject: names forKey: OFFileExtendedAttributesNames];
}
#endif

@implementation OFFileIRIHandler
+ (void)initialize
{
    if (self != [OFFileIRIHandler class])
        return;

#if defined(OF_FILE_MANAGER_SUPPORTS_OWNER) && defined(OF_HAVE_THREADS)
    passwdMutex = [[OFMutex alloc] init];
#endif
#if defined(OF_HAVE_THREADS) && !defined(__GLIBC__) && !defined(OF_WINDOWS)
    readdirMutex = [[OFMutex alloc] init];
#endif

#ifdef OF_WINDOWS
    HMODULE kernel32;
    if ((kernel32 = GetModuleHandleA("kernel32.dll")) != NULL) {
        CreateSymbolicLinkWFuncPtr =
          (WINAPI BOOLEAN (*)(LPCWSTR, LPCWSTR, DWORD))
          GetProcAddress(kernel32, "CreateSymbolicLinkW");
        CreateHardLinkWFuncPtr =
          (WINAPI BOOLEAN (*)(LPCWSTR, LPCWSTR, LPSECURITY_ATTRIBUTES))
          GetProcAddress(kernel32, "CreateHardLinkW");
        GetFileAttributesExWFuncPtr =
          (WINAPI BOOLEAN (*)(LPCWSTR, GET_FILEEX_INFO_LEVELS, LPVOID))
          GetProcAddress(kernel32, "GetFileAttributesExW");

# ifdef OF_X86
        if (GetVersion() & 0x80000000) {
            /* We cannot get ordinals via GetProcAddress() */
            IMAGE_DOS_HEADER *DOSHeader = (IMAGE_DOS_HEADER *)(void *)kernel32;
            IMAGE_NT_HEADERS *NTHeader = (IMAGE_NT_HEADERS *)
              (void *)((char *)kernel32 + DOSHeader->e_lfanew);
            IMAGE_EXPORT_DIRECTORY *exportDir = (IMAGE_EXPORT_DIRECTORY *)
              (void *)((char *)kernel32 + NTHeader->OptionalHeader
              .DataDirectory[IMAGE_DIRECTORY_ENTRY_EXPORT].VirtualAddress);
            DWORD *functions = (DWORD *)(void *)
              ((char *)kernel32 + exportDir->AddressOfFunctions);
            VxDCall2FuncPtr = (WINAPI DWORD (*)(DWORD, DWORD, DWORD))
              (uintptr_t)((char *)kernel32 + functions[3 - exportDir->Base]);
        }
# endif
    }
#endif

    /*
     * Make sure OFFile is initialized.
     * On some systems, this is needed to initialize the file system driver.
     */
    [OFFile class];
}

+ (bool)of_directoryExistsAtPath: (OFString *)path
{
    Stat s;
    if (statWrapper(path, &s) != 0)
        return false;

    return S_ISDIR(s.st_mode);
}

- (OF_KINDOF(OFStream *))openItemAtIRI: (OFIRI *)IRI mode: (OFString *)mode
{
    void *pool = objc_autoreleasePoolPush();

    OFFile *file;
    @try {
        file = [OFFile fileWithPath: IRI.fileSystemRepresentation mode: mode];
    } @catch (OFOpenItemFailedException *e) {
        /* The thrown one has a path instead of an IRI set. */
        @throw [OFOpenItemFailedException exceptionWithIRI: IRI
                                                      mode: mode
                                                     errNo: e.errNo];
    }

    objc_retain(file);

    objc_autoreleasePoolPop(pool);

    return objc_autoreleaseReturnValue(file);
}

- (OFFileAttributes)attributesOfItemAtIRI: (OFIRI *)IRI
{
    OFMutableFileAttributes ret = [OFMutableDictionary dictionary];
    void *pool = objc_autoreleasePoolPush();

    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    if (![[IRI scheme] isEqual: _scheme])
        @throw [OFInvalidArgumentException exception];

    OFString *path = IRI.fileSystemRepresentation;

    int errNo;
    Stat s;
    if ((errNo = lstatWrapper(path, &s)) != 0)
        @throw [OFGetItemAttributesFailedException exceptionWithIRI: IRI
                                                              errNo: errNo];

    if (s.st_size < 0)
        @throw [OFOutOfRangeException exception];

    [ret setObject: [OFNumber numberWithUnsignedLongLong: s.st_size]
            forKey: OFFileSize];

    setTypeAttribute(ret, &s);

    [ret setObject: [OFNumber numberWithUnsignedLong: s.st_mode]
            forKey: OFFilePOSIXPermissions];

    setOwnerAndGroupAttributes(ret, &s);
    setDateAttributes(ret, &s);

#ifdef OF_FILE_MANAGER_SUPPORTS_SYMLINKS
    if (S_ISLNK(s.st_mode))
        setSymbolicLinkDestinationAttribute(ret, IRI);
#endif

#ifdef OF_FILE_MANAGER_SUPPORTS_EXTENDED_ATTRIBUTES
    setExtendedAttributes(ret, IRI);
#endif

#ifdef OF_AMIGAOS
    [ret setObject: [OFNumber numberWithUnsignedLong: s.protection]
            forKey: OFFileAmigaProtection];

    if (strlen(s.comment) > 0) {
        OFStringEncoding encoding = [OFLocale encoding];

        [ret setObject: [OFString stringWithCString: s.comment
                                           encoding: encoding]
                forKey: OFFileAmigaComment];
    }
#endif

#ifdef OF_DJGPP
    int attrs = _chmod([path cStringWithEncoding: [OFLocale encoding]], 0);
    if (attrs != -1)
        [ret setObject: [OFNumber numberWithInt: attrs]
                forKey: OFFileMSDOSAttributes];
#endif

    objc_autoreleasePoolPop(pool);

    return ret;
}

- (void)of_setLastAccessDate: (OFDate *)lastAccessDate
         andModificationDate: (OFDate *)modificationDate
                 ofItemAtIRI: (OFIRI *)IRI
                  attributes: (OFFileAttributes)attributes OF_DIRECT
{
    OFString *path = IRI.fileSystemRepresentation;
    OFFileAttributeKey attributeKey = (modificationDate != nil
      ? OFFileModificationDate : OFFileLastAccessDate);

    if (lastAccessDate == nil)
        lastAccessDate = modificationDate;
    if (modificationDate == nil) {
        modificationDate = lastAccessDate;
    }

#if defined(OF_WINDOWS)
    FILETIME accessTime = timeIntervalToFiletime(
      lastAccessDate.timeIntervalSince1970);
    FILETIME modificationTime = timeIntervalToFiletime(
      modificationDate.timeIntervalSince1970);

    HANDLE handle;
    if ([OFSystemInfo isWindowsNT])
        handle = CreateFileW(path.UTF16String, FILE_WRITE_ATTRIBUTES,
          FILE_SHARE_READ, NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    else
        handle = CreateFileA([path cStringWithEncoding: [OFLocale encoding]],
          FILE_WRITE_ATTRIBUTES, FILE_SHARE_READ, NULL, OPEN_EXISTING,
          FILE_ATTRIBUTE_NORMAL, NULL);

    if (handle == NULL)
        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: attributes
           failedAttribute: attributeKey
                     errNo: _OFFileErrorToErrNo()];

    if (!SetFileTime(handle, NULL, &accessTime, &modificationTime)) {
        int errNo = _OFFileErrorToErrNo();

        CloseHandle(handle);

        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: attributes
           failedAttribute: attributeKey
                     errNo: errNo];
    }

    CloseHandle(handle);
#elif defined(OF_AMIGAOS)
    /* AmigaOS does not support access time. */
    OFTimeInterval modificationTime = modificationDate.timeIntervalSince1970;
    struct Locale *locale;
    struct DateStamp date;

# if defined(OF_MORPHOS) && defined(SetFilePosixDate)
    if (LIB_MINVER(&DOSBase->dl_lib, 51, 66)) {
        struct PosixDateStamp POSIXDate = {
            .pds_Sec = modificationTime
        };

        if (!SetFilePosixDate([path cStringWithEncoding: [OFLocale encoding]],
          &POSIXDate, TAG_END))
            @throw [OFSetItemAttributesFailedException
              exceptionWithIRI: IRI
                    attributes: attributes
               failedAttribute: attributeKey
                         errNo: _OFFileIoErrToErrNo()];
    } else {
# endif
        modificationTime -= 252460800; /* 1978-01-01 */

        if (modificationTime < 0)
            @throw [OFOutOfRangeException exception];

        locale = OpenLocale(NULL);
        /*
         * FIXME: This does not take DST into account. But unfortunately, there
         *        is no way to figure out if DST should be in effect for the
         *        timestamp.
         */
        modificationTime -= locale->loc_GMTOffset * 60.0;
        CloseLocale(locale);

        date.ds_Days = modificationTime / 86400;
        date.ds_Minute = ((LONG)modificationTime % 86400) / 60;
        date.ds_Tick = fmod(modificationTime, 60) * TICKS_PER_SECOND;

# ifdef OF_AMIGAOS4
        if (!SetDate([path cStringWithEncoding: [OFLocale encoding]], &date))
# else
        if (!SetFileDate([path cStringWithEncoding: [OFLocale encoding]],
          &date))
# endif
            @throw [OFSetItemAttributesFailedException
              exceptionWithIRI: IRI
                    attributes: attributes
               failedAttribute: attributeKey
                         errNo: _OFFileIoErrToErrNo()];
# if defined(OF_MORPHOS) && defined(SetFilePosixDate)
    }
# endif
#else
# ifdef HAVE_UTIMENSAT
#  if defined(OF_MACOS) || defined(OF_IOS)
    if (@available(macOS 10.13, iOS 11, *)) {
#  endif
        OFTimeInterval lastAccessTime = lastAccessDate.timeIntervalSince1970;
        OFTimeInterval modificationTime =
          modificationDate.timeIntervalSince1970;
        struct timespec times[2] = {
            {
                .tv_sec = (time_t)floor(lastAccessTime),
                .tv_nsec = (int)((lastAccessTime -
                  floor(lastAccessTime)) * 1000000000.0)
            },
            {
                .tv_sec = (time_t)floor(modificationTime),
                .tv_nsec = (long)((modificationTime -
                  floor(modificationTime)) * 1000000000.0)
            },
        };

        if (utimensat(AT_FDCWD, [path cStringWithEncoding: [OFLocale encoding]],
          times, AT_SYMLINK_NOFOLLOW) != 0) {
            @throw [OFSetItemAttributesFailedException
              exceptionWithIRI: IRI
                    attributes: attributes
               failedAttribute: attributeKey
                         errNo: errno];
        }
#  if defined(OF_MACOS) || defined(OF_IOS)
    } else {
#  endif
# endif
# if !defined(HAVE_UTIMENSAT) || defined(OF_MACOS) || defined(OF_IOS)
        OFTimeInterval lastAccessTime = lastAccessDate.timeIntervalSince1970;
        OFTimeInterval modificationTime =
          modificationDate.timeIntervalSince1970;
        struct timeval times[2] = {
            {
                .tv_sec = (time_t)floor(lastAccessTime),
                .tv_usec = (int)((lastAccessTime -
                  floor(lastAccessTime)) * 1000000.0)
            },
            {
                .tv_sec = (time_t)floor(modificationTime),
                .tv_usec = (int)((modificationTime -
                  floor(modificationTime)) * 1000000.0)
            },
        };

# ifdef HAVE_LUTIMES
        if (lutimes([path cStringWithEncoding: [OFLocale encoding]], times) !=
          0)
# else
        if (utimes([path cStringWithEncoding: [OFLocale encoding]], times) != 0)
# endif
            @throw [OFSetItemAttributesFailedException
              exceptionWithIRI: IRI
                    attributes: attributes
               failedAttribute: attributeKey
                         errNo: errno];
#  if defined(HAVE_UTIMENSAT) && (defined(OF_MACOS) || defined(OF_IOS))
    }
#  endif
# endif
#endif
}

- (void)of_setPOSIXPermissions: (OFNumber *)permissions
                   ofItemAtIRI: (OFIRI *)IRI
                    attributes: (OFFileAttributes)attributes OF_DIRECT
{
#if defined(OF_WINDOWS)
    bool readonly = !(permissions.unsignedLongValue & 0200);

    if ([OFSystemInfo isWindowsNT]) {
        const wchar_t *path = IRI.fileSystemRepresentation.UTF16String;

        DWORD fileAttributes = GetFileAttributesW(path);
        if (fileAttributes == INVALID_FILE_ATTRIBUTES)
            @throw [OFSetItemAttributesFailedException
              exceptionWithIRI: IRI
                    attributes: attributes
               failedAttribute: OFFilePOSIXPermissions
                         errNo: _OFFileErrorToErrNo()];

        if (readonly)
            fileAttributes |= FILE_ATTRIBUTE_READONLY;
        else
            fileAttributes &= ~FILE_ATTRIBUTE_READONLY;

        if (!SetFileAttributesW(path, fileAttributes))
            @throw [OFSetItemAttributesFailedException
              exceptionWithIRI: IRI
                    attributes: attributes
               failedAttribute: OFFilePOSIXPermissions
                         errNo: _OFFileErrorToErrNo()];
    } else {
        const char *path = [IRI.fileSystemRepresentation
          cStringWithEncoding: [OFLocale encoding]];

        DWORD fileAttributes = GetFileAttributesA(path);
        if (fileAttributes == INVALID_FILE_ATTRIBUTES)
            @throw [OFSetItemAttributesFailedException
              exceptionWithIRI: IRI
                    attributes: attributes
               failedAttribute: OFFilePOSIXPermissions
                         errNo: _OFFileErrorToErrNo()];

        if (readonly)
            fileAttributes |= FILE_ATTRIBUTE_READONLY;
        else
            fileAttributes &= ~FILE_ATTRIBUTE_READONLY;

        if (!SetFileAttributesA(path, fileAttributes))
            @throw [OFSetItemAttributesFailedException
              exceptionWithIRI: IRI
                    attributes: attributes
               failedAttribute: OFFilePOSIXPermissions
                         errNo: _OFFileErrorToErrNo()];
    }
#elif defined(OF_AMIGAOS)
    mode_t mode = (mode_t)permissions.unsignedLongValue;

    if ([attributes objectForKey: OFFileAmigaProtection] != nil)
        /* Amiga file protection trumps POSIX permissions */
        return;

    const char *path =
      [IRI.fileSystemRepresentation cStringWithEncoding: [OFLocale encoding]];

    BPTR lock;
    if ((lock = Lock(path, SHARED_LOCK)) == 0)
        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: attributes
           failedAttribute: OFFilePOSIXPermissions
                     errNo: _OFFileIoErrToErrNo()];

# if defined(OF_MORPHOS)
    struct FileInfoBlock fib;
    if (!Examine64(lock, &fib, TAG_END)) {
# elif defined(OF_AMIGAOS4)
    struct ExamineData *ed;
    if ((ed = ExamineObjectTags(EX_FileLockInput, lock, TAG_END)) == NULL) {
# else
    struct FileInfoBlock fib;
    if (!Examine(lock, &fib)) {
# endif
        int errNo = _OFFileIoErrToErrNo();
        UnLock(lock);
        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: attributes
           failedAttribute: OFFilePOSIXPermissions
                     errNo: errNo];
    }

    UnLock(lock);

# ifdef OF_AMIGAOS4
    uint32_t protection = ed->Protection;
# else
    uint32_t protection = fib.fib_Protection;
# endif

    /* Remove the bits that can be derived from POSIX permissions */
    protection &= ~(FIBF_READ | FIBF_WRITE | FIBF_EXECUTE | FIBF_GRP_READ |
      FIBF_GRP_WRITE | FIBF_GRP_EXECUTE | FIBF_OTR_READ | FIBF_OTR_WRITE |
      FIBF_OTR_EXECUTE);

    if (!(mode & 0400))
        protection |= FIBF_READ;
    if (!(mode & 0200))
        protection |= FIBF_WRITE;
    if (!(mode & 0100))
        protection |= FIBF_EXECUTE;
    if (mode & 0040)
        protection |= FIBF_GRP_READ;
    if (mode & 0020)
        protection |= FIBF_GRP_WRITE;
    if (mode & 0010)
        protection |= FIBF_GRP_EXECUTE;
    if (mode & 0004)
        protection |= FIBF_OTR_READ;
    if (mode & 0002)
        protection |= FIBF_OTR_WRITE;
    if (mode & 0001)
        protection |= FIBF_OTR_EXECUTE;

    if (!SetProtection(path, protection))
        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: attributes
           failedAttribute: OFFileAmigaProtection
                     errNo: _OFFileIoErrToErrNo()];
#elif defined(OF_FILE_MANAGER_SUPPORTS_PERMISSIONS)
    mode_t mode = (mode_t)permissions.unsignedLongValue;
    OFString *path = IRI.fileSystemRepresentation;

    if (chmod([path cStringWithEncoding: [OFLocale encoding]], mode) != 0)
        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: attributes
           failedAttribute: OFFilePOSIXPermissions
                     errNo: errno];
#else
    OF_UNRECOGNIZED_SELECTOR
#endif
}

- (void)of_setOwnerAccountName: (OFString *)ownerAccountName
      andGroupOwnerAccountName: (OFString *)groupOwnerAccountName
                ownerAccountID: (OFNumber *)ownerAccountID
           groupOwnerAccountID: (OFNumber *)groupOwnerAccountID
                   ofItemAtIRI: (OFIRI *)IRI
                    attributes: (OFFileAttributes)attributes OF_DIRECT
{
#if defined(OF_AMIGAOS)
    uint32_t uid = 0;
    uint32_t gid = 0;

    if (ownerAccountName != nil || groupOwnerAccountName != nil)
        @throw [OFNotImplementedException
          exceptionWithSelector: @selector(setAttributes:ofItemAtIRI:)
                         object: self];

    if (ownerAccountID == nil && groupOwnerAccountID == nil)
        @throw [OFInvalidArgumentException exception];

    const char *path =
      [IRI.fileSystemRepresentation cStringWithEncoding: [OFLocale encoding]];

    if (ownerAccountID == nil || groupOwnerAccountID == nil) {
# ifdef OF_AMIGAOS4
        if (!GetOwnerInfoTags(OI_StringNameInput, path, OI_OwnerUID, &uid,
          OI_OwnerGID, &gid, TAG_END)) {
            OFFileAttributeKey key = (ownerAccountID != nil
              ? OFFileOwnerAccountID : OFFileGroupOwnerAccountID);

            @throw [OFSetItemAttributesFailedException
              exceptionWithIRI: IRI
                    attributes: attributes
               failedAttribute: key
                         errNo: _OFFileIoErrToErrNo()];
        }
# else
        BPTR lock;
        if ((lock = Lock(path, SHARED_LOCK)) == 0) {
            OFFileAttributeKey key = (ownerAccountID != nil
              ? OFFileOwnerAccountID : OFFileGroupOwnerAccountID);

            @throw [OFSetItemAttributesFailedException
              exceptionWithIRI: IRI
                    attributes: attributes
               failedAttribute: key
                         errNo: _OFFileIoErrToErrNo()];
        }

        struct FileInfoBlock fib;
        if (!Examine(lock, &fib)) {
            OFFileAttributeKey key = (ownerAccountID != nil
              ? OFFileOwnerAccountID : OFFileGroupOwnerAccountID);
            int errNo = _OFFileIoErrToErrNo();
            UnLock(lock);
            @throw [OFSetItemAttributesFailedException
              exceptionWithIRI: IRI
                    attributes: attributes
               failedAttribute: key
                         errNo: errNo];
        }

        UnLock(lock);

        uid = fib.fib_OwnerUID;
        gid = fib.fib_OwnerGID;
# endif
    }

    if (ownerAccountID != nil) {
        unsigned long tmp = ownerAccountID.unsignedLongValue;
        if (tmp > UINT32_MAX)
            @throw [OFOutOfRangeException exception];
        uid = (uint32_t)tmp;
    }

    if (groupOwnerAccountID != nil) {
        unsigned long tmp = groupOwnerAccountID.unsignedLongValue;
        if (tmp > UINT32_MAX)
            @throw [OFOutOfRangeException exception];
        gid = (uint32_t)tmp;
    }

# ifdef OF_AMIGAOS4
    if (!SetOwnerInfoTags(OI_StringNameInput, path, OI_OwnerUID, uid,
      OI_OwnerGID, gid, TAG_END)) {
# else
    if (uid > UINT16_MAX || gid > UINT16_MAX)
        @throw [OFOutOfRangeException exception];

    if (!SetOwner(path, uid << 16 | gid)) {
# endif
        OFFileAttributeKey key = (ownerAccountID != nil
          ? OFFileOwnerAccountID : OFFileGroupOwnerAccountID);

        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: attributes
           failedAttribute: key
                     errNo: _OFFileIoErrToErrNo()];
    }
#elif defined(OF_FILE_MANAGER_SUPPORTS_OWNER)
    OFString *path = IRI.fileSystemRepresentation;
    uid_t uid = -1;
    gid_t gid = -1;

    if (ownerAccountName == nil && groupOwnerAccountName == nil &&
      ownerAccountID == nil && groupOwnerAccountID == nil)
        @throw [OFInvalidArgumentException exception];

    OFStringEncoding encoding = [OFLocale encoding];

    if (ownerAccountID != nil) {
        unsigned long tmp = ownerAccountID.unsignedLongValue;

        if (tmp > UID_MAX)
            @throw [OFOutOfRangeException exception];

        uid = (uid_t)tmp;
    }

    if (groupOwnerAccountID != nil) {
        unsigned long tmp = groupOwnerAccountID.unsignedLongValue;

        if (tmp > GID_MAX)
            @throw [OFOutOfRangeException exception];

        gid = (gid_t)tmp;
    }

# ifdef OF_HAVE_THREADS
    [passwdMutex lock];
    @try {
# endif
        if (ownerAccountName != nil) {
            errno = 0;

            struct passwd *passwd =
              getpwnam([ownerAccountName cStringWithEncoding: encoding]);
            if (passwd == NULL)
                @throw [OFSetItemAttributesFailedException
                  exceptionWithIRI: IRI
                        attributes: attributes
                   failedAttribute: OFFileOwnerAccountName
                             errNo: errno];

            uid = passwd->pw_uid;
        }

        if (groupOwnerAccountName != nil) {
            errno = 0;

            struct group *group_ =
              getgrnam([groupOwnerAccountName cStringWithEncoding: encoding]);
            if (group_ == NULL)
                @throw [OFSetItemAttributesFailedException
                  exceptionWithIRI: IRI
                        attributes: attributes
                   failedAttribute: OFFileGroupOwnerAccountName
                             errNo: errno];

            gid = group_->gr_gid;
        }
# ifdef OF_HAVE_THREADS
    } @finally {
        [passwdMutex unlock];
    }
# endif

    if (chown([path cStringWithEncoding: encoding], uid, gid) != 0) {
        OFFileAttributeKey key;

        if (ownerAccountName != nil)
            key = OFFileOwnerAccountName;
        else if (groupOwnerAccountName != nil)
            key = OFFileGroupOwnerAccountName;
        else if (ownerAccountID != nil)
            key = OFFileOwnerAccountID;
        else if (groupOwnerAccountID != nil)
            key = OFFileGroupOwnerAccountID;
        else
            OFAssert(0);

        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: attributes
           failedAttribute: key
                     errNo: errno];
    }
#else
    OF_UNRECOGNIZED_SELECTOR
#endif
}

#ifdef OF_AMIGAOS
- (void)of_setAmigaProtection: (OFNumber *)protection
                  ofItemAtIRI: (OFIRI *)IRI
                   attributes: (OFFileAttributes)attributes OF_DIRECT
{
    OFString *path = IRI.fileSystemRepresentation;

    if (!SetProtection([path cStringWithEncoding: [OFLocale encoding]],
      protection.intValue))
        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: attributes
           failedAttribute: OFFileAmigaProtection
                     errNo: _OFFileIoErrToErrNo()];
}

- (void)of_setAmigaComment: (OFString *)comment
               ofItemAtIRI: (OFIRI *)IRI
                attributes: (OFFileAttributes)attributes OF_DIRECT
{
    OFString *path = IRI.fileSystemRepresentation;
    OFStringEncoding encoding = [OFLocale encoding];

    if (!SetComment([path cStringWithEncoding: encoding],
      [comment cStringWithEncoding: encoding]))
        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: attributes
           failedAttribute: OFFileAmigaComment
                     errNo: _OFFileIoErrToErrNo()];
}
#endif

#ifdef OF_DJGPP
- (void)of_setMSDOSAttributes: (OFNumber *)MSDOSAttributes
                  ofItemAtIRI: (OFIRI *)IRI
                   attributes: (OFFileAttributes)attributes OF_DIRECT
{
    OFString *path = IRI.fileSystemRepresentation;

    if (_chmod([path cStringWithEncoding: [OFLocale encoding]], 1,
      MSDOSAttributes.intValue & ~(OFFileMSDOSAttributeVolumeLabel |
      OFFileMSDOSAttributeDirectory)) == -1)
        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: attributes
           failedAttribute: OFFileMSDOSAttributes
                     errNo: errno];
}
#endif

- (void)setAttributes: (OFFileAttributes)attributes ofItemAtIRI: (OFIRI *)IRI
{
    void *pool = objc_autoreleasePoolPush();

    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    if (![IRI.scheme isEqual: _scheme])
        @throw [OFInvalidArgumentException exception];

    OFEnumerator OF_GENERIC(OFFileAttributeKey) *keyEnumerator =
      [attributes keyEnumerator];
    OFEnumerator *objectEnumerator = [attributes objectEnumerator];
    OFFileAttributeKey key;
    id object;
    while ((key = [keyEnumerator nextObject]) != nil &&
      (object = [objectEnumerator nextObject]) != nil) {
        if ([key isEqual: OFFileOwnerAccountName] ||
          [key isEqual: OFFileOwnerAccountID] ||
          [key isEqual: OFFileGroupOwnerAccountName] ||
          [key isEqual: OFFileGroupOwnerAccountID] ||
          [key isEqual: OFFileModificationDate] ||
          [key isEqual: OFFileLastAccessDate])
            continue;
        else if ([key isEqual: OFFilePOSIXPermissions])
            [self of_setPOSIXPermissions: object
                             ofItemAtIRI: IRI
                              attributes: attributes];
#ifdef OF_AMIGAOS
        else if ([key isEqual: OFFileAmigaProtection])
            [self of_setAmigaProtection: object
                            ofItemAtIRI: IRI
                             attributes: attributes];
        else if ([key isEqual: OFFileAmigaComment])
            [self of_setAmigaComment: object
                         ofItemAtIRI: IRI
                          attributes: attributes];
#endif
#ifdef OF_DJGPP
        else if ([key isEqual: OFFileMSDOSAttributes])
            [self of_setMSDOSAttributes: object
                            ofItemAtIRI: IRI
                             attributes: attributes];
#endif
        else
            @throw [OFNotImplementedException exceptionWithSelector: _cmd
                                                             object: self];
    }

    OFString *ownerAccountName =
      [attributes objectForKey: OFFileOwnerAccountName];
    OFString *groupOwnerAccountName =
      [attributes objectForKey: OFFileGroupOwnerAccountName];
    OFNumber *ownerAccountID = [attributes objectForKey: OFFileOwnerAccountID];
    OFNumber *groupOwnerAccountID =
      [attributes objectForKey: OFFileGroupOwnerAccountID];

    if (ownerAccountName != nil || groupOwnerAccountName != nil ||
      ownerAccountID != nil || groupOwnerAccountID != nil)
        [self of_setOwnerAccountName: ownerAccountName
            andGroupOwnerAccountName: groupOwnerAccountName
                      ownerAccountID: ownerAccountID
                 groupOwnerAccountID: groupOwnerAccountID
                         ofItemAtIRI: IRI
                          attributes: attributes];

    OFDate *lastAccessDate = [attributes objectForKey: OFFileLastAccessDate];
    OFDate *modificationDate =
      [attributes objectForKey: OFFileModificationDate];

    if (lastAccessDate != nil || modificationDate != nil)
        [self of_setLastAccessDate: lastAccessDate
               andModificationDate: modificationDate
                       ofItemAtIRI: IRI
                        attributes: attributes];

    objc_autoreleasePoolPop(pool);
}

- (bool)fileExistsAtIRI: (OFIRI *)IRI
{
    void *pool = objc_autoreleasePoolPush();

    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    if (![IRI.scheme isEqual: _scheme])
        @throw [OFInvalidArgumentException exception];

    Stat s;
    bool ret = (statWrapper(IRI.fileSystemRepresentation, &s) == 0);

    objc_autoreleasePoolPop(pool);

    return ret;
}

- (bool)directoryExistsAtIRI: (OFIRI *)IRI
{
    void *pool = objc_autoreleasePoolPush();

    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    if (![IRI.scheme isEqual: _scheme])
        @throw [OFInvalidArgumentException exception];

    Stat s;
    if (statWrapper(IRI.fileSystemRepresentation, &s) != 0) {
        objc_autoreleasePoolPop(pool);
        return false;
    }

    bool ret = S_ISDIR(s.st_mode);

    objc_autoreleasePoolPop(pool);

    return ret;
}

- (void)createDirectoryAtIRI: (OFIRI *)IRI
{
    void *pool = objc_autoreleasePoolPush();

    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    if (![IRI.scheme isEqual: _scheme])
        @throw [OFInvalidArgumentException exception];

    OFString *path = IRI.fileSystemRepresentation;

#if defined(OF_WINDOWS)
    bool success;

    if ([OFSystemInfo isWindowsNT])
        success = CreateDirectoryW(path.UTF16String, NULL);
    else
        success = CreateDirectoryA(
          [path cStringWithEncoding: [OFLocale encoding]], NULL);

    if (!success)
        @throw [OFCreateDirectoryFailedException
          exceptionWithIRI: IRI
                     errNo: _OFFileErrorToErrNo()];
#elif defined(OF_AMIGAOS)
    BPTR lock;
    if ((lock = CreateDir([path cStringWithEncoding: [OFLocale encoding]])) ==
      0)
        @throw [OFCreateDirectoryFailedException
            exceptionWithIRI: IRI
                       errNo: _OFFileIoErrToErrNo()];

    UnLock(lock);
#else
    if (mkdir([path cStringWithEncoding: [OFLocale encoding]], 0777) != 0)
        @throw [OFCreateDirectoryFailedException exceptionWithIRI: IRI
                                                            errNo: errno];
#endif

    objc_autoreleasePoolPop(pool);
}

- (OFArray OF_GENERIC(OFIRI *) *)contentsOfDirectoryAtIRI: (OFIRI *)IRI
{
    OFMutableArray *IRIs = [OFMutableArray array];
    void *pool = objc_autoreleasePoolPush();

    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    if (![IRI.scheme isEqual: _scheme])
        @throw [OFInvalidArgumentException exception];

    OFString *path = IRI.fileSystemRepresentation;

#if defined(OF_WINDOWS)
    path = [path stringByAppendingString: @"\\*"];

    if ([OFSystemInfo isWindowsNT]) {
        WIN32_FIND_DATAW fd;
        HANDLE handle;
        if ((handle = FindFirstFileW(path.UTF16String, &fd)) ==
          INVALID_HANDLE_VALUE)
            @throw [OFOpenItemFailedException
              exceptionWithIRI: IRI
                          mode: nil
                         errNo: _OFFileErrorToErrNo()];

        @try {
            do {
                if (wcscmp(fd.cFileName, L".") == 0 ||
                  wcscmp(fd.cFileName, L"..") == 0)
                    continue;

                OFString *file =
                  [[OFString alloc] initWithUTF16String: fd.cFileName];
                @try {
                    [IRIs addObject: [IRI IRIByAppendingPathComponent: file]];
                } @finally {
                    objc_release(file);
                }
            } while (FindNextFileW(handle, &fd));

            if (GetLastError() != ERROR_NO_MORE_FILES)
                @throw [OFReadFailedException
                  exceptionWithObject: self
                      requestedLength: 0
                                errNo: _OFFileErrorToErrNo()];
        } @finally {
            FindClose(handle);
        }
    } else {
        OFStringEncoding encoding = [OFLocale encoding];

        HANDLE handle;
        WIN32_FIND_DATA fd;
        if ((handle = FindFirstFileA([path cStringWithEncoding: encoding],
          &fd)) == INVALID_HANDLE_VALUE)
            @throw [OFOpenItemFailedException
              exceptionWithIRI: IRI
                          mode: nil
                         errNo: _OFFileErrorToErrNo()];

        @try {
            do {
                if (strcmp(fd.cFileName, ".") == 0 ||
                  strcmp(fd.cFileName, "..") == 0)
                    continue;

                OFString *file = [[OFString alloc] initWithCString: fd.cFileName
                                                          encoding: encoding];
                @try {
                    [IRIs addObject: [IRI IRIByAppendingPathComponent: file]];
                } @finally {
                    objc_release(file);
                }
            } while (FindNextFileA(handle, &fd));

            if (GetLastError() != ERROR_NO_MORE_FILES)
                @throw [OFReadFailedException
                  exceptionWithObject: self
                      requestedLength: 0
                                errNo: _OFFileErrorToErrNo()];
        } @finally {
            FindClose(handle);
        }
    }
#elif defined(OF_AMIGAOS)
    OFStringEncoding encoding = [OFLocale encoding];

    BPTR lock;
    if ((lock = Lock([path cStringWithEncoding: encoding], SHARED_LOCK)) == 0)
        @throw [OFOpenItemFailedException
          exceptionWithIRI: IRI
                      mode: nil
                     errNo: _OFFileIoErrToErrNo()];

    @try {
# ifdef OF_AMIGAOS4
        APTR context;
        if ((context = ObtainDirContextTags(EX_FileLockInput, lock,
          EX_DoCurrentDir, TRUE, EX_DataFields, EXF_NAME, TAG_END)) == NULL)
            @throw [OFOpenItemFailedException
              exceptionWithIRI: IRI
                          mode: nil
                         errNo: _OFFileIoErrToErrNo()];

        @try {
            struct ExamineData *ed;
            while ((ed = ExamineDir(context)) != NULL) {
                OFString *file = [[OFString alloc] initWithCString: ed->Name
                                                          encoding: encoding];
                @try {
                    [IRIs addObject: [IRI IRIByAppendingPathComponent: file]];
                } @finally {
                    objc_release(file);
                }
            }
        } @finally {
            ReleaseDirContext(context);
        }
# else
        struct FileInfoBlock fib;
        if (!Examine(lock, &fib))
            @throw [OFOpenItemFailedException
              exceptionWithIRI: IRI
                          mode: nil
                         errNo: _OFFileIoErrToErrNo()];

        while (ExNext(lock, &fib)) {
            OFString *file = [[OFString alloc] initWithCString: fib.fib_FileName
                                                      encoding: encoding];
            @try {
                [IRIs addObject: [IRI IRIByAppendingPathComponent: file]];
            } @finally {
                objc_release(file);
            }
        }
# endif

        if (IoErr() != ERROR_NO_MORE_ENTRIES)
            @throw [OFReadFailedException
              exceptionWithObject: self
                  requestedLength: 0
                            errNo: _OFFileIoErrToErrNo()];
    } @finally {
        UnLock(lock);
    }
#else
    OFStringEncoding encoding = [OFLocale encoding];
    DIR *dir;
    if ((dir = opendir([path cStringWithEncoding: encoding])) == NULL)
        @throw [OFOpenItemFailedException exceptionWithIRI: IRI
                                                      mode: nil
                                                     errNo: errno];

# if defined(OF_HAVE_THREADS) && !defined(__GLIBC__)
    @try {
        [readdirMutex lock];
    } @catch (id e) {
        closedir(dir);
        @throw e;
    }
# endif

    @try {
        for (;;) {
            errno = 0;
            struct dirent *dirent;
            if ((dirent = readdir(dir)) == NULL) {
                if (errno == 0)
                    break;
                else
                    @throw [OFReadFailedException exceptionWithObject: self
                                                      requestedLength: 0
                                                                errNo: errno];
            }

            if (strcmp(dirent->d_name, ".") == 0 ||
              strcmp(dirent->d_name, "..") == 0)
                continue;

            OFString *file =
              [[OFString alloc] initWithCString: dirent->d_name
                                       encoding: encoding];
            @try {
                [IRIs addObject: [IRI IRIByAppendingPathComponent: file]];
            } @finally {
                objc_release(file);
            }
        }
    } @finally {
        closedir(dir);
# if defined(OF_HAVE_THREADS) && !defined(__GLIBC__)
        [readdirMutex unlock];
# endif
    }
#endif

    [IRIs makeImmutable];

    objc_autoreleasePoolPop(pool);

    return IRIs;
}

- (void)removeItemAtIRI: (OFIRI *)IRI
{
    void *pool = objc_autoreleasePoolPush();

    if (IRI == nil)
        @throw [OFInvalidArgumentException exception];

    if (![IRI.scheme isEqual: _scheme])
        @throw [OFInvalidArgumentException exception];

    OFString *path = IRI.fileSystemRepresentation;

    int errNo;
    Stat s;
    if ((errNo = lstatWrapper(path, &s)) != 0)
        @throw [OFRemoveItemFailedException exceptionWithIRI: IRI errNo: errNo];

    if (S_ISDIR(s.st_mode)) {
        OFArray OF_GENERIC(OFIRI *) *contents;

        @try {
            contents = [self contentsOfDirectoryAtIRI: IRI];
        } @catch (id e) {
            /*
             * Only convert exceptions that have an errNo property to
             * OFRemoveItemFailedException. This covers all I/O related
             * exceptions from the operations used to remove an item, all
             * others should be left as is.
             */
            if ([e respondsToSelector: @selector(errNo)])
                @throw [OFRemoveItemFailedException
                  exceptionWithIRI: IRI
                             errNo: [e errNo]];

            @throw e;
        }

        for (OFIRI *item in contents) {
            void *pool2 = objc_autoreleasePoolPush();
            [self removeItemAtIRI: item];
            objc_autoreleasePoolPop(pool2);
        }

#ifndef OF_AMIGAOS
# ifdef OF_WINDOWS
        bool success;
        if ([OFSystemInfo isWindowsNT])
            success = RemoveDirectoryW(path.UTF16String);
        else
            success = RemoveDirectoryA(
              [path cStringWithEncoding: [OFLocale encoding]]);

        if (!success)
            @throw [OFRemoveItemFailedException
              exceptionWithIRI: IRI
                         errNo: _OFFileErrorToErrNo()];
# else
        if (rmdir([path cStringWithEncoding: [OFLocale encoding]]) != 0)
            @throw [OFRemoveItemFailedException exceptionWithIRI: IRI
                                                           errNo: errno];
# endif
    } else {
# ifdef OF_WINDOWS
        bool success;
        if ([OFSystemInfo isWindowsNT])
            success = DeleteFileW(path.UTF16String);
        else
            success = DeleteFileA(
              [path cStringWithEncoding: [OFLocale encoding]]);

        if (!success)
            @throw [OFRemoveItemFailedException
              exceptionWithIRI: IRI
                         errNo: _OFFileErrorToErrNo()];
# else
        if (unlink([path cStringWithEncoding: [OFLocale encoding]]) != 0)
            @throw [OFRemoveItemFailedException exceptionWithIRI: IRI
                                                           errNo: errno];
# endif
#endif
    }

#ifdef OF_AMIGAOS
    if (!DeleteFile([path cStringWithEncoding: [OFLocale encoding]]))
        @throw [OFRemoveItemFailedException
          exceptionWithIRI: IRI
                     errNo: _OFFileIoErrToErrNo()];
#endif

    objc_autoreleasePoolPop(pool);
}

#ifdef OF_FILE_MANAGER_SUPPORTS_LINKS
- (void)linkItemAtIRI: (OFIRI *)source toIRI: (OFIRI *)destination
{
    if (source == nil || destination == nil)
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    if (![source.scheme isEqual: _scheme] ||
      ![destination.scheme isEqual: _scheme])
        @throw [OFInvalidArgumentException exception];

    OFString *sourcePath = source.fileSystemRepresentation;
    OFString *destinationPath = destination.fileSystemRepresentation;

# ifndef OF_WINDOWS
    OFStringEncoding encoding = [OFLocale encoding];

    if (link([sourcePath cStringWithEncoding: encoding],
      [destinationPath cStringWithEncoding: encoding]) != 0)
        @throw [OFLinkItemFailedException
          exceptionWithSourceIRI: source
                  destinationIRI: destination
                           errNo: errno];
# else
    if (CreateHardLinkWFuncPtr == NULL)
        @throw [OFNotImplementedException exceptionWithSelector: _cmd
                                                         object: self];

    if (!CreateHardLinkWFuncPtr(destinationPath.UTF16String,
      sourcePath.UTF16String, NULL))
        @throw [OFLinkItemFailedException
          exceptionWithSourceIRI: source
                  destinationIRI: destination
                           errNo: _OFFileErrorToErrNo()];
# endif

    objc_autoreleasePoolPop(pool);
}
#endif

#ifdef OF_FILE_MANAGER_SUPPORTS_SYMLINKS
- (void)createSymbolicLinkAtIRI: (OFIRI *)IRI
            withDestinationPath: (OFString *)target
{
    if (IRI == nil || target == nil)
        @throw [OFInvalidArgumentException exception];

    void *pool = objc_autoreleasePoolPush();

    if (![IRI.scheme isEqual: _scheme])
        @throw [OFInvalidArgumentException exception];

    OFString *path = IRI.fileSystemRepresentation;

# ifndef OF_WINDOWS
    OFStringEncoding encoding = [OFLocale encoding];

    if (symlink([target cStringWithEncoding: encoding],
      [path cStringWithEncoding: encoding]) != 0)
        @throw [OFCreateSymbolicLinkFailedException exceptionWithIRI: IRI
                                                              target: target
                                                               errNo: errno];
# else
    if (CreateSymbolicLinkWFuncPtr == NULL)
        @throw [OFNotImplementedException exceptionWithSelector: _cmd
                                                         object: self];

    if (!CreateSymbolicLinkWFuncPtr(path.UTF16String, target.UTF16String, 0))
        @throw [OFCreateSymbolicLinkFailedException
          exceptionWithIRI: IRI
                    target: target
                     errNo: _OFFileErrorToErrNo()];
# endif

    objc_autoreleasePoolPop(pool);
}
#endif

- (bool)moveItemAtIRI: (OFIRI *)source toIRI: (OFIRI *)destination
{
    if (![source.scheme isEqual: _scheme] ||
      ![destination.scheme isEqual: _scheme])
        return false;

    void *pool = objc_autoreleasePoolPush();
#if !defined(OF_WINDOWS) || defined(OF_X86)
    OFStringEncoding encoding = [OFLocale encoding];
#endif

#ifdef HAVE_RENAMEAT2
    if (renameat2(AT_FDCWD,
      [source.fileSystemRepresentation cStringWithEncoding: encoding], AT_FDCWD,
      [destination.fileSystemRepresentation cStringWithEncoding: encoding],
      RENAME_NOREPLACE) == 0) {
        objc_autoreleasePoolPop(pool);
        return true;
    }

    if (errno != EINVAL)
        @throw [OFMoveItemFailedException exceptionWithSourceIRI: source
                                                  destinationIRI: destination
                                                           errNo: errno];
#endif

    if ([self fileExistsAtIRI: destination])
        @throw [OFMoveItemFailedException exceptionWithSourceIRI: source
                                                  destinationIRI: destination
                                                           errNo: EEXIST];

#if defined(OF_WINDOWS)
    OFString *sourcePath = source.fileSystemRepresentation;
    OFString *destinationPath = destination.fileSystemRepresentation;

    bool success;
# ifdef OF_X86
    if ([OFSystemInfo isWindowsNT])
# endif
        success = MoveFileExW(
          sourcePath.UTF16String, destinationPath.UTF16String, 0);
# ifdef OF_X86
    else {
        /*
         * Windows 9x does not have MoveFileExA(), only MoveFileA().
         * MoveFileA() behaves like MoveFileExA() with MOVEFILE_COPY_ALLOWED,
         * which returns ERROR_ACCESS_DENIED instead of ERROR_NOT_SAME_DEVICE
         * for directories when crossing devices. So the only option we have is
         * to do what MoveFileA() does manually, minus the copying.
         */
        const char *sourcePathCStr = [sourcePath cStringWithEncoding: encoding];
        const char *destinationPathCStr =
          [destinationPath cStringWithEncoding: encoding];
        /*
         * A copy is needed because it's an input and output to the inline asm
         * because a register cannot be an input and clobbered at the same
         * time.
         */
        const char *sourcePathCStrCopy = sourcePathCStr;
        const char *destinationPathCStrCopy = destinationPathCStr;
        WORD error;
        __asm__ __volatile__ (
          "pushl %[VxDCall2FuncPtr]\n"
          "\n\t"
          "pushl $0\n\t"                /* Unused */
          "pushl $0x7156\n\t"           /* LFN rename */
          "pushl $0x002A0010\n\t"       /* VWIN32 int 21h */
          "call  *%[VxDCall2FuncPtr]\n"
          "\n\t"
          "jnc   0f\n\t"
          "popl  %[VxDCall2FuncPtr]\n\t"
          "\n\t"
          "xorl  %%ebx, %%ebx\n\t"
          "pushl $0\n\t"                /* Unused */
          "pushl $0x5900\n\t"           /* Get extended error */
          "pushl $0x002A0010\n\t"       /* VWIN32 int 21h */
          "call  *%[VxDCall2FuncPtr]\n"
          "\n\t"
          "jmp   1f\n"
          "\n"
          "0:\n\t"
          "addl  $4, %%esp\n\t"
          "xorw  %[error], %[error]\n"
          "\n"
          "1:"
          : [error] "=a" (error),
            "+d" (sourcePathCStrCopy),
            "+D" (destinationPathCStrCopy)
          : [VxDCall2FuncPtr] "r" (VxDCall2FuncPtr)
          : "ebx", "ecx", "esi", "cc"
        );

        if (error == ERROR_ACCESS_DENIED &&
          GetFileAttributesA(destinationPathCStr) != INVALID_FILE_ATTRIBUTES)
            error = ERROR_ALREADY_EXISTS;

        if (error != 0) {
            SetLastError(error);
            success = false;
        } else
            success = true;
    }
# endif

    if (!success)
        @throw [OFMoveItemFailedException
          exceptionWithSourceIRI: source
                  destinationIRI: destination
                           errNo: _OFFileErrorToErrNo()];
#elif defined(OF_AMIGAOS)
    if (!Rename([source.fileSystemRepresentation cStringWithEncoding: encoding],
      [destination.fileSystemRepresentation cStringWithEncoding: encoding]))
        @throw [OFMoveItemFailedException
            exceptionWithSourceIRI: source
                    destinationIRI: destination
                             errNo: _OFFileIoErrToErrNo()];
#else
    if (rename([source.fileSystemRepresentation cStringWithEncoding: encoding],
      [destination.fileSystemRepresentation cStringWithEncoding: encoding]) !=
      0)
        @throw [OFMoveItemFailedException exceptionWithSourceIRI: source
                                                  destinationIRI: destination
                                                           errNo: errno];
#endif

    objc_autoreleasePoolPop(pool);

    return true;
}

- (bool)replaceItemAtIRI: (OFIRI *)destination withItemAtIRI: (OFIRI *)source
{
#if defined(OF_WINDOWS) || defined(OF_AMIGAOS)
    /* Windows and AmigaOS can't atomically replace a file. */
    return false;
#else
    OFStringEncoding encoding = [OFLocale encoding];

    if (![source.scheme isEqual: _scheme] ||
      ![destination.scheme isEqual: _scheme])
        return false;

    if (![self fileExistsAtIRI: destination])
        @throw [OFReplaceItemFailedException exceptionWithSourceIRI: source
                                                     destinationIRI: destination
                                                              errNo: ENOENT];

    void *pool = objc_autoreleasePoolPush();

    if (rename([source.fileSystemRepresentation cStringWithEncoding: encoding],
      [destination.fileSystemRepresentation cStringWithEncoding: encoding]) !=
      0)
        @throw [OFReplaceItemFailedException exceptionWithSourceIRI: source
                                                     destinationIRI: destination
                                                              errNo: errno];

    objc_autoreleasePoolPop(pool);

    return true;
#endif
}

#ifdef OF_FILE_MANAGER_SUPPORTS_EXTENDED_ATTRIBUTES
- (void)getExtendedAttributeData: (OFData **)data
                         andType: (id *)type
                         forName: (OFString *)name
                     ofItemAtIRI: (OFIRI *)IRI
{
    void *pool = objc_autoreleasePoolPush();
    OFString *path = IRI.fileSystemRepresentation;
    OFStringEncoding encoding = [OFLocale encoding];
    const char *cPath = [path cStringWithEncoding: encoding];
# if defined(OF_LINUX) || defined(OF_MACOS)
    const char *cName = [name cStringWithEncoding: encoding];
    void *value = NULL;
#  if defined(OF_LINUX)
    ssize_t size = lgetxattr(cPath, cName, NULL, 0);
#  elif defined(OF_MACOS)
    ssize_t size = getxattr(cPath, cName, NULL, 0, 0, XATTR_NOFOLLOW);
#  endif

    if (size < 0)
        @throw [OFGetItemAttributesFailedException exceptionWithIRI: IRI
                                                              errNo: errno];

    value = OFAllocMemory(1, size);
    @try {
#  if defined(OF_LINUX)
        if ((size = lgetxattr(cPath, cName, value, size)) < 0)
#  elif defined(OF_MACOS)
        if ((size = getxattr(cPath, cName, value, size, 0, XATTR_NOFOLLOW)) < 0)
#  endif
            @throw [OFGetItemAttributesFailedException exceptionWithIRI: IRI
                                                                  errNo: errno];

        *data = [OFData dataWithItemsNoCopy: value
                                      count: size
                               freeWhenDone: true];
        value = NULL;
    } @finally {
        OFFreeMemory(value);
    }

    if (type != NULL)
        *type = nil;
# elif defined(OF_FREEBSD) || defined(OF_NETBSD)
    int namespace;
    parseAttributeName(&name, &namespace);
    const char *cName = [name cStringWithEncoding: encoding];

    ssize_t size;
    if ((size = extattr_get_link(cPath, namespace, cName, NULL, 0)) < 0)
        @throw [OFGetItemAttributesFailedException exceptionWithIRI: IRI
                                                              errNo: errno];

    void *value = OFAllocMemory(1, size);
    @try {
        if ((size = extattr_get_link(cPath, namespace, cName, value, size)) < 0)
            @throw [OFGetItemAttributesFailedException exceptionWithIRI: IRI
                                                                  errNo: errno];

        *data = [OFData dataWithItemsNoCopy: value
                                      count: size
                               freeWhenDone: true];
        value = NULL;
    } @finally {
        OFFreeMemory(value);
    }

    if (type != NULL)
        *type = nil;
# elif defined(OF_HAIKU)
    int fd = open(cPath, O_RDONLY);
    if (fd == -1)
        @throw [OFGetItemAttributesFailedException exceptionWithIRI: IRI
                                                              errNo: errno];

    void *value = NULL;
    @try {
        const char *cName = [name cStringWithEncoding: encoding];
        struct attr_info info;
        if (fs_stat_attr(fd, cName, &info) != 0)
            @throw [OFGetItemAttributesFailedException exceptionWithIRI: IRI
                                                                  errNo: errno];

        if (info.size < 0 || info.size > SSIZE_MAX)
            @throw [OFOutOfRangeException exception];

        value = OFAllocMemory(1, (size_t)info.size);

        errno = 0;
        if (fs_read_attr(fd, cName, B_ANY_TYPE, 0, value, (size_t)info.size) !=
          (ssize_t)info.size)
            @throw [OFGetItemAttributesFailedException exceptionWithIRI: IRI
                                                                  errNo: errno];

        *data = [OFData dataWithItemsNoCopy: value
                                      count: (size_t)info.size
                               freeWhenDone: true];
        value = NULL;

        if (type != NULL)
            *type = [OFNumber numberWithUnsignedLong: info.type];
    } @finally {
        OFFreeMemory(value);
        close(fd);
    }
# elif defined(OF_SOLARIS)
    const char *cName = [name cStringWithEncoding: encoding];

    int fd;
    if ((fd = attropen(cPath, cName, O_RDONLY)) == -1)
        @throw [OFGetItemAttributesFailedException exceptionWithIRI: IRI
                                                              errNo: errno];

    @try {
        OFMutableData *mutableData = [OFMutableData data];

        char buffer[512];
        ssize_t length;
        while ((length = read(fd, buffer, 512)) > 0)
            [mutableData addItems: buffer count: length];

        if (length < 0)
            @throw [OFGetItemAttributesFailedException exceptionWithIRI: IRI
                                                                  errNo: errno];

        [mutableData makeImmutable];
        *data = mutableData;
    } @finally {
        close(fd);
    }

    if (type != NULL)
        *type = nil;
# endif

    objc_retain(*data);
    if (type != NULL)
        objc_retain(*type);

    objc_autoreleasePoolPop(pool);

    objc_autorelease(*data);
    if (type != NULL)
        objc_autorelease(*type);
}

- (void)setExtendedAttributeData: (OFData *)data
                         andType: (id)type
                         forName: (OFString *)name
                     ofItemAtIRI: (OFIRI *)IRI
{
    void *pool = objc_autoreleasePoolPush();
    OFString *path = IRI.fileSystemRepresentation;
    OFStringEncoding encoding = [OFLocale encoding];
    const char *cPath = [path cStringWithEncoding: encoding];
    size_t size = data.count * data.itemSize;

# if defined(OF_LINUX) || defined(OF_MACOS)
    if (type != nil)
        @throw [OFNotImplementedException exceptionWithSelector: _cmd
                                                         object: self];

    const char *cName = [name cStringWithEncoding: encoding];
#  if defined(OF_LINUX)
    if (lsetxattr(cPath, cName, data.items, size, 0) != 0) {
#  elif defined(OF_MACOS)
    if (setxattr(cPath, cName, data.items, size, 0, XATTR_NOFOLLOW) != 0) {
#  endif
        int errNo = errno;

        /* TODO: Add an attribute (prefix?) for extended attributes? */
        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: [OFDictionary dictionary]
           failedAttribute: @""
                     errNo: errNo];
    }
# elif defined(OF_FREEBSD) || defined(OF_NETBSD)
    if (size > SSIZE_MAX)
        @throw [OFOutOfRangeException exception];

    if (type != nil)
        @throw [OFNotImplementedException exceptionWithSelector: _cmd
                                                         object: self];

    int namespace;
    parseAttributeName(&name, &namespace);
    const char *cName = [name cStringWithEncoding: encoding];

    if (extattr_set_link(cPath, namespace, cName, data.items, size) !=
      (ssize_t)size) {
        int errNo = errno;

        /* TODO: Add an attribute (prefix?) for extended attributes? */
        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: [OFDictionary dictionary]
           failedAttribute: @""
                     errNo: errNo];
    }
# elif defined(OF_HAIKU)
    const char *cName = [name cStringWithEncoding: encoding];

    if (type != nil && ![type isKindOfClass: [OFNumber class]])
        @throw [OFInvalidArgumentException exception];

    unsigned int typeInt = (type != nil ? [type unsignedIntValue] : 0);

    if (size > SSIZE_MAX)
        @throw [OFOutOfRangeException exception];

    int fd;
    if ((fd = open(cPath, O_WRONLY)) == -1) {
        int errNo = errno;

        /* TODO: Add an attribute (prefix?) for extended attributes? */
        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: [OFDictionary dictionary]
           failedAttribute: @""
                     errNo: errNo];
    }

    @try {
        if (fs_write_attr(fd, cName, (uint32_t)typeInt, 0, data.items, size) !=
          (ssize_t)size) {
            int errNo = errno;

            /* TODO: Add an attribute (prefix?) for extended attributes? */
            @throw [OFSetItemAttributesFailedException
              exceptionWithIRI: IRI
                    attributes: [OFDictionary dictionary]
               failedAttribute: @""
                         errNo: errNo];
        }
    } @finally {
        close(fd);
    }
# elif defined(OF_SOLARIS)
    if (type != nil)
        @throw [OFNotImplementedException exceptionWithSelector: _cmd
                                                         object: self];

    const char *cName = [name cStringWithEncoding: encoding];
    fd = attropen(cPath, cName, O_WRONLY | O_CREAT | O_TRUNC, 0666);

    int fd;
    if (fd == -1) {
        int errNo = errno;

        /* TODO: Add an attribute (prefix?) for extended attributes? */
        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: [OFDictionary dictionary]
           failedAttribute: @""
                     errNo: errNo];
    }

    @try {
        if (write(fd, data.items, size) != (ssize_t)size) {
            int errNo = errno;

            /* TODO: Add an attribute (prefix?) for extended attributes? */
            @throw [OFSetItemAttributesFailedException
              exceptionWithIRI: IRI
                    attributes: [OFDictionary dictionary]
               failedAttribute: @""
                         errNo: errNo];
        }
    } @finally {
        close(fd);
    }
# endif

    objc_autoreleasePoolPop(pool);
}

- (void)removeExtendedAttributeForName: (OFString *)name
                           ofItemAtIRI: (OFIRI *)IRI
{
    void *pool = objc_autoreleasePoolPush();
    OFString *path = IRI.fileSystemRepresentation;
    OFStringEncoding encoding = [OFLocale encoding];
    const char *cPath = [path cStringWithEncoding: encoding];
# if defined(OF_LINUX) || defined(OF_MACOS)
    const char *cName = [name cStringWithEncoding: encoding];

#  if defined(OF_LINUX)
    if (lremovexattr(cPath, cName) != 0) {
#  elif defined(OF_MACOS)
    if (removexattr(cPath, cName, XATTR_NOFOLLOW) != 0) {
#  endif
        int errNo = errno;

        /* TODO: Add an attribute (prefix?) for extended attributes? */
        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: [OFDictionary dictionary]
           failedAttribute: @""
                     errNo: errNo];
    }
# elif defined(OF_FREEBSD) || defined(OF_NETBSD)
    int namespace;
    parseAttributeName(&name, &namespace);
    const char *cName = [name cStringWithEncoding: encoding];

    if (extattr_delete_link(cPath, namespace, cName) != 0) {
        int errNo = errno;

        /* TODO: Add an attribute (prefix?) for extended attributes? */
        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: [OFDictionary dictionary]
           failedAttribute: @""
                     errNo: errNo];
    }
# elif defined(OF_HAIKU)
    const char *cName = [name cStringWithEncoding: encoding];

    int fd;
    if ((fd = open(cPath, O_WRONLY)) == -1) {
        int errNo = errno;

        /* TODO: Add an attribute (prefix?) for extended attributes? */
        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: [OFDictionary dictionary]
           failedAttribute: @""
                     errNo: errNo];
    }

    @try {
        if (fs_remove_attr(fd, cName) != 0) {
            int errNo = errno;

            /* TODO: Add an attribute (prefix?) for extended attributes? */
            @throw [OFSetItemAttributesFailedException
              exceptionWithIRI: IRI
                    attributes: [OFDictionary dictionary]
               failedAttribute: @""
                         errNo: errNo];
        }
    } @finally {
        close(fd);
    }
# elif defined(OF_SOLARIS)
    const char *cName = [name cStringWithEncoding: encoding];

    int fd;
    if ((fd = attropen(cPath, ".", O_RDONLY)) < 0) {
        int errNo = errno;

        /* TODO: Add an attribute (prefix?) for extended attributes? */
        @throw [OFSetItemAttributesFailedException
          exceptionWithIRI: IRI
                attributes: [OFDictionary dictionary]
           failedAttribute: @""
                     errNo: errNo];
    }

    @try {
        if (unlinkat(fd, cName, 0) != 0) {
            int errNo = errno;

            /* TODO: Add an attribute (prefix?) for extended attributes? */
            @throw [OFSetItemAttributesFailedException
              exceptionWithIRI: IRI
                    attributes: [OFDictionary dictionary]
               failedAttribute: @""
                         errNo: errNo];
        }
    } @finally {
        close(fd);
    }
# endif

    objc_autoreleasePoolPop(pool);
}
#endif
@end
