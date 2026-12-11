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

#import "OFImage.h"
#import "OFImage+Private.h"
#import "OFCanvas.h"
#import "OFColor.h"
#import "OFColorSpace.h"
#import "OFImageFormatHandler.h"

#import "OFInvalidArgumentException.h"
#import "OFNotImplementedException.h"
#import "OFOutOfRangeException.h"

#ifdef OF_AMIGAOS
# undef OFImageFormatBMP
# undef OFImageFormatGIF
# undef OFImageFormatJPEG
# undef OFImageFormatPNG
# undef OFImageFormatQOI
#endif

const OFImageFormat OFImageFormatBMP = @"OFImageFormatBMP";
const OFImageFormat OFImageFormatGIF = @"OFImageFormatGIF";
const OFImageFormat OFImageFormatJPEG = @"OFImageFormatJPEG";
const OFImageFormat OFImageFormatPNG = @"OFImageFormatPNG";
const OFImageFormat OFImageFormatQOI = @"OFImageFormatQOI";

#ifdef OF_AMIGAOS
const OFImageFormat *
OFImageFormatBMPRef(void)
{
    return &OFImageFormatBMP;
}

const OFImageFormat *
OFImageFormatGIFRef(void)
{
    return &OFImageFormatGIF;
}

const OFImageFormat *
OFImageFormatJPEGRef(void)
{
    return &OFImageFormatJPEG;
}

const OFImageFormat *
OFImageFormatPNGRef(void)
{
    return &OFImageFormatPNG;
}

const OFImageFormat *
OFImageFormatQOIRef(void)
{
    return &OFImageFormatQOI;
}
#endif

@implementation OFImage
+ (instancetype)imageWithPixels: (const void *)pixels
                    pixelFormat: (OFPixelFormat)pixelFormat
                           size: (OFSize)size
{
    return objc_autoreleaseReturnValue([[self alloc] initWithPixels: pixels
                                                        pixelFormat: pixelFormat
                                                               size: size]);
}

+ (instancetype)imageWithPixels: (const void *)pixels
                    pixelFormat: (OFPixelFormat)pixelFormat
                           size: (OFSize)size
                     colorSpace: (OFColorSpace *)colorSpace
{
    return objc_autoreleaseReturnValue(
      [[self alloc] initWithPixels: pixels
                       pixelFormat: pixelFormat
                              size: size
                        colorSpace: colorSpace]);
}

+ (instancetype)imageWithPixelsNoCopy: (const void *)pixels
                          pixelFormat: (OFPixelFormat)pixelFormat
                                 size: (OFSize)size
                         freeWhenDone: (bool)freeWhenDone
{
    return objc_autoreleaseReturnValue(
      [[self alloc] initWithPixelsNoCopy: pixels
                             pixelFormat: pixelFormat
                                    size: size
                            freeWhenDone: freeWhenDone]);
}

+ (instancetype)imageWithPixelsNoCopy: (const void *)pixels
                          pixelFormat: (OFPixelFormat)pixelFormat
                                 size: (OFSize)size
                           colorSpace: (OFColorSpace *)colorSpace
                         freeWhenDone: (bool)freeWhenDone
{
    return objc_autoreleaseReturnValue(
      [[self alloc] initWithPixelsNoCopy: pixels
                             pixelFormat: pixelFormat
                                    size: size
                              colorSpace: colorSpace
                            freeWhenDone: freeWhenDone]);
}

+ (OFMutableImage *)imageWithStream: (OFSeekableStream *)stream
                        imageFormat: (OFImageFormat)format
{
    return [[OFImageFormatHandler handlerForImageFormat: format]
      readImageFromStream: stream];
}

- (instancetype)init
{
    OF_INVALID_INIT_METHOD
}

- (instancetype)of_init
{
    return [super init];
}

- (instancetype)initWithPixels: (const void *)pixels
                   pixelFormat: (OFPixelFormat)pixelFormat
                          size: (OFSize)size
{
    return [self initWithPixels: pixels
                    pixelFormat: pixelFormat
                           size: size
                     colorSpace: [OFColorSpace sRGBColorSpace]];
}

- (instancetype)initWithPixels: (const void *)pixels
                   pixelFormat: (OFPixelFormat)pixelFormat
                          size: (OFSize)size
                    colorSpace: (OFColorSpace *)colorSpace
{
    self = [super init];

    @try {
        size_t width = size.width;
        size_t height = size.height;

        if (width != size.width || height != size.height || width == 0 ||
          height == 0)
            @throw [OFInvalidArgumentException exception];

        if (SIZE_MAX / width < height)
            @throw [OFOutOfRangeException exception];

        _size = size;
        _pixelFormat = pixelFormat;
        _colorSpace = objc_retain(colorSpace);

        unsigned int bitsPerPixel = self.bitsPerPixel;
        if (bitsPerPixel % CHAR_BIT != 0)
            @throw [OFInvalidArgumentException exception];

        size_t count = width * height;
        _pixels = OFAllocAlignedMemory(count, bitsPerPixel / CHAR_BIT,
          OF_BIGGEST_ALIGNMENT);
        OFFillMemory(_pixels, 0, count * (bitsPerPixel / CHAR_BIT));
        _freeWhenDone = true;

        OFCopyMemory(_pixels, pixels, count * (bitsPerPixel / CHAR_BIT));
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (instancetype)initWithPixelsNoCopy: (const void *)pixels
                         pixelFormat: (OFPixelFormat)pixelFormat
                                size: (OFSize)size
                        freeWhenDone: (bool)freeWhenDone
{
    return [self initWithPixelsNoCopy: pixels
                          pixelFormat: pixelFormat
                                 size: size
                           colorSpace: [OFColorSpace sRGBColorSpace]
                         freeWhenDone: freeWhenDone];
}

- (instancetype)initWithPixelsNoCopy: (const void *)pixels
                         pixelFormat: (OFPixelFormat)pixelFormat
                                size: (OFSize)size
                          colorSpace: (OFColorSpace *)colorSpace
                        freeWhenDone: (bool)freeWhenDone
{
    self = [super init];

    @try {
        size_t width = size.width;
        size_t height = size.height;

        if (width != size.width || height != size.height || width == 0 ||
          height == 0)
            @throw [OFInvalidArgumentException exception];

        if (SIZE_MAX / width < height)
            @throw [OFOutOfRangeException exception];

        _pixels = (void *)pixels;
        _pixelFormat = pixelFormat;
        _size = size;
        _colorSpace = objc_retain(colorSpace);
        _freeWhenDone = freeWhenDone;
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    objc_release(_colorSpace);

    if (_freeWhenDone)
        OFFreeMemory(_pixels);

    [super dealloc];
}

- (const void *)pixels
{
    return _pixels;
}

- (OFPixelFormat)pixelFormat
{
    return _pixelFormat;
}

- (OFSize)size
{
    return _size;
}

- (OFColorSpace *)colorSpace
{
    return _colorSpace;
}

- (unsigned int)bitsPerPixel
{
    switch (_pixelFormat) {
    case OFPixelFormatUnknown:
        return 0;
    case OFPixelFormatRGB565:
        return 16;
    case OFPixelFormatRGB888:
    case OFPixelFormatBGR888:
        return 24;
    case OFPixelFormatRGBA8888:
    case OFPixelFormatARGB8888:
    case OFPixelFormatABGR8888:
    case OFPixelFormatBGRA8888:
        return 32;
    case OFPixelFormatRGBA16161616FP:
        return 64;
    case OFPixelFormatRGBA32323232FP:
        return 128;
    default:
        @throw [OFInvalidArgumentException exception];
    }
}

- (OFSize)dotsPerInch
{
    return _dotsPerInch;
}

- (OFColor *)colorAtPoint: (OFPoint)point
{
    if OF_UNLIKELY (point.x < 0 || point.y < 0 || point.x >= _size.width ||
      point.y >= _size.height)
        @throw [OFOutOfRangeException exception];

    OFColorSpaceTransferFunction EOTF = NULL, OETF = NULL;
    if (!_colorSpace.linear) {
        EOTF = _colorSpace.EOTF;
        OETF = _colorSpace.OETF;
    }

    float red = 0.0f, green = 0.0f, blue = 0.0f, alpha = 0.0f;
    if OF_UNLIKELY (!_OFReadAveragedPixel(self.pixels, self.pixelFormat,
      point.x, point.y, _size.width, _size.width, _size.height, EOTF, OETF,
      &red, &green, &blue, &alpha))
        @throw [OFNotImplementedException exceptionWithSelector: _cmd
                                                         object: self];

    return [OFColor colorWithRed: red
                           green: green
                            blue: blue
                           alpha: alpha
                      colorSpace: _colorSpace];
}

- (bool)isEqual: (id)otherObject
{
    if (otherObject == self)
        return true;

    if (![otherObject isKindOfClass: [OFImage class]])
        return false;

    OFImage *otherImage = otherObject;
    OFSize otherSize = otherImage.size;

    if (!OFEqualSizes(_size, otherSize))
        return false;

    size_t width = _size.width;
    size_t height = _size.height;

    if (![otherImage.colorSpace isEqual: _colorSpace])
        return false;

    const void *otherPixels = otherImage.pixels;
    OFPixelFormat otherFormat = otherImage.pixelFormat;

    if (otherFormat == _pixelFormat) {
        size_t length = width * height * (self.bitsPerPixel / CHAR_BIT);

        return (OFCompareMemory(_pixels, otherPixels, length) == OFOrderedSame);
    }

    for (size_t y = 0; y < height; y++) {
        for (size_t x = 0; x < width; x++) {
            float red = 0.0f, green = 0.0f, blue = 0.0f, alpha = 0.0f;
            float otherRed = 0.0f, otherGreen = 0.0f, otherBlue = 0.0f;
            float otherAlpha = 0.0f;

            if OF_UNLIKELY (!_OFReadPixel(_pixels, _pixelFormat, x, y, width,
              &red, &green, &blue, &alpha))
                @throw [OFNotImplementedException exceptionWithSelector: _cmd
                                                                 object: self];

            if OF_UNLIKELY (!_OFReadPixel(otherPixels, otherFormat, x, y, width,
              &otherRed, &otherGreen, &otherBlue, &otherAlpha))
                @throw [OFNotImplementedException exceptionWithSelector: _cmd
                                                                 object: self];

            if OF_UNLIKELY (red != otherRed || green != otherGreen ||
              blue != otherBlue || alpha != otherAlpha) {
                /*
                 * Workaround for an x86 codegen bug in Clang 18.1.3. Changing
                 * *anything* at all fixes it, even an empty __asm__ statement.
                 */
                __asm__ ("");

                return false;
            }
        }
    }

    return true;
}

- (unsigned long)hash
{
    size_t width = _size.width, height = _size.height;
    unsigned long hash;

    OFHashInit(&hash);

    for (size_t y = 0; y < height; y++) {
        for (size_t x = 0; x < width; x++) {
            float red = 0.0f, green = 0.0f, blue = 0.0f, alpha = 0.0f, tmp;

            if OF_UNLIKELY (!_OFReadPixel(_pixels, _pixelFormat, x, y, width,
              &red, &green, &blue, &alpha))
                @throw [OFNotImplementedException exceptionWithSelector: _cmd
                                                                 object: self];

            tmp = OFToLittleEndianFloat(red);
            for (uint_fast8_t i = 0; i < sizeof(float); i++)
                OFHashAddByte(&hash, ((char *)&tmp)[i]);

            tmp = OFToLittleEndianFloat(green);
            for (uint_fast8_t i = 0; i < sizeof(float); i++)
                OFHashAddByte(&hash, ((char *)&tmp)[i]);

            tmp = OFToLittleEndianFloat(blue);
            for (uint_fast8_t i = 0; i < sizeof(float); i++)
                OFHashAddByte(&hash, ((char *)&tmp)[i]);

            tmp = OFToLittleEndianFloat(alpha);
            for (uint_fast8_t i = 0; i < sizeof(float); i++)
                OFHashAddByte(&hash, ((char *)&tmp)[i]);
        }
    }

    OFHashFinalize(&hash);

    return hash;
}

- (id)copy
{
    return objc_retain(self);
}

- (id)mutableCopy
{
    return [[OFMutableImage alloc] initWithPixels: _pixels
                                      pixelFormat: _pixelFormat
                                             size: _size
                                       colorSpace: _colorSpace];
}

- (OFImage *)imageUsingPixelFormat: (OFPixelFormat)pixelFormat
                        colorSpace: (OFColorSpace *)colorSpace
{
    /*
     * FIXME: While OFCanvas has almost the same implementation we would have
     *        here, there is some slight overhead because the new image first
     *        gets initialized to zeros.
     */

    OFMutableImage *ret = [OFMutableImage imageWithSize: _size
                                            pixelFormat: pixelFormat
                                             colorSpace: colorSpace];
    void *pool = objc_autoreleasePoolPush();
    OFCanvas *canvas = [OFCanvas canvasWithDestinationImage: ret];

    OFRect rect = OFMakeRect(0.0f, 0.0f, _size.width, _size.height);
    [canvas drawImage: self sourceRect: rect destinationRect: rect];

    objc_autoreleasePoolPop(pool);

    return ret;
}

- (void)writeToStream: (OFSeekableStream *)stream
          imageFormat: (OFImageFormat)format
              options: (OFDictionary OF_GENERIC(OFString *, id) *)options
{
    OFImageFormatHandler *handler =
      [OFImageFormatHandler handlerForImageFormat: format];

    [handler writeImage: self toStream: stream options: options];
}
@end
