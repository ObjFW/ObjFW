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

#import "OFTarArchiveEntry.h"
#import "OFTarArchiveEntry+Private.h"
#import "OFData.h"
#import "OFDate.h"
#import "OFDictionary.h"
#import "OFNumber.h"
#import "OFStream.h"
#import "OFString.h"

#import "OFInvalidArgumentException.h"
#import "OFInvalidFormatException.h"
#import "OFOutOfRangeException.h"

static OFString *
stringFromBuffer(const unsigned char *buffer, size_t length,
  OFStringEncoding encoding)
{
    for (size_t i = 0; i < length; i++)
        if (buffer[i] == '\0')
            length = i;

    return [OFString stringWithCString: (const char *)buffer
                              encoding: encoding
                                length: length];
}

static bool
stringToBuffer(unsigned char *buffer, OFString *string, size_t length,
  OFStringEncoding encoding, bool truncate)
{
    size_t cStringLength = [string cStringLengthWithEncoding: encoding];

    bool fits = true;
    if (cStringLength > length) {
        if (truncate) {
            cStringLength = length;
            fits = false;
        } else
            @throw [OFOutOfRangeException exception];
    }

    OFCopyMemory(buffer, [string cStringWithEncoding: encoding], cStringLength);

    for (size_t i = cStringLength; i < length; i++)
        buffer[i] = '\0';

    return fits;
}

static unsigned long long
octalValueFromBuffer(const unsigned char *buffer, size_t length,
  unsigned long long max)
{
    if (length == 0)
        return 0;

    unsigned long long value = 0;
    if (buffer[0] == 0x80) {
        for (size_t i = 1; i < length; i++)
            value = (value << 8) | buffer[i];
    } else {
        OFString *string = stringFromBuffer(buffer, length,
          OFStringEncodingASCII);
        if (string.length == 0)
            return 0;

        value = [string unsignedLongLongValueWithBase: 8];
    }

    if (value > max)
        @throw [OFOutOfRangeException exception];

    return value;
}

@implementation OFTarArchiveEntry
/*
 * The following is optional in OFArchiveEntry, but Apple GCC 4.0.1 is buggy
 * and needs this to stop complaining.
 */
@dynamic fileComment;

- (instancetype)init
{
    OF_INVALID_INIT_METHOD
}

- (instancetype)of_init
{
    self = [super init];

    @try {
        _fileType = OFArchiveEntryFileTypeRegular;
        _POSIXPermissions = [[OFNumber alloc] initWithUnsignedShort: 0644];
        _modificationDate = [[OFDate alloc] init];
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (instancetype)of_initWithHeader: (unsigned char [512])header
                   extendedHeader: (OFDictionary *)extendedHeader
                         encoding: (OFStringEncoding)encoding
{
    self = [super init];

    @try {
        void *pool = objc_autoreleasePoolPush();

        _fileName = [stringFromBuffer(header, 100, encoding) copy];
        _POSIXPermissions = [[OFNumber alloc] initWithUnsignedLongLong:
          octalValueFromBuffer(header + 100, 8, ULONG_MAX)];
        _ownerAccountID = [[OFNumber alloc] initWithUnsignedLongLong:
          octalValueFromBuffer(header + 108, 8, ULONG_MAX)];
        _groupOwnerAccountID = [[OFNumber alloc] initWithUnsignedLongLong:
          octalValueFromBuffer(header + 116, 8, ULONG_MAX)];
        _uncompressedSize = (unsigned long long)octalValueFromBuffer(
          header + 124, 12, ULLONG_MAX);
        _compressedSize = _uncompressedSize;
        if (_compressedSize % 512 != 0) {
            if (ULLONG_MAX - _compressedSize < 512 - _compressedSize % 512)
                @throw [OFOutOfRangeException exception];

            _compressedSize += 512 - _compressedSize % 512;
        }
        _modificationDate = [[OFDate alloc] initWithTimeIntervalSince1970:
          (OFTimeInterval)octalValueFromBuffer(header + 136, 12, ULLONG_MAX)];
        _fileType = header[156];

        OFString *targetFileName =
          stringFromBuffer(header + 157, 100, encoding);
        if (targetFileName.length > 0)
            _targetFileName = [targetFileName copy];

        if (_fileType == '\0')
            _fileType = OFArchiveEntryFileTypeRegular;

        if (OFCompareMemory(header + 257, "ustar\0" "00", 8) == OFOrderedSame) {
            _ownerAccountName =
              [stringFromBuffer(header + 265, 32, encoding) copy];
            _groupOwnerAccountName =
              [stringFromBuffer(header + 297, 32, encoding) copy];

            _deviceMajor = (unsigned long)octalValueFromBuffer(header + 329,
              8, ULONG_MAX);
            _deviceMinor = (unsigned long)octalValueFromBuffer(header + 337,
              8, ULONG_MAX);

            OFString *prefix = stringFromBuffer(header + 345, 155, encoding);
            if (prefix.length > 0) {
                OFString *fileName = [OFString stringWithFormat: @"%@/%@",
                  prefix, _fileName];
                objc_release(_fileName);
                _fileName = [fileName copy];
            }
        }

        _extendedHeader = [extendedHeader mutableCopy];

        OFData *value = [_extendedHeader objectForKey: @"size"];
        if (value != nil) {
            const char *items = value.items;
            size_t count = value.count;

            _uncompressedSize = 0;
            for (size_t i = 0; i < count; i++) {
                if (items[i] < '0' || items[i] > '9')
                    @throw [OFInvalidFormatException exception];

                if (_uncompressedSize > ULLONG_MAX / 10 ||
                  (uint8_t)(items[i] - '0') >
                  ULLONG_MAX - _uncompressedSize * 10)
                    @throw [OFOutOfRangeException exception];

                _uncompressedSize *= 10;
                _uncompressedSize += items[i] - '0';
            }

            _compressedSize = _uncompressedSize;
            if (_compressedSize % 512 != 0)
                _compressedSize += 512 - _compressedSize % 512;

            [_extendedHeader removeObjectForKey: @"size"];
        }

        value = [_extendedHeader objectForKey: @"path"];
        if (value != nil) {
            objc_release(_fileName);
            _fileName = nil;

            _fileName = [[OFString alloc] initWithUTF8String: value.items
                                                      length: value.count];

            [_extendedHeader removeObjectForKey: @"path"];
        }

        value = [_extendedHeader objectForKey: @"linkpath"];
        if (value != nil) {
            objc_release(_targetFileName);
            _targetFileName = nil;

            _targetFileName =
              [[OFString alloc] initWithUTF8String: value.items
                                            length: value.count];

            [_extendedHeader removeObjectForKey: @"linkpath"];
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
    objc_release(_fileName);
    objc_release(_POSIXPermissions);
    objc_release(_ownerAccountID);
    objc_release(_groupOwnerAccountID);
    objc_release(_modificationDate);
    objc_release(_targetFileName);
    objc_release(_ownerAccountName);
    objc_release(_groupOwnerAccountName);
    objc_release(_extendedHeader);

    [super dealloc];
}

- (id)copy
{
    return objc_retain(self);
}

- (id)mutableCopy
{
    OFTarArchiveEntry *copy =
      [[OFMutableTarArchiveEntry alloc] initWithFileName: _fileName];

    @try {
        copy->_POSIXPermissions = objc_retain(_POSIXPermissions);
        copy->_ownerAccountID = objc_retain(_ownerAccountID);
        copy->_groupOwnerAccountID = objc_retain(_groupOwnerAccountID);
        copy->_compressedSize = _compressedSize;
        copy->_uncompressedSize = _uncompressedSize;
        copy->_modificationDate = [_modificationDate copy];
        copy->_fileType = _fileType;
        copy->_targetFileName = [_targetFileName copy];
        copy->_ownerAccountName = [_ownerAccountName copy];
        copy->_groupOwnerAccountName = [_groupOwnerAccountName copy];
        copy->_deviceMajor = _deviceMajor;
        copy->_deviceMinor = _deviceMinor;
    } @catch (id e) {
        objc_release(copy);
        @throw e;
    }

    return copy;
}

- (OFString *)fileName
{
    return _fileName;
}

- (OFArchiveEntryFileType)fileType
{
    return _fileType;
}

- (OFNumber *)POSIXPermissions
{
    return _POSIXPermissions;
}

- (OFNumber *)ownerAccountID
{
    return _ownerAccountID;
}

- (OFNumber *)groupOwnerAccountID
{
    return _groupOwnerAccountID;
}

- (unsigned long long)compressedSize
{
    return _compressedSize;
}

- (unsigned long long)uncompressedSize
{
    return _uncompressedSize;
}

- (OFDate *)modificationDate
{
    return _modificationDate;
}

#ifndef OF_NO_DEPRECATED
# if OF_GCC_VERSION >= 405
#  pragma GCC diagnostic push
#  pragma GCC diagnostic ignored "-Wdeprecated-declarations"
# endif
- (OFTarArchiveEntryType)type
{
    return _fileType;
}
# if OF_GCC_VERSION >= 405
#  pragma GCC diagnostic pop
# endif
#endif

- (OFString *)targetFileName
{
    return _targetFileName;
}

- (OFString *)ownerAccountName
{
    return _ownerAccountName;
}

- (OFString *)groupOwnerAccountName
{
    return _groupOwnerAccountName;
}

- (unsigned long)deviceMajor
{
    return _deviceMajor;
}

- (unsigned long)deviceMinor
{
    return _deviceMinor;
}

- (OFDictionary OF_GENERIC(OFString *, OFData *) *)extendedHeader
{
    return objc_autoreleaseReturnValue([_extendedHeader copy]);
}

- (OFNumber *)amigaProtection
{
    OFData *amigaProtection =
      [_extendedHeader objectForKey: @"SCHILY.xattr.user.amiga.mode"];
    if (amigaProtection.count != 4)
        return nil;

    uint32_t tmp;
    OFCopyMemory(&tmp, amigaProtection.items, sizeof(tmp));
    return [OFNumber numberWithUnsignedLong: OFFromBigEndian32(tmp)];
}

- (OFString *)amigaComment
{
    OFData *amigaComment =
      [_extendedHeader objectForKey: @"SCHILY.xattr.user.amiga.comment"];
    if (amigaComment.count < 1)
        return nil;

    return [OFString stringWithCString: amigaComment.items
                              encoding: OFStringEncodingISO8859_1
                                length: amigaComment.count - 1];
}

- (OFString *)description
{
    void *pool = objc_autoreleasePoolPush();

    OFString *POSIXPermissions = nil;
    if (_POSIXPermissions != nil)
        POSIXPermissions = [OFString stringWithFormat: @"%ho",
          _POSIXPermissions.unsignedShortValue];

    OFString *ret = [OFString stringWithFormat: @"<%@:\n"
      @"\tFile name = %@\n"
      @"\tPOSIX permissions = %@\n"
      @"\tOwner account ID = %@\n"
      @"\tGroup owner account ID = %@\n"
      @"\tCompressed size = %llu\n"
      @"\tUncompressed size = %llu\n"
      @"\tModification date = %@\n"
      @"\tType = %u\n"
      @"\tTarget file name = %@\n"
      @"\tOwner account name = %@\n"
      @"\tGroup owner account name = %@\n"
      @"\tDevice major = %" PRIu32 @"\n"
      @"\tDevice minor = %" PRIu32 @"\n"
      @"\tExtended header = %@\n"
      @">",
      self.class, _fileName, POSIXPermissions, _ownerAccountID,
      _groupOwnerAccountID, _compressedSize, _uncompressedSize,
      _modificationDate, _fileType, _targetFileName, _ownerAccountName,
      _groupOwnerAccountName, _deviceMajor, _deviceMinor, _extendedHeader];

    objc_retain(ret);

    objc_autoreleasePoolPop(pool);

    return objc_autoreleaseReturnValue(ret);
}

- (void)of_writeToStream: (OFStream *)stream
                encoding: (OFStringEncoding)encoding
{
    void *pool = objc_autoreleasePoolPush();

    OFMutableDictionary *extendedHeader =
      objc_autorelease([_extendedHeader mutableCopy]);
    if (extendedHeader == nil)
        extendedHeader = [OFMutableDictionary dictionary];

    unsigned char buffer[512];
    if (!stringToBuffer(buffer, _fileName, 100, encoding, true)) {
        OFData *data = [_fileName dataWithEncoding: OFStringEncodingUTF8];
        [extendedHeader setObject: data forKey: @"path"];
    }
    stringToBuffer(buffer + 100, [OFString stringWithFormat: @"%06o ",
      _POSIXPermissions.unsignedShortValue], 8, OFStringEncodingASCII, false);
    stringToBuffer(buffer + 108, [OFString stringWithFormat: @"%06o ",
      _ownerAccountID.unsignedIntValue], 8, OFStringEncodingASCII, false);
    stringToBuffer(buffer + 116, [OFString stringWithFormat: @"%06o ",
      _groupOwnerAccountID.unsignedIntValue], 8, OFStringEncodingASCII, false);
    if (_uncompressedSize > 077777777777) {
        OFString *string =
          [OFString stringWithFormat: @"%llu", _uncompressedSize];
        OFData *data = [string dataWithEncoding: OFStringEncodingUTF8];
        [extendedHeader setObject: data forKey: @"size"];

        stringToBuffer(buffer + 124, @"77777777777 ", 12, OFStringEncodingASCII,
          false);
    } else
        stringToBuffer(buffer + 124, [OFString stringWithFormat: @"%011llo ",
          _uncompressedSize], 12, OFStringEncodingASCII, false);
    unsigned long long modificationDate =
      _modificationDate.timeIntervalSince1970;
    stringToBuffer(buffer + 136, [OFString stringWithFormat: @"%011llo",
      modificationDate], 12, OFStringEncodingASCII, false);

    /*
     * During checksumming, the checksum field is expected to be set to 8
     * spaces.
     */
    OFFillMemory(buffer + 148, ' ', 8);

    if (_fileType > 0xFF)
        @throw [OFInvalidArgumentException exception];

    buffer[156] = _fileType;
    if (!stringToBuffer(buffer + 157, _targetFileName, 100, encoding, true)) {
        OFData *data = [_targetFileName dataWithEncoding: OFStringEncodingUTF8];
        [extendedHeader setObject: data forKey: @"linkpath"];
    }

    /* ustar */
    OFCopyMemory(buffer + 257, "ustar\0" "00", 8);
    stringToBuffer(buffer + 265, _ownerAccountName, 32, encoding, false);
    stringToBuffer(buffer + 297, _groupOwnerAccountName, 32, encoding, false);
    stringToBuffer(buffer + 329, [OFString stringWithFormat: @"%06lo",
      _deviceMajor], 8, OFStringEncodingASCII, false);
    stringToBuffer(buffer + 337, [OFString stringWithFormat: @"%06lo ",
      _deviceMinor], 8, OFStringEncodingASCII, false);
    OFFillMemory(buffer + 345, '\0', 155 + 12);

    /* Fill in the checksum */
    uint16_t checksum = 0;
    for (size_t i = 0; i < 500; i++)
        checksum += buffer[i];
    stringToBuffer(buffer + 148, [OFString stringWithFormat: @"%06" PRIo16,
      checksum], 7, OFStringEncodingASCII, false);

    if (extendedHeader.count > 0 &&
      _fileType != OFArchiveEntryFileTypePAXExtendedHeader &&
      _fileType != OFArchiveEntryFileTypePAXGlobalExtendedHeader) {
        OFMutableData *header = [OFMutableData dataWithCapacity: 512];

        for (OFString *key in extendedHeader) {
            void *pool2 = objc_autoreleasePoolPush();
            OFData *value = [extendedHeader objectForKey: key];

            /*
             * The length contains the length itself. But let's first calculate
             * it without it.
             */
            size_t length = 1 + key.UTF8StringLength + 1 +
              value.count * value.itemSize + 1;

            /*
             * Calculate the number of digits and the next number at which we
             * would need another digit.
             */
            size_t digits = 0;
            size_t nextDigitAt = 1;
            for (size_t i = length; i > 0; i /= 10) {
                digits++;
                nextDigitAt *= 10;
            }

            length += digits;
            /* See if adding the length made us need an extra digit. */
            if (length >= nextDigitAt)
                length++;

            OFString *string =
              [OFString stringWithFormat: @"%zu %@=", length, key];
            [header addItems: string.UTF8String count: string.UTF8StringLength];
            [header addItems: value.items count: value.count * value.itemSize];
            [header addItem: "\n"];

            objc_autoreleasePoolPop(pool2);
        }

        OFMutableTarArchiveEntry *headerEntry =
          [OFMutableTarArchiveEntry entryWithFileName:
          [OFString stringWithFormat: @"PAX Extended Headers/%@", _fileName]];
        headerEntry.fileType = OFArchiveEntryFileTypePAXExtendedHeader;
        headerEntry.uncompressedSize = header.count;
        [headerEntry of_writeToStream: stream encoding: encoding];

        if (header.count % 512 != 0)
            [header increaseCountBy: 512 - header.count % 512];
        [stream writeData: header];
    }

    [stream writeBuffer: buffer length: sizeof(buffer)];

    objc_autoreleasePoolPop(pool);
}
@end
