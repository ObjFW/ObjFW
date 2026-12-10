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

#import "OFCanvas.h"
#import "OFColor.h"
#import "OFImage.h"
#import "OFImage+Private.h"
#import "OFMatrix4x4.h"

#import "OFInvalidArgumentException.h"
#import "OFNotImplementedException.h"
#import "OFOutOfRangeException.h"

@implementation OFCanvas
@synthesize backgroundColor = _backgroundColor;

+ (instancetype)canvasWithDestinationImage: (OFMutableImage *)image
{
    return objc_autoreleaseReturnValue(
      [[self alloc] initWithDestinationImage: image]);
}

- (instancetype)init
{
    OF_INVALID_INIT_METHOD
}

- (instancetype)initWithDestinationImage: (OFMutableImage *)image
{
    self = [super init];

    @try {
        _destinationImage = objc_retain(image);

        OFSize size = _destinationImage.size;
        _width = size.width;
        size_t height = size.height;

        if (_width != size.width || height != size.height)
            @throw [OFInvalidArgumentException exception];

        _rect.origin = OFMakePoint(0.0f, 0.0f);
        _rect.size = size;

        _pixels = _destinationImage.mutablePixels;
        _pixelFormat = _destinationImage.pixelFormat;

        _backgroundColor = objc_retain([OFColor black]);
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    objc_release(_destinationImage);
    objc_release(_backgroundColor);

    [super dealloc];
}

- (void)clearRect: (OFRect)rect
{
    rect = OFIntersectionRect(_rect, rect);
    size_t x = rect.origin.x;
    size_t y = rect.origin.y;
    size_t width = rect.size.width;
    size_t height = rect.size.height;

    if (x != rect.origin.x || y != rect.origin.y || width != rect.size.width ||
      height != rect.size.height)
        @throw [OFInvalidArgumentException exception];

    float red, green, blue, alpha;
    [_backgroundColor getRed: &red green: &green blue: &blue alpha: &alpha];

    for (size_t i = y; i < y + height; i++)
        for (size_t j = x; j < x + width; j++)
            if OF_UNLIKELY (!_OFWritePixel(_pixels, _pixelFormat, j, i, _width,
              red, green, blue, alpha))
                @throw [OFNotImplementedException exceptionWithSelector: _cmd
                                                                 object: self];
}

- (void)drawImage: (OFImage *)image
       sourceRect: (OFRect)sourceRect
  destinationRect: (OFRect)destinationRect
{
    void *pool = objc_autoreleasePoolPush();

    if (sourceRect.origin.x < 0 || sourceRect.origin.y < 0 ||
      sourceRect.size.width <= 0 || sourceRect.size.height <= 0)
        @throw [OFInvalidArgumentException exception];

    OFSize imageSize = image.size;
    size_t imageWidth = imageSize.width;
    if (sourceRect.origin.x + sourceRect.size.width > imageSize.width ||
      sourceRect.origin.y + sourceRect.size.height > imageSize.height)
        @throw [OFOutOfRangeException exception];

    size_t srcClampX = sourceRect.origin.x + sourceRect.size.width;
    size_t srcClampY = sourceRect.origin.y + sourceRect.size.height;

    if (srcClampX != sourceRect.origin.x + sourceRect.size.width ||
      srcClampY != sourceRect.origin.y + sourceRect.size.height)
        @throw [OFInvalidArgumentException exception];

    OFColorSpace *srcColorSpace = image.colorSpace;
    OFColorSpaceTransferFunction srcEOTF = NULL, srcOETF = NULL;
    if (!srcColorSpace.linear) {
        srcEOTF = srcColorSpace.EOTF;
        srcOETF = srcColorSpace.OETF;
    }

    /* Scale needs to be calculated before clamping destination to canvas. */
    float xScale = sourceRect.size.width / destinationRect.size.width;
    float yScale = sourceRect.size.height / destinationRect.size.height;

    destinationRect = OFIntersectionRect(_rect, destinationRect);
    size_t destX = destinationRect.origin.x;
    size_t destY = destinationRect.origin.y;
    size_t destWidth = destinationRect.size.width;
    size_t destHeight = destinationRect.size.height;

    if (destX != destinationRect.origin.x ||
      destY != destinationRect.origin.y ||
      destWidth != destinationRect.size.width ||
      destHeight != destinationRect.size.height)
        @throw [OFInvalidArgumentException exception];

    OFColorSpace *destColorSpace = _destinationImage.colorSpace;
    OFColorSpaceTransferFunction destEOTF = NULL, destOETF = NULL;
    if (!destColorSpace.linear) {
        destEOTF = destColorSpace.EOTF;
        destOETF = destColorSpace.OETF;
    }

    OFMatrix4x4 *transformCSMatrix = nil;
    void (*transformVectors)(id, SEL, OFVector4D *, size_t) = NULL;
    if (![srcColorSpace isEqual: destColorSpace]) {
        transformCSMatrix = objc_autorelease(
          [srcColorSpace.RGBToXYZMatrix copy]);
        [transformCSMatrix multiplyWithMatrix: destColorSpace.XYZToRGBMatrix];
        transformVectors = (void (*)(id, SEL, OFVector4D *, size_t))
          [transformCSMatrix methodForSelector:
          @selector(transformVectors:count:)];
    }

    const void *imagePixels = image.pixels;
    OFPixelFormat imagePixelFormat = image.pixelFormat;

    for (size_t i = destY; i < destY + destHeight; i++) {
        for (size_t j = destX; j < destX + destWidth; j++) {
            OF_ALIGN(16) OFVector4D vec[2];

            if OF_UNLIKELY (!_OFReadAveragedPixel(imagePixels,
              imagePixelFormat, sourceRect.origin.x + (j - destX) * xScale,
              sourceRect.origin.y + (i - destY) * yScale, imageWidth, srcClampX,
              srcClampY, srcEOTF, srcOETF, &vec[0].x, &vec[0].y, &vec[0].z,
              &vec[0].w))
                @throw [OFNotImplementedException exceptionWithSelector: _cmd
                                                                 object: self];

            if (transformCSMatrix != nil) {
                if (srcEOTF != NULL)
                    srcEOTF(vec, 1);

                transformVectors(transformCSMatrix,
                  @selector(transformVectors:count:), vec, 1);

                if (destOETF != NULL)
                    destOETF(vec, 1);
            }

            if OF_UNLIKELY (vec[0].w != 1.0f) {
                if OF_UNLIKELY (!_OFReadPixel(_pixels, _pixelFormat, j, i,
                  _width, &vec[1].x, &vec[1].y, &vec[1].z, &vec[1].w))
                    @throw [OFNotImplementedException
                      exceptionWithSelector: _cmd
                                     object: self];

                if (destEOTF != NULL)
                    destEOTF(vec, 2);

                vec[0].x *= vec[0].w;
                vec[0].y *= vec[0].w;
                vec[0].z *= vec[0].w;

                vec[0] = OFAddVectors4D(vec[0],
                  OFMultiplyVector4D(
                    vec[1], 1.0f - vec[0].w));

                if (destOETF != NULL)
                    destOETF(vec, 1);
            }

            if OF_UNLIKELY (!_OFWritePixel(_pixels, _pixelFormat, j, i, _width,
              vec[0].x, vec[0].y, vec[0].z, vec[0].w))
                @throw [OFNotImplementedException exceptionWithSelector: _cmd
                                                                 object: self];
        }
    }

    objc_autoreleasePoolPop(pool);
}
@end
