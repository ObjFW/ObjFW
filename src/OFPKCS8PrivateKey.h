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

#import "OFASN1Sequence.h"

OF_ASSUME_NONNULL_BEGIN

@class OFIRI;

/**
 * @class OFPKCS8PrivateKey OFPKCS8PrivateKey.h ObjFW/ObjFW.h
 *
 * @brief A PKCS #8 private key.
 */
@interface OFPKCS8PrivateKey: OFASN1Sequence
/**
 * @brief Returns the PKCS #8 private key from the PEM file at the specified
 *        IRI.
 *
 * @param IRI The IRI to the PEM file with the private key
 * @return The PKCS #8 private key from the PEM file at the specified IRI
 */
+ (OFPKCS8PrivateKey *)privateKeyFromPEMFileAtIRI: (OFIRI *)IRI;
@end

OF_ASSUME_NONNULL_END
