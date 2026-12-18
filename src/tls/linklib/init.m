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
#include <stdio.h>
#include <unistd.h>

#import "macros.h"
#import "amiga-library.h"

#define USE_INLINE_STDARG
#include <proto/exec.h>
#include <proto/intuition.h>

#include <constructor.h>

extern struct Library *ObjFWRTBase, *ObjFWBase, *ObjFWTLSBase;
extern int _Unwind_RaiseException(void *);
extern void _Unwind_DeleteException(void *);
extern void *_Unwind_GetLanguageSpecificData(void *);
extern uintptr_t _Unwind_GetRegionStart(void *);
extern uintptr_t _Unwind_GetDataRelBase(void *);
extern uintptr_t _Unwind_GetTextRelBase(void *);
extern uintptr_t _Unwind_GetIP(void *);
extern uintptr_t _Unwind_GetGR(void *, int);
extern void _Unwind_SetIP(void *, uintptr_t);
extern void _Unwind_SetGR(void *, int, uintptr_t);
extern void _Unwind_Resume(void *);
extern int _Unwind_Backtrace(int (*)(void *, void *), void *);
extern void __register_frame(void *);
extern void __deregister_frame(void *);

int _ObjFWTLS_reference;

#ifndef OF_AMIGA_LIB
static void
error(const char *string, ULONG arg)
{
    struct Library *IntuitionBase = OpenLibrary("intuition.library", 0);
    if (IntuitionBase != NULL) {
        struct EasyStruct easy = {
            .es_StructSize = sizeof(easy),
            .es_Flags = 0,
            .es_Title = (UBYTE *)NULL,
            .es_TextFormat = (UBYTE *)string,
            (UBYTE *)"OK"
        };
        EasyRequest(NULL, &easy, NULL, arg);

        CloseLibrary(IntuitionBase);
    }

    exit(EXIT_FAILURE);
}

static void __attribute__((__used__))
ctor(void)
{
    static bool initialized = false;

    if (initialized)
        return;

    ObjFWTLSBase = OpenLibrary(OBJFWTLS_AMIGA_LIB, OBJFWTLS_LIB_MINOR);
    if (ObjFWTLSBase == NULL)
        error("Failed to open " OBJFWTLS_AMIGA_LIB " version %lu!",
          OBJFWTLS_LIB_MINOR);

    struct OFTLSLinklibContext ctx = {
        .ObjFWRTBase = ObjFWRTBase,
        .ObjFWBase = ObjFWBase,
        .__errno_location = __errno_location,
        .malloc = malloc,
        .calloc = calloc,
        .realloc = realloc,
        .free = free,
        ._Unwind_RaiseException = _Unwind_RaiseException,
        ._Unwind_DeleteException = _Unwind_DeleteException,
        ._Unwind_GetLanguageSpecificData = _Unwind_GetLanguageSpecificData,
        ._Unwind_GetRegionStart = _Unwind_GetRegionStart,
        ._Unwind_GetDataRelBase = _Unwind_GetDataRelBase,
        ._Unwind_GetTextRelBase = _Unwind_GetTextRelBase,
        ._Unwind_GetIP = _Unwind_GetIP,
        ._Unwind_GetGR = _Unwind_GetGR,
        ._Unwind_SetIP = _Unwind_SetIP,
        ._Unwind_SetGR = _Unwind_SetGR,
        ._Unwind_Resume = _Unwind_Resume,
        ._Unwind_Backtrace = _Unwind_Backtrace,
        .__register_frame = __register_frame,
        .__deregister_frame = __deregister_frame,
        .atexit = atexit,
        .abort = abort,
        .fopen = fopen,
        .fread = fread,
        .fwrite = fwrite,
        .fgets = fgets,
        .fflush = fflush,
        .fseek = fseek,
        .ftell = ftell,
        .fclose = fclose,
        .read = read,
        .write = write,
        .lseek = lseek,
        .close = close,
    };
    if (!OFTLSInit(1, &ctx))
        error("Failed to initialize " OBJFWTLS_AMIGA_LIB "!", 0);

    initialized = true;
}

static void __attribute__((__used__))
dtor(void)
{
    if (ObjFWTLSBase != NULL)
        CloseLibrary(ObjFWTLSBase);
}

CONSTRUCTOR_P(ObjFWTLS, 127)
{
    ctor();
    return 0;
}

DESTRUCTOR_P(ObjFWTLS, 127)
{
    dtor();
}
#endif
