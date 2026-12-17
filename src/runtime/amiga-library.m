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

#import "ObjFWRT.h"
#import "private.h"

#import "amiga-library-glue.h"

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

const char *VER = "$VER: " OBJFWRT_AMIGA_LIB " "
  OF_PREPROCESSOR_STRINGIFY(OBJFWRT_LIB_MINOR) "."
  OF_PREPROCESSOR_STRINGIFY(OBJFWRT_LIB_PATCH)
  " (" BUILD_DATE ") \xA9 2008-2026 Jonathan Schleifer";

struct ObjFWRTBase {
    struct Library library;
    void *segList;
    struct ObjFWRTBase *parent;
    char *dataSeg;
    bool initialized;
};

const ULONG __abox__ = 1;
struct ExecBase *SysBase;
static struct objc_linklib_context linklibCtx;
int libnix_altivec = 0, libnix_use_altivec = 0;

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
libInit(struct ObjFWRTBase *base, void *segList, struct ExecBase *sysBase)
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
    struct ObjFWRTBase *base = (struct ObjFWRTBase *)REG_A6;

    if (base->parent != NULL)
        return NULL;

    base->library.lib_OpenCnt++;
    base->library.lib_Flags &= ~LIBF_DELEXP;

    struct ObjFWRTBase *child =
      AllocMem(base->library.lib_NegSize + base->library.lib_PosSize, MEMF_ANY);
    if (child == NULL) {
        base->library.lib_OpenCnt--;
        return NULL;
    }

    CopyMem((char *)base - base->library.lib_NegSize, child,
      base->library.lib_NegSize + base->library.lib_PosSize);

    child = (struct ObjFWRTBase *)((char *)child + base->library.lib_NegSize);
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
expunge(struct ObjFWRTBase *base, struct ExecBase *sysBase)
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
    struct ObjFWRTBase *base = (struct ObjFWRTBase *)REG_A6;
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
    struct ObjFWRTBase *base = (struct ObjFWRTBase *)REG_A6;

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
        struct ObjFWRTBase *parent = base->parent;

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
objc_init(unsigned int version, struct objc_linklib_context *ctx)
{
    register struct ObjFWRTBase *r12 __asm__("r12");
    struct ObjFWRTBase *base = r12;

    if (version > 2)
        return false;

    if (base->initialized)
        return true;

    switch (version) {
    case 1:
        CopyMem(ctx, &linklibCtx, 80);
        linklibCtx.posix_memalign = NULL;
        linklibCtx.vsnprintf = NULL;
        break;
    case 2:
        CopyMem(ctx, &linklibCtx, sizeof(linklibCtx));
        break;
    default:
        return false;
    }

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

void
free(void *ptr)
{
    linklibCtx.free(ptr);
}

int
vfprintf(FILE *fp, const char *fmt, va_list args)
{
    return linklibCtx.vfprintf(fp, fmt, args);
}

int
fflush(FILE *fp)
{
    return linklibCtx.fflush(fp);
}

void
abort(void)
{
    linklibCtx.abort();

    OF_UNREACHABLE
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
posix_memalign(void **ptr, size_t align, size_t size)
{
    if (linklibCtx.posix_memalign != NULL)
        return linklibCtx.posix_memalign(ptr, align, size);

    /*
     * Best we can do is call into malloc() and return unaligned. After all,
     * whatever is using the old linklib that doesn't pass posix_memalign was
     * fine with it unaligned before.
     *
     * We can't use errno here either, as __errno_location isn't passed by the
     * linklib.
     */
    *ptr = malloc(size);
    return (*ptr != NULL ? 0 : ENOMEM);
}

int
vsnprintf(char *restrict str, size_t len, const char *restrict fmt, va_list va)
{
    if (linklibCtx.vsnprintf != NULL)
        return linklibCtx.vsnprintf(str, len, fmt, va);

    return -1;
}

size_t inline
objc_libraryTrampolineSize(void)
{
    return 6;
}

void
objc_createLibraryTrampoline(uint32_t *buffer, IMP function,
  struct Library *base)
{
    intptr_t offset = ((ptrdiff_t)function - (ptrdiff_t)&buffer[2]) >> 2;

    if (offset >= -0x800000 && offset <= 0x7FFFFF) {
        /* lis %r12, %r12, %hi(base) */
        buffer[0] = 0x3D800000 | (((uintptr_t)base >> 16) & 0xFFFF);
        /* ori %r12, %r12, %lo(base) */
        buffer[1] = 0x618C0000 | ((uintptr_t)base & 0xFFFF);
        /* b function */
        buffer[2] = 0x48000000 | ((offset & 0xFFFFFF) << 2);
        /* nop */
        buffer[3] = 0x60000000;
        /* nop */
        buffer[4] = 0x60000000;
        /* nop */
        buffer[5] = 0x60000000;
    } else {
        /* lis %r12, %r12, %hi(function) */
        buffer[0] = 0x3D800000 | (((uintptr_t)function >> 16) & 0xFFFF);
        /* ori %r12, %r12, %lo(function) */
        buffer[1] = 0x618C0000 | ((uintptr_t)function & 0xFFFF);
        /* mtctr %r12 */
        buffer[2] = 0x7D8903A6;
        /* lis %r12, %r12, %hi(base) */
        buffer[3] = 0x3D800000 | (((uintptr_t)base >> 16) & 0xFFFF);
        /* ori %r12, %r12, %lo(base) */
        buffer[4] = 0x618C0000 | ((uintptr_t)base & 0xFFFF);
        /* bctr */
        buffer[5] = 0x4E800420;
    }
}

static void
createTrampolinesForMethodList(struct objc_method_list *methodList,
  struct Library *base)
{
    for (; methodList != NULL; methodList = methodList->next) {
        uint32_t *trampolines = malloc(methodList->count *
          objc_libraryTrampolineSize() * sizeof(uint32_t));

        if (trampolines == NULL)
            _OBJC_ERROR("Not enough memory to allocate trampolines!");

        for (unsigned int i = 0; i < methodList->count; i++) {
            objc_createLibraryTrampoline(
              &trampolines[i * objc_libraryTrampolineSize()],
              methodList->methods[i].implementation, base);

            methodList->methods[i].implementation =
              (IMP)(uintptr_t)&trampolines[i * objc_libraryTrampolineSize()];
        }

        CacheFlushDataInstArea(trampolines, methodList->count *
          objc_libraryTrampolineSize() * sizeof(uint32_t));
    }
}

void
objc_createLibraryTrampolinesForModule(struct objc_module *module,
  struct Library *base)
{
    struct objc_symtab *symtab = module->symtab;

    for (size_t i = 0; i < symtab->classDefCount; i++) {
        struct objc_class *class = symtab->defs[i];

        createTrampolinesForMethodList(class->methodList, base);
        createTrampolinesForMethodList(class->isa->methodList, base);
    }

    for (size_t i = symtab->classDefCount;
      i < symtab->classDefCount + symtab->categoryDefCount; i++) {
        struct objc_category *category = symtab->defs[i];

        createTrampolinesForMethodList(category->instanceMethods, base);
        createTrampolinesForMethodList(category->classMethods, base);
    }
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
    struct Library *(*initFunc)(struct ObjFWRTBase *base, void *segList,
      struct ExecBase *execBase);
} initTable __attribute__((__section__(".rodata"))) = {
    sizeof(struct ObjFWRTBase),
    functionTable,
    NULL,
    libInit
};

const struct Resident resident __attribute__((__section__(".rodata"))) = {
    .rt_MatchWord = RTC_MATCHWORD,
    .rt_MatchTag = (struct Resident *)&resident,
    .rt_EndSkip = (struct Resident *)&resident + 1,
    .rt_Flags = RTF_AUTOINIT | RTF_PPC | RTF_EXTENDED,
    .rt_Version = OBJFWRT_LIB_MINOR,
    .rt_Type = NT_LIBRARY,
    .rt_Pri = 0,
    .rt_Name = (char *)OBJFWRT_AMIGA_LIB,
    .rt_IdString = (char *)OBJFWRT_AMIGA_LIB " "
      OF_PREPROCESSOR_STRINGIFY(OBJFWRT_LIB_MINOR) "."
      OF_PREPROCESSOR_STRINGIFY(OBJFWRT_LIB_PATCH)
      " (" BUILD_DATE ") \xA9 2008-2026 Jonathan Schleifer",
    .rt_Init = (APTR)&initTable,
    .rt_Revision = OBJFWRT_LIB_PATCH,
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
