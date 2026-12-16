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

#define OF_XML_ELEMENT_M

#include <stdlib.h>
#include <string.h>

#import "OFXMLElement.h"
#import "OFArray.h"
#import "OFData.h"
#import "OFDictionary.h"
#import "OFPair.h"
#import "OFStream.h"
#import "OFString.h"
#import "OFXMLAttribute.h"
#import "OFXMLCDATA.h"
#import "OFXMLCharacters.h"
#import "OFXMLElementBuilder.h"
#import "OFXMLNode+Private.h"
#import "OFXMLParser.h"

#import "OFInvalidArgumentException.h"
#import "OFInvalidFormatException.h"
#import "OFMalformedXMLException.h"
#import "OFUnboundNamespaceException.h"

@interface OFXMLElementElementBuilderDelegate: OFObject
  <OFXMLElementBuilderDelegate>
{
@public
    OFXMLElement *_element;
}
@end

@implementation OFXMLElementElementBuilderDelegate
- (void)elementBuilder: (OFXMLElementBuilder *)builder
       didBuildElement: (OFXMLElement *)element
{
    if (_element == nil)
        _element = objc_retain(element);
}

- (void)dealloc
{
    objc_release(_element);

    [super dealloc];
}
@end

@implementation OFXMLElement
@synthesize name = _name, namespace = _namespace;

+ (instancetype)elementWithName: (OFString *)name
{
    return objc_autoreleaseReturnValue([[self alloc] initWithName: name]);
}

+ (instancetype)elementWithName: (OFString *)name
                    stringValue: (OFString *)stringValue
{
    return objc_autoreleaseReturnValue(
      [[self alloc] initWithName: name
                     stringValue: stringValue]);
}

+ (instancetype)elementWithName: (OFString *)name
                      namespace: (OFString *)namespace
{
    return objc_autoreleaseReturnValue([[self alloc] initWithName: name
                                                        namespace: namespace]);
}

+ (instancetype)elementWithName: (OFString *)name
                      namespace: (OFString *)namespace
                    stringValue: (OFString *)stringValue
{
    return objc_autoreleaseReturnValue(
      [[self alloc] initWithName: name
                       namespace: namespace
                     stringValue: stringValue]);
}

+ (instancetype)elementWithElement: (OFXMLElement *)element
{
    return objc_autoreleaseReturnValue([[self alloc] initWithElement: element]);
}

+ (instancetype)elementWithXMLString: (OFString *)string
{
    return objc_autoreleaseReturnValue(
      [[self alloc] initWithXMLString: string]);
}

+ (instancetype)elementWithStream: (OFStream *)stream
{
    return objc_autoreleaseReturnValue([[self alloc] initWithStream: stream]);
}

- (instancetype)init
{
    OF_INVALID_INIT_METHOD
}

- (instancetype)initWithName: (OFString *)name
{
    return [self initWithName: name namespace: nil stringValue: nil];
}

- (instancetype)initWithName: (OFString *)name
                 stringValue: (OFString *)stringValue
{
    return [self initWithName: name namespace: nil stringValue: stringValue];
}

- (instancetype)initWithName: (OFString *)name namespace: (OFString *)namespace
{
    self = [super of_init];

    @try {
        if (name == nil)
            @throw [OFInvalidArgumentException exception];

        _name = [name copy];
        _namespace = [namespace copy];

        _namespaces = [[OFMutableDictionary alloc] initWithKeysAndObjects:
          @"http://www.w3.org/XML/1998/namespace", @"xml",
          @"http://www.w3.org/2000/xmlns/", @"xmlns", nil];

        _attributes = [[OFMutableArray alloc] init];
        _attributeMap = [[OFMutableDictionary alloc] init];
        _children = [[OFMutableArray alloc] init];
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (instancetype)initWithName: (OFString *)name
                   namespace: (OFString *)namespace
                 stringValue: (OFString *)stringValue
{
    self = [self initWithName: name namespace: namespace];

    @try {
        if (stringValue != nil)
            self.stringValue = stringValue;
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (instancetype)initWithElement: (OFXMLElement *)element
{
    self = [self initWithName: element->_name namespace: element->_namespace];

    @try {
        objc_release(_namespaces);
        _namespaces = nil;
        _namespaces = [element->_namespaces mutableCopy];

        objc_release(_attributes);
        _attributes = nil;
        _attributes = [element->_attributes mutableCopy];

        objc_release(_attributeMap);
        _attributeMap = nil;
        _attributeMap = [element->_attributeMap mutableCopy];

        objc_release(_children);
        _children = nil;
        _children = [element->_children mutableCopy];
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (instancetype)initWithXMLString: (OFString *)string
{
    void *pool = objc_autoreleasePoolPush();

    OFXMLElement *element;
    @try {
        if (string == nil)
            @throw [OFInvalidArgumentException exception];

        OFXMLParser *parser = [OFXMLParser parser];
        OFXMLElementBuilder *builder = [OFXMLElementBuilder builder];
        OFXMLElementElementBuilderDelegate *delegate =
          objc_autorelease([[OFXMLElementElementBuilderDelegate alloc] init]);

        parser.delegate = builder;
        builder.delegate = delegate;

        [parser parseString: string];

        if (!parser.hasFinishedParsing)
            @throw [OFMalformedXMLException exceptionWithParser: parser];

        element = delegate->_element;
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    self = [self initWithName: element->_name namespace: element->_namespace];

    @try {
        /*
         * No need for -[mutableCopy] here, as we own `element` and never pass
         * it to anyone.
         */

        objc_release(_namespaces);
        _namespaces = objc_retain(element->_namespaces);

        objc_release(_attributes);
        _attributes = objc_retain(element->_attributes);

        objc_release(_attributeMap);
        _attributeMap = objc_retain(element->_attributeMap);

        objc_release(_children);
        _children = objc_retain(element->_children);

        objc_autoreleasePoolPop(pool);
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (instancetype)initWithStream: (OFStream *)stream
{
    void *pool = objc_autoreleasePoolPush();

    OFXMLElement *element;
    @try {
        OFXMLParser *parser = [OFXMLParser parser];
        OFXMLElementBuilder *builder = [OFXMLElementBuilder builder];
        OFXMLElementElementBuilderDelegate *delegate =
          objc_autorelease([[OFXMLElementElementBuilderDelegate alloc] init]);

        parser.delegate = builder;
        builder.delegate = delegate;

        [parser parseStream: stream];

        if (!parser.hasFinishedParsing)
            @throw [OFMalformedXMLException exceptionWithParser: parser];

        element = delegate->_element;
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    self = [self initWithName: element->_name namespace: element->_namespace];

    @try {
        /*
         * No need for -[mutableCopy] here, as we own `element` and never pass
         * it to anyone.
         */

        objc_release(_namespaces);
        _namespaces = objc_retain(element->_namespaces);

        objc_release(_attributes);
        _attributes = objc_retain(element->_attributes);

        objc_release(_attributeMap);
        _attributeMap = objc_retain(element->_attributeMap);

        objc_release(_children);
        _children = objc_retain(element->_children);

        objc_autoreleasePoolPop(pool);
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    objc_release(_name);
    objc_release(_namespace);
    objc_release(_namespaces);
    objc_release(_attributes);
    objc_release(_attributeMap);
    objc_release(_children);

    [super dealloc];
}

- (void)setAttributes: (OFArray *)attributes
{
    OFMutableDictionary *newAttributeMap = [[OFMutableDictionary alloc] init];
    @try {
        for (OFXMLAttribute *attribute in attributes) {
            if (![attribute isKindOfClass: [OFXMLAttribute class]])
                @throw [OFInvalidArgumentException exception];

            OFPair *key = [[OFPair alloc]
              initWithFirstObject: attribute.namespace
                     secondObject: attribute.name];
            @try {
                if ([newAttributeMap objectForKey: key] != nil)
                    @throw [OFInvalidArgumentException exception];

                [newAttributeMap setObject: attribute forKey: key];
            } @finally {
                objc_release(key);
            }
        }

        objc_release(_attributeMap);
        _attributeMap = newAttributeMap;
    } @catch (id e) {
        objc_release(newAttributeMap);
        @throw e;
    }

    OFArray *old = _attributes;
    _attributes = [attributes mutableCopy];
    objc_release(old);

    if (_attributes == nil)
        _attributes = [[OFMutableArray alloc] init];
}

- (OFArray *)attributes
{
    return objc_autoreleaseReturnValue([_attributes copy]);
}

- (void)setChildren: (OFArray *)children
{
    for (id child in children)
        if (![child isKindOfClass: [OFXMLNode class]] ||
          [child isKindOfClass: [OFXMLAttribute class]])
            @throw [OFInvalidArgumentException exception];

    OFArray *old = _children;
    _children = [children mutableCopy];
    objc_release(old);

    if (_children == nil)
        _children = [[OFMutableArray alloc] init];
}

- (OFArray *)children
{
    return objc_autoreleaseReturnValue([_children copy]);
}

- (void)setStringValue: (OFString *)stringValue
{
    void *pool = objc_autoreleasePoolPush();

    self.children = [OFArray arrayWithObject:
       [OFXMLCharacters charactersWithString: stringValue]];

    objc_autoreleasePoolPop(pool);
}

- (OFString *)stringValue
{
    if (_children.count == 0)
        return @"";

    OFMutableString *ret = [OFMutableString string];

    for (OFXMLNode *child in _children) {
        void *pool = objc_autoreleasePoolPush();
        [ret appendString: child.stringValue];
        objc_autoreleasePoolPop(pool);
    }

    [ret makeImmutable];

    return ret;
}

- (OFString *)of_XMLStringWithDefaultNS: (OFString *)defaultNS
                             namespaces: (OFDictionary *)allNS
                            indentation: (unsigned int)indentation
                                  level: (unsigned int)level OF_DIRECT
{
    void *pool = objc_autoreleasePoolPush();

    /* Add the namespaces of the current element */
    if (allNS != nil) {
        OFMutableDictionary *tmp = objc_autorelease([allNS mutableCopy]);

        OFEnumerator *keyEnumerator = [_namespaces keyEnumerator];
        OFEnumerator *objectEnumerator = [_namespaces objectEnumerator];
        OFString *key, *object;
        while ((key = [keyEnumerator nextObject]) != nil &&
          (object = [objectEnumerator nextObject]) != nil)
            [tmp setObject: object forKey: key];

        allNS = tmp;
    } else
        allNS = _namespaces;

    OFString *prefix =
      [allNS objectForKey: (_namespace != nil ? _namespace : (OFString *)@"")];

    size_t i = 0;
    size_t length = _name.UTF8StringLength + 3 + (level * indentation);

    OFString *ret;
    char *cString = OFAllocMemory(length, 1);
    @try {
        OFFillMemory(cString + i, ' ', level * indentation);
        i += level * indentation;

        /* Start of tag */
        cString[i++] = '<';

        if (prefix.length > 0) {
            length += prefix.UTF8StringLength + 1;
            cString = OFResizeMemory(cString, length, 1);

            OFCopyMemory(cString + i, prefix.UTF8String,
              prefix.UTF8StringLength);
            i += prefix.UTF8StringLength;
            cString[i++] = ':';
        }

        OFCopyMemory(cString + i, _name.UTF8String, _name.UTF8StringLength);
        i += _name.UTF8StringLength;

        /* xmlns if necessary */
        if (prefix.length == 0 && defaultNS != _namespace &&
          ![defaultNS isEqual: _namespace]) {
            length += _namespace.UTF8StringLength + 9;
            cString = OFResizeMemory(cString, length, 1);

            OFCopyMemory(cString + i, " xmlns='", 8);
            i += 8;
            OFCopyMemory(cString + i, _namespace.UTF8String,
              _namespace.UTF8StringLength);
            i += _namespace.UTF8StringLength;
            cString[i++] = '\'';

            defaultNS = _namespace;
        }

        /* Attributes */
        for (OFXMLAttribute *attribute in _attributes) {
            void *pool2 = objc_autoreleasePoolPush();
            OFString *tmp = attribute.stringValue.stringByXMLEscaping;

            OFString *attributePrefix = nil;
            if (attribute->_namespace != nil) {
                attributePrefix = [allNS objectForKey: attribute->_namespace];
                if (attributePrefix.length == 0)
                    @throw [OFUnboundNamespaceException
                      exceptionWithNamespace: attribute.namespace
                                     element: self];
            }

            size_t attributeNameLength = attribute->_name.UTF8StringLength;
            length += attributeNameLength + (attributePrefix != nil
              ? attributePrefix.UTF8StringLength + 1 : 0) +
              tmp.UTF8StringLength + 4;
            cString = OFResizeMemory(cString, length, 1);

            cString[i++] = ' ';
            if (attributePrefix != nil) {
                OFCopyMemory(cString + i,
                  attributePrefix.UTF8String,
                  attributePrefix.UTF8StringLength);
                i += attributePrefix.UTF8StringLength;
                cString[i++] = ':';
            }
            OFCopyMemory(cString + i, attribute->_name.UTF8String,
              attributeNameLength);
            i += attributeNameLength;
            cString[i++] = '=';
            char delimiter = (attribute->_useDoubleQuotes ? '"' : '\'');
            cString[i++] = delimiter;
            OFCopyMemory(cString + i, tmp.UTF8String, tmp.UTF8StringLength);
            i += tmp.UTF8StringLength;
            cString[i++] = delimiter;

            objc_autoreleasePoolPop(pool2);
        }

        /* Children */
        if (_children.count > 0) {
            OFMutableData *tmp = [OFMutableData data];

            bool indent = false;
            if (indentation > 0) {
                indent = true;

                for (OFXMLNode *child in _children) {
                    if ([child isKindOfClass: [OFXMLCharacters class]] ||
                      [child isKindOfClass: [OFXMLCDATA class]]) {
                        indent = false;
                        break;
                    }
                }
            }

            for (OFXMLNode *child in _children) {
                unsigned int ind = (indent ? indentation : 0);
                if (ind)
                    [tmp addItem: "\n"];

                OFString *childString;
                if ([child isKindOfClass: [OFXMLElement class]])
                    childString = [(OFXMLElement *)child
                      of_XMLStringWithDefaultNS: defaultNS
                                     namespaces: allNS
                                    indentation: ind
                                          level: level + 1];
                else {
                    childString = child.XMLString;
                    for (unsigned int j = 0; j < ind * (level + 1); j++)
                        [tmp addItem: " "];
                }

                [tmp addItems: childString.UTF8String
                        count: childString.UTF8StringLength];
            }

            if (indent)
                [tmp addItem: "\n"];

            length += tmp.count + _name.UTF8StringLength + 2 +
              (indent ? level * indentation : 0);
            cString = OFResizeMemory(cString, length, 1);

            cString[i++] = '>';

            OFCopyMemory(cString + i, tmp.items, tmp.count);
            i += tmp.count;

            if (indent) {
                OFFillMemory(cString + i, ' ', level * indentation);
                i += level * indentation;
            }

            cString[i++] = '<';
            cString[i++] = '/';
            if (prefix.length > 0) {
                length += prefix.UTF8StringLength + 1;
                cString = OFResizeMemory(cString, length, 1);

                OFCopyMemory(cString + i, prefix.UTF8String,
                  prefix.UTF8StringLength);
                i += prefix.UTF8StringLength;
                cString[i++] = ':';
            }
            OFCopyMemory(cString + i, _name.UTF8String, _name.UTF8StringLength);
            i += _name.UTF8StringLength;
        } else
            cString[i++] = '/';

        cString[i++] = '>';
        OFAssert(i == length);

        objc_autoreleasePoolPop(pool);

        ret = [OFString stringWithUTF8String: cString length: length];
    } @finally {
        OFFreeMemory(cString);
    }

    return ret;
}

- (OFString *)XMLString
{
    return [self of_XMLStringWithDefaultNS: nil
                                namespaces: nil
                               indentation: 0
                                     level: 0];
}

- (OFString *)XMLStringWithIndentation: (unsigned int)indentation
{
    return [self of_XMLStringWithDefaultNS: nil
                                namespaces: nil
                               indentation: indentation
                                     level: 0];
}

- (OFString *)XMLStringWithDefaultNamespace: (OFString *)defaultNS
                                indentation: (unsigned int)indentation
{
    return [self of_XMLStringWithDefaultNS: defaultNS
                                namespaces: nil
                               indentation: indentation
                                     level: 0];
}

- (void)addAttribute: (OFXMLAttribute *)attribute
{
    if (![attribute isKindOfClass: [OFXMLAttribute class]])
        @throw [OFInvalidArgumentException exception];

    OFPair *key = [[OFPair alloc] initWithFirstObject: attribute.namespace
                                         secondObject: attribute.name];
    @try {
        if ([_attributeMap objectForKey: key] == nil) {
            [_attributes addObject: attribute];
            [_attributeMap setObject: attribute forKey: key];
        }
    } @finally {
        objc_release(key);
    }
}

- (void)addAttributeWithName: (OFString *)name
                 stringValue: (OFString *)stringValue
{
    [self addAttributeWithName: name
                     namespace: nil
                   stringValue: stringValue];
}

- (void)addAttributeWithName: (OFString *)name
                   namespace: (OFString *)namespace
                 stringValue: (OFString *)stringValue
{
    void *pool = objc_autoreleasePoolPush();

    [self addAttribute: [OFXMLAttribute attributeWithName: name
                                                namespace: namespace
                                              stringValue: stringValue]];

    objc_autoreleasePoolPop(pool);
}

- (OFXMLAttribute *)attributeForName: (OFString *)attributeName
{
    return [self attributeForName: attributeName namespace: nil];
}

- (OFXMLAttribute *)attributeForName: (OFString *)attributeName
                           namespace: (OFString *)attributeNS
{
    OFXMLAttribute *attribute;
    OFPair *key = [[OFPair alloc] initWithFirstObject: attributeNS
                                         secondObject: attributeName];
    @try {
        attribute = [_attributeMap objectForKey: key];
    } @finally {
        objc_release(key);
    }

    return attribute;
}

- (void)removeAttributeForName: (OFString *)attributeName
{
    OFXMLAttribute *const *objects = _attributes.objects;
    size_t count = _attributes.count;

    for (size_t i = 0; i < count; i++) {
        if (objects[i]->_namespace == nil &&
          [objects[i]->_name isEqual: attributeName]) {
            OFPair *key = [[OFPair alloc]
              initWithFirstObject: objects[i].namespace
                     secondObject: objects[i].name];
            @try {
                [_attributes removeObjectAtIndex: i];
                [_attributeMap removeObjectForKey: key];
            } @finally {
                objc_release(key);
            }

            return;
        }
    }
}

- (void)removeAttributeForName: (OFString *)attributeName
                     namespace: (OFString *)attributeNS
{
    if (attributeNS == nil) {
        [self removeAttributeForName: attributeName];
        return;
    }

    OFXMLAttribute *const *objects = _attributes.objects;
    size_t count = _attributes.count;

    for (size_t i = 0; i < count; i++) {
        if ([objects[i]->_namespace isEqual: attributeNS] &&
          [objects[i]->_name isEqual: attributeName]) {
            OFPair *key = [[OFPair alloc]
              initWithFirstObject: objects[i].namespace
                     secondObject: objects[i].name];
            @try {
                [_attributes removeObjectAtIndex: i];
                [_attributeMap removeObjectForKey: key];
            } @finally {
                objc_release(key);
            }

            return;
        }
    }
}

- (void)setPrefix: (OFString *)prefix forNamespace: (OFString *)namespace
{
    if (prefix.length == 0)
        @throw [OFInvalidArgumentException exception];

    [_namespaces setObject: prefix forKey: namespace];
}

- (void)bindPrefix: (OFString *)prefix forNamespace: (OFString *)namespace
{
    [self setPrefix: prefix forNamespace: namespace];
    [self addAttributeWithName: prefix
                     namespace: @"http://www.w3.org/2000/xmlns/"
                   stringValue: namespace];
}

- (void)addChild: (OFXMLNode *)child
{
    if (![child isKindOfClass: [OFXMLNode class]] ||
      [child isKindOfClass: [OFXMLAttribute class]])
        @throw [OFInvalidArgumentException exception];

    [_children addObject: child];
}

- (void)insertChild: (OFXMLNode *)child atIndex: (size_t)idx
{
    if (![child isKindOfClass: [OFXMLNode class]] ||
      [child isKindOfClass: [OFXMLAttribute class]])
        @throw [OFInvalidArgumentException exception];

    [_children insertObject: child atIndex: idx];
}

- (void)insertChildren: (OFArray *)children atIndex: (size_t)idx
{
    for (id child in children)
        if (![child isKindOfClass: [OFXMLNode class]] ||
          [child isKindOfClass: [OFXMLAttribute class]])
            @throw [OFInvalidArgumentException exception];

    [_children insertObjectsFromArray: children atIndex: idx];
}

- (void)removeChild: (OFXMLNode *)child
{
    if (![child isKindOfClass: [OFXMLNode class]] ||
      [child isKindOfClass: [OFXMLAttribute class]])
        @throw [OFInvalidArgumentException exception];

    [_children removeObject: child];
}

- (void)removeChildAtIndex: (size_t)idx
{
    [_children removeObjectAtIndex: idx];
}

- (void)replaceChild: (OFXMLNode *)child withNode: (OFXMLNode *)node
{
    if (![child isKindOfClass: [OFXMLNode class]] ||
      [child isKindOfClass: [OFXMLAttribute class]])
        @throw [OFInvalidArgumentException exception];

    if (![node isKindOfClass: [OFXMLNode class]] ||
      [node isKindOfClass: [OFXMLAttribute class]])
        @throw [OFInvalidArgumentException exception];

    [_children replaceObject: child withObject: node];
}

- (void)replaceChildAtIndex: (size_t)idx withNode: (OFXMLNode *)node
{
    if (![node isKindOfClass: [OFXMLNode class]] ||
      [node isKindOfClass: [OFXMLAttribute class]])
        @throw [OFInvalidArgumentException exception];

    [_children replaceObjectAtIndex: idx withObject: node];
}

- (OFXMLElement *)elementForName: (OFString *)elementName
{
    return [self elementsForName: elementName].firstObject;
}

- (OFXMLElement *)elementForName: (OFString *)elementName
                       namespace: (OFString *)elementNS
{
    return [self elementsForName: elementName namespace: elementNS].firstObject;
}

- (OFArray *)elements
{
    OFMutableArray OF_GENERIC(OFXMLElement *) *ret = [OFMutableArray array];

    for (OFXMLNode *child in _children)
        if ([child isKindOfClass: [OFXMLElement class]])
            [ret addObject: (OFXMLElement *)child];

    [ret makeImmutable];

    return ret;
}

- (OFArray *)elementsForName: (OFString *)elementName
{
    OFMutableArray OF_GENERIC(OFXMLElement *) *ret = [OFMutableArray array];

    for (OFXMLNode *child in _children) {
        if ([child isKindOfClass: [OFXMLElement class]]) {
            OFXMLElement *element = (OFXMLElement *)child;

            if (element->_namespace == nil &&
              [element->_name isEqual: elementName])
                [ret addObject: element];
        }
    }

    [ret makeImmutable];

    return ret;
}

- (OFArray *)elementsForNamespace: (OFString *)elementNS
{
    OFMutableArray OF_GENERIC(OFXMLElement *) *ret = [OFMutableArray array];

    for (OFXMLNode *child in _children) {
        if ([child isKindOfClass: [OFXMLElement class]]) {
            OFXMLElement *element = (OFXMLElement *)child;

            if (element->_name != nil &&
              [element->_namespace isEqual: elementNS])
                [ret addObject: element];
        }
    }

    [ret makeImmutable];

    return ret;
}

- (OFArray *)elementsForName: (OFString *)elementName
                   namespace: (OFString *)elementNS
{
    if (elementNS == nil)
        return [self elementsForName: elementName];

    OFMutableArray OF_GENERIC(OFXMLElement *) *ret = [OFMutableArray array];

    for (OFXMLNode *child in _children) {
        if ([child isKindOfClass: [OFXMLElement class]]) {
            OFXMLElement *element = (OFXMLElement *)child;

            if ([element->_namespace isEqual: elementNS] &&
              [element->_name isEqual: elementName])
                [ret addObject: element];
        }
    }

    [ret makeImmutable];

    return ret;
}

- (bool)isEqual: (id)object
{
    if (object == self)
        return true;

    if (![object isKindOfClass: [OFXMLElement class]])
        return false;

    OFXMLElement *element = object;

    if (element->_name != _name && ![element->_name isEqual: _name])
        return false;
    if (element->_namespace != _namespace &&
      ![element->_namespace isEqual: _namespace])
        return false;
    if (element->_namespaces != _namespaces &&
      ![element->_namespaces isEqual: _namespaces])
        return false;
    if (element->_attributes != _attributes &&
      ![element->_attributes isEqual: _attributes])
        return false;
    if (element->_children != _children &&
      ![element->_children isEqual: _children])
        return false;

    return true;
}

- (unsigned long)hash
{
    unsigned long hash;

    OFHashInit(&hash);

    OFHashAddHash(&hash, _name.hash);
    OFHashAddHash(&hash, _namespace.hash);
    OFHashAddHash(&hash, _namespaces.hash);
    OFHashAddHash(&hash, _attributes.hash);
    OFHashAddHash(&hash, _children.hash);

    OFHashFinalize(&hash);

    return hash;
}

- (id)copy
{
    return [[OFXMLElement alloc] initWithElement: self];
}
@end
