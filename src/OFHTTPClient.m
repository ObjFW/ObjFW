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

#define OF_HTTP_CLIENT_M

#include "config.h"

#include <errno.h>
#include <string.h>

#import "OFHTTPClient.h"
#import "OFArray.h"
#import "OFData.h"
#import "OFDate.h"
#import "OFDictionary.h"
#import "OFHTTPRequest.h"
#import "OFHTTPResponse.h"
#import "OFIRI.h"
#import "OFKernelEventObserver.h"
#import "OFNumber.h"
#import "OFRunLoop.h"
#import "OFString.h"
#import "OFTCPSocket.h"
#import "OFTLSStream.h"
#import "OFTimer.h"

#import "OFAlreadyOpenException.h"
#import "OFHTTPRequestFailedException.h"
#import "OFInvalidArgumentException.h"
#import "OFInvalidEncodingException.h"
#import "OFInvalidFormatException.h"
#import "OFInvalidServerResponseException.h"
#import "OFNotImplementedException.h"
#import "OFNotOpenException.h"
#import "OFOutOfMemoryException.h"
#import "OFOutOfRangeException.h"
#import "OFTruncatedDataException.h"
#import "OFUnsupportedProtocolException.h"
#import "OFUnsupportedVersionException.h"
#import "OFWriteFailedException.h"

static const OFRunLoopMode HTTPClientRunLoopMode = @"OFHTTPClientRunLoopMode";
static const unsigned int defaultRedirects = 10;
static const size_t maxStringReadLength = 10240;

OF_DIRECT_MEMBERS
@interface OFHTTPClientRequestHandler: OFObject <OFTCPSocketDelegate,
  OFTLSStreamDelegate>
{
@public
    OFHTTPClient *_client;
    OFHTTPRequest *_request;
    unsigned int _redirects;
    bool _firstLine;
    OFString *_version;
    unsigned short _statusCode;
    OFMutableDictionary OF_GENERIC(OFString *, OFString *) *_serverHeaders;
}

- (instancetype)initWithClient: (OFHTTPClient *)client
                       request: (OFHTTPRequest *)request
                     redirects: (unsigned int)redirects;
- (void)startWithRunLoopMode: (OFRunLoopMode)runLoopMode;
- (void)closeAndReconnectWithRunLoopMode: (OFRunLoopMode)runLoopMode;
@end

OF_DIRECT_MEMBERS
@interface OFHTTPClientRequestBodyStream: OFStream <OFReadyForWritingObserving>
{
    OFHTTPClientRequestHandler *_handler;
    OFStream *_stream;
    unsigned long long _toWrite;
    bool _chunked;
    bool _atEndOfStream;
}

- (instancetype)initWithHandler: (OFHTTPClientRequestHandler *)handler
                         stream: (OFStream *)stream
                        toWrite: (unsigned long long)toWrite
                        chunked: (bool)chunked;
@end

OF_DIRECT_MEMBERS
@interface OFHTTPClientResponse: OFHTTPResponse <OFReadyForReadingObserving>
{
    OFStream *_stream;
    bool _hasContentLength, _chunked, _keepAlive;
    bool _atEndOfStream, _setAtEndOfStream;
    long long _toRead;
}

@property (nonatomic, setter=of_setKeepAlive:) bool of_keepAlive;

- (instancetype)initWithStream: (OFStream *)stream;
@end

OF_DIRECT_MEMBERS
@interface OFHTTPClientPerformDelegate: OFObject <OFHTTPClientDelegate>
{
@public
    bool _done;
    OFObject <OFHTTPClientDelegate> *_delegate;
    OFHTTPResponse *_response;
    id _exception;
}

- (instancetype)initWithDelegate: (OFObject <OFHTTPClientDelegate> *)delegate;
@end

static OFArray OF_GENERIC(OFString *) *
parseTransferEncoding(OFDictionary OF_GENERIC(OFString *, OFString *) *headers)
{
    OFString *transferEncoding =
      [[headers objectForKey: @"Transfer-Encoding"] lowercaseString];
    OFArray OF_GENERIC(OFString *) *components =
      [transferEncoding componentsSeparatedByString: @","];
    OFMutableArray OF_GENERIC(OFString *) *ret =
      [OFMutableArray arrayWithCapacity: components.count];

    for (OFString *component in components)
        [ret addObject: component.stringByDeletingEnclosingWhitespaces];

    [ret makeImmutable];

    return ret;
}

static OFString *
constructRequestString(OFHTTPRequest *request)
{
    void *pool = objc_autoreleasePoolPush();
    OFHTTPRequestMethod method = request.method;
    OFIRI *URI = request.IRI.IRIByAddingPercentEncodingForUnicodeCharacters;

    OFString *path;
    if (URI.path.length > 0)
        path = URI.percentEncodedPath;
    else
        path = @"/";

    OFMutableString *requestString = [OFMutableString stringWithFormat:
      @"%@ %@", OFHTTPRequestMethodString(method), path];

    if (URI.query != nil) {
        [requestString appendString: @"?"];
        [requestString appendString: URI.percentEncodedQuery];
    }

    [requestString appendString: @" HTTP/"];
    [requestString appendString: request.protocolVersionString];
    [requestString appendString: @"\r\n"];

    OFMutableDictionary OF_GENERIC(OFString *, OFString *) *headers =
      objc_autorelease([request.headers mutableCopy]);
    if (headers == nil)
        headers = [OFMutableDictionary dictionary];

    if ([headers objectForKey: @"Host"] == nil) {
        OFNumber *port = URI.port;

        if (port != nil) {
            OFString *host = [OFString stringWithFormat: @"%@:%@",
              URI.percentEncodedHost, port];

            [headers setObject: host forKey: @"Host"];
        } else
            [headers setObject: URI.percentEncodedHost forKey: @"Host"];
    }

    OFString *user = URI.user, *password = URI.password;
    if ((user.length > 0 || password.length > 0) &&
      [headers objectForKey: @"Authorization"] == nil) {
        OFMutableData *authorizationData = [OFMutableData data];
        [authorizationData addItems: user.UTF8String
                              count: user.UTF8StringLength];
        [authorizationData addItem: ":"];
        [authorizationData addItems: password.UTF8String
                              count: password.UTF8StringLength];

        OFString *authorization = [OFString stringWithFormat: @"Basic %@",
          authorizationData.stringByBase64Encoding];
        [headers setObject: authorization forKey: @"Authorization"];
    }

    if ([headers objectForKey: @"User-Agent"] == nil)
        [headers setObject: @"OFHTTPClient (ObjFW's HTTP client class "
                            @"<https://objfw.nil.im>)"
                    forKey: @"User-Agent"];

    if (request.protocolVersion.major == 1 &&
      request.protocolVersion.minor == 0 &&
      [headers objectForKey: @"Connection"] == nil)
        [headers setObject: @"keep-alive" forKey: @"Connection"];

    OFData *requestBody = request.body;
    if (requestBody != nil) {
        OFString *contentLength = [OFString stringWithFormat: @"%llu",
          requestBody.count * requestBody.itemSize];

        [headers setObject: contentLength forKey: @"Content-Length"];
        [headers removeObjectForKey: @"Transfer-Encoding"];
    }

    bool hasContentLength = ([headers objectForKey: @"Content-Length"] != nil);
    bool chunked = [parseTransferEncoding(headers) containsObject: @"chunked"];

    if ((hasContentLength || chunked) &&
      [headers objectForKey: @"Content-Type"] == nil)
        [headers setObject: @"application/x-www-form-urlencoded; charset=UTF-8"
                    forKey: @"Content-Type"];

    OFCharacterSet *newlineCharacterSet = [OFCharacterSet newlineCharacterSet];

    OFEnumerator *keyEnumerator = [headers keyEnumerator];
    OFEnumerator *objectEnumerator = [headers objectEnumerator];
    OFString *key, *object;
    while ((key = [keyEnumerator nextObject]) != nil &&
      (object = [objectEnumerator nextObject]) != nil) {
        if ([key rangeOfCharacterFromSet: newlineCharacterSet].location !=
          OFNotFound || [object rangeOfCharacterFromSet: newlineCharacterSet]
          .location != OFNotFound)
            @throw [OFInvalidArgumentException exception];

        [requestString appendFormat: @"%@: %@\r\n", key, object];
    }

    [requestString appendString: @"\r\n"];

    objc_retain(requestString);

    objc_autoreleasePoolPop(pool);

    return objc_autoreleaseReturnValue(requestString);
}

static OF_INLINE void
normalizeKey(char *str_)
{
    unsigned char *str = (unsigned char *)str_;
    bool firstLetter = true;

    while (*str != '\0') {
        if (!OFASCIIIsAlpha(*str)) {
            firstLetter = true;
            str++;
            continue;
        }

        *str = (firstLetter ? OFASCIIToUpper(*str) : OFASCIIToLower(*str));

        firstLetter = false;
        str++;
    }
}

static bool
defaultShouldFollow(OFHTTPRequestMethod method, unsigned short statusCode)
{
    bool follow;

    /*
     * 301, 302 and 307 should only redirect with user confirmation if the
     * request method is not GET or HEAD. Asking the delegate and getting true
     * returned is considered user confirmation.
     */
    if (method == OFHTTPRequestMethodGet || method == OFHTTPRequestMethodHead)
        follow = true;
    /* 303 should always be redirected and converted to a GET request. */
    else if (statusCode == 303)
        follow = true;
    else
        follow = false;

    return follow;
}

@implementation OFHTTPClientRequestHandler
- (instancetype)initWithClient: (OFHTTPClient *)client
                       request: (OFHTTPRequest *)request
                     redirects: (unsigned int)redirects
{
    self = [super init];

    @try {
        _client = objc_retain(client);
        _request = objc_retain(request);
        _redirects = redirects;
        _serverHeaders = [[OFMutableDictionary alloc] init];
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    objc_release(_client);
    objc_release(_request);
    objc_release(_version);
    objc_release(_serverHeaders);

    [super dealloc];
}

- (void)raiseException: (id)exception
{
    [_client close];
    _client->_inProgress = false;

    [_client->_delegate client: _client
             didPerformRequest: _request
                      response: nil
                     exception: exception];
}

- (void)createResponseWithStreamOrThrow: (OFStream *)stream
{
    OFIRI *IRI = _request.IRI;
    OFRunLoop *runLoop = [OFRunLoop currentRunLoop];

    OFHTTPClientResponse *response = objc_autorelease(
      [[OFHTTPClientResponse alloc] initWithStream: stream]);
    response.protocolVersionString = _version;
    response.statusCode = _statusCode;
    response.headers = _serverHeaders;

    OFString *connectionHeader = [_serverHeaders objectForKey: @"Connection"];
    bool keepAlive;
    if ([_version isEqual: @"1.1"]) {
        if (connectionHeader != nil)
            keepAlive = ([connectionHeader caseInsensitiveCompare: @"close"] !=
              OFOrderedSame);
        else
            keepAlive = true;
    } else {
        if (connectionHeader != nil)
            keepAlive = ([connectionHeader caseInsensitiveCompare:
              @"keep-alive"] == OFOrderedSame);
        else
            keepAlive = false;
    }

    if (keepAlive) {
        response.of_keepAlive = true;

        _client->_stream = objc_retain(stream);
        _client->_lastIRI = [IRI copy];
        _client->_lastWasHEAD = (_request.method == OFHTTPRequestMethodHead);
        _client->_lastResponse = objc_retain(response);
    }

    OFString *location;
    if (_redirects > 0 && (_statusCode == 301 || _statusCode == 302 ||
      _statusCode == 303 || _statusCode == 307) &&
      (location = [_serverHeaders objectForKey: @"Location"]) != nil) {
        OFIRI *newIRI = [OFIRI IRIWithString: location relativeToIRI: IRI];
        OFString *newIRIScheme = newIRI.scheme;

        bool follow = true;

        if (![newIRIScheme isEqual: @"http"] &&
          ![newIRIScheme isEqual: @"https"])
            follow = false;

        if (!_client->_allowsInsecureRedirects &&
          [IRI.scheme isEqual: @"https"] && [newIRIScheme isEqual: @"http"])
            follow = false;

        if (follow && [_client->_delegate respondsToSelector: @selector(
          client:shouldFollowRedirectToIRI:statusCode:request:response:)])
            follow = [_client->_delegate client: _client
                      shouldFollowRedirectToIRI: newIRI
                                     statusCode: _statusCode
                                        request: _request
                                       response: response];
        else if (follow)
            follow = defaultShouldFollow(_request.method, _statusCode);

        if (follow) {
            OFDictionary OF_GENERIC(OFString *, OFString *) *headers =
              _request.headers;
            OFHTTPRequest *newRequest = objc_autorelease([_request copy]);
            OFMutableDictionary *newHeaders =
              objc_autorelease([headers mutableCopy]);

            if (![newIRI.scheme isEqual: IRI.scheme] ||
              (newIRI.host != IRI.host && ![newIRI.host isEqual: IRI.host]) ||
              (newIRI.port != IRI.port && ![newIRI.port isEqual: IRI.port])) {
                [newHeaders removeObjectForKey: @"Host"];
                [newHeaders removeObjectForKey: @"Authorization"];
            }

            /*
             * 303 means the request should be converted to a GET request
             * before redirection. This also means stripping the entity of the
             * request.
             */
            if (_statusCode == 303) {
                for (OFString *key in headers)
                    if ([key hasPrefix: @"Content-"] ||
                      [key hasPrefix: @"Transfer-"])
                        [newHeaders removeObjectForKey: key];

                newRequest.method = OFHTTPRequestMethodGet;
            }

            newRequest.IRI = newIRI;
            newRequest.headers = newHeaders;

            _client->_inProgress = false;

            [_client asyncPerformRequest: newRequest
                               redirects: _redirects - 1
                             runLoopMode: runLoop.currentMode];
            return;
        }
    }

    _client->_inProgress = false;

    id exception = nil;
    if (_statusCode / 100 != 2)
        exception = [OFHTTPRequestFailedException
          exceptionWithRequest: _request
                      response: response];

    OFTimer *timer = [OFTimer timerWithTimeInterval: 0
                                             target: _client->_delegate
                                           selector: @selector(client:
                                                       didPerformRequest:
                                                       response:exception:)
                                             object: _client
                                             object: _request
                                             object: response
                                             object: exception
                                            repeats: false];
    [runLoop addTimer: timer forMode: runLoop.currentMode];
}

- (void)createResponseWithStream: (OFStream *)stream
{
    @try {
        [self createResponseWithStreamOrThrow: stream];
    } @catch (id e) {
        [self raiseException: e];
    }
}

- (bool)handleFirstLine: (OFString *)line
{
    /*
     * It's possible that the write succeeds on a connection that is
     * keep-alive, but the connection has already been closed by the remote end
     * due to a timeout. In this case, we need to reconnect.
     */
    if (line == nil) {
        [self closeAndReconnectWithRunLoopMode:
          [OFRunLoop currentRunLoop].currentMode];
        return false;
    }

    if (![line hasPrefix: @"HTTP/"] || line.length < 9 ||
      [line characterAtIndex: 8] != ' ')
        @throw [OFInvalidServerResponseException exception];

    _version = [[line substringWithRange: OFMakeRange(5, 3)] copy];
    if (![_version isEqual: @"1.0"] && ![_version isEqual: @"1.1"])
        @throw [OFUnsupportedVersionException exceptionWithVersion: _version];

    @try {
        _statusCode = [line substringWithRange: OFMakeRange(9, 3)]
          .unsignedShortValue;
    } @catch (OFOutOfRangeException *e) {
        @throw [OFInvalidServerResponseException exception];
    }

    if (_statusCode > 599)
        @throw [OFInvalidServerResponseException exception];

    return true;
}

- (bool)handleServerHeader: (OFString *)line stream: (OFStream *)stream
{
    if (line == nil)
        @throw [OFInvalidServerResponseException exception];

    if (line.length == 0) {
        OFRunLoop *runLoop = [OFRunLoop currentRunLoop];

        [_serverHeaders makeImmutable];

        /*
         * Validate the headers before we pass them to the delegate. We perform
         * the same validation later on when creating the response, but we
         * already want to detect and report the invalid server response
         * earlier.
         */
        OFString *contentLengthString =
          [_serverHeaders objectForKey: @"Content-Length"];
        if (contentLengthString != nil) {
            bool chunked = [parseTransferEncoding(_serverHeaders)
              containsObject: @"chunked"];

            if (chunked)
                @throw [OFInvalidServerResponseException exception];

            @try {
                [contentLengthString unsignedLongLongValue];
            } @catch (OFInvalidFormatException *e) {
                @throw [OFInvalidServerResponseException exception];
            } @catch (OFOutOfRangeException *e) {
                @throw [OFInvalidServerResponseException exception];
            }
        }

        if ([_client->_delegate respondsToSelector:
          @selector(client:didReceiveHeaders:statusCode:request:)])
            [_client->_delegate client: _client
                     didReceiveHeaders: _serverHeaders
                            statusCode: _statusCode
                               request: _request];

        stream.delegate = nil;

        OFTimer *timer = [OFTimer
          timerWithTimeInterval: 0
                         target: self
                       selector: @selector(createResponseWithStream:)
                         object: stream
                        repeats: false];
        [runLoop addTimer: timer forMode: runLoop.currentMode];

        return false;
    }

    const char *lineC = line.UTF8String;
    const char *tmp = strchr(lineC, ':');
    if (tmp == NULL)
        @throw [OFInvalidServerResponseException exception];

    char *keyC = OFAllocMemory(tmp - lineC + 1, 1);
    OFCopyMemory(keyC, lineC, tmp - lineC);
    keyC[tmp - lineC] = '\0';
    normalizeKey(keyC);

    OFString *key;
    @try {
        key = [OFString stringWithUTF8StringNoCopy: keyC freeWhenDone: true];
    } @catch (id e) {
        OFFreeMemory(keyC);
        @throw e;
    }

    do {
        tmp++;
    } while (*tmp == ' ');

    OFString *value = [OFString stringWithUTF8String: tmp];

    OFString *old = [_serverHeaders objectForKey: key];
    if (old != nil)
        value = [old stringByAppendingFormat: @",%@", value];

    [_serverHeaders setObject: value forKey: key];

    return true;
}

- (bool)stream: (OFStream *)stream
   didReadLine: (OFString *)line
     exception: (id)exception
{
    if (exception != nil) {
        if ([exception isKindOfClass: [OFInvalidEncodingException class]])
            exception = [OFInvalidServerResponseException exception];

        [self raiseException: exception];
        return false;
    }

    bool ret;
    @try {
        if (_firstLine) {
            _firstLine = false;
            ret = [self handleFirstLine: line];
        } else
            ret = [self handleServerHeader: line stream: stream];
    } @catch (id e) {
        [self raiseException: e];
        ret = false;
    }

    return ret;
}

- (OFString *)stream: (OFStream *)stream
      didWriteString: (OFString *)string
            encoding: (OFStringEncoding)encoding
        bytesWritten: (size_t)bytesWritten
           exception: (id)exception
{
    if (exception != nil) {
        if ([exception isKindOfClass: [OFWriteFailedException class]] &&
          ([exception errNo] == ECONNRESET || [exception errNo] == EPIPE)) {
            /* In case a keep-alive connection timed out */
            [self closeAndReconnectWithRunLoopMode:
              [OFRunLoop currentRunLoop].currentMode];
            return nil;
        }

        [self raiseException: exception];
        return nil;
    }

    _firstLine = true;

    OFDictionary OF_GENERIC(OFString *, OFString *) *headers = _request.headers;
    OFData *body = _request.body;

    OFString *contentLength = [headers objectForKey: @"Content-Length"];
    bool chunked = (body == nil ? false :
      [parseTransferEncoding(headers) containsObject: @"chunked"]);

    if (body != nil || contentLength != nil || chunked) {
        unsigned long long toWrite = 0;
        if (body != nil)
            toWrite = body.count * body.itemSize;
        else if (contentLength != nil) {
            if (chunked)
                @throw [OFInvalidArgumentException exception];

            toWrite = contentLength.unsignedLongLongValue;
        } else if (!chunked)
            @throw [OFInvalidArgumentException exception];

        stream.delegate = nil;
        OFStream *requestBody = objc_autorelease(
          [[OFHTTPClientRequestBodyStream alloc] initWithHandler: self
                                                          stream: stream
                                                         toWrite: toWrite
                                                         chunked: chunked]);

        if (_request.body != nil) {
            OFRunLoop *runLoop = [OFRunLoop currentRunLoop];
            OFRunLoopMode runLoopMode = runLoop.currentMode;
            OFTimer *timer = [OFTimer
              timerWithTimeInterval: 0
                             target: requestBody
                           selector: @selector(asyncWriteData:runLoopMode:)
                             object: _request.body
                             object: runLoopMode
                            repeats: false];
            [runLoop addTimer: timer forMode: runLoopMode];
        } else if ([_client->_delegate respondsToSelector:
          @selector(client:wantsRequestBody:request:)])
            [_client->_delegate client: _client
                      wantsRequestBody: requestBody
                               request: _request];
    } else {
        OFRunLoopMode runLoopMode = [OFRunLoop currentRunLoop].currentMode;
        [stream asyncReadLineWithEncoding: stream.encoding
                              runLoopMode: runLoopMode];
    }

    return nil;
}

- (void)handleStream: (OFStream *)stream
{
    /*
     * As a work around for a bug with split packets in lighttpd when using
     * HTTPS, we construct the complete request in a buffer string and then
     * send it all at once.
     *
     * We do not use the stream's write buffer in case we need to resend the
     * entire request (e.g. in case a keep-alive connection timed out).
     */

    @try {
        OFRunLoopMode runLoopMode = [OFRunLoop currentRunLoop].currentMode;

        [stream setMaxStringReadLength: maxStringReadLength];
        [stream asyncWriteString: constructRequestString(_request)
                        encoding: stream.encoding
                     runLoopMode: runLoopMode];
    } @catch (id e) {
        [self raiseException: e];
        return;
    }
}

-     (void)socket: (OFTCPSocket *)sock
  didConnectToHost: (OFString *)host
              port: (uint16_t)port
         exception: (id)exception
{
    if (exception != nil) {
        [self raiseException: exception];
        return;
    }

    if ([_client->_delegate respondsToSelector:
      @selector(client:didCreateTCPSocket:request:)])
        [_client->_delegate client: _client
                didCreateTCPSocket: sock
                           request: _request];

    OFRunLoop *runLoop = [OFRunLoop currentRunLoop];

    if ([_request.IRI.scheme isEqual: @"https"]) {
        OFTLSStream *stream;
        @try {
            stream = [OFTLSStream streamWithStream: sock];
        } @catch (OFNotImplementedException *e) {
            [self raiseException:
              [OFUnsupportedProtocolException exceptionWithIRI: _request.IRI]];
            return;
        }

        stream.certificateChain = _request.certificateChain;
        stream.privateKey = _request.privateKey;

        if ([_client->_delegate respondsToSelector:
          @selector(client:didCreateTLSStream:request:)])
            [_client->_delegate client: _client
                    didCreateTLSStream: stream
                               request: _request];

        stream.delegate = self;

        OFString *TLSHost = _request.IRI
          .IRIByAddingPercentEncodingForUnicodeCharacters.host;
        [stream asyncPerformClientHandshakeWithHost: TLSHost
                                        runLoopMode: runLoop.currentMode];
    } else {
        sock.delegate = self;

        OFTimer *timer =
          [OFTimer timerWithTimeInterval: 0
                                  target: self
                                selector: @selector(handleStream:)
                                  object: sock
                                 repeats: false];
        [runLoop addTimer: timer forMode: runLoop.currentMode];
    }
}

-                      (void)stream: (OFTLSStream *)stream
  didPerformClientHandshakeWithHost: (OFString *)host
                          exception: (id)exception
{
    if (exception != nil) {
        [self raiseException: exception];
        return;
    }

    OFRunLoop *runLoop = [OFRunLoop currentRunLoop];
    OFTimer *timer = [OFTimer timerWithTimeInterval: 0
                                             target: self
                                           selector: @selector(handleStream:)
                                             object: stream
                                            repeats: false];
    [runLoop addTimer: timer forMode: runLoop.currentMode];
}

- (void)startWithRunLoopMode: (OFRunLoopMode)runLoopMode
{
    OFIRI *IRI = _request.IRI;

    /* Can we reuse the last socket? */
    if (_client->_stream != nil && !_client->_stream.atEndOfStream &&
      _client->_lastResponse.of_keepAlive &&
      [_client->_lastIRI.scheme isEqual: IRI.scheme] &&
      [_client->_lastIRI.host isEqual: IRI.host] &&
      (_client->_lastIRI.port == IRI.port ||
      [_client->_lastIRI.port isEqual: IRI.port]) &&
      (_client->_lastWasHEAD || _client->_lastResponse.atEndOfStream)) {
        /*
         * Set _stream to nil, so that in case of an error it won't be reused.
         * If everything is successful, we set _stream again at the end.
         */
        OFStream *stream = objc_autorelease(_client->_stream);
        _client->_stream = nil;

        objc_release(_client->_lastIRI);
        _client->_lastIRI = nil;

        objc_release(_client->_lastResponse);
        _client->_lastResponse = nil;

        stream.delegate = self;

        OFTimer *timer =
          [OFTimer timerWithTimeInterval: 0
                                  target: self
                                selector: @selector(handleStream:)
                                  object: stream
                                 repeats: false];
        [[OFRunLoop currentRunLoop] addTimer: timer forMode: runLoopMode];
    } else
        [self closeAndReconnectWithRunLoopMode: runLoopMode];
}

- (void)closeAndReconnectWithRunLoopMode: (OFRunLoopMode)runLoopMode
{
    @try {
        OFIRI *URI =
          _request.IRI.IRIByAddingPercentEncodingForUnicodeCharacters;

        [_client close];

        OFTCPSocket *sock = [OFTCPSocket socket];
        sock.allowsIPv4 = _client.allowsIPv4;
        sock.allowsIPv6 = _client.allowsIPv6;
        sock.allowsMPTCP = _client.allowsMPTCP;

        uint16_t port;
        if ([URI.scheme isEqual: @"https"])
            port = 443;
        else
            port = 80;

        OFNumber *URIPort = URI.port;
        if (URIPort != nil)
            port = URIPort.unsignedShortValue;

        sock.delegate = self;
        [sock asyncConnectToHost: URI.host port: port runLoopMode: runLoopMode];
    } @catch (id e) {
        [self raiseException: e];
    }
}
@end

@implementation OFHTTPClientRequestBodyStream
- (instancetype)initWithHandler: (OFHTTPClientRequestHandler *)handler
                         stream: (OFStream *)stream
                        toWrite: (unsigned long long)toWrite
                        chunked: (bool)chunked
{
    self = [super init];

    @try {
        _handler = objc_retain(handler);
        _stream = objc_retain(stream);
        _toWrite = toWrite;
        _chunked = chunked;
    } @catch (id e) {
        objc_release(self);
        @throw e;
    }

    return self;
}

- (void)dealloc
{
    if (_stream != nil)
        [self close];

    objc_release(_handler);

    [super dealloc];
}

- (size_t)lowlevelWriteBuffer: (const void *)buffer length: (size_t)length
{
    /* TODO: Use non-blocking writes */

    if (_stream == nil)
        @throw [OFNotOpenException exceptionWithObject: self];

    /*
     * We must not send a chunk of size 0, as that would end the body. We
     * always ignore writing 0 bytes to still allow writing 0 bytes after the
     * end of stream.
     */
    if (length == 0)
        return 0;

    if (_atEndOfStream)
        @throw [OFWriteFailedException exceptionWithObject: self
                                           requestedLength: length
                                              bytesWritten: 0
                                                     errNo: ENOTCONN];

    if (_chunked)
        [_stream writeFormat: @"%zX\r\n", length];
    else if (length > _toWrite)
        @throw [OFOutOfRangeException exception];

    [_stream writeBuffer: buffer length: length];
    if (_chunked)
        [_stream writeString: @"\r\n"];

    if (!_chunked) {
        _toWrite -= length;

        if (_toWrite == 0)
            _atEndOfStream = true;
    }

    return length;
}

- (bool)lowlevelIsAtEndOfStream
{
    return _atEndOfStream;
}

- (void)close
{
    if (_stream == nil)
        @throw [OFNotOpenException exceptionWithObject: self];

    if (_chunked)
        [_stream writeString: @"0\r\n\r\n"];
    else if (_toWrite > 0)
        @throw [OFTruncatedDataException exception];

    _stream.delegate = _handler;
    [_stream asyncReadLineWithEncoding: _stream.encoding
                           runLoopMode: [OFRunLoop currentRunLoop].currentMode];

    objc_release(_stream);
    _stream = nil;

    [super close];
}

- (int)fileDescriptorForWriting
{
    return ((OFStream <OFReadyForWritingObserving> *)_stream)
      .fileDescriptorForWriting;
}
@end

@implementation OFHTTPClientResponse
@synthesize of_keepAlive = _keepAlive;

- (instancetype)initWithStream: (OFStream *)stream
{
    self = [super init];

    _stream = objc_retain(stream);

    return self;
}

- (void)dealloc
{
    if (_stream != nil)
        [self close];

    [super dealloc];
}

- (void)setHeaders: (OFDictionary *)headers
{
    super.headers = headers;

    _chunked = [parseTransferEncoding(headers) containsObject: @"chunked"];

    OFString *contentLength = [headers objectForKey: @"Content-Length"];
    if (contentLength != nil) {
        if (_chunked)
            @throw [OFInvalidServerResponseException exception];

        _hasContentLength = true;

        @try {
            unsigned long long toRead = contentLength.unsignedLongLongValue;

            if (toRead > LLONG_MAX)
                @throw [OFOutOfRangeException exception];

            _toRead = (long long)toRead;
        } @catch (OFInvalidFormatException *e) {
            @throw [OFInvalidServerResponseException exception];
        }
    }
}

- (size_t)lowlevelReadIntoBuffer: (void *)buffer length: (size_t)length
{
    if (_stream == nil)
        @throw [OFNotOpenException exceptionWithObject: self];

    if (!_hasContentLength && !_chunked)
        return [_stream readIntoBuffer: buffer length: length];

    if (_atEndOfStream)
        return 0;

    if (_stream.atEndOfStream)
        @throw [OFTruncatedDataException exception];

    /* Content-Length */
    if (!_chunked) {
        if (length > (unsigned long long)_toRead)
            length = (size_t)_toRead;

        size_t ret = [_stream readIntoBuffer: buffer length: length];
        if (ret > length)
            @throw [OFOutOfRangeException exception];

        _toRead -= ret;

        if (_toRead == 0)
            _atEndOfStream = true;

        return ret;
    }

    /* Chunked */
    if (_toRead == -2) {
        char tmp[2];

        switch ([_stream readIntoBuffer: tmp length: 2]) {
        case 2:
            _toRead++;
            if (tmp[1] != '\n')
                @throw [OFInvalidServerResponseException exception];
        case 1:
            _toRead++;
            if (tmp[0] != '\r')
                @throw [OFInvalidServerResponseException exception];
        }

        if (_setAtEndOfStream && _toRead == 0)
            _atEndOfStream = true;

        return 0;
    } else if (_toRead == -1) {
        char tmp;
        if ([_stream readIntoBuffer: &tmp length: 1] == 1) {
            _toRead++;
            if (tmp != '\n')
                @throw [OFInvalidServerResponseException exception];
        }

        if (_setAtEndOfStream && _toRead == 0)
            _atEndOfStream = true;

        return 0;
    } else if (_toRead > 0) {
        if (length > (unsigned long long)_toRead)
            length = (size_t)_toRead;

        length = [_stream readIntoBuffer: buffer length: length];

        _toRead -= length;
        if (_toRead == 0)
            _toRead = -2;

        return length;
    } else {
        void *pool = objc_autoreleasePoolPush();

        OFString *line;
        @try {
            line = [_stream tryReadLine];
        } @catch (OFInvalidEncodingException *e) {
            @throw [OFInvalidServerResponseException exception];
        }

        if (line == nil)
            return 0;

        size_t pos = [line rangeOfString: @";"].location;
        if (pos != OFNotFound)
            line = [line substringToIndex: pos];

        if (line.length < 1) {
            /*
             * We have read the empty string because the stream is at end of
             * stream.
             */
            if (_stream.atEndOfStream && pos == OFNotFound)
                @throw [OFTruncatedDataException exception];
            else
                @throw [OFInvalidServerResponseException exception];
        }

        @try {
            unsigned long long toRead =
              [line unsignedLongLongValueWithBase: 16];

            if (toRead > LLONG_MAX)
                @throw [OFOutOfRangeException exception];

            _toRead = (long long)toRead;
        } @catch (OFInvalidFormatException *e) {
            @throw [OFInvalidServerResponseException exception];
        }

        if (_toRead == 0) {
            _setAtEndOfStream = true;
            _toRead = -2;
        }

        objc_autoreleasePoolPop(pool);

        return 0;
    }
}

- (bool)lowlevelIsAtEndOfStream
{
    if (_stream == nil)
        @throw [OFNotOpenException exceptionWithObject: self];

    if (!_hasContentLength && !_chunked)
        return _stream.atEndOfStream;

    return _atEndOfStream;
}

- (int)fileDescriptorForReading
{
    if (_stream == nil)
        return -1;

    return ((OFStream <OFReadyForReadingObserving> *)_stream)
      .fileDescriptorForReading;
}

- (bool)lowlevelHasDataInReadBuffer
{
    return _stream.hasDataInReadBuffer;
}

- (void)close
{
    if (_stream == nil)
        @throw [OFNotOpenException exceptionWithObject: self];

    _atEndOfStream = false;

    objc_release(_stream);
    _stream = nil;

    [super close];
}
@end

@implementation OFHTTPClientPerformDelegate
- (instancetype)initWithDelegate: (OFObject <OFHTTPClientDelegate> *)delegate
{
    self = [super init];

    _delegate = delegate;

    return self;
}

- (void)dealloc
{
    objc_release(_response);
    objc_release(_exception);

    [super dealloc];
}

-      (void)client: (OFHTTPClient *)client
  didPerformRequest: (OFHTTPRequest *)request
           response: (OFHTTPResponse *)response
          exception: (id)exception
{
    [_delegate   client: client
      didPerformRequest: request
               response: response
              exception: exception];

    _done = true;
    _response = objc_retain(response);
    _exception = objc_retain(exception);
}

-       (void)client: (OFHTTPClient *)client
  didCreateTCPSocket: (OFTCPSocket *)TCPSocket
             request: (OFHTTPRequest *)request
{
    if ([_delegate respondsToSelector:
      @selector(client:didCreateTCPSocket:request:)])
        [_delegate    client: client
          didCreateTCPSocket: TCPSocket
                     request: request];
}

-       (void)client: (OFHTTPClient *)client
  didCreateTLSStream: (OFTLSStream *)TLSStream
             request: (OFHTTPRequest *)request
{
    if ([_delegate respondsToSelector:
      @selector(client:didCreateTLSStream:request:)])
        [_delegate    client: client
          didCreateTLSStream: TLSStream
                     request: request];
}

-     (void)client: (OFHTTPClient *)client
  wantsRequestBody: (OFStream *)body
           request: (OFHTTPRequest *)request
{
    if ([_delegate respondsToSelector:
      @selector(client:wantsRequestBody:request:)])
        [_delegate client: client wantsRequestBody: body request: request];
}

-      (void)client: (OFHTTPClient *)client
  didReceiveHeaders: (OFDictionary OF_GENERIC(OFString *, OFString *) *)headers
         statusCode: (unsigned short)statusCode
            request: (OFHTTPRequest *)request
{
    if ([_delegate respondsToSelector:
      @selector(client:didReceiveHeaders:statusCode:request:)])
        [_delegate   client: client
          didReceiveHeaders: headers
                 statusCode: statusCode
                    request: request];
}

-              (bool)client: (OFHTTPClient *)client
  shouldFollowRedirectToIRI: (OFIRI *)IRI
                 statusCode: (unsigned short)statusCode
                    request: (OFHTTPRequest *)request
                   response: (OFHTTPResponse *)response
{
    if ([_delegate respondsToSelector:
      @selector(client:shouldFollowRedirectToIRI:statusCode:request:response:)])
        return [_delegate    client: client
          shouldFollowRedirectToIRI: IRI
                         statusCode: statusCode
                            request: request
                           response: response];
    else
        return defaultShouldFollow(request.method, statusCode);
}
@end

@implementation OFHTTPClient
@synthesize delegate = _delegate, allowsIPv4 = _allowsIPv4;
@synthesize allowsIPv6 = _allowsIPv6, allowsMPTCP = _allowsMPTCP;
@synthesize allowsInsecureRedirects = _allowsInsecureRedirects;

+ (instancetype)client
{
    return objc_autoreleaseReturnValue([[self alloc] init]);
}

- (instancetype)init
{
    self = [super init];

    _allowsIPv4 = true;
#ifdef OF_HAVE_IPV6
    _allowsIPv6 = true;
#endif
    _allowsMPTCP = true;

    return self;
}

- (void)dealloc
{
    [self close];

    [super dealloc];
}

- (OFHTTPResponse *)performRequest: (OFHTTPRequest *)request
{
    return [self performRequest: request redirects: defaultRedirects];
}

- (OFHTTPResponse *)performRequest: (OFHTTPRequest *)request
                         redirects: (unsigned int)redirects
{
    void *pool = objc_autoreleasePoolPush();
    OFHTTPClientPerformDelegate *performDelegate = objc_autorelease(
      [[OFHTTPClientPerformDelegate alloc] initWithDelegate: _delegate]);
    OFRunLoop *runLoop = [OFRunLoop currentRunLoop];

    _delegate = performDelegate;
    @try {
        [self asyncPerformRequest: request
                        redirects: redirects
                      runLoopMode: HTTPClientRunLoopMode];

        while (!performDelegate->_done)
            [runLoop runMode: HTTPClientRunLoopMode beforeDate: nil];

        /* Cleanup */
        [runLoop runMode: HTTPClientRunLoopMode beforeDate: [OFDate date]];
    } @finally {
        _delegate = performDelegate->_delegate;
    }

    if (performDelegate->_exception != nil)
        @throw performDelegate->_exception;

    OFHTTPResponse *response = objc_retain(performDelegate->_response);

    objc_autoreleasePoolPop(pool);

    return objc_autoreleaseReturnValue(response);
}

- (void)asyncPerformRequest: (OFHTTPRequest *)request
{
    [self asyncPerformRequest: request
                    redirects: defaultRedirects
                  runLoopMode: OFDefaultRunLoopMode];
}

- (void)asyncPerformRequest: (OFHTTPRequest *)request
                  redirects: (unsigned int)redirects
{
    [self asyncPerformRequest: request
                    redirects: redirects
                  runLoopMode: OFDefaultRunLoopMode];
}

- (void)asyncPerformRequest: (OFHTTPRequest *)request
                  redirects: (unsigned int)redirects
                runLoopMode: (OFRunLoopMode)runLoopMode
{
    void *pool = objc_autoreleasePoolPush();
    OFIRI *IRI = request.IRI;
    OFString *scheme = IRI.scheme;

    if (![scheme isEqual: @"http"] && ![scheme isEqual: @"https"])
        @throw [OFUnsupportedProtocolException exceptionWithIRI: IRI];

    if (_inProgress)
        @throw [OFAlreadyOpenException exceptionWithObject: self];

    _inProgress = true;

    [[[[OFHTTPClientRequestHandler alloc]
      initWithClient: self
             request: request
           redirects: redirects] autorelease]
      startWithRunLoopMode: runLoopMode];

    objc_autoreleasePoolPop(pool);
}

- (void)close
{
    objc_release(_stream);
    _stream = nil;

    objc_release(_lastIRI);
    _lastIRI = nil;

    objc_release(_lastResponse);
    _lastResponse = nil;
}
@end
