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

#import "macros.h"

#define Class IntuitionClass
#include <proto/exec.h>
#undef Class

#include <devices/timer.h>
#ifdef OF_MORPHOS
# include <ppcinline/timer.h>
#endif

#import "OFInitializationFailedException.h"

#ifdef OF_COMPILING_AMIGA_LIBRARY
struct Library *DOSBase;
#endif
#ifdef OF_AMIGAOS4
extern struct Library *DOSBase;
extern struct DOSIFace *IDOS;
#endif
struct Library *LocaleBase;
#ifdef OF_AMIGAOS4
struct LocaleIFace *ILocale;
#endif
#ifdef OF_AMIGAOS4
struct TimeRequest OFTimeRequest;
#else
struct timerequest OFTimeRequest;
#endif
#ifdef OF_MORPHOS
struct Library *RandomBase;
#endif

OF_CONSTRUCTOR()
{
#if defined(OF_COMPILING_AMIGA_LIBRARY) || defined(OF_AMIGAOS4)
    DOSBase = OpenLibrary("dos.library", 36);
    if (DOSBase == NULL)
        @throw [OFInitializationFailedException exception];
#endif

#ifdef OF_AMIGAOS4
    IDOS = (struct DOSIFace *)GetInterface(DOSBase, "main", 1, NULL);
    if (IDOS == NULL) {
        CloseLibrary(DOSBase);
        DOSBase = NULL;
        @throw [OFInitializationFailedException exception];
    }
#endif

    LocaleBase = OpenLibrary("locale.library", 38);
    if (LocaleBase == NULL) {
#ifdef OF_AMIGAOS4
        DropInterface((struct Interface *)IDOS);
        IDOS = NULL;
#endif
#if defined(OF_COMPILING_AMIGA_LIBRARY) || defined(OF_AMIGAOS4)
        CloseLibrary(DOSBase);
        DOSBase = NULL;
#endif
        @throw [OFInitializationFailedException exception];
    }

#ifdef OF_AMIGAOS4
    ILocale = (struct LocaleIFace *)GetInterface(LocaleBase, "main", 1, NULL);
    if (ILocale == NULL) {
        DropInterface((struct Interface *)IDOS);
        IDOS = NULL;
        CloseLibrary(DOSBase);
        DOSBase = NULL;
        CloseLibrary(LocaleBase);
        LocaleBase = NULL;
        @throw [OFInitializationFailedException exception];
    }
#endif

#ifdef OF_AMIGAOS4
    if (OpenDevice("timer.device", UNIT_MICROHZ, &OFTimeRequest.Request, 0) !=
      0) {
        DropInterface((struct Interface *)IDOS);
        IDOS = NULL;
        CloseLibrary(DOSBase);
        DOSBase = NULL;
        DropInterface((struct Interface *)ILocale);
        ILocale = NULL;
        CloseLibrary(LocaleBase);
        LocaleBase = NULL;
        @throw [OFInitializationFailedException exception];
    }
#else
    if (OpenDevice("timer.device", UNIT_MICROHZ, &OFTimeRequest.tr_node, 0) !=
      0) {
# ifdef OF_COMPILING_AMIGA_LIBRARY
        CloseLibrary(DOSBase);
        DOSBase = NULL;
# endif
        CloseLibrary(LocaleBase);
        LocaleBase = NULL;
        @throw [OFInitializationFailedException exception];
    }
#endif

#ifdef OF_MORPHOS
    RandomBase = OpenLibrary("random.library", 2);
    if (RandomBase == NULL) {
# ifdef OF_COMPILING_AMIGA_LIBRARY
        CloseLibrary(DOSBase);
        DOSBase = NULL;
# endif
        CloseLibrary(LocaleBase);
        LocaleBase = NULL;
        CloseDevice(&OFTimeRequest.tr_node);
        OFTimeRequest.tr_node.io_Device = NULL;
        @throw [OFInitializationFailedException exception];
    }
#endif
}

OF_DESTRUCTOR()
{
#ifdef OF_MORPHOS
    if (RandomBase != NULL)
        CloseLibrary(RandomBase);
#endif

#ifdef OF_AMIGAOS4
    if (OFTimeRequest.Request.io_Device != NULL)
        CloseDevice(&OFTimeRequest.Request);
#else
    if (OFTimeRequest.tr_node.io_Device != NULL)
        CloseDevice(&OFTimeRequest.tr_node);
#endif

#ifdef OF_AMIGAOS4
    if (ILocale != NULL)
        DropInterface((struct Interface *)ILocale);
#endif

    if (LocaleBase != NULL)
        CloseLibrary(LocaleBase);

#ifdef OF_AMIGAOS4
    if (IDOS != NULL)
        DropInterface((struct Interface *)IDOS);
#endif

#if defined(OF_COMPILING_AMIGA_LIBRARY) || defined(OF_AMIGAOS4)
    if (DOSBase != NULL)
        CloseLibrary(DOSBase);
#endif
}
