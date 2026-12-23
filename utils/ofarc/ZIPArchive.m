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
#import "OFData.h"
#import "OFDate.h"
#import "OFFile.h"
#import "OFFileManager.h"
#import "OFIRI.h"
#import "OFIRIHandler.h"
#import "OFLocale.h"
#import "OFNumber.h"
#import "OFPair.h"
#import "OFSet.h"
#import "OFStdIOStream.h"
#import "OFString.h"

#import "ZIPArchive.h"
#import "OFArc.h"

#import "OFInvalidFormatException.h"
#import "OFOpenItemFailedException.h"
#import "OFOutOfRangeException.h"
#import "OFSetItemAttributesFailedException.h"

static OFArc *app;

static void
setPermissions(OFString *path, OFZIPArchiveEntry *entry)
{
    [app quarantineFile: path];

    OFMutableFileAttributes attributes = [OFMutableDictionary dictionary];

#ifdef OF_FILE_MANAGER_SUPPORTS_PERMISSIONS
    if ((entry.versionMadeBy >> 8) ==
      OFZIPArchiveEntryAttributeCompatibilityUNIX) {
        OFNumber *permissions = [OFNumber numberWithUnsignedShort:
          (entry.versionSpecificAttributes >> 16) & 0777];
        [attributes setObject: permissions forKey: OFFilePOSIXPermissions];
    }
#endif

#ifdef OF_AMIGAOS
    if ((entry.versionMadeBy >> 8) ==
      OFZIPArchiveEntryAttributeCompatibilityAmiga) {
        OFNumber *protection = [OFNumber numberWithUnsignedLong:
          (entry.versionSpecificAttributes >> 16) ^ 0xF];
        [attributes setObject: protection forKey: OFFileAmigaProtection];
    }
#endif

#ifdef OF_MSDOS
    if ((entry.versionMadeBy >> 8) ==
      OFZIPArchiveEntryAttributeCompatibilityMSDOS) {
        OFNumber *MSDOSAttributes = [OFNumber numberWithUnsignedLong:
          (entry.versionSpecificAttributes & 0x3F)];
        [attributes setObject: MSDOSAttributes forKey: OFFileMSDOSAttributes];
    }
#endif

    [[OFFileManager defaultManager] setAttributes: attributes
                                     ofItemAtPath: path];
}

static void
setModificationDate(OFString *path, OFZIPArchiveEntry *entry)
{
    OFDate *modificationDate = entry.modificationDate;
    if (modificationDate == nil)
        return;

    OFFileAttributes attributes =
      [OFDictionary dictionaryWithObject: modificationDate
                                  forKey: OFFileModificationDate];
    @try {
        [[OFFileManager defaultManager] setAttributes: attributes
                                         ofItemAtPath: path];
    } @catch (OFSetItemAttributesFailedException *e) {
        if (e.errNo != EISDIR)
            @throw e;
    }
}

@implementation ZIPArchive
+ (void)initialize
{
    if (self == [ZIPArchive class])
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
        _archiveIRI = [IRI copy];
        _archive = [[OFZIPArchive alloc] initWithStream: stream mode: mode];
        _archive.delegate = self;
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    objc_release(_archiveIRI);
    objc_release(_archive);

    [super dealloc];
}

- (OFSeekableStream *)archive: (OFZIPArchive *)archive
            wantsPartNumbered: (unsigned int)partNumber
               lastPartNumber: (unsigned int)lastPartNumber
{
    if ([_archiveIRI.pathExtension caseInsensitiveCompare: @"zip"] !=
      OFOrderedSame)
        return nil;

    if (partNumber > 98)
        return nil;

    OFIRI *IRI;
    if (partNumber == lastPartNumber)
        IRI = _archiveIRI;
    else {
        OFMutableIRI *copy = objc_autorelease([_archiveIRI mutableCopy]);
        [copy deletePathExtension];
        [copy appendPathExtension:
          [OFString stringWithFormat: @"z%02u", partNumber + 1]];
        [copy makeImmutable];
        IRI = copy;
    }

    return [OFIRIHandler openItemAtIRI: IRI mode: @"r"];
}

- (void)listFiles
{
    if (app->_outputLevel >= 1 && _archive.archiveComment != nil) {
        [OFStdOut writeLine: OF_LOCALIZED(@"list_archive_comment",
          @"Archive comment:")];
        [OFStdOut writeString: @"\t"];
        [OFStdOut writeLine:
          [_archive.archiveComment.stringByReplacingControlCharacters
          stringByReplacingOccurrencesOfString: @"\n" withString: @"\n\t"]];
        [OFStdOut writeLine: @""];
    }

    for (OFZIPArchiveEntry *entry in _archive.entries) {
        [app checkForCancellation];

        void *pool = objc_autoreleasePoolPush();

        [OFStdOut writeLine:
          entry.fileName.stringByReplacingControlCharacters];

        if (app->_outputLevel >= 1) {
            OFString *compressedSize = [OFString stringWithFormat: @"%" PRIu64,
              entry.compressedSize];
            OFString *uncompressedSize = [OFString stringWithFormat:
              @"%" PRIu64, entry.uncompressedSize];
            OFString *compressionMethod =
              OFZIPArchiveEntryCompressionMethodName(entry.compressionMethod);
            OFString *CRC32 = [OFString stringWithFormat: @"%08" PRIX32,
              entry.CRC32];
            OFString *modificationDate = [entry.modificationDate
              localDateStringWithFormat: @"%Y-%m-%d %H:%M:%S"];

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
              @"method", compressionMethod)];
            [OFStdOut writeString: @"\t"];
            [OFStdOut writeLine: OF_LOCALIZED(@"list_crc32",
              @"CRC32: %[crc32]",
              @"crc32", CRC32)];
            [OFStdOut writeString: @"\t"];
            [OFStdOut writeLine: OF_LOCALIZED(@"list_modification_date",
              @"Modification date: %[date]",
              @"date", modificationDate)];

            if (app->_outputLevel >= 2) {
                [OFStdOut writeString: @"\t"];
                uint16_t versionMadeBy = entry.versionMadeBy;
                [OFStdOut writeLine: OF_LOCALIZED(
                  @"list_version_made_by",
                  @"Version made by: %[version]",
                  @"version",
                  OFZIPArchiveEntryVersionToString(versionMadeBy))];
                [OFStdOut writeString: @"\t"];
                [OFStdOut writeLine: OF_LOCALIZED(
                  @"list_min_version_needed",
                  @"Minimum version needed: %[version]",
                  @"version",
                  OFZIPArchiveEntryVersionToString(entry.minVersionNeeded))];

                if ((versionMadeBy >> 8) ==
                  OFZIPArchiveEntryAttributeCompatibilityUNIX) {
                    uint32_t permissions =
                      entry.versionSpecificAttributes >> 16;
                    OFString *permissionsString =
                      [OFString stringWithFormat: @"%06o", permissions];
                    [OFStdOut writeString: @"\t"];
                    [OFStdOut writeLine: OF_LOCALIZED(@"list_posix_permissions",
                      @"POSIX permissions: %[perm]",
                      @"perm", permissionsString)];
                } else if ((versionMadeBy >> 8) ==
                  OFZIPArchiveEntryAttributeCompatibilityAmiga) {
                    uint32_t protection =
                      (entry.versionSpecificAttributes >> 16) ^ 0xF;
                    OFString *protectionString =
                      [OFString stringWithFormat: @"%04x", protection];
                    [OFStdOut writeString: @"\t"];
                    [OFStdOut writeLine: OF_LOCALIZED(@"list_amiga_protection",
                      @"Amiga protection bits: %[prot]",
                      @"prot", protectionString)];
                } else if ((versionMadeBy >> 8) ==
                  OFZIPArchiveEntryAttributeCompatibilityMSDOS) {
                    uint32_t attributes = entry.versionSpecificAttributes;
                    OFString *attributesString =
                      [OFString stringWithFormat: @"%04x", attributes];
                    [OFStdOut writeString: @"\t"];
                    [OFStdOut writeLine: OF_LOCALIZED(@"list_msdos_attributes",
                      @"MS-DOS attributes: %[attr]",
                      @"attr", attributesString)];
                }
            }

            if (app->_outputLevel >= 3) {
                [OFStdOut writeString: @"\t"];
                OFString *GPBF = [OFString stringWithFormat: @"%04" PRIx16,
                  entry.generalPurposeBitFlag];
                [OFStdOut writeLine: OF_LOCALIZED(
                  @"list_general_purpose_bit_flag",
                  @"General purpose bit flag: %[gpbf]",
                  @"gpbf", GPBF)];

                if (entry.extraField != nil) {
                    [OFStdOut writeString: @"\t"];
                    [OFStdOut writeLine: OF_LOCALIZED(@"list_extra_field",
                      @"Extra field: %[extra]",
                      @"extra",
                      entry.extraField.description)];
                }
            }

            if (entry.fileComment.length > 0) {
                [OFStdOut writeString: @"\t"];
                [OFStdOut writeLine: OF_LOCALIZED(@"list_comment",
                  @"Comment: %[comment]",
                  @"comment", entry.fileComment)];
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
    for (OFZIPArchiveEntry *entry in _archive.entries) {
        [app checkForCancellation];

        void *pool = objc_autoreleasePoolPush();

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

        OFStream *stream = [_archive streamForReadingFile: fileName];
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
                OFString *percentString = [OFString stringWithFormat: @"%3u",
                  percent];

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

- (void)printFiles: (OFArray OF_GENERIC(OFString *) *)files
{
    if (files.count < 1) {
        [OFStdErr writeLine: OF_LOCALIZED(@"print_no_file_specified",
          @"Need one or more files to print!")];
        app->_exitStatus = 1;
        return;
    }

    for (OFString *path in files) {
        OFStream *stream;
        @try {
            stream = [_archive streamForReadingFile: path];
        } @catch (OFOpenItemFailedException *e) {
            if (e.errNo == ENOENT) {
                [OFStdErr writeLine: OF_LOCALIZED(@"file_not_in_archive",
                  @"File %[file] is not in the archive!",
                  @"file", e.path)];
                app->_exitStatus = 1;
                continue;
            }

            @throw e;
        }

        while (!stream.atEndOfStream) {
            [app checkForCancellation];

            ssize_t length = [app copyBlockFromStream: stream
                                             toStream: OFStdOut
                                             fileName: path];
            if (length < 0) {
                app->_exitStatus = 1;
                return;
            }
        }

        [stream close];
    }
}

- (void)addFiles: (OFArray OF_GENERIC(OFString *) *)files
  archiveComment: (OFString *)archiveComment
{
    OFFileManager *fileManager = [OFFileManager defaultManager];

    _archive.archiveComment = archiveComment;

    for (OFString *fileName in files) {
        [app checkForCancellation];

        void *pool = objc_autoreleasePoolPush();

        if (app->_outputLevel >= 0)
            [OFStdErr writeString: OF_LOCALIZED(@"adding_file",
              @"Adding %[file]...",
              @"file", fileName)];

        OFFileAttributes attributes =
          [fileManager attributesOfItemAtPath: fileName];

        OFMutableZIPArchiveEntry *entry = [OFMutableZIPArchiveEntry
          entryWithFileName: [app archivePathForPath: fileName]];

        uint16_t version = 45;
#if defined(OF_AMIGAOS)
        version |= OFZIPArchiveEntryAttributeCompatibilityAmiga << 8;
#elif defined(OF_MSDOS)
        version |= OFZIPArchiveEntryAttributeCompatibilityMSDOS << 8;
#else
        version |= OFZIPArchiveEntryAttributeCompatibilityUNIX << 8;
#endif

        entry.minVersionNeeded = version;
        entry.versionMadeBy = version;

        entry.compressionMethod = OFZIPArchiveEntryCompressionMethodNone;
        entry.modificationDate = attributes.fileModificationDate;

#if defined(OF_AMIGAOS)
        entry.versionSpecificAttributes =
          ((uint32_t)attributes.fileAmigaProtection ^ 0xF) << 16;
#elif defined(OF_MSDOS)
        entry.versionSpecificAttributes =
          (uint32_t)attributes.fileMSDOSAttributes;
#else
        OFNumber *POSIXPermissions =
          [attributes objectForKey: OFFilePOSIXPermissions];
        if (POSIXPermissions != nil) {
            unsigned long versionSpecificAttributes =
              POSIXPermissions.unsignedLongValue << 16;

            if (versionSpecificAttributes > UINT32_MAX)
                @throw [OFOutOfRangeException exception];

            entry.versionSpecificAttributes =
              (uint32_t)versionSpecificAttributes;
        }
#endif

        OFFileAttributeType type = attributes.fileType;
        if ([type isEqual: OFFileTypeDirectory]) {
            if (![entry.fileName hasSuffix: @"/"])
                entry.fileName = [entry.fileName stringByAppendingString: @"/"];

            /*
             * Some implementations do not check the version the entry was made
             * by and simply assume the lowest byte is MS-DOS attributes. For
             * example, Microsoft Plus! 98 would treat directories as files if
             * the directory MS-DOS attribute is not set. Luckily, all other
             * platforms shift their attributes left by 16 bits and ignore the
             * other 16 bits, so we can just always set the MS-DOS directory
             * attribute.
             */
            [entry setVersionSpecificAttributes:
              entry.versionSpecificAttributes | OFFileMSDOSAttributeDirectory];
        }

        if ([type isEqual: OFFileTypeRegular])
            [entry setUsesZIP64: (attributes.fileSize > UINT32_MAX)];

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
