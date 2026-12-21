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

#import "OFGnuTLSTLSStream.h"
#import "OFArray.h"
#import "OFData.h"
#import "OFPKCS8PrivateKey.h"

#import "OFAlreadyOpenException.h"
#import "OFInitializationFailedException.h"
#import "OFNotOpenException.h"
#import "OFOutOfRangeException.h"
#import "OFReadFailedException.h"
#import "OFTLSHandshakeFailedException.h"
#import "OFWriteFailedException.h"

#include <gnutls/x509.h>

#ifdef OF_WINDOWS
# include <windows.h>
const PIMAGE_TLS_CALLBACK __dyn_tls_init_callback __attribute__((__common__));
#endif

int _ObjFWTLS_reference;

#ifndef GNUTLS_SAFE_PADDING_CHECK
/* Some older versions don't have it. */
# define GNUTLS_SAFE_PADDING_CHECK 0
#endif

static OFTLSStreamErrorCode
certificateStatusToErrorCode(gnutls_certificate_status_t status)
{
    if (status & GNUTLS_CERT_UNEXPECTED_OWNER)
        return OFTLSStreamErrorCodeCertificateNameMismatch;
    if (status & GNUTLS_CERT_REVOKED)
        return OFTLSStreamErrorCodeCertificateRevoked;
    if (status & (GNUTLS_CERT_EXPIRED | GNUTLS_CERT_NOT_ACTIVATED))
        return OFTLSStreamErrorCodeCertificatedExpired;
    if (status & GNUTLS_CERT_SIGNER_NOT_FOUND)
        return OFTLSStreamErrorCodeCertificateIssuerUntrusted;

    return OFTLSStreamErrorCodeCertificateVerificationFailed;
}

@implementation OFGnuTLSTLSStream
static ssize_t
readFunc(gnutls_transport_ptr_t transport, void *buffer, size_t length)
{
    OFGnuTLSTLSStream *stream = (OFGnuTLSTLSStream *)transport;

    @try {
        length = [stream.underlyingStream readIntoBuffer: buffer
                                                  length: length];
    } @catch (OFReadFailedException *e) {
        gnutls_transport_set_errno(stream->_session, e.errNo);
        return -1;
    }

    if (length == 0 && !stream.underlyingStream.atEndOfStream) {
        gnutls_transport_set_errno(stream->_session, EAGAIN);
        return -1;
    }

    return length;
}

static ssize_t
writeFunc(gnutls_transport_ptr_t transport, const void *buffer, size_t length)
{
    OFGnuTLSTLSStream *stream = (OFGnuTLSTLSStream *)transport;

    @try {
        [stream.underlyingStream writeBuffer: buffer length: length];
    } @catch (OFWriteFailedException *e) {
        gnutls_transport_set_errno(stream->_session, e.errNo);

        if (e.errNo == EWOULDBLOCK || e.errNo == EAGAIN)
            return e.bytesWritten;

        return -1;
    }

    return length;
}

+ (void)load
{
    if (OFTLSStreamImplementation == Nil)
        OFTLSStreamImplementation = self;
}

- (instancetype)initWithStream: (OFStream <OFReadyForReadingObserving,
                                  OFReadyForWritingObserving> *)stream
{
    self = [super initWithStream: stream];

    @try {
        _underlyingStream.delegate = self;
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    if (_session != NULL)
        [self close];

    objc_release(_host);

    [super dealloc];
}

- (void)close
{
    if (_session == NULL)
        @throw [OFNotOpenException exceptionWithObject: self];

    if (_handshakeDone)
        gnutls_bye(_session, GNUTLS_SHUT_WR);

    gnutls_deinit(_session);

    if (_credentials != NULL)
        gnutls_certificate_free_credentials(_credentials);

    _session = NULL;
    _credentials = NULL;
    _handshakeDone = false;

    objc_release(_host);
    _host = nil;

    [super close];
}

- (size_t)lowlevelReadIntoBuffer: (void *)buffer length: (size_t)length
{
    if (!_handshakeDone)
        @throw [OFNotOpenException exceptionWithObject: self];

    ssize_t ret = gnutls_record_recv(_session, buffer, length);
    if (ret <= 0) {
        if (ret == 0) {
            _atEndOfStream = true;
            return 0;
        }

        /*
         * The underlying stream might have had data ready, but not enough for
         * GnuTLS to return decrypted data. This means the caller might have
         * observed the TLS stream for reading, got a ready signal and read -
         * and expects the read to succeed, not to fail with EWOULDBLOCK/EAGAIN,
         * as it was signaled ready. Therefore, return 0, as we could read 0
         * decrypted bytes, but cleared the ready signal of the underlying
         * stream.
         */
        if (ret == GNUTLS_E_INTERRUPTED || ret == GNUTLS_E_AGAIN)
            return 0;

        /* FIXME: Translate error to errNo */
        @throw [OFReadFailedException exceptionWithObject: self
                                          requestedLength: length
                                                    errNo: 0];
    }

    return ret;
}

- (size_t)lowlevelWriteBuffer: (const void *)buffer length: (size_t)length
{
    if (!_handshakeDone)
        @throw [OFNotOpenException exceptionWithObject: self];

    ssize_t ret = gnutls_record_send(_session, buffer, length);
    if (ret < 0) {
        if (ret == GNUTLS_E_INTERRUPTED || ret == GNUTLS_E_AGAIN)
            return 0;

        /* FIXME: Translate error to errNo */
        @throw [OFWriteFailedException exceptionWithObject: self
                                           requestedLength: length
                                              bytesWritten: 0
                                                     errNo: 0];
    }

    return ret;
}

- (bool)lowlevelHasDataInReadBuffer
{
    return (_underlyingStream.hasDataInReadBuffer ||
      gnutls_record_check_pending(_session) > 0);
}

- (void)of_asyncPerformHandshakeWithHost: (OFString *)host
                                  server: (bool)server
                             runLoopMode: (OFRunLoopMode)runLoopMode
{
    if (_handshakeDone)
        @throw [OFAlreadyOpenException exceptionWithObject: self];

    if (gnutls_init(&_session, (server ? GNUTLS_SERVER : GNUTLS_CLIENT) |
      GNUTLS_NONBLOCK | GNUTLS_SAFE_PADDING_CHECK) != GNUTLS_E_SUCCESS)
        @throw [OFTLSHandshakeFailedException
          exceptionWithStream: self
                         host: host
                    errorCode: OFTLSStreamErrorCodeInitializationFailed];

    gnutls_transport_set_ptr(_session, self);
    gnutls_transport_set_pull_function(_session, readFunc);
    gnutls_transport_set_push_function(_session, writeFunc);

    if (gnutls_set_default_priority(_session) != GNUTLS_E_SUCCESS ||
      gnutls_certificate_allocate_credentials(&_credentials) !=
      GNUTLS_E_SUCCESS)
        @throw [OFTLSHandshakeFailedException
          exceptionWithStream: self
                         host: host
                    errorCode: OFTLSStreamErrorCodeInitializationFailed];

    _host = [host copy];
    _server = server;

    void *pool = objc_autoreleasePoolPush();

    if (!server) {
        if (gnutls_certificate_set_x509_system_trust(_credentials) < 0 ||
          gnutls_server_name_set(_session, GNUTLS_NAME_DNS, _host.UTF8String,
          _host.UTF8StringLength) != GNUTLS_E_SUCCESS)
            @throw [OFTLSHandshakeFailedException
              exceptionWithStream: self
                             host: host
                        errorCode: OFTLSStreamErrorCodeInitializationFailed];

        if (_verifiesCertificates)
            gnutls_session_set_verify_cert(_session, _host.UTF8String, 0);
    }

    if (_certificateChain.count > 0) {
        OFMutableData *certs =
          [OFMutableData dataWithItemSize: sizeof(gnutls_x509_crt_t)
                                 capacity: _certificateChain.count];
        @try {
            for (OFX509Certificate *cert in _certificateChain) {
                OFData *certData = cert.DERRepresentation;
                if (certData.count > UINT_MAX)
                    @throw [OFOutOfRangeException exception];

                [certs increaseCountBy: 1];
                gnutls_x509_crt_t *gCert = certs.mutableLastItem;

                if (gnutls_x509_crt_init(gCert) != 0) {
                    [certs removeLastItem];

                    OFTLSStreamErrorCode errorCode =
                      OFTLSStreamErrorCodeInitializationFailed;
                    @throw [OFTLSHandshakeFailedException
                      exceptionWithStream: self
                                     host: host
                                errorCode: errorCode];
                }

                gnutls_datum_t datum = {
                    .data = (unsigned char *)certData.items,
                    .size = (unsigned int)certData.count
                };
                if (gnutls_x509_crt_import(*gCert, &datum,
                  GNUTLS_X509_FMT_DER) != 0) {
                    OFTLSStreamErrorCode errorCode =
                      OFTLSStreamErrorCodeInitializationFailed;
                    @throw [OFTLSHandshakeFailedException
                      exceptionWithStream: self
                                     host: host
                                errorCode: errorCode];
                }
            }

            if (certs.count > UINT_MAX)
                @throw [OFOutOfRangeException exception];

            OFData *privateKeyData = [self.privateKey DERRepresentation];
            if (privateKeyData.count > UINT_MAX)
                @throw [OFOutOfRangeException exception];

            gnutls_x509_privkey_t privateKey;
            if (gnutls_x509_privkey_init(&privateKey) != 0) {
                OFTLSStreamErrorCode errorCode =
                  OFTLSStreamErrorCodeInitializationFailed;
                @throw [OFTLSHandshakeFailedException
                  exceptionWithStream: self
                                 host: host
                            errorCode: errorCode];
            }

            gnutls_datum_t datum = {
                .data = (unsigned char *)privateKeyData.items,
                .size = (unsigned int)privateKeyData.count
            };
            if (gnutls_x509_privkey_import(privateKey, &datum,
              GNUTLS_X509_FMT_DER) != 0) {
                gnutls_x509_privkey_deinit(privateKey);

                OFTLSStreamErrorCode errorCode =
                  OFTLSStreamErrorCodeInitializationFailed;
                @throw [OFTLSHandshakeFailedException
                  exceptionWithStream: self
                                 host: host
                            errorCode: errorCode];
            }

            if (gnutls_certificate_set_x509_key(_credentials,
              (gnutls_x509_crt_t *)certs.items, (unsigned int)certs.count,
              privateKey) < 0) {
                gnutls_x509_privkey_deinit(privateKey);

                OFTLSStreamErrorCode errorCode =
                  OFTLSStreamErrorCodeInitializationFailed;
                @throw [OFTLSHandshakeFailedException
                  exceptionWithStream: self
                                 host: host
                            errorCode: errorCode];
            }

            gnutls_x509_privkey_deinit(privateKey);
        } @finally {
            gnutls_x509_crt_t *items = certs.mutableItems;
            size_t count = certs.count;

            for (size_t i = 0; i < count; i++)
                gnutls_x509_crt_deinit(items[i]);
        }
    }

    if (gnutls_credentials_set(_session, GNUTLS_CRD_CERTIFICATE,
      _credentials) != GNUTLS_E_SUCCESS)
        @throw [OFTLSHandshakeFailedException
          exceptionWithStream: self
                         host: host
                    errorCode: OFTLSStreamErrorCodeInitializationFailed];

    int status = gnutls_handshake(_session);
    if (status == GNUTLS_E_INTERRUPTED || status == GNUTLS_E_AGAIN) {
        if (gnutls_record_get_direction(_session) == 1)
            [_underlyingStream asyncWriteData: [OFData data]
                                  runLoopMode: runLoopMode];
        else
            [_underlyingStream asyncReadIntoBuffer: (void *)""
                                            length: 0
                                       runLoopMode: runLoopMode];

        objc_retain(_delegate);
        objc_autoreleasePoolPop(pool);
        return;
    }

    id exception = nil;
    if (status == GNUTLS_E_SUCCESS)
        _handshakeDone = true;
    else {
        OFTLSStreamErrorCode errorCode = OFTLSStreamErrorCodeUnknown;

        if (status == GNUTLS_E_CERTIFICATE_VERIFICATION_ERROR)
            errorCode = certificateStatusToErrorCode(
              gnutls_session_get_verify_cert_status(_session));

        /* FIXME: Map to better errors */
        exception = [OFTLSHandshakeFailedException
          exceptionWithStream: self
                         host: host
                    errorCode: errorCode];
    }

    if (server) {
        if ([_delegate respondsToSelector:
          @selector(streamDidPerformServerHandshake:exception:)])
            [_delegate streamDidPerformServerHandshake: self
                                             exception: exception];
    } else {
        if ([_delegate respondsToSelector:
          @selector(stream:didPerformClientHandshakeWithHost:exception:)])
            [_delegate                   stream: self
              didPerformClientHandshakeWithHost: host
                                      exception: exception];
    }

    objc_autoreleasePoolPop(pool);
}

- (void)asyncPerformClientHandshakeWithHost: (OFString *)host
                                runLoopMode: (OFRunLoopMode)runLoopMode
{
    [self of_asyncPerformHandshakeWithHost: host
                                    server: false
                               runLoopMode: runLoopMode];
}

- (void)asyncPerformServerHandshakeWithRunLoopMode: (OFRunLoopMode)runLoopMode
{
    [self of_asyncPerformHandshakeWithHost: nil
                                    server: true
                               runLoopMode: runLoopMode];
}

-      (bool)stream: (OFStream *)stream
  didReadIntoBuffer: (void *)buffer
             length: (size_t)length
          exception: (id)exception
{
    if (exception == nil) {
        int status = gnutls_handshake(_session);

        if (status == GNUTLS_E_INTERRUPTED || status == GNUTLS_E_AGAIN) {
            if (gnutls_record_get_direction(_session) == 1) {
                OFRunLoopMode runLoopMode =
                  [OFRunLoop currentRunLoop].currentMode;
                [_underlyingStream asyncWriteData: [OFData data]
                                      runLoopMode: runLoopMode];
                return false;
            } else
                return true;
        }

        if (status == GNUTLS_E_SUCCESS)
            _handshakeDone = true;
        else {
            OFTLSStreamErrorCode errorCode = OFTLSStreamErrorCodeUnknown;

            if (status == GNUTLS_E_CERTIFICATE_VERIFICATION_ERROR)
                errorCode = certificateStatusToErrorCode(
                  gnutls_session_get_verify_cert_status(_session));

            /* FIXME: Map to better errors */
            exception = [OFTLSHandshakeFailedException
              exceptionWithStream: self
                             host: _host
                        errorCode: errorCode];
        }
    }

    objc_autorelease(_delegate);

    if (_server) {
        if ([_delegate respondsToSelector:
          @selector(streamDidPerformServerHandshake:exception:)])
            [_delegate streamDidPerformServerHandshake: self
                                             exception: exception];
    } else {
        if ([_delegate respondsToSelector:
          @selector(stream:didPerformClientHandshakeWithHost:exception:)])
            [_delegate                   stream: self
              didPerformClientHandshakeWithHost: _host
                                      exception: exception];
    }

    return false;
}

- (OFData *)stream: (OFStream *)stream
      didWriteData: (OFData *)data
      bytesWritten: (size_t)bytesWritten
         exception: (id)exception
{
    if (exception == nil) {
        int status = gnutls_handshake(_session);

        if (status == GNUTLS_E_INTERRUPTED || status == GNUTLS_E_AGAIN) {
            if (gnutls_record_get_direction(_session) == 1)
                return data;
            else {
                OFRunLoopMode runLoopMode =
                  [OFRunLoop currentRunLoop].currentMode;
                [_underlyingStream asyncReadIntoBuffer: (void *)""
                                                length: 0
                                           runLoopMode: runLoopMode];
                return nil;
            }
        }

        if (status == GNUTLS_E_SUCCESS)
            _handshakeDone = true;
        else {
            OFTLSStreamErrorCode errorCode = OFTLSStreamErrorCodeUnknown;

            if (status == GNUTLS_E_CERTIFICATE_VERIFICATION_ERROR)
                errorCode = certificateStatusToErrorCode(
                  gnutls_session_get_verify_cert_status(_session));

            /* FIXME: Map to better errors */
            exception = [OFTLSHandshakeFailedException
              exceptionWithStream: self
                             host: _host
                        errorCode: errorCode];
        }
    }

    objc_autorelease(_delegate);

    if (_server) {
        if ([_delegate respondsToSelector:
          @selector(streamDidPerformServerHandshake:exception:)])
            [_delegate streamDidPerformServerHandshake: self
                                             exception: exception];
    } else {
        if ([_delegate respondsToSelector:
          @selector(stream:didPerformClientHandshakeWithHost:exception:)])
            [_delegate                   stream: self
              didPerformClientHandshakeWithHost: _host
                                      exception: exception];
    }

    return nil;
}
@end
