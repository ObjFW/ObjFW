/*
 * Copyright (c) 2008-2027 Jonathan Schleifer <js@nil.im>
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

/*
 * This file tries to make writing UTF-8 strings to the console "just work" on
 * Windows.
 *
 * While Windows does provide a way to change the codepage of the console to
 * UTF-8, unfortunately, different Windows versions handle that differently.
 * For example, on Windows XP, when using Windows XP's console, changing the
 * codepage to UTF-8 mostly breaks write() and completely breaks read():
 * write() suddenly returns the number of characters - instead of bytes -
 * written and read() just returns 0 as soon as a Unicode character is being
 * read.
 *
 * Therefore, instead of just using the UTF-8 codepage, this captures all reads
 * and writes to OFStd{In,Out,Err} on the low level, interprets the buffer as
 * UTF-8 and converts to / from UTF-16 to use ReadConsoleW() / WriteConsoleW().
 * Doing so is safe, as the console only supports text anyway and thus it does
 * not matter if binary gets garbled by the conversion (e.g. because invalid
 * UTF-8 gets converted to U+FFFD).
 *
 * In order to not do this when redirecting input / output to a file (as the
 * file would then be read / written in the wrong encoding and break reading /
 * writing binary), it checks that the handle is indeed a console.
 */

#include "config.h"

#include <errno.h>
#include <io.h>

#import "OFWin32ConsoleStdIOStream.h"
#import "OFColor.h"
#import "OFData.h"
#import "OFStdIOStream+Private.h"
#import "OFString.h"
#import "OFString+Private.h"
#import "OFSystemInfo.h"

#import "OFInvalidArgumentException.h"
#import "OFInvalidEncodingException.h"
#import "OFOutOfRangeException.h"
#import "OFReadFailedException.h"
#import "OFWriteFailedException.h"

#include <windows.h>

static OFStringEncoding
codepageToEncoding(UINT codepage)
{
    switch (codepage) {
    case 437:
        return OFStringEncodingCodepage437;
    case 850:
        return OFStringEncodingCodepage850;
    case 852:
        return OFStringEncodingCodepage852;
    case 858:
        return OFStringEncodingCodepage858;
    case 1250:
        return OFStringEncodingWindows1250;
    case 1251:
        return OFStringEncodingWindows1251;
    case 1252:
        return OFStringEncodingWindows1252;
    default:
        @throw [OFInvalidEncodingException exception];
    }
}

@implementation OFWin32ConsoleStdIOStream
+ (void)load
{
    if (self != [OFWin32ConsoleStdIOStream class])
        return;

    int fd = _fileno(stdin);
    if (fd >= 0)
        OFStdIn = [[OFWin32ConsoleStdIOStream alloc]
          of_initWithFileDescriptor: fd];

    fd = _fileno(stdout);
    if (fd >= 0)
        OFStdOut = [[OFWin32ConsoleStdIOStream alloc]
          of_initWithFileDescriptor: fd];

    fd = _fileno(stderr);
    if (fd >= 0)
        OFStdErr = [[OFWin32ConsoleStdIOStream alloc]
          of_initWithFileDescriptor: fd];
}

- (instancetype)of_initWithFileDescriptor: (int)fd
{
    self = [super of_initWithFileDescriptor: fd];

    @try {
        _handle = (HANDLE)_get_osfhandle(fd);
        if (_handle == INVALID_HANDLE_VALUE)
            @throw [OFInvalidArgumentException exception];

        /* Not a console: Treat it as a regular OFStdIOStream */
        DWORD mode;
        if (!GetConsoleMode(_handle, &mode))
            object_setClass(self, [OFStdIOStream class]);

        CONSOLE_SCREEN_BUFFER_INFO csbi;
        if (GetConsoleScreenBufferInfo(_handle, &csbi))
            _attributes = csbi.wAttributes;
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (size_t)lowlevelReadIntoBuffer: (void *)buffer_ length: (size_t)length
{
    char *buffer = buffer_;

    if (length > UINT32_MAX)
        @throw [OFOutOfRangeException exception];

    void *pool = objc_autoreleasePoolPush();

    OFChar16 *UTF16 = OFAllocMemory(length, sizeof(OFChar16));
    size_t j = 0;
    @try {
        DWORD UTF16Len;
        OFMutableData *rest = nil;
        size_t i = 0;

        if ([OFSystemInfo isWindowsNT]) {
            if (!ReadConsoleW(_handle, UTF16, (DWORD)length, &UTF16Len, NULL))
                @throw [OFReadFailedException exceptionWithObject: self
                                                  requestedLength: length * 2
                                                            errNo: EIO];
        } else {
            if (!ReadConsoleA(_handle, (char *)UTF16, (DWORD)length, &UTF16Len,
              NULL))
                @throw [OFReadFailedException exceptionWithObject: self
                                                  requestedLength: length
                                                            errNo: EIO];

            OFStringEncoding encoding = codepageToEncoding(GetConsoleCP());
            OFString *string = [OFString stringWithCString: (char *)UTF16
                                                  encoding: encoding
                                                    length: UTF16Len];

            size_t stringLen = string.UTF16StringLength;
            if (stringLen > length)
                @throw [OFOutOfRangeException exception];

            UTF16Len = (DWORD)stringLen;
            OFCopyMemory(UTF16, string.UTF16String, stringLen);
        }

        if (UTF16Len > 0 && _incompleteUTF16Surrogate != 0 &&
          (UTF16[0] & 0xFC00) == 0xDC00) {
            OFUnichar c = (((_incompleteUTF16Surrogate & 0x3FF) << 10) |
              (UTF16[0] & 0x3FF)) + 0x10000;

            char UTF8[4];
            size_t UTF8Len = _OFUTF8StringEncode(c, UTF8);
            if (UTF8Len == 0)
                @throw [OFInvalidEncodingException exception];

            if (UTF8Len <= length) {
                OFCopyMemory(buffer, UTF8, UTF8Len);
                j += UTF8Len;
            } else {
                if (rest == nil)
                    rest = [OFMutableData data];

                [rest addItems: UTF8 count: UTF8Len];
            }

            i++;
        }

        _incompleteUTF16Surrogate = 0;

        for (; i < UTF16Len; i++) {
            OFUnichar c = UTF16[i];

            if ((c & 0xFC00) == 0xD800) {
                if (UTF16Len <= i + 1) {
                    _incompleteUTF16Surrogate = c;

                    if (rest != nil)
                        [self unreadFromBuffer: rest.items length: rest.count];

                    objc_autoreleasePoolPop(pool);

                    return j;
                }

                c = (((c & 0x3FF) << 10) | (UTF16[i + 1] & 0x3FF)) + 0x10000;

                i++;
            }

            char UTF8[4];
            size_t UTF8Len = _OFUTF8StringEncode(c, UTF8);
            if (UTF8Len == 0)
                @throw [OFInvalidEncodingException exception];

            if (j + UTF8Len <= length) {
                OFCopyMemory(buffer + j, UTF8, UTF8Len);
                j += UTF8Len;
            } else {
                if (rest == nil)
                    rest = [OFMutableData data];

                [rest addItems: UTF8 count: UTF8Len];
            }
        }

        if (rest != nil)
            [self unreadFromBuffer: rest.items length: rest.count];
    } @finally {
        OFFreeMemory(UTF16);
    }

    objc_autoreleasePoolPop(pool);

    return j;
}

- (size_t)lowlevelWriteBuffer: (const void *)buffer_ length: (size_t)length
{
    const char *buffer = buffer_;

    if (length > SIZE_MAX / 2)
        @throw [OFOutOfRangeException exception];

    size_t i = 0, j = 0;
    if (_incompleteUTF8SurrogateLen > 0) {
        OFUnichar c;
        ssize_t UTF8Len = -_OFUTF8StringDecode(
          _incompleteUTF8Surrogate, _incompleteUTF8SurrogateLen, &c);
        OFEnsure(UTF8Len > 0);

        size_t toCopy = UTF8Len - _incompleteUTF8SurrogateLen;
        if (toCopy > length)
            toCopy = length;

        OFCopyMemory(_incompleteUTF8Surrogate + _incompleteUTF8SurrogateLen,
          buffer, toCopy);
        _incompleteUTF8SurrogateLen += toCopy;

        if (_incompleteUTF8SurrogateLen < (size_t)UTF8Len)
            return 0;

        UTF8Len = _OFUTF8StringDecode(
          _incompleteUTF8Surrogate, _incompleteUTF8SurrogateLen, &c);

        OFChar16 UTF16[2];
        DWORD UTF16Len;
        if (UTF8Len <= 0 || c > 0x10FFFF) {
            OFAssert(UTF8Len == 0 || UTF8Len < -4);

            UTF16[0] = 0xFFFD;
            UTF16Len = 1;
        } else {
            if (c > 0xFFFF) {
                c -= 0x10000;
                UTF16[0] = 0xD800 | (c >> 10);
                UTF16[1] = 0xDC00 | (c & 0x3FF);
                UTF16Len = 2;
            } else {
                UTF16[0] = c;
                UTF16Len = 1;
            }
        }

        DWORD bytesWritten;
        if ([OFSystemInfo isWindowsNT]) {
            if (!WriteConsoleW(_handle, UTF16, UTF16Len, &bytesWritten, NULL) ||
              bytesWritten != UTF16Len)
                @throw [OFWriteFailedException
                  exceptionWithObject: self
                      requestedLength: UTF16Len * 2
                         bytesWritten: bytesWritten * 2
                                errNo: EIO];
        } else {
            void *pool = objc_autoreleasePoolPush();

            OFString *string = [OFString stringWithUTF16String: UTF16
                                                        length: UTF16Len];
            OFStringEncoding encoding =
              codepageToEncoding(GetConsoleOutputCP());

            size_t nativeLen = [string cStringLengthWithEncoding: encoding];
            if (nativeLen > UINT32_MAX)
                @throw [OFOutOfRangeException exception];

            if (!WriteConsoleA(_handle,
              [string lossyCStringWithEncoding: encoding], (DWORD)nativeLen,
              &bytesWritten, NULL) || bytesWritten != nativeLen)
                @throw [OFWriteFailedException exceptionWithObject: self
                                                   requestedLength: nativeLen
                                                      bytesWritten: bytesWritten
                                                             errNo: EIO];

            objc_autoreleasePoolPop(pool);
        }

        _incompleteUTF8SurrogateLen = 0;
        i += toCopy;
    }

    OFChar16 *tmp = OFAllocMemory(length * 2, sizeof(OFChar16));
    @try {
        DWORD bytesWritten = 0;
        while (i < length) {
            OFUnichar c;
            ssize_t UTF8Len = _OFUTF8StringDecode(buffer + i, length - i, &c);

            if (UTF8Len < 0 && UTF8Len >= -4) {
                OFEnsure(length - i < 4);

                OFCopyMemory(_incompleteUTF8Surrogate, buffer + i, length - i);
                _incompleteUTF8SurrogateLen = length - i;

                break;
            }

            if (UTF8Len <= 0 || c > 0x10FFFF) {
                tmp[j++] = 0xFFFD;
                i++;
                continue;
            }

            if (c > 0xFFFF) {
                c -= 0x10000;
                tmp[j++] = 0xD800 | (c >> 10);
                tmp[j++] = 0xDC00 | (c & 0x3FF);
            } else
                tmp[j++] = c;

            i += UTF8Len;
        }

        if (j > UINT32_MAX)
            @throw [OFOutOfRangeException exception];

        if ([OFSystemInfo isWindowsNT]) {
            if (!WriteConsoleW(_handle, tmp, (DWORD)j, &bytesWritten, NULL) ||
              bytesWritten != j)
                @throw [OFWriteFailedException
                  exceptionWithObject: self
                      requestedLength: j * 2
                         bytesWritten: bytesWritten * 2
                                errNo: EIO];
        } else {
            void *pool = objc_autoreleasePoolPush();
            OFString *string = [OFString stringWithUTF16String: tmp length: j];
            OFStringEncoding encoding =
              codepageToEncoding(GetConsoleOutputCP());

            size_t nativeLen = [string cStringLengthWithEncoding: encoding];
            if (nativeLen > UINT32_MAX)
                @throw [OFOutOfRangeException exception];

            if (!WriteConsoleA(_handle, [string cStringWithEncoding: encoding],
              (DWORD)nativeLen, &bytesWritten, NULL) ||
              bytesWritten != nativeLen)
                @throw [OFWriteFailedException exceptionWithObject: self
                                                   requestedLength: nativeLen
                                                      bytesWritten: bytesWritten
                                                             errNo: EIO];

            objc_autoreleasePoolPop(pool);
        }
    } @finally {
        OFFreeMemory(tmp);
    }

    /*
     * We do not count in bytes when writing to the Win32 console. But since
     * any incomplete write is an exception here anyway, we can just return
     * length.
     */
    return length;
}

- (bool)hasTerminal
{
    /*
     * We can never get here if there is no terminal, as the initializer
     * changes the class to OFStdIOStream in that case.
     */
    return true;
}

- (int)columns
{
    CONSOLE_SCREEN_BUFFER_INFO csbi;
    if (!GetConsoleScreenBufferInfo(_handle, &csbi))
        return -1;

    return csbi.dwSize.X;
}

- (int)rows
{
    /*
     * The buffer size returned is almost always larger than the window size,
     * so this is useless.
     */
    return -1;
}

- (int)colors
{
    return 16;
}

- (void)setForegroundColor: (OFColor *)color
{
    if (color == _foregroundColor)
        return;

    CONSOLE_SCREEN_BUFFER_INFO csbi;
    if (!GetConsoleScreenBufferInfo(_handle, &csbi))
        return;

    csbi.wAttributes &= ~(FOREGROUND_RED | FOREGROUND_GREEN | FOREGROUND_BLUE |
      FOREGROUND_INTENSITY);

    if (color != nil) {
        float red, green, blue;
        [color getRed: &red green: &green blue: &blue alpha: NULL];

        if (red >= 0.25)
            csbi.wAttributes |= FOREGROUND_RED;
        if (green >= 0.25)
            csbi.wAttributes |= FOREGROUND_GREEN;
        if (blue >= 0.25)
            csbi.wAttributes |= FOREGROUND_BLUE;

        if (red >= 0.75 || green >= 0.75 || blue >= 0.75)
            csbi.wAttributes |= FOREGROUND_INTENSITY;
    } else
        csbi.wAttributes |= _attributes & (FOREGROUND_RED | FOREGROUND_GREEN |
          FOREGROUND_BLUE | FOREGROUND_INTENSITY);

    if (SetConsoleTextAttribute(_handle, csbi.wAttributes)) {
        objc_release(_foregroundColor);
        _foregroundColor = objc_retain(color);
    }
}

- (void)setBackgroundColor: (OFColor *)color
{
    if (color == _backgroundColor)
        return;

    CONSOLE_SCREEN_BUFFER_INFO csbi;
    if (!GetConsoleScreenBufferInfo(_handle, &csbi))
        return;

    csbi.wAttributes &= ~(BACKGROUND_RED | BACKGROUND_GREEN | BACKGROUND_BLUE |
      BACKGROUND_INTENSITY);

    if (color != nil) {
        float red, green, blue;
        [color getRed: &red green: &green blue: &blue alpha: NULL];

        if (red >= 0.25)
            csbi.wAttributes |= BACKGROUND_RED;
        if (green >= 0.25)
            csbi.wAttributes |= BACKGROUND_GREEN;
        if (blue >= 0.25)
            csbi.wAttributes |= BACKGROUND_BLUE;

        if (red >= 0.75 || green >= 0.75 || blue >= 0.75)
            csbi.wAttributes |= BACKGROUND_INTENSITY;
    } else
        csbi.wAttributes |= _attributes & (BACKGROUND_RED | BACKGROUND_GREEN |
          BACKGROUND_BLUE | BACKGROUND_INTENSITY);

    if (SetConsoleTextAttribute(_handle, csbi.wAttributes)) {
        objc_release(_backgroundColor);
        _backgroundColor = objc_retain(color);
    }
}

- (void)setBold: (bool)bold
{
    /* No support for bold. */
}

- (void)setItalic: (bool)italic
{
    /* No support for italic. */
}

- (void)setUnderlined: (bool)underlined
{
    /* No support for underlined. */
}

- (void)setBlinking: (bool)blinking
{
    /* No support for blinking. */
}

- (void)setCursorVisible: (bool)visible
{
    CONSOLE_CURSOR_INFO cci;
    if (!GetConsoleCursorInfo(_handle, &cci))
        return;

    cci.bVisible = visible;

    if (!SetConsoleCursorInfo(_handle, &cci))
        return;

    _cursorVisible = visible;
}

- (void)reset
{
    if (SetConsoleTextAttribute(_handle, _attributes)) {
        objc_release(_foregroundColor);
        objc_release(_backgroundColor);
        _foregroundColor = _backgroundColor = nil;
    }
}

- (void)clear
{
    CONSOLE_SCREEN_BUFFER_INFO csbi;
    if (!GetConsoleScreenBufferInfo(_handle, &csbi))
        return;

    static const COORD zero = { 0, 0 };
    DWORD bytesWritten;
    if (!FillConsoleOutputCharacter(_handle, ' ',
      csbi.dwSize.X * csbi.dwSize.Y, zero, &bytesWritten))
        return;

    if (!FillConsoleOutputAttribute(_handle, csbi.wAttributes,
      csbi.dwSize.X * csbi.dwSize.Y, zero, &bytesWritten))
        return;

    SetConsoleCursorPosition(_handle, zero);
}

- (void)eraseLine
{
    CONSOLE_SCREEN_BUFFER_INFO csbi;
    if (!GetConsoleScreenBufferInfo(_handle, &csbi))
        return;

    csbi.dwCursorPosition.X = 0;

    DWORD bytesWritten;
    if (!FillConsoleOutputCharacter(_handle, ' ', csbi.dwSize.X,
      csbi.dwCursorPosition, &bytesWritten))
        return;

    FillConsoleOutputAttribute(_handle, csbi.wAttributes, csbi.dwSize.X,
      csbi.dwCursorPosition, &bytesWritten);
}

- (void)setCursorColumn: (unsigned int)column
{
    CONSOLE_SCREEN_BUFFER_INFO csbi;
    if (!GetConsoleScreenBufferInfo(_handle, &csbi))
        return;

    csbi.dwCursorPosition.X = column;

    SetConsoleCursorPosition(_handle, csbi.dwCursorPosition);
}

- (void)setCursorPosition: (OFPoint)position
{
    if (position.x < 0 || position.y < 0)
        @throw [OFInvalidArgumentException exception];

    SetConsoleCursorPosition(_handle, (COORD){ position.x, position.y });
}

- (void)setRelativeCursorPosition: (OFPoint)position
{
    CONSOLE_SCREEN_BUFFER_INFO csbi;
    if (!GetConsoleScreenBufferInfo(_handle, &csbi))
        return;

    csbi.dwCursorPosition.X += position.x;
    csbi.dwCursorPosition.Y += position.y;

    SetConsoleCursorPosition(_handle, csbi.dwCursorPosition);
}
@end
