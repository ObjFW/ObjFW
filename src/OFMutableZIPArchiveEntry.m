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

#import "OFMutableZIPArchiveEntry.h"
#import "OFZIPArchiveEntry+Private.h"
#import "OFData.h"
#import "OFDate.h"
#import "OFString.h"

#import "OFInvalidArgumentException.h"
#import "OFOutOfRangeException.h"

@implementation OFMutableZIPArchiveEntry
@dynamic fileName, fileType, fileComment, extraField, versionMadeBy;
@dynamic minVersionNeeded, modificationDate, compressionMethod, compressedSize;
@dynamic uncompressedSize, CRC32, versionSpecificAttributes;
@dynamic generalPurposeBitFlag, usesZIP64;
/*
 * The following are optional in OFMutableArchiveEntry, but Apple GCC 4.0.1 is
 * buggy and needs this to stop complaining.
 */
@dynamic POSIXPermissions, ownerAccountID, groupOwnerAccountID;
@dynamic ownerAccountName, groupOwnerAccountName, targetFileName, deviceMajor;
@dynamic deviceMinor;

+ (instancetype)entryWithFileName: (OFString *)fileName
{
    return objc_autoreleaseReturnValue(
      [[self alloc] initWithFileName: fileName]);
}

- (instancetype)initWithFileName: (OFString *)fileName
{
    self = [self of_init];

    @try {
        void *pool = objc_autoreleasePoolPush();

        if (fileName.UTF8StringLength > UINT16_MAX)
            @throw [OFOutOfRangeException exception];

        _fileName = [fileName copy];
        _generalPurposeBitFlag = (1u << 11);
        _usesZIP64 = true;

        objc_autoreleasePoolPop(pool);
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (id)copy
{
    OFMutableZIPArchiveEntry *copy = [self mutableCopy];
    [copy makeImmutable];
    return copy;
}

- (void)setFileName: (OFString *)fileName
{
    void *pool = objc_autoreleasePoolPush();
    OFStringEncoding encoding = (_generalPurposeBitFlag & (1u << 11)
      ? OFStringEncodingUTF8 : OFStringEncodingCodepage437);

    if ([fileName cStringLengthWithEncoding: encoding] > UINT16_MAX)
        @throw [OFOutOfRangeException exception];

    OFString *old = _fileName;
    _fileName = [fileName copy];
    objc_release(old);

    objc_autoreleasePoolPop(pool);
}

- (void)setFileType: (OFArchiveEntryFileType)fileType
{
    switch (fileType) {
    case OFArchiveEntryFileTypeDirectory:
        if (![_fileName hasSuffix: @"/"]) {
            void *pool = objc_autoreleasePoolPush();
            self.fileName = [self.fileName stringByAppendingString: @"/"];
            objc_autoreleasePoolPop(pool);
        }
        break;
    case OFArchiveEntryFileTypeRegular:
        if ([_fileName hasSuffix: @"/"]) {
            void *pool = objc_autoreleasePoolPush();
            OFString *fileName = self.fileName;
            self.fileName = [fileName substringToIndex: fileName.length - 1];
            objc_autoreleasePoolPop(pool);
        }
        break;
    default:
        @throw [OFInvalidArgumentException exception];
    }
}

- (void)setFileComment: (OFString *)fileComment
{
    void *pool = objc_autoreleasePoolPush();
    OFStringEncoding encoding = (_generalPurposeBitFlag & (1u << 11)
      ? OFStringEncodingUTF8 : OFStringEncodingCodepage437);

    if ([fileComment cStringLengthWithEncoding: encoding] > UINT16_MAX)
        @throw [OFOutOfRangeException exception];

    OFString *old = _fileComment;
    _fileComment = [fileComment copy];
    objc_release(old);

    objc_autoreleasePoolPop(pool);
}

- (void)setExtraField: (OFData *)extraField
{
    void *pool = objc_autoreleasePoolPush();

    if (extraField != nil && extraField.itemSize != 1)
        @throw [OFInvalidArgumentException exception];

    if (extraField.itemSize * extraField.count >
      UINT16_MAX - (_usesZIP64 ? 32 : 0))
        @throw [OFOutOfRangeException exception];

    OFData *old = _extraField;
    _extraField = [extraField copy];
    objc_release(old);

    objc_autoreleasePoolPop(pool);
}

- (void)setVersionMadeBy:
  (OFZIPArchiveEntryAttributeCompatibility)versionMadeBy
{
    _versionMadeBy = versionMadeBy;
}

- (void)setMinVersionNeeded:
  (OFZIPArchiveEntryAttributeCompatibility)minVersionNeeded
{
    _minVersionNeeded = minVersionNeeded;
}

- (void)setModificationDate: (OFDate *)date
{
    void *pool = objc_autoreleasePoolPush();
    unsigned short localYear = date.localYear;

    if (localYear < 1980 || localYear > 2107)
        @throw [OFInvalidArgumentException exception];

    _lastModifiedFileDate = (((localYear - 1980) & 0x7F) << 9) |
      ((date.localMonthOfYear & 0x0F) << 5) | (date.localDayOfMonth & 0x1F);
    _lastModifiedFileTime = ((date.localHour & 0x1F) << 11) |
      ((date.localMinute & 0x3F) << 5) | ((date.second >> 1) & 0x1F);

    objc_autoreleasePoolPop(pool);
}

- (void)setCompressionMethod:
  (OFZIPArchiveEntryCompressionMethod)compressionMethod
{
    _compressionMethod = compressionMethod;
}

- (void)setCompressedSize: (unsigned long long)compressedSize
{
    _compressedSize = compressedSize;
}

- (void)setUncompressedSize: (unsigned long long)uncompressedSize
{
    _uncompressedSize = uncompressedSize;
}

- (void)setCRC32: (uint32_t)CRC32
{
    _CRC32 = CRC32;
}

- (void)setVersionSpecificAttributes: (uint32_t)versionSpecificAttributes
{
    _versionSpecificAttributes = versionSpecificAttributes;
}

- (void)setGeneralPurposeBitFlag: (uint16_t)generalPurposeBitFlag
{
    _generalPurposeBitFlag = generalPurposeBitFlag;
}

- (void)setUsesZIP64: (bool)usesZIP64
{
    _usesZIP64 = usesZIP64;
}

- (void)makeImmutable
{
    object_setClass(self, [OFZIPArchiveEntry class]);
}
@end
