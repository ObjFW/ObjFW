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

#import "OFDNSResourceRecord.h"
#import "OFHTTPRequest.h"
#import "OFSocket.h"
#import "OFStdIOStream.h"
#import "OFString.h"

#import "macros.h"

#import "amiga-library.h"
#import "amiga-library-glue.h"

#import "runtime/private.h"

#define Class IntuitionClass
#include <exec/execbase.h>
#include <exec/libraries.h>
#include <exec/nodes.h>
#include <exec/resident.h>
#include <exec/system.h>
#include <proto/exec.h>
#undef Class

#define DATA_OFFSET 0x8000

/* This always needs to be the first thing in the file. */
int
__start(void)
{
    return -1;
}

const char *VER = "$VER: " OBJFW_AMIGA_LIB " "
  OF_PREPROCESSOR_STRINGIFY(OBJFW_LIB_MINOR) "."
  OF_PREPROCESSOR_STRINGIFY(OBJFW_LIB_PATCH)
  " (" BUILD_DATE ") \xA9 2008-2026 Jonathan Schleifer";

struct ObjFWBase {
    struct Library library;
    void *segList;
    struct ObjFWBase *parent;
    char *dataSeg;
    bool initialized;
} *ObjFWBase;

const ULONG __abox__ = 1;
struct ExecBase *SysBase;
struct OFLinklibContext linklibCtx;
int libnix_altivec = 0, libnix_use_altivec = 0;
extern struct Library *ObjFWRTBase;

/* All __saveds functions in this file need to use the M68K ABI */
__asm__ (
  ".section .text\n"
  ".align 2\n"
  "__restore_r13:\n"
  "    lwz     %r13, 56(%r2)\n"
  "    lwz     %r13, 44(%r13)\n"
  "    blr\n"
);

static OF_INLINE char *
getDataSeg(void)
{
    char *dataSeg;
    __asm__ (
      "lis     %0, __r13_init@ha\n\t"
      "la      %0, __r13_init@l(%0)"
      : "=r" (dataSeg)
    );

    return dataSeg;
}

static OF_INLINE size_t
getDataSize(void)
{
    size_t dataSize;
    __asm__ (
      "lis     %0, __sdata_size@ha\n\t"
      "la      %0, __sdata_size@l(%0)\n\t"
      "lis     %%r9, __sbss_size@ha\n\t"
      "la      %%r9, __sbss_size@l(%%r9)\n\t"
      "add     %0, %0, %%r9"
      : "=r" (dataSize)
      :: "r9"
    );

    return dataSize;
}

static OF_INLINE size_t *
getDataDataRelocs(void)
{
    size_t *dataDataRelocs;
    __asm__ (
      "lis     %0, __datadata_relocs@ha\n\t"
      "la      %0, __datadata_relocs@l(%0)\n\t"
      : "=r" (dataDataRelocs)
    );

    return dataDataRelocs;
}

static struct Library *
libInit(struct ObjFWBase *base, void *segList, struct ExecBase *sysBase)
{
    __asm__ __volatile__ (
      "lis     %%r9, SysBase@ha\n\t"
      "stw     %0, SysBase@l(%%r9)"
      :: "r" (sysBase) : "r9"
    );

    base->segList = segList;
    base->parent = NULL;
    base->dataSeg = getDataSeg();

    return &base->library;
}

struct Library *__saveds
libOpen(void)
{
    struct ObjFWBase *base = (struct ObjFWBase *)REG_A6;

    if (base->parent != NULL)
        return NULL;

    base->library.lib_OpenCnt++;
    base->library.lib_Flags &= ~LIBF_DELEXP;

    struct ObjFWBase *child =
      AllocMem(base->library.lib_NegSize + base->library.lib_PosSize, MEMF_ANY);
    if (child == NULL) {
        base->library.lib_OpenCnt--;
        return NULL;
    }

    CopyMem((char *)base - base->library.lib_NegSize, child,
      base->library.lib_NegSize + base->library.lib_PosSize);

    child = (struct ObjFWBase *)((char *)child + base->library.lib_NegSize);
    child->library.lib_OpenCnt = 1;
    child->parent = base;

    CacheClearE((char *)child - child->library.lib_NegSize,
      child->library.lib_NegSize, CACRF_ClearI);

    size_t dataSize = getDataSize();

    child->dataSeg = AllocMem(dataSize, MEMF_ANY);
    if (child->dataSeg == NULL) {
        FreeMem((char *)child - child->library.lib_NegSize,
          child->library.lib_NegSize + child->library.lib_PosSize);
        base->library.lib_OpenCnt--;
        return NULL;
    }

    CopyMem(base->dataSeg - DATA_OFFSET, child->dataSeg, dataSize);

    size_t *dataDataRelocs = getDataDataRelocs();
    ptrdiff_t displacement = child->dataSeg - (base->dataSeg - DATA_OFFSET);

    for (size_t i = 1; i <= dataDataRelocs[0]; i++)
        *(long *)(child->dataSeg + dataDataRelocs[i]) += displacement;

    child->dataSeg += DATA_OFFSET;

    return &child->library;
}

static void *
expunge(struct ObjFWBase *base, struct ExecBase *sysBase)
{
    if (base->parent != NULL) {
        base->parent->library.lib_Flags |= LIBF_DELEXP;
        return 0;
    }

    if (base->library.lib_OpenCnt > 0) {
        base->library.lib_Flags |= LIBF_DELEXP;
        return 0;
    }

    void *segList = base->segList;

#define SysBase sysBase
    Remove(&base->library.lib_Node);
    FreeMem((char *)base - base->library.lib_NegSize,
      base->library.lib_NegSize + base->library.lib_PosSize);
#undef SysBase

    return segList;
}

static void *__saveds
libExpunge(void)
{
    struct ObjFWBase *base = (struct ObjFWBase *)REG_A6;
    return expunge(base, SysBase);
}

static void *__saveds
libClose(void)
{
    /*
     * SysBase becomes invalid during this function, so we store it in sysBase
     * and add a define to make the inlines use the right one.
     */
    struct ExecBase *sysBase = SysBase;
#define SysBase sysBase
    struct ObjFWBase *base = (struct ObjFWBase *)REG_A6;

    if (base->initialized) {
        void *frame;
        uintptr_t *iter;
        __asm__ (
          "lis     %0, __EH_FRAME_BEGIN__@ha\n\t"
          "la      %0, __EH_FRAME_BEGIN__@l(%0)\n\t"
          "lis     %1, __DTOR_LIST__@ha\n\t"
          "la      %1, __DTOR_LIST__@l(%1)\n\t"
          : "=r" (frame), "=r" (iter)
        );

        for (; *iter != 0; iter++) {
            void (*dtor)(void) = (void (*)(void))*iter;
            dtor();
        }

        linklibCtx.__deregister_frame(frame);
    }

    if (base->parent != NULL) {
        struct ObjFWBase *parent = base->parent;

        FreeMem(base->dataSeg - DATA_OFFSET, getDataSize());
        FreeMem((char *)base - base->library.lib_NegSize,
          base->library.lib_NegSize + base->library.lib_PosSize);

        base = parent;
    }

    if (--base->library.lib_OpenCnt == 0 &&
      (base->library.lib_Flags & LIBF_DELEXP))
        return expunge(base, sysBase);

    return NULL;
#undef SysBase
}

static void *
libNull(void)
{
    return NULL;
}

bool
OFInit(unsigned int version, struct OFLinklibContext *ctx)
{
    register struct ObjFWBase *r12 __asm__("r12");
    struct ObjFWBase *base = r12;

    if (version > 1)
        return false;

    if (base->initialized)
        return true;

    CopyMem(ctx, &linklibCtx, sizeof(linklibCtx));

    void *frame;
    uintptr_t *iter0;
    __asm__ (
      "lis     %0, __EH_FRAME_BEGIN__@ha\n\t"
      "la      %0, __EH_FRAME_BEGIN__@l(%0)\n\t"
      "lis     %1, __CTOR_LIST__@ha\n\t"
      "la      %1, __CTOR_LIST__@l(%1)\n\t"
      : "=r" (frame), "=r" (iter0)
    );

    linklibCtx.__register_frame(frame);

    ObjFWBase = base;
    ObjFWRTBase = ctx->ObjFWRTBase;

    uintptr_t *iter;
    for (iter = iter0; *iter != 0; iter++);

    while (iter > iter0) {
        void (*ctor)(void) = (void (*)(void))*--iter;
        ctor();
    }

    uint32_t supportsAltiVec;
    if (NewGetSystemAttrs(&supportsAltiVec, sizeof(supportsAltiVec),
      SYSTEMINFOTYPE_PPC_ALTIVEC, TAG_END) > 0)
        libnix_altivec = libnix_use_altivec = supportsAltiVec;

    base->initialized = true;

    return true;
}

void
__objc_exec_class(struct objc_module *module)
{
    objc_createLibraryTrampolinesForModule(module, (struct Library *)ObjFWBase);

    __asm__ __volatile__ (
      "mr      %%r12, %0"
      :: "r" (ObjFWRTBase) : "r12"
    );

    __extension__ ((void (*)(struct objc_module *))*(void **)(
      ((uintptr_t)ObjFWRTBase) - 34))(module);
}

int *
__errno_location(void)
{
    return linklibCtx.__errno_location();
}

void *
malloc(size_t size)
{
    return linklibCtx.malloc(size);
}

void *
calloc(size_t count, size_t size)
{
    return linklibCtx.calloc(count, size);
}

void *
realloc(void *ptr, size_t size)
{
    return linklibCtx.realloc(ptr, size);
}

int
posix_memalign(void **ptr, size_t align, size_t size)
{
    return linklibCtx.posix_memalign(ptr, align, size);
}

void
free(void *ptr)
{
    linklibCtx.free(ptr);
}

int
_Unwind_RaiseException(void *ex)
{
    return linklibCtx._Unwind_RaiseException(ex);
}

void
_Unwind_DeleteException(void *ex)
{
    linklibCtx._Unwind_DeleteException(ex);
}

void *
_Unwind_GetLanguageSpecificData(void *ctx)
{
    return linklibCtx._Unwind_GetLanguageSpecificData(ctx);
}

uintptr_t
_Unwind_GetRegionStart(void *ctx)
{
    return linklibCtx._Unwind_GetRegionStart(ctx);
}

uintptr_t
_Unwind_GetDataRelBase(void *ctx)
{
    return linklibCtx._Unwind_GetDataRelBase(ctx);
}

uintptr_t
_Unwind_GetTextRelBase(void *ctx)
{
    return linklibCtx._Unwind_GetTextRelBase(ctx);
}

uintptr_t
_Unwind_GetIP(void *ctx)
{
    return linklibCtx._Unwind_GetIP(ctx);
}

uintptr_t
_Unwind_GetGR(void *ctx, int gr)
{
    return linklibCtx._Unwind_GetGR(ctx, gr);
}

void
_Unwind_SetIP(void *ctx, uintptr_t ip)
{
    linklibCtx._Unwind_SetIP(ctx, ip);
}

void
_Unwind_SetGR(void *ctx, int gr, uintptr_t value)
{
    linklibCtx._Unwind_SetGR(ctx, gr, value);
}

void
_Unwind_Resume(void *ex)
{
    linklibCtx._Unwind_Resume(ex);
}

int
_Unwind_Backtrace(int (*callback)(void *, void *), void *data)
{
    return linklibCtx._Unwind_Backtrace(callback, data);
}

int
atexit(void (*function)(void))
{
    return linklibCtx.atexit(function);
}

void
exit(int status)
{
    linklibCtx.exit(status);

    OF_UNREACHABLE
}

void
abort(void)
{
    linklibCtx.abort();

    OF_UNREACHABLE
}

int
vsnprintf(char *restrict str, size_t len, const char *restrict fmt, va_list va)
{
    return linklibCtx.vsnprintf(str, len, fmt, va);
}

int
snprintf(char *restrict str, size_t len, const char *restrict fmt, ...)
{
    va_list args;

    va_start(args, fmt);
    int ret = vsnprintf(str, len, fmt, args);
    va_end(args);

    return ret;
}

int
vasprintf(char **restrict strp, const char *restrict fmt, va_list args)
{
    return linklibCtx.vasprintf(strp, fmt, args);
}

int
asprintf(char **restrict strp, const char *restrict fmt, ...)
{
    va_list args;

    va_start(args, fmt);
    int ret = vasprintf(strp, fmt, args);
    va_end(args);

    return ret;
}

float
strtof(const char *str, char **endptr)
{
    return linklibCtx.strtof(str, endptr);
}

double
strtod(const char *str, char **endptr)
{
    return linklibCtx.strtod(str, endptr);
}

struct tm *
gmtime_r(const time_t *time, struct tm *tm)
{
    return linklibCtx.gmtime_r(time, tm);
}

struct tm *
localtime_r(const time_t *time, struct tm *tm)
{
    return linklibCtx.localtime_r(time, tm);
}

time_t
mktime(struct tm *tm)
{
    return linklibCtx.mktime(tm);
}

size_t
strftime(char *str, size_t len, const char *fmt, const struct tm *tm)
{
    return linklibCtx.strftime(str, len, fmt, tm);
}

sighandler_t
signal(int sig, sighandler_t func)
{
    return linklibCtx.signal(sig, func);
}

char *
setlocale(int category, const char *locale)
{
    return linklibCtx.setlocale(category, locale);
}

struct lconv *
localeconv(void)
{
    return linklibCtx.localeconv();
}

int __attribute__((__returns_twice__))
setjmp(jmp_buf env)
{
    return linklibCtx.setjmp(env);
}

void __attribute__((__noreturn__))
longjmp(jmp_buf env, int val)
{
    linklibCtx.longjmp(env, val);
}

#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wpedantic"
static const CONST_APTR functionTable[]
  __attribute__((__section__(".rodata"))) = {
    (CONST_APTR)FUNCARRAY_BEGIN,
    (CONST_APTR)FUNCARRAY_32BIT_NATIVE,
    (CONST_APTR)libOpen,
    (CONST_APTR)libClose,
    (CONST_APTR)libExpunge,
    (CONST_APTR)libNull,
    (CONST_APTR)-1,
    (CONST_APTR)FUNCARRAY_32BIT_SYSTEMV,
#include "amiga-library-funcarray.inc"
    (CONST_APTR)-1,
    (CONST_APTR)FUNCARRAY_END
};
#pragma GCC diagnostic pop

static const struct {
    ULONG dataSize;
    const CONST_APTR *functionTable;
    ULONG *dataTable;
    struct Library *(*initFunc)(struct ObjFWBase *base, void *segList,
      struct ExecBase *execBase);
} initTable __attribute__((__section__(".rodata"))) = {
    sizeof(struct ObjFWBase),
    functionTable,
    NULL,
    libInit
};

const struct Resident resident __attribute__((__section__(".rodata"))) = {
    .rt_MatchWord = RTC_MATCHWORD,
    .rt_MatchTag = (struct Resident *)&resident,
    .rt_EndSkip = (struct Resident *)&resident + 1,
    .rt_Flags = RTF_AUTOINIT | RTF_PPC | RTF_EXTENDED,
    .rt_Version = OBJFW_LIB_MINOR,
    .rt_Type = NT_LIBRARY,
    .rt_Pri = 0,
    .rt_Name = (char *)OBJFW_AMIGA_LIB,
    .rt_IdString = (char *)OBJFW_AMIGA_LIB " "
      OF_PREPROCESSOR_STRINGIFY(OBJFW_LIB_MINOR) "."
      OF_PREPROCESSOR_STRINGIFY(OBJFW_LIB_PATCH)
      " (" BUILD_DATE ") \xA9 2008-2026 Jonathan Schleifer",
    .rt_Init = (APTR)&initTable,
    .rt_Revision = OBJFW_LIB_PATCH,
    .rt_Tags = NULL,
};

__asm__ (
  ".section .eh_frame, \"aw\"\n"
  ".globl __EH_FRAME_BEGIN__\n"
  ".type __EH_FRAME_BEGIN__, @object\n"
  "__EH_FRAME_BEGIN__:\n"
  ".section .ctors, \"aw\"\n"
  ".globl __CTOR_LIST__\n"
  ".type __CTOR_LIST__, @object\n"
  "__CTOR_LIST__:\n"
  ".section .dtors, \"aw\"\n"
  ".globl __DTOR_LIST__\n"
  ".type __DTOR_LIST__, @object\n"
  "__DTOR_LIST__:\n"
  ".section .text"
);
