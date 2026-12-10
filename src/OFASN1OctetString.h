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

#import "OFPrimitiveASN1Value.h"

OF_ASSUME_NONNULL_BEGIN

@class OFData;

/**
 * @brief An ASN.1 OctetString.
 */
@interface OFASN1OctetString: OFPrimitiveASN1Value
{
    OF_RESERVE_IVARS(OFASN1OctetString, 4)
}

/**
 * @brief The OctetString value.
 */
@property (readonly, nonatomic) OFData *octets;

/**
 * @brief Creates an OctetString with the specified value.
 *
 * @param octets The OctetString value
 * @return A new, autoreleased OFASN1OctetString
 */
+ (instancetype)octetStringWithOctets: (OFData *)octets;

/**
 * @brief Creates an OctetString with the specified value.
 *
 * @param octets The OctetString value
 * @param tagClass The tag class of the value's type
 * @param tagNumber The tag number of the value's type
 * @return A new, autoreleased OFASN1OctetString
 */
+ (instancetype)octetStringWithOctets: (OFData *)octets
                             tagClass: (OFASN1TagClass)tagClass
                            tagNumber: (OFASN1TagNumber)tagNumber;

/**
 * @brief Initializes an already allocated OctetString with the specified
 *        value.
 *
 * @param octets The OctetString value
 * @return An initialized OFASN1OctetString
 */
- (instancetype)initWithOctets: (OFData *)octets;

/**
 * @brief Initializes an already allocated OctetString with the specified
 *        value.
 *
 * @param octets The OctetString value
 * @param tagClass The tag class of the value's type
 * @param tagNumber The tag number of the value's type
 * @return An initialized OFASN1OctetString
 */
- (instancetype)initWithOctets: (OFData *)octets
                      tagClass: (OFASN1TagClass)tagClass
                     tagNumber: (OFASN1TagNumber)tagNumber;
@end

OF_ASSUME_NONNULL_END
