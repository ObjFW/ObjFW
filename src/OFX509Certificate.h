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

@class OFArray OF_GENERIC(ObjectType);
@class OFASN1BitString;
@class OFIRI;
@class OFX509AlgorithmIdentifier;
@class OFX509TBSCertificate;

/**
 * @class OFX509Certificate OFX509Certificate.h ObjFW/ObjFW.h
 *
 * @brief An X.509 certificate.
 */
OF_SUBCLASSING_RESTRICTED
@interface OFX509Certificate: OFASN1Sequence
{
    OFX509TBSCertificate *_TBSCertificate;
    OFX509AlgorithmIdentifier *_signatureAlgorithm;
    OFASN1BitString *_signatureValue;
}

#ifdef OF_HAVE_CLASS_PROPERTIES
@property (class, readonly, nonatomic) bool supportsPEMFiles;
# ifndef OF_NO_DEPRECATED
@property (class, readonly, nonatomic) bool supportsPKCS12Files;
# endif
#endif

/**
 * @brief The TBSCertificate of the certificate.
 */
@property (readonly, nonatomic) OFX509TBSCertificate *TBSCertificate;

/**
 * @brief The signature algorithm used by the CA to sign the certificate.
 */
@property (readonly, nonatomic) OFX509AlgorithmIdentifier *signatureAlgorithm;

/**
 * @brief The CA's signature of the certificate.
 */
@property (readonly, nonatomic) OFASN1BitString *signatureValue;

/**
 * @brief Returns whether creating a certificate chain from PEM files is
 *        supported.
 *
 * @return Whether creating a certificate chain from PEM files is supported
 */
+ (bool)supportsPEMFiles;

#ifndef OF_NO_DEPRECATED
/**
 * @brief Returns whether creating a certificate chain from a PKCS #12 file is
 *        supported.
 *
 * @deprecated PKCS #12 is no longer supported, so this always returns `false`.
 *
 * @return Whether creating a certificate chain from a PKCS #12 file is
 *         supported
 */
+ (bool)supportsPKCS12Files
  OF_DEPRECATED(ObjFW, 1, 6, "PKCS #12 is no longer supported");
#endif

/**
 * @brief Returns the certificate chain from the PEM file at the specified IRI.
 *
 * @param IRI The IRI to the PEM file with the certificate chain
 * @return An array of @ref OFX509Certificate
 * @throw OFOpenItemFailedException Opening the item failed
 * @throw OFUnsupportedProtocolException The specified IRI is not supported
 * @throw OFReadFailedException Reading the item failed
 * @throw OFInvalidFormatException The format of the item is invalid
 */
+ (OFArray OF_GENERIC(OFX509Certificate *) *)
  certificateChainFromPEMFileAtIRI: (OFIRI *)IRI;

#ifndef OF_NO_DEPRECATED
/**
 * @brief Returns the certificate chain from the PEM file at the specified IRI.
 *
 * @deprecated Use @ref certificateChainFromPEMFileAtIRI: and
 *             @ref OFPKCS8PrivateKey.
 *
 * @param certificatesIRI The IRI to the PEM file with the certificate chain
 * @param privateKeyIRI An optional IRI to the PEM file with the private key or
 *                      `nil`
 * @return An array of @ref OFX509Certificate
 * @throw OFOpenItemFailedException Opening the item failed
 * @throw OFUnsupportedProtocolException The specified IRI is not supported
 * @throw OFReadFailedException Reading the item failed
 * @throw OFInvalidFormatException The format of the item is invalid
 */
+ (OFArray OF_GENERIC(OFX509Certificate *) *)
  certificateChainFromPEMFileAtIRI: (OFIRI *)certificatesIRI
                     privateKeyIRI: (nullable OFIRI *)privateKeyIRI
  OF_DEPRECATED(ObjFW, 1, 6,
  "Use -[certificateChainFromPEMFileAtIRI:] and OFPKCS8PrivateKey");

/**
 * @brief Returns the certificate chain from the PKCS #12 file at the specified
 *        IRI.
 *
 * @deprecated PKCS #12 is no longer supported, so this always throws
 *             @ref OFNotImplementedException.
 *
 * @param IRI The IRI to the PKCS #12 file with the certificate chain
 * @param passphrase The passphrase for the PKCS #12 file
 * @return An array of @ref OFX509Certificate
 * @throw OFOpenItemFailedException Opening the item failed
 * @throw OFUnsupportedProtocolException The specified IRI is not supported
 * @throw OFReadFailedException Reading the item failed
 * @throw OFInvalidFormatException The format of the item is invalid
 */
+ (OFArray OF_GENERIC(OFX509Certificate *) *)
  certificateChainFromPKCS12FileAtIRI: (OFIRI *)IRI
                           passphrase: (nullable OFString *)passphrase
  OF_DEPRECATED(ObjFW, 1, 6, "PKCS #12 is no longer supported");
#endif
@end

OF_ASSUME_NONNULL_END
