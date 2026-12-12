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

#import "OFQOIImageFormatHandler.h"
#import "OFColorSpace.h"
#import "OFImage+Private.h"
#import "OFSeekableStream.h"

#import "OFInvalidArgumentException.h"
#import "OFInvalidFormatException.h"
#import "OFNotImplementedException.h"
#import "OFOutOfRangeException.h"

@implementation OFQOIImageFormatHandler
static OF_INLINE uint8_t
hashPixel(uint8_t pixel[4])
{
    return (pixel[0] * 3 + pixel[1] * 5 + pixel[2] * 7 + pixel[3] * 11) % 64;
}

- (OFMutableImage *)readImageFromStream: (OFSeekableStream *)stream
{
    char magic[4];
    [stream readIntoBuffer: magic exactLength: 4];
    if (OFCompareMemory(magic, "qoif", 4) != OFOrderedSame)
        @throw [OFInvalidFormatException exception];

    uint32_t width = [stream readBigEndianInt32];
    uint32_t height = [stream readBigEndianInt32];

    if (width == 0 || height == 0)
        @throw [OFInvalidFormatException exception];

    OFSize size = OFMakeSize(width, height);

    if ((uint32_t)size.width != width || (uint32_t)size.height != height)
        @throw [OFOutOfRangeException exception];

    OFPixelFormat format;
    switch ([stream readInt8]) {
    case 3:
    case 4:
#ifdef OF_BIG_ENDIAN
        format = OFPixelFormatRGBA8888;
#else
        format = OFPixelFormatABGR8888;
#endif
        break;
    default:
        @throw [OFInvalidFormatException exception];
    }

    OFColorSpace *colorSpace;
    switch ([stream readInt8]) {
    case 0:
        colorSpace = [OFColorSpace sRGBColorSpace];
        break;
    case 1:
        colorSpace = [OFColorSpace linearSRGBColorSpace];
        break;
    default:
        @throw [OFInvalidFormatException exception];
    }

    OFMutableImage *image = [OFMutableImage imageWithSize: size
                                              pixelFormat: format
                                               colorSpace: colorSpace];
    uint8_t *pixels = image.mutablePixels;

    uint8_t pixel[4] = { 0, 0, 0, 255 }, dict[256] = { 0 };
    for (size_t pixelsRead = 0; pixelsRead < (size_t)width * height;
      pixelsRead++) {
        uint8_t byte = [stream readInt8];

        /* QOI_OP_RGB */
        if (byte == 0xFE)
            [stream readIntoBuffer: pixel exactLength: 3];
        /* QOI_OP_RGBA */
        else if (byte == 0xFF)
            [stream readIntoBuffer: pixel exactLength: 4];
        /* QOI_OP_INDEX */
        else if ((byte & 0xC0) == 0)
            OFCopyMemory(pixel, dict + (byte & 0x3F) * 4, 4);
        /* QOI_OP_DIFF */
        else if ((byte & 0xC0) == 0x40) {
            pixel[0] += ((byte & 0x30) >> 4) - 2;
            pixel[1] += ((byte & 0x0C) >> 2) - 2;
            pixel[2] += (byte & 0x03) - 2;
        /* QOI_OP_LUMA */
        } else if ((byte & 0xC0) == 0x80) {
            uint8_t greenDiff = (byte & 0x3F) - 32;
            uint8_t byte2 = [stream readInt8];
            pixel[0] += greenDiff + ((byte2 & 0xF0) >> 4) - 8;
            pixel[1] += greenDiff;
            pixel[2] += greenDiff + (byte2 & 0x0F) - 8;
        /* QOI_OP_RUN */
        } else if ((byte & 0xC0) == 0xC0) {
            if (pixelsRead + (byte & 0x3F) >= (size_t)width * height)
                @throw [OFOutOfRangeException exception];

            for (uint_fast8_t i = 0; i < (byte & 0x3F); i++)
                OFCopyMemory(pixels + pixelsRead++ * 4, pixel, 4);
        }

        OFCopyMemory(pixels + pixelsRead * 4, pixel, 4);
        OFCopyMemory(dict + hashPixel(pixel) * 4, pixel, 4);
    }

    char endMarker[8];
    [stream readIntoBuffer: endMarker exactLength: 8];
    if (OFCompareMemory(endMarker, "\0\0\0\0\0\0\0\x01", 8) != OFOrderedSame)
        @throw [OFInvalidFormatException exception];

    return image;
}

static OF_INLINE void
writeRunLength(OFStream *stream, size_t runLength)
{
    while (runLength > 0) {
        size_t len = (runLength <= 62 ? runLength : 62);
        [stream writeInt8: 0xC0 | (len - 1)];
        runLength -= len;
    }
}

static OF_INLINE bool
calcDiff(uint8_t pixel[4], uint8_t previousPixel[4], uint8_t *diff)
{
    if (pixel[3] != previousPixel[3])
        return false;

    uint8_t redDiff = pixel[0] - previousPixel[0] + 2;
    uint8_t greenDiff = pixel[1] - previousPixel[1] + 2;
    uint8_t blueDiff = pixel[2] - previousPixel[2] + 2;

    if (redDiff > 3 || greenDiff > 3 || blueDiff > 3)
        return false;

    *diff = 0x40 | redDiff << 4 | greenDiff << 2 | blueDiff;
    return true;
}

static OF_INLINE bool
calcLuma(uint8_t pixel[4], uint8_t previousPixel[4], uint8_t luma[2])
{
    if (pixel[3] != previousPixel[3])
        return false;

    /* Do the calculation unsigned so that we have defined wrap around. */
    uint8_t redDiff = pixel[0] - previousPixel[0] + 32;
    uint8_t greenDiff = pixel[1] - previousPixel[1] + 32;
    uint8_t blueDiff = pixel[2] - previousPixel[2] + 32;

    if (greenDiff > 63)
        return false;

    uint8_t greenRedDiff = redDiff - greenDiff + 8;
    uint8_t greenBlueDiff = blueDiff - greenDiff + 8;

    if (greenRedDiff > 15 || greenBlueDiff > 15)
        return false;

    luma[0] = 0x80 | greenDiff;
    luma[1] = greenRedDiff << 4 | greenBlueDiff;
    return true;
}

- (void)writeImage: (OFImage *)image
          toStream: (OFSeekableStream *)stream
           options: (OFDictionary OF_GENERIC(OFString *, id) *)options
{
    OFSize size = image.size;
    uint32_t width = size.width, height = size.height;
    if (width != size.width || height != size.height)
        @throw [OFInvalidArgumentException exception];

    [stream writeString: @"qoif"];
    [stream writeBigEndianInt32: width];
    [stream writeBigEndianInt32: height];

    const void *pixels = image.pixels;
    OFPixelFormat format = image.pixelFormat;
    OFColorSpace *colorSpace = image.colorSpace;

    uint8_t formatInt8;
    switch (format) {
    case OFPixelFormatRGB888:
    case OFPixelFormatBGR888:
        formatInt8 = 3;
        break;
    default:
        formatInt8 = 4;
        break;
    }

    uint8_t colorSpaceInt8;
    if ([colorSpace isEqual: [OFColorSpace sRGBColorSpace]])
        colorSpaceInt8 = 0;
    else if ([colorSpace isEqual: [OFColorSpace linearSRGBColorSpace]])
        colorSpaceInt8 = 1;
    else
        @throw [OFInvalidArgumentException exception];

    [stream writeInt8: formatInt8];
    [stream writeInt8: colorSpaceInt8];

    uint8_t previousPixel[4] = { 0, 0, 0, 255 }, dict[256] = { 0 };
    size_t runLength = 0;
    for (size_t y = 0; y < height; y++) {
        for (size_t x = 0; x < width; x++) {
            uint8_t pixel[4], hash, diff, luma[2];

            if OF_UNLIKELY (!_OFReadPixelInt8(pixels, format, x, y, width,
              &pixel[0], &pixel[1], &pixel[2], &pixel[3]))
                @throw [OFNotImplementedException exceptionWithSelector: _cmd
                                                                 object: self];

            if (OFCompareMemory(pixel, previousPixel, 4) == OFOrderedSame) {
                runLength++;
                continue;
            }

            writeRunLength(stream, runLength);
            runLength = 0;

            hash = hashPixel(pixel);
            if (OFCompareMemory(dict + hash * 4, pixel, 4) == OFOrderedSame)
                [stream writeInt8: hash];
            else if (calcDiff(pixel, previousPixel, &diff))
                [stream writeInt8: diff];
            else if (calcLuma(pixel, previousPixel, luma))
                [stream writeBuffer: luma length: 2];
            else if (pixel[3] == previousPixel[3]) {
                [stream writeInt8: 0xFE];
                [stream writeBuffer: pixel length: 3];
            } else {
                [stream writeInt8: 0xFF];
                [stream writeBuffer: pixel length: 4];
            }

            OFCopyMemory(dict + hash * 4, pixel, 4);
            OFCopyMemory(previousPixel, pixel, 4);
        }
    }
    writeRunLength(stream, runLength);

    [stream writeBuffer: "\0\0\0\0\0\0\0\x01" length: 8];
}
@end
