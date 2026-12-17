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

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>

#import "ObjFWRT.h"
#import "private.h"

static struct objc_hashtable *classes = NULL;
static unsigned classCount = 0;
static Class *loadQueue = NULL;
static size_t loadQueueCount = 0;
static struct objc_dtable *emptyDTable = NULL;
static unsigned lookupsUntilFastPath = 128;
static struct objc_sparsearray *fastPath = NULL;

static void
registerClass(Class class)
{
    if (classes == NULL)
        classes =
          _objc_hashtable_new(_objc_string_hash, _objc_string_equal, 2);

    _objc_hashtable_set(classes, class->name, class);

    if (emptyDTable == NULL)
        emptyDTable = _objc_dtable_new();

    class->dTable = class->initDTable = emptyDTable;
    class->isa->dTable = class->isa->initDTable = emptyDTable;

    if (strcmp(class->name, "Protocol") != 0)
        classCount++;
}

void
class_registerAlias_np(Class class, const char *name)
{
    _objc_globalMutex_lock();
    @try {
        if (classes != NULL)
            _objc_hashtable_set(classes, name, (Class)((uintptr_t)class | 1));
    } @finally {
        _objc_globalMutex_unlock();
    }
}

static void
registerSelectors(Class class)
{
    for (struct objc_method_list *iter = class->methodList; iter != NULL;
      iter = iter->next)
        for (unsigned int i = 0; i < iter->count; i++)
            _objc_registerSelector(&iter->methods[i].selector);
}

Class
_objc_classnameToClass(const char *name, bool cache)
{
    if (classes == NULL)
        return Nil;

    /*
     * Fast path
     *
     * Instead of looking up the string in a dictionary, which needs locking,
     * we use a sparse array to look up the pointer. If _objc_classnameToClass()
     * gets called a lot, it is most likely that the GCC ABI is used, which
     * always calls into objc_lookup_class(), or that it is used in a loop by
     * the user. In both cases, it is very likely that the same string pointer
     * is passed again and again.
     *
     * This is not used before _objc_classnameToClass() has been called a
     * certain amount of times, so that no memory is wasted if it is only used
     * rarely, for example if the ObjFW ABI is used and the user does not call
     * it in a loop.
     *
     * Runtime internal usage does not use the fast path and does not count as
     * a call into _objc_classnameToClass(). The reason for this is that if the
     * runtime calls into _objc_classnameToClass(), it already has the lock and
     * thus the performance gain would be small, but it would waste memory.
     */
    if (cache && fastPath != NULL) {
        Class class = _objc_sparsearray_get(fastPath, (uintptr_t)name);

        if (class != Nil)
            return class;
    }

    Class class;

    _objc_globalMutex_lock();
    @try {
        class = (Class)((uintptr_t)_objc_hashtable_get(classes, name) & ~1);

        if (cache && fastPath == NULL && --lookupsUntilFastPath == 0)
            fastPath = _objc_sparsearray_new(sizeof(uintptr_t));

        if (cache && fastPath != NULL)
            _objc_sparsearray_set(fastPath, (uintptr_t)name, class);
    } @finally {
        _objc_globalMutex_unlock();
    }

    return class;
}

static void
callSelector(Class class, SEL selector)
{
    for (struct objc_method_list *methodList = class->isa->methodList;
      methodList != NULL; methodList = methodList->next)
        for (unsigned int i = 0; i < methodList->count; i++)
            if (sel_isEqual((SEL)&methodList->methods[i].selector, selector))
                ((void (*)(id, SEL))methodList->methods[i].implementation)(
                  class, selector);
}

static bool
hasLoad(Class class)
{
    static SEL loadSel = NULL;
    if (loadSel == NULL)
        loadSel = sel_registerName("load");

    for (struct objc_method_list *methodList = class->isa->methodList;
      methodList != NULL; methodList = methodList->next)
        for (size_t i = 0; i < methodList->count; i++)
            if (sel_isEqual((SEL)&methodList->methods[i].selector, loadSel))
                return true;

    return false;
}

static void
callLoad(Class class)
{
    static SEL loadSel = NULL;
    if (loadSel == NULL)
        loadSel = sel_registerName("load");

    if (class->info & _OBJC_CLASS_INFO_LOADED)
        return;

    if (class->superclass != Nil)
        callLoad(class->superclass);

    if (class->info & _OBJC_CLASS_INFO_LOADED)
        return;

    class->info |= _OBJC_CLASS_INFO_LOADED;

    callSelector(class, loadSel);
}

void
_objc_updateDTable(Class class)
{
    static SEL retainSel = NULL, retainCountSel = NULL, releaseSel = NULL;
    static SEL autoreleaseSel = NULL, usesRuntimeRRSel = NULL;
    if (retainSel == NULL || retainCountSel == NULL || releaseSel == NULL ||
      autoreleaseSel == NULL || usesRuntimeRRSel == NULL) {
        retainSel = sel_registerName("retain");
        retainCountSel = sel_registerName("retainCount");
        releaseSel = sel_registerName("release");
        autoreleaseSel = sel_registerName("autorelease");
        usesRuntimeRRSel = sel_registerName("_usesRuntimeRR");

        if (retainSel == NULL || retainCountSel == NULL || releaseSel == NULL ||
          autoreleaseSel == NULL || usesRuntimeRRSel == NULL)
            _OBJC_ERROR("Failed to register internal selectors");
    }

    if (!(class->info & _OBJC_CLASS_INFO_DTABLE))
        return;

    if (class->initDTable == emptyDTable)
        class->initDTable = _objc_dtable_new();

    unsigned long superclassInfo = 0;
    if (class->superclass != Nil) {
        superclassInfo = class->superclass->info;
        _objc_dtable_copy(class->initDTable, class->superclass->initDTable);
    }

    bool usesRuntimeRR = false, hasCustomRR = false;
    for (struct objc_method_list *methodList = class->methodList;
      methodList != NULL; methodList = methodList->next) {
        for (unsigned int i = 0; i < methodList->count; i++) {
            SEL selector = (SEL)&methodList->methods[i].selector;

            _objc_dtable_set(class->initDTable, (uint32_t)selector->UID,
              methodList->methods[i].implementation);

            if (sel_isEqual(selector, retainSel) ||
              sel_isEqual(selector, retainCountSel) ||
              sel_isEqual(selector, releaseSel) ||
              sel_isEqual(selector, autoreleaseSel))
                hasCustomRR = true;

            if (sel_isEqual(selector, usesRuntimeRRSel))
                usesRuntimeRR = true;
        }
    }

    struct objc_category **categories = _objc_categoriesForClass(class);
    if (categories != NULL) {
        for (unsigned int i = 0; categories[i] != NULL; i++) {
            struct objc_method_list *methodList =
              (class->info & _OBJC_CLASS_INFO_CLASS
              ? categories[i]->instanceMethods : categories[i]->classMethods);

            for (; methodList != NULL; methodList = methodList->next) {
                for (unsigned int j = 0; j < methodList->count; j++) {
                    SEL selector = (SEL) &methodList->methods[j].selector;

                    _objc_dtable_set(class->initDTable, (uint32_t)selector->UID,
                      methodList->methods[j].implementation);

                    if (sel_isEqual(selector, retainSel) ||
                      sel_isEqual(selector, retainCountSel) ||
                      sel_isEqual(selector, releaseSel) ||
                      sel_isEqual(selector, autoreleaseSel))
                        hasCustomRR = true;

                    if (sel_isEqual(selector, usesRuntimeRRSel))
                        usesRuntimeRR = true;
                }
            }
        }
    }

    if (usesRuntimeRR ||
      (!hasCustomRR && (superclassInfo & _OBJC_CLASS_INFO_RUNTIME_RR)))
        class->info |= _OBJC_CLASS_INFO_RUNTIME_RR;
    else
        class->info &= ~_OBJC_CLASS_INFO_RUNTIME_RR;

    if (!(class->info & _OBJC_CLASS_INFO_INITIALIZING))
        class->dTable = class->initDTable;

    if (class->subclassList != NULL)
        for (Class *iter = class->subclassList; *iter != NULL; iter++)
            _objc_updateDTable(*iter);
}

static void
addSubclass(Class class)
{
    if (class->superclass->subclassList == NULL) {
        class->superclass->subclassList = malloc(2 * sizeof(Class));
        if (class->superclass->subclassList == NULL)
            _OBJC_ERROR("Not enough memory for subclass list of class %s!",
              class->superclass->name);

        class->superclass->subclassList[0] = class;
        class->superclass->subclassList[1] = Nil;

        return;
    }

    size_t i;
    for (i = 0; class->superclass->subclassList[i] != Nil; i++);

    class->superclass->subclassList =
      realloc(class->superclass->subclassList, (i + 2) * sizeof(Class));
    if (class->superclass->subclassList == NULL)
        _OBJC_ERROR("Not enough memory for subclass list of class %s\n",
          class->superclass->name);

    class->superclass->subclassList[i] = class;
    class->superclass->subclassList[i + 1] = Nil;
}

static void
updateIvarOffsets(Class class)
{
    if (!(class->info & _OBJC_CLASS_INFO_NEW_ABI))
        return;

    if (class->instanceSize > 0)
        return;

    class->instanceSize = -class->instanceSize;

    if (class->superclass != Nil) {
        class->instanceSize += class->superclass->instanceSize;

        if (class->ivars != NULL) {
            for (unsigned int i = 0; i < class->ivars->count; i++) {
                class->ivars->ivars[i].offset +=
                  class->superclass->instanceSize;
                *class->ivarOffsets[i] = class->ivars->ivars[i].offset;
            }
        }
    } else
        for (unsigned int i = 0; i < class->ivars->count; i++)
            *class->ivarOffsets[i] = class->ivars->ivars[i].offset;
}

static void
setUpClass(Class class)
{
    if (class->info & _OBJC_CLASS_INFO_SETUP)
        return;

    const char *superclassName = (const char *)class->superclass;
    if (superclassName != NULL) {
        Class super = _objc_classnameToClass(superclassName, false);
        if (super == Nil)
            return;

        setUpClass(super);

        if (!(super->info & _OBJC_CLASS_INFO_SETUP))
            return;

        /*
         * GCC sets class->isa->isa to the name of the root class, while Clang
         * just sets it to Nil. Therefore always calculate it.
         */
        Class rootClass;
        for (Class iter = super; iter != NULL; iter = iter->superclass)
            rootClass = iter;

        class->superclass = super;
        class->isa->isa = rootClass->isa;
        class->isa->superclass = super->isa;

        addSubclass(class);
        addSubclass(class->isa);
    } else {
        class->isa->isa = class->isa;
        class->isa->superclass = class;
    }

    updateIvarOffsets(class);

    class->info |= _OBJC_CLASS_INFO_SETUP;
    class->isa->info |= _OBJC_CLASS_INFO_SETUP;
}

static void
initializeClass(Class class)
{
    static SEL initializeSel = NULL;
    if (initializeSel == NULL)
        initializeSel = sel_registerName("initialize");

    if (class->info &
      (_OBJC_CLASS_INFO_INITIALIZING | _OBJC_CLASS_INFO_INITIALIZED))
        return;

    if (class->superclass)
        initializeClass(class->superclass);

    /*
     * Avoid double-initialization: One of the superclasses' +[initialize]
     * might have called this class and hence it already got initialized.
     */
    if (class->info & _OBJC_CLASS_INFO_INITIALIZED)
        return;

    class->info |= (_OBJC_CLASS_INFO_INITIALIZING | _OBJC_CLASS_INFO_DTABLE);
    class->isa->info |=
      (_OBJC_CLASS_INFO_INITIALIZING | _OBJC_CLASS_INFO_DTABLE);

    _objc_updateDTable(class);
    _objc_updateDTable(class->isa);

    @try {
        if (class_respondsToSelector(object_getClass(class), initializeSel)) {
            void (*initialize)(id, SEL) =
              (void (*)(id, SEL))objc_msg_lookup(class, initializeSel);
            initialize(class, initializeSel);
        }
    } @finally {
        class->info |= _OBJC_CLASS_INFO_INITIALIZED;
        class->isa->info |= _OBJC_CLASS_INFO_INITIALIZED;

        /*
         * As soon as we publish the dTable, other threads consider the class
         * initialized, so this has to be last.
         */
        class->dTable = class->initDTable;
        class->isa->dTable = class->isa->initDTable;

        class->info &= ~_OBJC_CLASS_INFO_INITIALIZING;
        class->isa->info &= ~_OBJC_CLASS_INFO_INITIALIZING;
    }
}

void
_objc_initializeClass(Class class)
{
    if (class->info & _OBJC_CLASS_INFO_INITIALIZED)
        return;

    _objc_globalMutex_lock();
    @try {
        /*
         * It's possible that two threads try to initialize a class at the same
         * time. Make sure that the thread which held the lock did not already
         * initialize it.
         */
        if (class->info & _OBJC_CLASS_INFO_INITIALIZED)
            return;

        setUpClass(class);

        if (!(class->info & _OBJC_CLASS_INFO_SETUP))
            return;

        initializeClass(class);
    } @finally {
        _objc_globalMutex_unlock();
    }
}

void
_objc_processClassLoadQueue(void)
{
    for (size_t i = 0; i < loadQueueCount; i++) {
        setUpClass(loadQueue[i]);

        if (loadQueue[i]->info & _OBJC_CLASS_INFO_SETUP) {
            Class class = loadQueue[i];

            if (--loadQueueCount > 0) {
                loadQueue[i] = loadQueue[loadQueueCount];

                loadQueue = realloc(loadQueue, sizeof(Class) * loadQueueCount);
                if (loadQueue == NULL)
                    _OBJC_ERROR("Not enough memory for load queue!");

                i--;
            } else {
                free(loadQueue);
                loadQueue = NULL;
                loadQueueCount = 0;
            }

            callLoad(class);
        }
    }
}

void
_objc_registerAllClasses(struct objc_symtab *symtab)
{
    for (uint16_t i = 0; i < symtab->classDefCount; i++) {
        Class class = (Class)symtab->defs[i];

        registerClass(class);
        registerSelectors(class);
        registerSelectors(class->isa);
    }

    for (uint16_t i = 0; i < symtab->classDefCount; i++) {
        Class class = (Class)symtab->defs[i];

        if (hasLoad(class)) {
            setUpClass(class);

            loadQueue =
              realloc(loadQueue, sizeof(Class) * (loadQueueCount + 1));
            if (loadQueue == NULL)
                _OBJC_ERROR("Not enough memory for load queue!");

            loadQueue[loadQueueCount++] = class;
        } else
            class->info |= _OBJC_CLASS_INFO_LOADED;
    }
}

Class
objc_allocateClassPair(Class superclass, const char *name, size_t extraBytes)
{
    _objc_globalMutex_lock();
    @try {
        if (_objc_hashtable_get(classes, name) != NULL)
            return Nil;

        struct objc_class *class = calloc(2, sizeof(*class));
        if (class == NULL)
            _OBJC_ERROR("Not enough memory to allocate class pair for class "
              "%s!", name);

        struct objc_class *metaclass = &class[1];

        name = _objc_strdup(name);
        if (name == NULL)
            _OBJC_ERROR("Not enough memory to copy class name for new class "
              "pair!");

        class->isa = metaclass;
        class->superclass = superclass;
        class->name = name;
        class->info = _OBJC_CLASS_INFO_CLASS;
        class->instanceSize =
          (superclass != Nil ?  superclass->instanceSize : 0);

        if (extraBytes > LONG_MAX ||
          LONG_MAX - class->instanceSize < (long)extraBytes)
            _OBJC_ERROR("extraBytes too large!");

        class->instanceSize += (long)extraBytes;

        Class rootclass = Nil;
        for (Class iter = superclass; iter != Nil; iter = iter->superclass)
            rootclass = iter;

        metaclass->isa = (rootclass != Nil ? rootclass->isa : class);
        metaclass->superclass = (superclass != Nil ? superclass->isa : Nil);
        metaclass->name = name;
        metaclass->info = _OBJC_CLASS_INFO_METACLASS;
        metaclass->instanceSize = (superclass != Nil
          ? superclass->isa->instanceSize : 0) + (long)extraBytes;

        return class;
    } @finally {
        _objc_globalMutex_unlock();
    }
}

void
objc_registerClassPair(Class class)
{
    _objc_globalMutex_lock();
    @try {
        registerClass(class);

        if (class->superclass != Nil) {
            addSubclass(class);
            addSubclass(class->isa);
        }

        class->info |= _OBJC_CLASS_INFO_SETUP;
        class->isa->info |= _OBJC_CLASS_INFO_SETUP;

        if (hasLoad(class))
            callLoad(class);
        else
            class->info |= _OBJC_CLASS_INFO_LOADED;

        _objc_processClassLoadQueue();
        _objc_processCategoryLoadQueue();
    } @finally {
        _objc_globalMutex_unlock();
    }
}

Class
objc_lookUpClass(const char *name)
{
    Class class = _objc_classnameToClass(name, true);
    if (class == NULL)
        return Nil;

    if (class->info & _OBJC_CLASS_INFO_SETUP)
        return class;

    _objc_globalMutex_lock();
    @try {
        setUpClass(class);
    } @finally {
        _objc_globalMutex_unlock();
    }

    if (!(class->info & _OBJC_CLASS_INFO_SETUP))
        return Nil;

    return class;
}

Class
objc_getClass(const char *name)
{
    return objc_lookUpClass(name);
}

Class
objc_getRequiredClass(const char *name)
{
    Class class = objc_getClass(name);
    if (class == Nil)
        _OBJC_ERROR("Class %s not found!", name);

    return class;
}

Class
objc_lookup_class(const char *name)
{
    return objc_getClass(name);
}

Class
objc_get_class(const char *name)
{
    return objc_getRequiredClass(name);
}

unsigned int
objc_getClassList(Class *buffer, unsigned int count)
{
    _objc_globalMutex_lock();
    @try {
        if (buffer == NULL)
            return classCount;

        if (classCount < count)
            count = classCount;

        unsigned int j = 0;
        for (uint32_t i = 0; i < classes->size; i++) {
            if (j >= count)
                return j;

            if (classes->data[i] == NULL ||
              classes->data[i] == &_objc_hashtable_tombstone)
                continue;

            if (strcmp(classes->data[i]->key, "Protocol") == 0)
                continue;

            void *class = (Class)classes->data[i]->object;
            if (class == Nil || (uintptr_t)class & 1)
                continue;

            buffer[j++] = class;
        }

        return j;
    } @finally {
        _objc_globalMutex_unlock();
    }
}

Class *
objc_copyClassList(unsigned int *length)
{
    _objc_globalMutex_lock();
    @try {
        Class *ret = malloc((classCount + 1) * sizeof(Class));
        if (ret == NULL)
            _OBJC_ERROR("Failed to allocate memory for class list!");

        unsigned int count = objc_getClassList(ret, classCount);
        if (count != classCount)
            _OBJC_ERROR("Fatal internal inconsistency!");

        ret[count] = Nil;

        if (length != NULL)
            *length = count;

        return ret;
    } @finally {
        _objc_globalMutex_unlock();
    }
}

bool
class_isMetaClass(Class class)
{
    if (class == Nil)
        return false;

    return (class->info & _OBJC_CLASS_INFO_METACLASS);
}

const char *
class_getName(Class class)
{
    if (class == Nil)
        return "";

    return class->name;
}

Class
class_getSuperclass(Class class)
{
    if (class == Nil)
        return Nil;

    return class->superclass;
}

unsigned long
class_getInstanceSize(Class class)
{
    if (class == Nil)
        return 0;

    return class->instanceSize;
}

IMP
class_getMethodImplementation(Class class, SEL selector)
{
    /*
     * We use a dummy object here so that the normal lookup is used, even
     * though we don't have an object. Doing so is safe, as objc_msg_lookup
     * does not access the object, but only its class.
     *
     * Just looking it up in the dispatch table could result in returning NULL
     * instead of the forwarding handler. It would also mean
     * +[resolveClassMethod:] / +[resolveInstanceMethod:] would not be called.
     */
    if (class == Nil)
        return NULL;

    struct {
        Class isa;
    } dummy = { class };
    return objc_msg_lookup((id)&dummy, selector);
}

IMP
class_getMethodImplementation_stret(Class class, SEL selector)
{
    /*
     * Same as above, but use objc_msg_lookup_stret instead, so that the
     * correct forwarding handler is returned.
     */
    if (class == Nil)
        return NULL;

    struct {
        Class isa;
    } dummy = { class };
    return objc_msg_lookup_stret((id)&dummy, selector);
}

static struct objc_method *
getMethod(Class class, SEL selector)
{
    struct objc_category **categories = _objc_categoriesForClass(class);
    if (categories != NULL) {
        for (; *categories != NULL; categories++) {
            struct objc_method_list *methodList =
              (class->info & _OBJC_CLASS_INFO_METACLASS
              ? (*categories)->classMethods : (*categories)->instanceMethods);

            for (; methodList != NULL; methodList = methodList->next)
                for (unsigned int i = 0; i < methodList->count; i++)
                    if (sel_isEqual((SEL)&methodList->methods[i].selector,
                      selector))
                        return &methodList->methods[i];
        }
    }

    for (struct objc_method_list *methodList = class->methodList;
      methodList != NULL; methodList = methodList->next)
        for (unsigned int i = 0; i < methodList->count; i++)
            if (sel_isEqual((SEL)&methodList->methods[i].selector, selector))
                return &methodList->methods[i];

    return NULL;
}

static void
addMethod(Class class, SEL selector, IMP implementation,
  const char *typeEncoding)
{
    /* FIXME: We need a way to free this at objc_deinit() */
    struct objc_method_list *methodList = malloc(sizeof(*methodList));
    if (methodList == NULL)
        _OBJC_ERROR("Not enough memory to replace method!");

    methodList->next = class->methodList;
    methodList->count = 1;
    methodList->methods[0].selector.UID = selector->UID;
    methodList->methods[0].selector.typeEncoding = typeEncoding;
    methodList->methods[0].implementation = implementation;

    class->methodList = methodList;

    _objc_updateDTable(class);
}

Method
#if defined(__clang__) && __has_attribute(__optnone__) && \
  __clang_major__ == 3 && __clang_minor__ <= 7
/* Work around an ICE in Clang 3.7.0 on Windows/x86 */
__attribute__((__optnone__))
#endif
class_getInstanceMethod(Class class, SEL selector)
{
    if (class == Nil)
        return NULL;

    Class superclass;

    _objc_globalMutex_lock();
    @try {
        Method method = getMethod(class, selector);
        if (method != NULL)
            return method;

        superclass = class->superclass;
    } @finally {
        _objc_globalMutex_unlock();
    }

    if (superclass != Nil)
        return class_getInstanceMethod(superclass, selector);

    return NULL;
}

#if defined(OBJC_COMPILING_AMIGA_LIBRARY) && defined(OF_MORPHOS)
const char *
_class_getMethodTypeEncoding(Class class, SEL selector)
{
    return method_getTypeEncoding(class_getInstanceMethod(class, selector));
}
#endif

bool
class_addMethod(Class class, SEL selector, IMP implementation,
  const char *typeEncoding)
{
    if (class == Nil)
        return false;

    _objc_globalMutex_lock();
    @try {
        if (getMethod(class, selector) == NULL) {
            addMethod(class, selector, implementation, typeEncoding);
            return true;
        } else
            return false;
    } @finally {
        _objc_globalMutex_unlock();
    }
}

IMP
class_replaceMethod(Class class, SEL selector, IMP implementation,
  const char *typeEncoding)
{
    if (class == Nil)
        return NULL;

    _objc_globalMutex_lock();
    @try {
        struct objc_method *method = getMethod(class, selector);

        IMP oldImplementation;
        if (method != NULL) {
            oldImplementation = method->implementation;
            method->implementation = implementation;
            _objc_updateDTable(class);
        } else {
            oldImplementation = NULL;
            addMethod(class, selector, implementation, typeEncoding);
        }

        return oldImplementation;
    } @finally {
        _objc_globalMutex_unlock();
    }
}

Class
object_getClass(id object)
{
    if (object == nil)
        return Nil;

    if (object_isTaggedPointer(object))
        return _object_getTaggedPointerClass(object);

    return ((struct objc_object *)object)->isa;
}

Class
object_setClass(id object_, Class class)
{
    if (object_ == nil)
        return Nil;

    struct objc_object *object = (struct objc_object *)object_;

    Class old = object->isa;
    object->isa = class;

    return old;
}

const char *
object_getClassName(id object)
{
    return class_getName(object_getClass(object));
}

static void
unregisterClass(Class class)
{
    if ((class->info & _OBJC_CLASS_INFO_SETUP) && class->superclass != Nil &&
      class->superclass->subclassList != NULL) {
        size_t i = SIZE_MAX, count = 0;
        for (Class *tmp = class->superclass->subclassList; *tmp != Nil; tmp++) {
            if (*tmp == class)
                i = count;

            count++;
        }

        if (count > 0 && i < SIZE_MAX) {
            Class *tmp = class->superclass->subclassList;
            tmp[i] = tmp[count - 1];
            tmp[count - 1] = NULL;

            tmp =
              realloc(class->superclass->subclassList, count * sizeof(Class));
            if (tmp != NULL)
                class->superclass->subclassList = tmp;
        }
    }

    if (class->subclassList != NULL) {
        free(class->subclassList);
        class->subclassList = NULL;
    }

    if (class->initDTable != emptyDTable)
        _objc_dtable_free(class->initDTable);

    class->dTable = class->initDTable = NULL;

    if ((class->info & _OBJC_CLASS_INFO_SETUP) && class->superclass != Nil)
        class->superclass = (Class)class->superclass->name;

    class->info &= ~_OBJC_CLASS_INFO_SETUP;
}

void
_objc_unregisterClass(Class class)
{
    _objc_globalMutex_lock();
    @try {
        static SEL unloadSel = NULL;
        if (unloadSel == NULL)
            unloadSel = sel_registerName("unload");

        while (class->subclassList != NULL && class->subclassList[0] != Nil)
            _objc_unregisterClass(class->subclassList[0]);

        @try {
            if (class->info & _OBJC_CLASS_INFO_LOADED)
                callSelector(class, unloadSel);
        } @finally {
            _objc_hashtable_delete(classes, class->name);

            if (strcmp(class_getName(class), "Protocol") != 0)
                classCount--;

            unregisterClass(class);
            unregisterClass(class->isa);
        }
    } @finally {
        _objc_globalMutex_unlock();
    }
}

void
_objc_unregisterAllClasses(void)
{
    if (classes == NULL)
        return;

    for (uint32_t i = 0; i < classes->size; i++) {
        if (classes->data[i] != NULL &&
          classes->data[i] != &_objc_hashtable_tombstone) {
            void *class = (Class)classes->data[i]->object;

            if (class == Nil || (uintptr_t)class & 1)
                continue;

            _objc_unregisterClass(class);

            /*
             * The table might have been resized, so go back to the start
             * again.
             *
             * Due to the i++ in the for loop, we need to set it to UINT32_MAX
             * so that it will get increased at the end of the loop and thus
             * become 0.
             */
            i = UINT32_MAX;
        }
    }

    if (classCount != 0)
        _OBJC_ERROR("Fatal internal inconsistency!");

    if (emptyDTable != NULL) {
        _objc_dtable_free(emptyDTable);
        emptyDTable = NULL;
    }

    _objc_sparsearray_free(fastPath);
    fastPath = NULL;

    _objc_hashtable_free(classes);
    classes = NULL;
}
