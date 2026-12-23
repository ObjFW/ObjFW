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

#import "OFApplication.h"
#import "OFArray.h"
#import "OFDate.h"
#import "OFFile.h"
#import "OFFileManager.h"
#import "OFIRI.h"
#import "OFLocale.h"
#import "OFNumber.h"
#import "OFPair.h"
#import "OFSet.h"
#import "OFStdIOStream.h"
#import "OFString.h"

#import "LHAArchive.h"
#import "OFArc.h"

#import "OFSetItemAttributesFailedException.h"

static OFArc *app;

static OFString *
indent(OFString *string)
{
    return [string stringByReplacingOccurrencesOfString: @"\n"
                                             withString: @"\n\t"];
}

static void
setPermissions(OFString *path, OFLHAArchiveEntry *entry)
{
    [app quarantineFile: path];

    OFMutableFileAttributes attributes = [OFMutableDictionary dictionary];

#ifdef OF_FILE_MANAGER_SUPPORTS_PERMISSIONS
    OFNumber *POSIXPermissions = entry.POSIXPermissions;
    if (POSIXPermissions != nil) {
        POSIXPermissions = [OFNumber numberWithUnsignedShort:
          POSIXPermissions.unsignedShortValue & 0777];
        [attributes setObject: POSIXPermissions forKey: OFFilePOSIXPermissions];
    }
#endif

#if defined(OF_AMIGAOS)
    /*
     * Header level 0 does not store the operating system identifier, so
     * for header level 0, we don't know what is actually stored in the
     * MS-DOS attributes, as Amiga LHA stored the Amiga protection bits in
     * there. However, as we are running on an AmigaOS-like system, the
     * user is most likely trying to extract a file made by Amiga LHA.
     */
    OFNumber *MSDOSAttributes = entry.MSDOSAttributes;
    if (MSDOSAttributes != nil && (entry.operatingSystemIdentifier == 'A' ||
      entry.headerLevel == 0))
        [attributes setObject: MSDOSAttributes forKey: OFFileAmigaProtection];

    OFString *amigaComment = entry.amigaComment;
    if (amigaComment != nil)
        [attributes setObject: amigaComment forKey: OFFileAmigaComment];
#elif defined(OF_MSDOS)
    OFNumber *MSDOSAttributes = entry.MSDOSAttributes;
    if (MSDOSAttributes != nil)
        [attributes setObject: MSDOSAttributes forKey: OFFileMSDOSAttributes];
#endif

    [[OFFileManager defaultManager] setAttributes: attributes
                                     ofItemAtPath: path];
}

static void
setModificationDate(OFString *path, OFLHAArchiveEntry *entry)
{
    OFFileAttributes attributes =
      [OFDictionary dictionaryWithObject: entry.modificationDate
                                  forKey: OFFileModificationDate];
    @try {
        [[OFFileManager defaultManager] setAttributes: attributes
                                         ofItemAtPath: path];
    } @catch (OFSetItemAttributesFailedException *e) {
        if (e.errNo != EISDIR)
            @throw e;
    }
}

@implementation LHAArchive
+ (void)initialize
{
    if (self == [LHAArchive class])
        app = (OFArc *)[OFApplication sharedApplication].delegate;
}

+ (instancetype)archiveWithIRI: (OFIRI *)IRI
                        stream: (OF_KINDOF(OFStream *))stream
                          mode: (OFString *)mode
                      encoding: (OFStringEncoding)encoding
{
    return objc_autoreleaseReturnValue([[self alloc] initWithIRI: IRI
                                                          stream: stream
                                                            mode: mode
                                                        encoding: encoding]);
}

- (instancetype)initWithIRI: (OFIRI *)IRI
                     stream: (OF_KINDOF(OFStream *))stream
                       mode: (OFString *)mode
                   encoding: (OFStringEncoding)encoding
{
    self = [super init];

    @try {
        _archive = [[OFLHAArchive alloc] initWithStream: stream mode: mode];

        if (encoding != OFStringEncodingAutodetect)
            _archive.encoding = encoding;
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    objc_release(_archive);

    [super dealloc];
}

- (void)listFiles
{
    OFLHAArchiveEntry *entry;
    while ((entry = [_archive nextEntry]) != nil) {
        void *pool = objc_autoreleasePoolPush();

        [app checkForCancellation];

        [OFStdOut writeLine: entry.fileName.stringByReplacingControlCharacters];

        if (app->_outputLevel >= 1) {
            OFString *modificationDate = [entry.modificationDate
              localDateStringWithFormat: @"%Y-%m-%d %H:%M:%S"];
            OFString *compressedSize =
              [OFString stringWithFormat: @"%llu", entry.compressedSize];
            OFString *uncompressedSize =
              [OFString stringWithFormat: @"%llu", entry.uncompressedSize];
            OFString *CRC16 = [OFString stringWithFormat: @"%04" PRIX16,
                                                          entry.CRC16];

            [OFStdOut writeString: @"\t"];
            [OFStdOut writeLine: OF_LOCALIZED(@"list_compressed_size",
              @"["
              @"    'Compressed: ',"
              @"    ["
              @"        {'size == 1': '1 byte'},"
              @"        {'': '%[size] bytes'}"
              @"    ]"
              @"]".objectByParsingJSON,
              @"size", compressedSize)];
            [OFStdOut writeString: @"\t"];
            [OFStdOut writeLine: OF_LOCALIZED(@"list_uncompressed_size",
              @"["
              @"    'Uncompressed: ',"
              @"    ["
              @"        {'size == 1': '1 byte'},"
              @"        {'': '%[size] bytes'}"
              @"    ]"
              @"]".objectByParsingJSON,
              @"size", uncompressedSize)];
            [OFStdOut writeString: @"\t"];
            [OFStdOut writeLine: OF_LOCALIZED(@"list_compression_method",
              @"Compression method: %[method]",
              @"method", entry.compressionMethod)];
            [OFStdOut writeString: @"\t"];
            [OFStdOut writeLine: OF_LOCALIZED(@"list_crc16",
              @"CRC16: %[crc16]",
              @"crc16", CRC16)];
            [OFStdOut writeString: @"\t"];
            [OFStdOut writeLine: OF_LOCALIZED(@"list_modification_date",
              @"Modification date: %[date]",
              @"date", modificationDate)];

            if (entry.POSIXPermissions != nil) {
                OFString *permissionsString = [OFString stringWithFormat:
                  @"%llo", entry.POSIXPermissions.unsignedLongLongValue];

                [OFStdOut writeString: @"\t"];
                [OFStdOut writeLine: OF_LOCALIZED(@"list_posix_permissions",
                  @"POSIX permissions: %[perm]",
                  @"perm", permissionsString)];
            }
            if (entry.ownerAccountID != nil) {
                [OFStdOut writeString: @"\t"];
                [OFStdOut writeLine: OF_LOCALIZED(@"list_owner_account_id",
                  @"Owner account ID: %[id]",
                  @"id", entry.ownerAccountID)];
            }
            if (entry.groupOwnerAccountID != nil) {
                [OFStdOut writeString: @"\t"];
                [OFStdOut writeLine: OF_LOCALIZED(@"list_gid",
                  @"Group owner account ID: %[id]",
                  @"id", entry.groupOwnerAccountID)];
            }
            if (entry.ownerAccountName != nil) {
                [OFStdOut writeString: @"\t"];
                [OFStdOut writeLine: OF_LOCALIZED(@"list_owner_account_name",
                  @"Owner account name: %[name]",
                  @"name", entry.ownerAccountName)];
            }
            if (entry.groupOwnerAccountName != nil) {
                [OFStdOut writeString: @"\t"];
                [OFStdOut writeLine: OF_LOCALIZED(
                  @"list_group_owner_account_name",
                  @"Group: %[name]",
                  @"name", entry.groupOwnerAccountName)];
            }
            if (entry.MSDOSAttributes != nil) {
                OFString *attributesString = [OFString stringWithFormat:
                  @"%04lx", entry.MSDOSAttributes.unsignedLongValue];

                if (entry.operatingSystemIdentifier == 'A') {
                    [OFStdOut writeString: @"\t"];
                    [OFStdOut writeLine: OF_LOCALIZED(@"list_amiga_protection",
                      @"Amiga protection bits: %[prot]",
                      @"prot", attributesString)];
                } else {
                    [OFStdOut writeString: @"\t"];
                    [OFStdOut writeLine: OF_LOCALIZED(@"list_msdos_attributes",
                      @"MS-DOS attributes: %[attr]",
                      @"attr", attributesString)];
                }
            }
            if (entry.amigaComment != nil) {
                [OFStdOut writeString: @"\t"];
                [OFStdOut writeLine: OF_LOCALIZED(@"list_amiga_comment",
                  @"Amiga comment: %[comment]",
                  @"comment", entry.amigaComment)];
            }

            if (app->_outputLevel >= 2) {
                OFString *headerLevel =
                  [OFString stringWithFormat: @"%" PRIu8,
                                              entry.headerLevel];

                [OFStdOut writeString: @"\t"];
                [OFStdOut writeLine: OF_LOCALIZED(@"list_header_level",
                  @"Header level: %[level]",
                  @"level", headerLevel)];

                if (entry.operatingSystemIdentifier != '\0') {
                    OFString *OSID = [OFString stringWithFormat: @"%C",
                      entry.operatingSystemIdentifier];

                    [OFStdOut writeString: @"\t"];
                    [OFStdOut writeLine: OF_LOCALIZED(@"list_osid",
                      @"Operating system identifier: "
                      @"%[osid]",
                      @"osid", OSID)];
                }
            }

            if (app->_outputLevel >= 3) {
                OFString *extensions = indent(entry.extensions.description);

                [OFStdOut writeString: @"\t"];
                [OFStdOut writeLine: OF_LOCALIZED(@"list_extensions",
                  @"Extensions: %[@extensions]",
                  @"@extensions", extensions)];
            }
        }

        objc_autoreleasePoolPop(pool);
    }
}

- (void)extractFiles: (OFArray OF_GENERIC(OFString *) *)files
{
    OFFileManager *fileManager = [OFFileManager defaultManager];

    bool all = (files.count == 0);
    OFMutableArray *delayed = [OFMutableArray array];
    OFMutableSet OF_GENERIC(OFString *) *missing =
      [OFMutableSet setWithArray: files];
    OFLHAArchiveEntry *entry;
    while ((entry = [_archive nextEntry]) != nil) {
        void *pool = objc_autoreleasePoolPush();

        [app checkForCancellation];

        OFString *fileName = entry.fileName;

        if (!all && ![files containsObject: fileName])
            continue;

        [missing removeObject: fileName];

        OFString *outFileName = [app safeLocalPathForPath: fileName];
        if (outFileName == nil) {
            [OFStdErr writeLine: OF_LOCALIZED(@"refusing_to_extract_file",
              @"Refusing to extract %[file]!",
              @"file", fileName)];

            app->_exitStatus = 1;
            goto outer_loop_end;
        }

        if (app->_outputLevel >= 0)
            [OFStdErr writeString: OF_LOCALIZED(@"extracting_file",
              @"Extracting %[file]...",
              @"file", fileName)];

        if ([fileName hasSuffix: @"/"]) {
            [fileManager createDirectoryAtPath: outFileName
                                 createParents: true];
            /*
             * As creating a new file in a directory changes its modification
             * date, we can only set it once all files have been created. Also,
             * restricting permissions (e.g. removing write permissions) before
             * all files in a directory have been written would also fail.
             */
            [delayed addObject: [OFPair pairWithFirstObject: outFileName
                                               secondObject: entry]];

            if (app->_outputLevel >= 0) {
                [OFStdErr writeString: @"\r"];
                [OFStdErr writeLine: OF_LOCALIZED(@"extracting_file_done",
                  @"Extracting %[file]... done",
                  @"file", fileName)];
            }

            goto outer_loop_end;
        }

        OFString *directory = outFileName.stringByDeletingLastPathComponent;
        if (![fileManager directoryExistsAtPath: directory])
             [fileManager createDirectoryAtPath: directory createParents: true];

        if (![app shouldExtractFile: fileName outFileName: outFileName])
            goto outer_loop_end;

        OFStream *stream = [_archive streamForReadingCurrentEntry];
        OFFile *output = [OFFile fileWithPath: outFileName mode: @"w"];
        /*
         * Permissions on AmigaOS apply even to already opened files, so need
         * to be set after the file is written and the modification date is
         * set.
         *
         * On MS-DOS, they need to be set last as otherwise the archive bit is
         * reset.
         */
#if !defined(OF_AMIGAOS) && !defined(OF_MSDOS)
        setPermissions(outFileName, entry);
#endif

        unsigned long long written = 0, size = entry.uncompressedSize;
        int8_t percent = -1, newPercent;
        while (!stream.atEndOfStream) {
            [app checkForCancellation];

            ssize_t length = [app copyBlockFromStream: stream
                                             toStream: output
                                             fileName: fileName];
            if (length < 0) {
                app->_exitStatus = 1;
                goto outer_loop_end;
            }

            written += length;
            newPercent =
              (written == size ? 100 : (int8_t)(written * 100 / size));

            if (app->_outputLevel >= 0 && percent != newPercent) {
                percent = newPercent;
                OFString *percentString =
                  [OFString stringWithFormat: @"%3u", percent];

                [OFStdErr writeString: @"\r"];
                [OFStdErr writeString: OF_LOCALIZED(@"extracting_file_percent",
                  @"Extracting %[file]... %[percent]%",
                  @"file", fileName,
                  @"percent", percentString)];
            }
        }

        [output close];
        setModificationDate(outFileName, entry);
        /*
         * Permissions on AmigaOS apply even to already opened files, so need
         * to be set after the file is written and the modification date is
         * set.
         *
         * On MS-DOS, they need to be set last as otherwise the archive bit is
         * reset.
         */
#if defined(OF_AMIGAOS) || defined(OF_MSDOS)
        setPermissions(outFileName, entry);
#endif

        if (app->_outputLevel >= 0) {
            [OFStdErr writeString: @"\r"];
            [OFStdErr writeLine: OF_LOCALIZED(@"extracting_file_done",
              @"Extracting %[file]... done",
              @"file", fileName)];
        }

outer_loop_end:
        objc_autoreleasePoolPop(pool);
    }

    for (OFPair *pair in delayed) {
        setModificationDate(pair.firstObject, pair.secondObject);
        setPermissions(pair.firstObject, pair.secondObject);
    }

    if (missing.count > 0) {
        for (OFString *file in missing)
            [OFStdErr writeLine: OF_LOCALIZED(@"file_not_in_archive",
              @"File %[file] is not in the archive!",
              @"file", file)];

        app->_exitStatus = 1;
    }
}

- (void)printFiles: (OFArray OF_GENERIC(OFString *) *)files_
{
    if (files_.count < 1) {
        [OFStdErr writeLine: OF_LOCALIZED(@"print_no_file_specified",
          @"Need one or more files to print!")];
        app->_exitStatus = 1;
        return;
    }

    OFMutableSet *files = [OFMutableSet setWithArray: files_];

    OFLHAArchiveEntry *entry;
    while ((entry = [_archive nextEntry]) != nil) {
        void *pool = objc_autoreleasePoolPush();

        [app checkForCancellation];

        OFString *fileName = entry.fileName;

        if (![files containsObject: fileName])
            continue;

        OFStream *stream = [_archive streamForReadingCurrentEntry];

        while (!stream.atEndOfStream) {
            [app checkForCancellation];

            ssize_t length = [app copyBlockFromStream: stream
                                             toStream: OFStdOut
                                             fileName: fileName];
            if (length < 0) {
                app->_exitStatus = 1;
                return;
            }
        }

        [files removeObject: fileName];
        [stream close];

        if (files.count == 0)
            break;

        objc_autoreleasePoolPop(pool);
    }

    for (OFString *file in files) {
        [OFStdErr writeLine: OF_LOCALIZED(@"file_not_in_archive",
          @"File %[file] is not in the archive!",
          @"file", file)];
        app->_exitStatus = 1;
    }
}

- (void)addFiles: (OFArray OF_GENERIC(OFString *) *)files
  archiveComment: (OFString *)archiveComment
{
    OFFileManager *fileManager = [OFFileManager defaultManager];

    for (OFString *fileName in files) {
        void *pool = objc_autoreleasePoolPush();

        [app checkForCancellation];

        if (app->_outputLevel >= 0)
            [OFStdErr writeString: OF_LOCALIZED(@"adding_file",
              @"Adding %[file]...",
              @"file", fileName)];

        OFFileAttributes attributes =
          [fileManager attributesOfItemAtPath: fileName];
        OFFileAttributeType type = attributes.fileType;
        OFMutableLHAArchiveEntry *entry = [OFMutableLHAArchiveEntry
          entryWithFileName: [app archivePathForPath: fileName]];

#ifdef OF_FILE_MANAGER_SUPPORTS_PERMISSIONS
        entry.POSIXPermissions =
          [attributes objectForKey: OFFilePOSIXPermissions];
#endif
        entry.modificationDate = attributes.fileModificationDate;

#ifdef OF_FILE_MANAGER_SUPPORTS_OWNER
        entry.ownerAccountID =
          [attributes objectForKey: OFFileOwnerAccountID];
        entry.groupOwnerAccountID =
          [attributes objectForKey: OFFileGroupOwnerAccountID];
        entry.ownerAccountName =
          [attributes objectForKey: OFFileOwnerAccountName];
        entry.groupOwnerAccountName =
          [attributes objectForKey: OFFileGroupOwnerAccountName];
#endif

#if defined(OF_AMIGAOS)
        entry.operatingSystemIdentifier = 'A';

        OFNumber *amigaProtection =
          [attributes objectForKey: OFFileAmigaProtection];
        if (amigaProtection != nil) {
            entry.operatingSystemIdentifier = 'A';
            entry.MSDOSAttributes = amigaProtection;
        }

        entry.amigaComment = [attributes objectForKey: OFFileAmigaComment];
#elif defined(OF_MSDOS)
        entry.operatingSystemIdentifier = 'M';
        entry.MSDOSAttributes =
          [attributes objectForKey: OFFileMSDOSAttributes];
#else
        entry.operatingSystemIdentifier = 'U';
#endif

        if ([type isEqual: OFFileTypeDirectory]) {
            entry.compressionMethod = @"-lhd-";

            if (![entry.fileName hasSuffix: @"/"])
                entry.fileName = [entry.fileName stringByAppendingString: @"/"];
        }

        OFStream *output = [_archive streamForWritingEntry: entry];

        if ([type isEqual: OFFileTypeRegular]) {
            OFFile *input = [OFFile fileWithPath: fileName mode: @"r"];

            unsigned long long written = 0;
            unsigned long long size = attributes.fileSize;
            int8_t percent = -1, newPercent;
            while (!input.atEndOfStream) {
                [app checkForCancellation];

                ssize_t length = [app copyBlockFromStream: input
                                                 toStream: output
                                                 fileName: fileName];
                if (length < 0) {
                    app->_exitStatus = 1;
                    goto outer_loop_end;
                }

                written += length;
                newPercent =
                  (written == size ? 100 : (int8_t)(written * 100 / size));

                if (app->_outputLevel >= 0 && percent != newPercent) {
                    percent = newPercent;
                    OFString *percentString =
                      [OFString stringWithFormat: @"%3u", percent];

                    [OFStdErr writeString: @"\r"];
                    [OFStdErr writeString: OF_LOCALIZED(@"adding_file_percent",
                      @"Adding %[file]... %[percent]%",
                      @"file", fileName,
                      @"percent", percentString)];
                }
            }
        }

        if (app->_outputLevel >= 0) {
            [OFStdErr writeString: @"\r"];
            [OFStdErr writeLine: OF_LOCALIZED(@"adding_file_done",
              @"Adding %[file]... done",
              @"file", fileName)];
        }

        [output close];

outer_loop_end:
        objc_autoreleasePoolPop(pool);
    }

    [_archive close];
}
@end
