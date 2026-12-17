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

#define OBJC_NO_PERSONALITY_DECLARATION

#import "ObjFWRT.h"
#import "exception.h"
#import "private.h"

#define USE_INLINE_STDARG
#define Class IntuitionClass
#include <proto/exec.h>
#include <proto/intuition.h>
#undef Class

#include <stdio.h>
#include <stdlib.h>

#include <constructor.h>

extern struct Library *ObjFWRTBase;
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
extern void __register_frame(void *);
extern void __deregister_frame(void *);

void *__objc_class_name_Protocol;

#ifndef OBJC_COMPILING_AMIGA_LIBRARY
static void
error(const char *string, ULONG arg)
{
    struct Library *IntuitionBase = OpenLibrary("intuition.library", 0);
    if (IntuitionBase != NULL) {
        struct EasyStruct easy = {
            .es_StructSize = sizeof(easy),
            .es_Flags = 0,
            .es_Title = (void *)NULL,
            .es_TextFormat = (void *)string,
            (void *)"OK"
        };
        EasyRequest(NULL, &easy, NULL, arg);

        CloseLibrary(IntuitionBase);
    }

    abort();
}

static void __attribute__((__used__))
ctor(void)
{
    static bool initialized = false;

    if (initialized)
        return;

    ObjFWRTBase = OpenLibrary(OBJFWRT_AMIGA_LIB, OBJFWRT_LIB_MINOR);
    if (ObjFWRTBase == NULL)
        error("Failed to open " OBJFWRT_AMIGA_LIB " version %lu!",
          OBJFWRT_LIB_MINOR);

    struct objc_linklib_context ctx = {
        .malloc = malloc,
        .calloc = calloc,
        .realloc = realloc,
        .free = free,
        .vfprintf = vfprintf,
        .fflush = fflush,
        .abort = abort,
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
        .__register_frame = __register_frame,
        .__deregister_frame = __deregister_frame,
        .posix_memalign = posix_memalign,
        .vsnprintf = vsnprintf,
    };
    if (!objc_init(2, &ctx))
        error("Failed to initialize " OBJFWRT_AMIGA_LIB "!", 0);

    initialized = true;
}

static void __attribute__((__used__))
dtor(void)
{
    if (ObjFWRTBase != NULL)
        CloseLibrary(ObjFWRTBase);
}

CONSTRUCTOR_P(ObjFWRT, 125)
{
    ctor();
    return 0;
}

DESTRUCTOR_P(ObjFWRT, 125)
{
    dtor();
}
#endif

_Unwind_Reason_Code __attribute__((__weak__))
__gnu_objc_personality_v0(int version, int actions, uint64_t exClass,
  struct objc_exception *ex, void *ctx)
{
    /*
     * We can't read ObjFWRTBase here, as this function can get called from
     * libgcc directly without r13 set properly, which is a problem when the
     * linklib is baserel itself. Hence, we store ObjFWRTBase in the exception
     * itself.
     */
#ifdef OBJC_COMPILING_AMIGA_LIBRARY
# define ObjFWRTBase ex->ObjFWRTBase
#endif

    if (exClass != GNUCOBJC_EXCEPTION_CLASS)
        return _URC_CONTINUE_UNWIND;

    __asm__ __volatile__ (
      "mr      %%r12, %0"
      :: "r" (ObjFWRTBase) : "r12"
    );

    return __extension__ ((int (*)(int, int, uint64_t, void *, void *))
      *(void **)(((uintptr_t)ObjFWRTBase) - 142))(version, actions, exClass,
      ex, ctx);

#ifdef OBJC_COMPILING_AMIGA_LIBRARY
# undef ObjFWRTBase
#endif
}
