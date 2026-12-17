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

#import "ObjFWRT.h"
#import "private.h"

static struct objc_static_instances **staticInstancesList = NULL;
static size_t staticInstanceCount = 0;

void
_objc_initStaticInstances(struct objc_symtab *symtab)
{
    /* Check if the class for a static instance became available */
    for (size_t i = 0; i < staticInstanceCount; i++) {
        Class class = objc_lookUpClass(staticInstancesList[i]->className);
        if (class != Nil) {
            for (id *instances = staticInstancesList[i]->instances;
              *instances != nil; instances++)
                object_setClass(*instances, class);

            staticInstanceCount--;

            if (staticInstanceCount == 0) {
                free(staticInstancesList);
                staticInstancesList = NULL;
                break;
            }

            staticInstancesList[i] = staticInstancesList[staticInstanceCount];

            staticInstancesList = realloc(staticInstancesList,
              sizeof(*staticInstancesList) * staticInstanceCount);
            if (staticInstancesList == NULL)
                _OBJC_ERROR("Not enough memory for list of static instances!");

            /*
             * We moved the last entry to the current index, therefore we need
             * to run again for the current index.
             */
            i--;
        }
    }

    struct objc_static_instances **staticInstances =
      (struct objc_static_instances **)
      symtab->defs[symtab->classDefCount + symtab->categoryDefCount];
    if (staticInstances == NULL)
        return;

    for (; *staticInstances != NULL; staticInstances++) {
        Class class = objc_lookUpClass((*staticInstances)->className);
        if (class != Nil) {
            for (id *instances = (*staticInstances)->instances;
              *instances != nil; instances++)
                object_setClass(*instances, class);
        } else {
            staticInstancesList = realloc(staticInstancesList,
              sizeof(*staticInstancesList) * (staticInstanceCount + 1));
            if (staticInstancesList == NULL)
                _OBJC_ERROR("Not enough memory for list of static instances!");

            staticInstancesList[staticInstanceCount++] = *staticInstances;
        }
    }
}

void
_objc_forgetPendingStaticInstances(void)
{
    free(staticInstancesList);
    staticInstancesList = NULL;
    staticInstanceCount = 0;
}
