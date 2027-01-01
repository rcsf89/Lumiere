import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import LumiereCore

/// A portable HTTP request independent of URLSession types.
public struct HTTPRequest: Hashable, Sendable, Codable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var url: URL
    public var method: String
    public var headers: [String: String]
    public var body: Data?
    public var timeout: Duration?
    /// Optional transport-side cap for a buffered response. Not sent as a header;
    /// the production transport refuses a callback before it would exceed the cap.
    public var maximumResponseBytes: Int?

    public init(
        url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        timeout: Duration? = nil,
        maximumResponseBytes: Int? = nil
    ) {
        self.url = url
        self.method = method.uppercased()
        self.headers = headers
        self.body = body
        self.timeout = timeout
        self.maximumResponseBytes = maximumResponseBytes
    }

    private enum CodingKeys: String, CodingKey {
        case url
        case method
        case headers
        case body
        case timeout
        case maximumResponseBytes
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // Lossy like the redacted headers: userinfo (user:password@) is never
        // written to JSON. Decoding stays compatible with previously written
        // JSON that still carries userinfo; such a decoded request must not be
        // resent expecting the credentials to be intact.
        try container.encode(HTTPSafeDescription.urlWithoutUserinfo(url), forKey: .url)
        try container.encode(method, forKey: .method)
        try container.encode(HTTPSafeDescription.redactedHeaders(headers), forKey: .headers)
        try container.encodeIfPresent(body, forKey: .body)
        try container.encodeIfPresent(timeout, forKey: .timeout)
        try container.encodeIfPresent(maximumResponseBytes, forKey: .maximumResponseBytes)
    }

    public var description: String { debugDescription }

    public var debugDescription: String {
        "HTTPRequest(method: \(method), url: \(HTTPSafeDescription.url(url)), headers: {\(HTTPSafeDescription.headers(headers))}, body: \(body?.count ?? 0) bytes)"
    }

    /// A mirror containing only redacted scalar values; the raw body is never reflected.
    public var customMirror: Mirror {
        let children: [(String, Any)] = [
            ("method", method),
            ("url", HTTPSafeDescription.url(url)),
            ("headers", HTTPSafeDescription.redactedHeaders(headers)),
            ("bodyByteCount", body?.count ?? 0),
        ]
        return Mirror(self, children: children, displayStyle: .struct)
    }
}

/// A buffered request exceeded its explicit response limit. The body is never
/// carried by this error, so the caller may report it without leaking server data.
public struct HTTPResponseTooLarge: Error, Sendable, Equatable {
    public init() {}
}

/// One bounded payload, appended on the URLSession delegate queue. Admission
/// happens before any app-owned copy or string decoding of an oversized callback.
struct BoundedHTTPBody: Sendable {
    private(set) var data = Data()
    let maximumBytes: Int

    init(maximumBytes: Int) { self.maximumBytes = maximumBytes }

    mutating func append(_ chunk: Data) throws {
        guard maximumBytes > 0, data.count <= maximumBytes,
              chunk.count <= maximumBytes - data.count else { throw HTTPResponseTooLarge() }
        data.append(chunk)
    }
}

/// A portable HTTP response independent of URLSession types.
public struct HTTPResponse: Hashable, Sendable, Codable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var statusCode: Int
    public var headers: [String: String]
    public var body: Data

    public init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }

    public var description: String { debugDescription }

    public var debugDescription: String {
        "HTTPResponse(statusCode: \(statusCode), headers: {\(HTTPSafeDescription.headers(headers))}, body: \(body.count) bytes)"
    }

    /// A mirror containing only redacted scalar values; the raw body is never reflected.
    public var customMirror: Mirror {
        let children: [(String, Any)] = [
            ("statusCode", statusCode),
            ("headers", HTTPSafeDescription.redactedHeaders(headers)),
            ("bodyByteCount", body.count),
        ]
        return Mirror(self, children: children, displayStyle: .struct)
    }
}

/// Formats HTTP values without exposing credentials, secrets, or body bytes.
private enum HTTPSafeDescription {
    private static let sensitiveFragments = ["authorization", "key", "token", "secret", "password", "cookie"]

    static func url(_ url: URL) -> String {
        Redactor.redact(url.absoluteString)
    }

    /// The URL without userinfo, for Codable persistence and diagnostics.
    static func urlWithoutUserinfo(_ url: URL) -> URL {
        guard url.user != nil || url.password != nil else { return url }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.user = nil
        components?.password = nil
        if let stripped = components?.url {
            return stripped
        }
        // Fallback: never encode the raw absolute string when components fail.
        return URL(string: Redactor.redact(url.absoluteString)) ?? url
    }

    /// Whether a header carries credentials. One definition shared by Codable
    /// redaction, log descriptions, and redirect header stripping.
    static func isSensitiveHeader(_ name: String) -> Bool {
        let lowercased = name.lowercased()
        return lowercased == OpenCodeSession.header || lowercased.hasPrefix("anthropic-")
            || sensitiveFragments.contains(where: { lowercased.contains($0) })
    }

    static func headers(_ headers: [String: String]) -> String {
        headers.keys.sorted().map { key in
            "\(key): \(redactedHeaders(headers)[key] ?? "<redacted>")"
        }.joined(separator: ", ")
    }

    static func redactedHeaders(_ headers: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for (name, value) in headers {
            if isSensitiveHeader(name) {
                result[name] = "<redacted>"
            } else {
                result[name] = Redactor.redact(value)
            }
        }
        return result
    }
}

/// Redirect policy for API calls made through `URLSessionTransport`.
///
/// A redirect to another origin (scheme, host, or effective port differs) is
/// refused, as is any https-to-http downgrade: the second origin never
/// receives the request, so no credential header can leak to it. Same-origin
/// redirects are followed with headers intact. As defense in depth, if a
/// future code path ever follows a redirect to another origin, it must go
/// through ``requestByStrippingSensitiveHeaders(_:)`` first.
enum HTTPRedirectPolicy {
    /// Statuses URLSession would normally follow when a Location is present.
    static let redirectStatusCodes: Set<Int> = [301, 302, 303, 307, 308]

    static func effectivePort(for url: URL) -> Int? {
        if let port = url.port { return port }
        switch url.scheme?.lowercased() {
        case "https": return 443
        case "http": return 80
        default: return nil
        }
    }

    static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.scheme?.lowercased() == rhs.scheme?.lowercased()
            && lhs.host?.lowercased() == rhs.host?.lowercased()
            && effectivePort(for: lhs) == effectivePort(for: rhs)
    }

    static func isDowngrade(from original: URL, to target: URL) -> Bool {
        original.scheme?.lowercased() == "https" && target.scheme?.lowercased() == "http"
    }

    /// Nil when the redirect may be followed; otherwise a clear refusal reason.
    static func refusalReason(from original: URL, to target: URL, refuseAll: Bool = false) -> String? {
        if refuseAll { return "The local model transport does not follow redirects" }
        if sameOrigin(original, target) { return nil }
        if isDowngrade(from: original, to: target) {
            return "The server tried to redirect from https to http; refused"
        }
        return "The server tried to redirect to another origin; refused"
    }

    /// A copy of the request without any credential-carrying header. Defense
    /// in depth for any path that might follow a cross-origin redirect: the
    /// current delegate refuses those instead of following them stripped.
    static func requestByStrippingSensitiveHeaders(_ request: URLRequest) -> URLRequest {
        guard let url = request.url else { return request }
        var stripped = URLRequest(url: url, cachePolicy: request.cachePolicy, timeoutInterval: request.timeoutInterval)
        stripped.httpMethod = request.httpMethod
        stripped.httpBody = request.httpBody
        if let bodyStream = request.httpBodyStream {
            stripped.httpBodyStream = bodyStream
        }
        for (name, value) in request.allHTTPHeaderFields ?? [:] where !HTTPSafeDescription.isSensitiveHeader(name) {
            stripped.setValue(value, forHTTPHeaderField: name)
        }
        return stripped
    }
}

/// A transport abstraction that makes provider implementations testable without network access.
public protocol HTTPTransport: Sendable {
    /// Sends one request and returns the complete response.
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
    /// Streams response bytes, suitable for server-sent events.
    func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error>
    /// Opens a connection to `host` ahead of the first real request (TCP, TLS, HTTP/2), with no
    /// credentials, no body and no model usage. Wrappers forward it; the default does nothing.
    func warmUp(host: String, port: Int) async
}

public extension HTTPTransport {
    func warmUp(host: String, port: Int) async {}
}

/// A loopback URL alone does not ensure a loopback first hop: libcurl can
/// consult the process environment. Never inspect or report a proxy address.
public enum LocalModelProxyPolicy {
    /// A closed, secret-free diagnostic for settings and the visible turn result.
    /// No proxy hostname, URL or environment value leaves the transport.
    public static func rejected(_ error: any Error) -> Bool {
        (error as? LumiereError) == blocked
    }

    static func blocksRequest(in environment: [String: String]) -> Bool {
        environment.contains { item in
            let key = item.key.lowercased()
            return (key == "http_proxy" || key == "https_proxy" || key == "all_proxy") && !item.value.isEmpty
        }
    }

    static let blocked = LumiereError.invalidInput("Local model request blocked by the process proxy configuration")
}

/// A URLSession-backed transport that reuses one session so HTTP/2 connections can stay warm.
///
/// With a `KeepAlivePolicy` (the default), every https host it talks to keeps its connection open while the app
/// is in use and for `linger` after (one key-less HEAD when the connection has been quiet for `interval`); then
/// nothing more is sent. `nil` turns that off.
public final class URLSessionTransport: HTTPTransport, @unchecked Sendable {
    private let session: URLSession
    private let streamDelegate: HTTPStreamDelegate
    let keepAlive: ConnectionKeepAlive?
    /// Non-nil only for transports dedicated to local models. Re-read per I/O operation.
    private let localProxyGuard: (@Sendable () -> Bool)?

    public convenience init(configuration: URLSessionConfiguration = .default, keepAlive policy: KeepAlivePolicy? = .standard,
                refuseAllRedirects: Bool = false,
                keepAliveEnvironment: @escaping @Sendable () -> KeepAliveEnvironment = { .normal }) {
        self.init(configuration: configuration, keepAlive: policy, refuseAllRedirects: refuseAllRedirects,
                  localProxyGuard: nil, keepAliveEnvironment: keepAliveEnvironment)
    }

    private init(configuration: URLSessionConfiguration, keepAlive policy: KeepAlivePolicy?,
                 refuseAllRedirects: Bool, localProxyGuard: (@Sendable () -> Bool)?,
                 keepAliveEnvironment: @escaping @Sendable () -> KeepAliveEnvironment = { .normal }) {
        self.localProxyGuard = localProxyGuard
        let delegate = HTTPStreamDelegate(refuseAllRedirects: refuseAllRedirects)
        self.streamDelegate = delegate
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        self.session = session
        keepAlive = policy.map { policy in
            ConnectionKeepAlive(policy: policy, ping: { endpoint in
                await Self.head(session: session, host: endpoint.host, port: endpoint.port)
            }, environment: keepAliveEnvironment)
        }
    }

    /// Dedicated transport for an explicitly local model session. The usual
    /// delegate refuses every redirect on buffered and streamed local requests.
    public static func forLoopbackModels() -> URLSessionTransport {
        forLoopbackModels(proxyEnvironment: { ProcessInfo.processInfo.environment })
    }

    /// The injection point is internal and never changes the process environment.
    static func forLoopbackModels(proxyEnvironment: @escaping @Sendable () -> [String: String]) -> URLSessionTransport {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSessionTransport(configuration: config, keepAlive: nil, refuseAllRedirects: true,
            localProxyGuard: { LocalModelProxyPolicy.blocksRequest(in: proxyEnvironment()) })
    }

    deinit {
        if let keepAlive { Task { await keepAlive.stop() } }
    }

    /// Tells the keep-alive that `url`'s host was just used. Only https: a local server needs no warm connection.
    private func noteUse(_ url: URL) {
        guard let keepAlive, url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty else { return }
        let port = url.port ?? 443
        Task { await keepAlive.noteUse(host: host, port: port) }
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        try Task.checkCancellation()
        guard localProxyGuard?() != true else { throw LocalModelProxyPolicy.blocked }
        if let cap = request.maximumResponseBytes, cap <= 0 { throw HTTPResponseTooLarge() }
        noteUse(request.url)
        let urlRequest = makeURLRequest(request)
        if let cap = request.maximumResponseBytes {
            // Do not call data(for:) and then check the body: the bytes must be
            // bounded while arriving, on this same session and redirect policy.
            return try await cappedResponse(urlRequest, maximumBytes: cap)
        }
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw LumiereError.network("Response was not HTTP")
        }
        // A refused cross-origin redirect surfaces here as its unfollowed 3xx
        // response (the delegate is what stops the follow). Translate it into
        // a clear error instead of returning the redirect as a normal result.
        if HTTPRedirectPolicy.redirectStatusCodes.contains(httpResponse.statusCode),
           let location = Self.headerValue("Location", in: httpResponse),
           let target = URL(string: location, relativeTo: request.url)?.absoluteURL,
           let reason = HTTPRedirectPolicy.refusalReason(from: request.url, to: target, refuseAll: streamDelegate.refuseAllRedirects) {
            throw LumiereError.network(reason)
        }
        return HTTPResponse(
            statusCode: httpResponse.statusCode,
            headers: Self.headers(from: httpResponse),
            body: data
        )
    }

    private func cappedResponse(_ request: URLRequest, maximumBytes: Int) async throws -> HTTPResponse {
        try Task.checkCancellation()
        let stream = AsyncThrowingStream<HTTPResponse, Error> { continuation in
            let task = self.session.dataTask(with: request)
            self.streamDelegate.registerBounded(continuation, for: task.taskIdentifier, maximumBytes: maximumBytes)
            continuation.onTermination = { _ in
                task.cancel()
                self.streamDelegate.unregister(task.taskIdentifier)
            }
            guard !Task.isCancelled else {
                continuation.finish(throwing: LumiereError.cancelled)
                return
            }
            task.resume()
        }
        for try await response in stream {
            try Task.checkCancellation()
            return response
        }
        try Task.checkCancellation()
        throw LumiereError.network("Bounded response ended without HTTP metadata")
    }

    public func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error> {
        guard !Task.isCancelled else { return AsyncThrowingStream { $0.finish(throwing: LumiereError.cancelled) } }
        guard localProxyGuard?() != true else { return Self.blockedProxyStream() }
        noteUse(request.url)
        if HTTPConnectionScope.requiresFreshConnection {
            return freshStream(request)
        }
        return AsyncThrowingStream<Data, Error> { continuation in
            let task = self.session.dataTask(with: self.makeURLRequest(request))
            let attempt = ProviderAttemptMeasurements.Attempt.opening?.claimTransport()
            self.streamDelegate.register(continuation, for: task.taskIdentifier, countingSSE: Self.requestsSSE(request), attempt: attempt)
            continuation.onTermination = { _ in
                task.cancel()
                self.streamDelegate.unregister(task.taskIdentifier)
            }
            attempt?.mark(.resumeRequested)
            task.resume()
        }
    }

    /// Only interactive SSE requests use the response budget. PCM speech streams
    /// keep their distinct audio semantics and existing transport behavior.
    private static func requestsSSE(_ request: HTTPRequest) -> Bool {
        request.headers.contains { name, value in
            name.caseInsensitiveCompare("Accept") == .orderedSame
                && value.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("text/event-stream") == .orderedSame
        }
    }

    private static func blockedProxyStream() -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { $0.finish(throwing: LocalModelProxyPolicy.blocked) }
    }

    /// How many requests went out on a session of their own (`HTTPConnectionScope`), for the tests.
    var freshSessionsOpened: Int { freshSessionsLock.withLock { freshSessions } }
    private let freshSessionsLock = NSLock()
    private var freshSessions = 0

    /// One request on a session made for it: a session keeps its own connections, so this one cannot land on
    /// the warm connection of `session`. Same configuration (proxy, timeouts) and the same redirect rules
    /// through a delegate of its own (task identifiers are per session). The session is let go once its one
    /// task ends.
    private func freshStream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error> {
        guard localProxyGuard?() != true else { return Self.blockedProxyStream() }
        freshSessionsLock.withLock { freshSessions += 1 }
        let configuration: URLSessionConfiguration = session.configuration.copy() as? URLSessionConfiguration
            ?? session.configuration
        let delegate = HTTPStreamDelegate(refuseAllRedirects: streamDelegate.refuseAllRedirects)
        let freshSession = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        let urlRequest = makeURLRequest(request)
        return AsyncThrowingStream<Data, Error> { continuation in
            let task = freshSession.dataTask(with: urlRequest)
            let attempt = ProviderAttemptMeasurements.Attempt.opening?.claimTransport()
            delegate.register(continuation, for: task.taskIdentifier, countingSSE: Self.requestsSSE(request), attempt: attempt)
            continuation.onTermination = { _ in
                task.cancel()
                delegate.unregister(task.taskIdentifier)
            }
            attempt?.mark(.resumeRequested)
            task.resume()
            freshSession.finishTasksAndInvalidate()
        }
    }

    /// Establishes transport connectivity without credentials, a request body, or model usage. The pill opening
    /// counts as a use: the connection is then kept for the keep-alive's `linger`.
    public func warmUp(host: String, port: Int) async {
        // The local diagnostic transport must never perform speculative I/O, even
        // if a caller holds it directly instead of through LoopbackModelTransport.
        guard localProxyGuard == nil, !host.isEmpty else { return }
        await keepAlive?.noteUse(host: host, port: port)
        await Self.head(session: session, host: host, port: port)
    }

    /// One HEAD with no credentials and no body; its answer does not matter, only the connection it leaves open.
    /// True when any HTTP answer came back (the connection is open); a
    /// transport error is a failed renewal and feeds the backoff.
    @discardableResult
    static func head(session: URLSession, host: String, port: Int) async -> Bool {
        guard !host.isEmpty else { return false }
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.port = port
        guard let url = components.url else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 3
        return (try? await session.data(for: request)) != nil
    }

    private func makeURLRequest(_ request: HTTPRequest) -> URLRequest {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        if let timeout = request.timeout {
            urlRequest.timeoutInterval = Self.timeInterval(timeout)
        }
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        return urlRequest
    }

    private static func headerValue(_ name: String, in response: HTTPURLResponse) -> String? {
        for (key, value) in response.allHeaderFields where String(describing: key).lowercased() == name.lowercased() {
            return String(describing: value)
        }
        return nil
    }

    fileprivate static func headers(from response: HTTPURLResponse) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            result[String(describing: key)] = String(describing: value)
        }
        return result
    }

    private static func timeInterval(_ duration: Duration) -> TimeInterval {
        let components = duration.components
        return Double(components.seconds) + Double(components.attoseconds) / 1_000_000_000_000_000_000
    }
}

/// Multiplexes URLSession data-task callbacks into independent async streams.
final class HTTPStreamDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct Lane {
        var continuation: AsyncThrowingStream<Data, Error>.Continuation
        var errorBody = Data()
        var budget: ResponseStreamingBudget?
        var firstBodyAttempt: ProviderAttemptMeasurements.Attempt?
        var refusedRedirect: String?
    }
    private struct BoundedLane {
        let continuation: AsyncThrowingStream<HTTPResponse, Error>.Continuation
        var body: BoundedHTTPBody
        var refusedRedirect: String?
    }

    let refuseAllRedirects: Bool
    private let streamingLimits: ResponseStreamingLimits
    init(refuseAllRedirects: Bool = false, streamingLimits: ResponseStreamingLimits = .standard) {
        self.refuseAllRedirects = refuseAllRedirects
        self.streamingLimits = streamingLimits
        super.init()
    }

    private let lock = NSLock()
    private var lanes: [Int: Lane] = [:]
    private var boundedLanes: [Int: BoundedLane] = [:]

    func register(_ continuation: AsyncThrowingStream<Data, Error>.Continuation, for taskIdentifier: Int,
                  countingSSE: Bool = false, attempt: ProviderAttemptMeasurements.Attempt? = nil) {
        lock.lock()
        lanes[taskIdentifier] = Lane(continuation: continuation,
            budget: countingSSE ? ResponseStreamingBudget(streamingLimits) : nil, firstBodyAttempt: countingSSE ? attempt : nil)
        lock.unlock()
    }

    func registerBounded(_ continuation: AsyncThrowingStream<HTTPResponse, Error>.Continuation,
                         for taskIdentifier: Int, maximumBytes: Int) {
        lock.withLock {
            boundedLanes[taskIdentifier] = BoundedLane(continuation: continuation, body: BoundedHTTPBody(maximumBytes: maximumBytes))
        }
    }

    func unregister(_ taskIdentifier: Int) {
        lock.lock()
        lanes.removeValue(forKey: taskIdentifier)
        boundedLanes.removeValue(forKey: taskIdentifier)
        lock.unlock()
    }

    /// Refuses cross-origin redirects (and https-to-http downgrades) before
    /// URLSession issues the second request, so no credential header reaches
    /// the other origin. Same-origin redirects keep the proposed request and
    /// its headers. `session.data(for:)` consults this delegate too; the
    /// refusal then surfaces to `send` as the unfollowed 3xx response, which
    /// `URLSessionTransport.send` translates into the same clear error.
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let target = request.url,
              let original = task.originalRequest?.url ?? task.currentRequest?.url else {
            completionHandler(nil)
            return
        }
        // Compare against both the first request and the current hop, so a
        // chain cannot drift origin one same-looking hop at a time.
        let reason = HTTPRedirectPolicy.refusalReason(from: original, to: target, refuseAll: refuseAllRedirects)
            ?? task.currentRequest?.url.flatMap { HTTPRedirectPolicy.refusalReason(from: $0, to: target) }
        if let reason {
            lock.lock()
            // The decision is independent of lane registration. Only active data
            // streams need the fixed reason later; data(for:) handles its 3xx
            // directly and a late callback must not recreate cancelled state.
            lanes[task.taskIdentifier]?.refusedRedirect = reason
            boundedLanes[task.taskIdentifier]?.refusedRedirect = reason
            lock.unlock()
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        // Remove the lane before mutating Data, avoiding an extra copy-on-write
        // reference from the dictionary on each fragment. No byte queue exists
        // for buffered diagnostics; one admitted body is returned on completion.
        if var bounded = boundedLanes.removeValue(forKey: dataTask.taskIdentifier) {
            if let reason = bounded.refusedRedirect {
                lock.unlock()
                bounded.continuation.finish(throwing: LumiereError.network(reason))
                dataTask.cancel()
                return
            }
            do { try bounded.body.append(data) }
            catch {
                lock.unlock()
                bounded.continuation.finish(throwing: error)
                dataTask.cancel()
                return
            }
            boundedLanes[dataTask.taskIdentifier] = bounded
            lock.unlock()
            return
        }
        guard var lane = lanes[dataTask.taskIdentifier] else {
            lock.unlock()
            return
        }

        let statusCode = (dataTask.response as? HTTPURLResponse)?.statusCode
        if let statusCode, !(200..<300).contains(statusCode) {
            let remainingCapacity = max(0, 4096 - lane.errorBody.count)
            if remainingCapacity > 0 {
                lane.errorBody.append(data.prefix(remainingCapacity))
            }
            lanes[dataTask.taskIdentifier] = lane
            lock.unlock()
            return
        }
        // URLSession delivers callbacks on its serial delegate queue. Bound the total
        // bytes and callback count *before* entering even an idle consumer's stream;
        // never split, coalesce or drop a previously accepted callback. A callback
        // exceeding the budget fails the response and terminates this task only.
        do { try lane.budget?.consumeChunk(bytes: data.count) }
        catch {
            lanes.removeValue(forKey: dataTask.taskIdentifier)
            lock.unlock()
            lane.continuation.finish(throwing: error)
            dataTask.cancel()
            return
        }
        // This is an admitted HTTP body callback, not SSE text, a model token,
        // a rendered preview, or a terminal. Drop the binding after the first.
        var firstBody: ProviderAttemptMeasurements.Attempt?
        if let attempt = lane.firstBodyAttempt, !data.isEmpty, let statusCode,
           (200..<300).contains(statusCode), lane.refusedRedirect == nil {
            firstBody = attempt
            lane.firstBodyAttempt = nil
        }
        lanes[dataTask.taskIdentifier] = lane
        let continuation = lane.continuation
        lock.unlock()

        firstBody?.mark(.firstHTTPBody)
        continuation.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        lock.lock()
        if let bounded = boundedLanes.removeValue(forKey: task.taskIdentifier) {
            lock.unlock()
            if let reason = bounded.refusedRedirect {
                bounded.continuation.finish(throwing: LumiereError.network(reason))
            } else if let error {
                bounded.continuation.finish(throwing: error)
            } else if let response = task.response as? HTTPURLResponse {
                bounded.continuation.yield(HTTPResponse(statusCode: response.statusCode,
                    headers: URLSessionTransport.headers(from: response), body: bounded.body.data))
                bounded.continuation.finish()
            } else {
                bounded.continuation.finish(throwing: LumiereError.network("Response was not HTTP"))
            }
            return
        }
        guard let lane = lanes.removeValue(forKey: task.taskIdentifier) else {
            lock.unlock()
            return
        }
        let statusCode = (task.response as? HTTPURLResponse)?.statusCode
        lock.unlock()

        if let reason = lane.refusedRedirect {
            lane.continuation.finish(throwing: LumiereError.network(reason))
            return
        }
        if let error {
            lane.continuation.finish(throwing: error)
            return
        }
        if let statusCode, !(200..<300).contains(statusCode) {
            let text = String(data: lane.errorBody, encoding: .utf8) ?? ""
            lane.continuation.finish(throwing: LumiereError.http(
                status: statusCode,
                bodyPreview: Redactor.httpBodyPreview(text)
            ))
            return
        }
        lane.continuation.finish()
    }
}
