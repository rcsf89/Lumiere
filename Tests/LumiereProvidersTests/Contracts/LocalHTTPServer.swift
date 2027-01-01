import Foundation
import Dispatch
import Testing
import LumiereTestSupport
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import WinSDK
#endif

#if os(Windows)
private typealias SocketFD = SOCKET
private typealias socklen_t = Int32
private typealias sa_family_t = UInt16

private func close(_ fd: SocketFD) {
    _ = closesocket(fd)
}

private func recvBytes(_ fd: SocketFD, _ buffer: UnsafeMutablePointer<UInt8>, _ length: Int) -> Int {
    buffer.withMemoryRebound(to: CChar.self, capacity: length) { pointer in
        Int(recv(fd, pointer, Int32(length), 0))
    }
}

private func sendBytes(_ fd: SocketFD, _ pointer: UnsafeRawPointer, _ length: Int, _ flags: Int32) -> Int {
    pointer.withMemoryRebound(to: CChar.self, capacity: length) { rebound in
        Int(send(fd, rebound, Int32(length), flags))
    }
}
#else
private typealias SocketFD = Int32
#endif

/// A tiny loopback HTTP server used only by transport tests. It has no TLS, virtual hosts,
/// or external network exposure; every listener is bound to 127.0.0.1 on an ephemeral port.
final class LocalHTTPServer: @unchecked Sendable {
    /// One received request: the path from the request line and its headers
    /// keyed by lowercased name, so tests can prove what a redirect carried.
    struct RecordedRequest: Sendable {
        var path: String
        var headers: [String: String]
    }

    /// A scripted response for one exact path (query excluded).
    struct CannedResponse: Sendable {
        var status: Int
        var contentType: String
        var body: String
    }

    private struct SocketError: Error, CustomStringConvertible {
        var description: String
    }

    private static let streamType: Int32 = {
        #if os(Windows)
        return SOCK_STREAM
        #elseif canImport(Darwin)
        return SOCK_STREAM
        #else
        return Int32(SOCK_STREAM.rawValue)
        #endif
    }()

    private static let invalidFD: SocketFD = {
        #if os(Windows)
        return SocketFD.max
        #else
        return -1
        #endif
    }()

    /// Loopback address in network byte order; the IN_ADDR layout differs on Windows.
    private static func loopbackAddress(port: UInt16) -> sockaddr_in {
        var address = sockaddr_in()
        #if canImport(Darwin)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port
        #if os(Windows)
        withUnsafeMutablePointer(to: &address.sin_addr) { pointer in
            pointer.withMemoryRebound(to: UInt32.self, capacity: 1) { $0.pointee = UInt32(0x7f00_0001).bigEndian }
        }
        #else
        address.sin_addr = in_addr(s_addr: UInt32(0x7f00_0001).bigEndian)
        #endif
        return address
    }

    private let listenSocket: SocketFD
    private let lock = NSLock()
    private var stopping = false
    private var activeClient: SocketFD?
    private var counters = LoopbackFixtureCounters()
    var diagnostics: String { locked { counters.description } }
    private var requestLog: [RecordedRequest] = []
    private var redirectLocationValue: String?
    private var cannedResponses: [String: CannedResponse] = [:]
    private let acceptFinished = DispatchGroup()
    let port: UInt16

    init() throws {
        #if os(Windows)
        var wsaData = WSADATA()
        guard WSAStartup(0x0202, &wsaData) == 0 else { throw SocketError(description: "WSAStartup() failed") }
        #endif
        let socketFD = socket(AF_INET, Self.streamType, 0)
        guard socketFD != Self.invalidFD else { throw SocketError(description: "socket() failed") }
        listenSocket = socketFD

        var yes: Int32 = 1
        #if os(Windows)
        // This is a private ephemeral endpoint, never a shared/listener-takeover port.
        guard withUnsafePointer(to: &yes, { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<Int32>.size) { rebound in
                setsockopt(socketFD, SOL_SOCKET, ~SO_REUSEADDR, rebound, socklen_t(MemoryLayout<Int32>.size))
            }
        }) == 0 else {
            close(socketFD)
            throw SocketError(description: "setting SO_EXCLUSIVEADDRUSE failed")
        }
        #else
        _ = setsockopt(socketFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        #endif

        var address = Self.loopbackAddress(port: 0)

        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                bind(socketFD, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            close(socketFD)
            throw SocketError(description: "bind() failed")
        }
        guard listen(socketFD, 16) == 0 else {
            close(socketFD)
            throw SocketError(description: "listen() failed")
        }

        var boundAddress = sockaddr_in()
        var boundLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &boundAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                getsockname(socketFD, socketAddress, &boundLength)
            }
        }
        guard nameResult == 0 else {
            close(socketFD)
            throw SocketError(description: "getsockname() failed")
        }
        port = UInt16(bigEndian: boundAddress.sin_port)

        let thread = Thread { [self] in
            self.acceptLoop()
        }
        acceptFinished.enter()
        thread.start()
    }

    deinit {
        stop()
    }

    func url(_ path: String) -> URL {
        URL(string: "http://127.0.0.1:\(port)\(path)")!
    }

    var observedWriteFailures: Int {
        locked { counters.writeFailures }
    }

    var recordedRequests: [RecordedRequest] {
        locked { requestLog }
    }

    /// Absolute Location used by the `/redirect-elsewhere` endpoint, so a test
    /// can point one loopback server at another (a different origin).
    var redirectLocation: String? {
        get { locked { redirectLocationValue } }
        set { locked { redirectLocationValue = newValue } }
    }

    /// Scripts the response for `path`; it wins over the built-in endpoints.
    func setResponse(_ response: CannedResponse, for path: String) {
        locked { cannedResponses[path] = response }
    }

    private func record(path: String, headers: [String: String]) {
        locked { requestLog.append(RecordedRequest(path: path, headers: headers)) }
    }

    func stop() {
        let alreadyStopping = locked { () -> Bool in
            let current = stopping
            stopping = true
            // Shutdown wakes a blocked receive; close remains the accept thread's responsibility.
            if let client = activeClient {
                #if os(Windows)
                _ = shutdown(client, SD_BOTH)
                #else
                _ = shutdown(client, Int32(SHUT_RDWR))
                #endif
            }
            return current
        }
        if !alreadyStopping { wakeListener() }

        // The socket owner closes before signaling. A slow worker can never cause a
        // close from another thread or a recycled handle to be used. Surface any stuck fixture.
        if acceptFinished.wait(timeout: .now() + .seconds(10)) == .timedOut {
            Issue.record("Loopback fixture did not stop; \(diagnostics)")
        }
    }


    /// Connects once to the listener so a portable blocking `accept` can observe `stopping` and exit.
    private func wakeListener() {
        let wakeSocket = socket(AF_INET, Self.streamType, 0)
        guard wakeSocket != Self.invalidFD else { return }
        var address = Self.loopbackAddress(port: port.bigEndian)
        _ = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                connect(wakeSocket, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        close(wakeSocket)
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func isStopping() -> Bool {
        locked { stopping }
    }

    private func recordWriteFailure() {
        locked { counters.writeFailures += 1 }
    }

    private func acceptLoop() {
        defer { close(listenSocket); acceptFinished.leave() }
        while !isStopping() {
            var clientAddress = sockaddr()
            var clientLength = socklen_t(MemoryLayout<sockaddr>.size)
            let client = accept(listenSocket, &clientAddress, &clientLength)
            guard client != Self.invalidFD else {
                // Capture immediately: locks or another Winsock call may change the thread-local code.
                #if os(Windows)
                let code = WSAGetLastError()
                let retry = LoopbackFixtureWire.retryWindowsAccept(code)
                #else
                let code = errno
                let retry = code == EINTR || code == ECONNABORTED || code == ECONNRESET
                #endif
                if isStopping() { break }
                locked { counters.acceptFailures += 1; counters.lastAcceptCode = code }
                if retry { continue }
                break
            }
            let admitted = locked { () -> Bool in
                guard !stopping else { return false }
                activeClient = client
                counters.accepted += 1
                return true
            }
            if admitted { handle(client) }
            locked {
                activeClient = nil
                close(client)
            }
        }
    }

    private func handle(_ client: SocketFD) {
        #if canImport(Darwin)
        var yes: Int32 = 1
        _ = setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        #endif
        guard let request = receiveRequest(from: client),
              let firstLine = request.components(separatedBy: "\r\n").first else {
            locked { counters.readFailures += 1 }
            return
        }
        locked { counters.framed += 1 }
        let parts = firstLine.split(separator: " ")
        let path = parts.count >= 2 ? String(parts[1]) : "/"
        record(path: path, headers: Self.parseHeaders(request))

        let plainPath = path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path
        if let canned = locked({ cannedResponses[plainPath] }) {
            sendFixedResponse(
                status: canned.status, reason: "Scripted", body: canned.body,
                contentType: canned.contentType, to: client
            )
        } else if path.hasPrefix("/redirect-same") {
            sendRedirect(location: "/ok", to: client)
        } else if path.hasPrefix("/redirect-elsewhere") {
            sendRedirect(location: redirectLocation ?? "/ok", to: client)
        } else if path.hasPrefix("/redirect-https") {
            sendRedirect(location: "https://127.0.0.1:\(port)/ok", to: client)
        } else if path.hasPrefix("/stream-endless") {
            sendEndlessStream(to: client)
        } else if path.hasPrefix("/stream") {
            sendFiniteStream(to: client)
        } else if path.hasPrefix("/teapot") {
            sendFixedResponse(status: 418, reason: "I'm a Teapot", body: "failure api_key=urlsessionsecretvalue123", to: client)
        } else {
            sendFixedResponse(status: 200, reason: "OK", body: "ok", to: client)
        }
    }

    private func receiveRequest(from client: SocketFD) -> String? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < LoopbackFixtureWire.limit {
            #if os(Windows)
            let received = recvBytes(client, &buffer, buffer.count)
            #else
            let received = recv(client, &buffer, buffer.count, 0)
            #endif
            guard received > 0 else { return nil }
            data.append(contentsOf: buffer[..<received])
            switch LoopbackFixtureWire.frame(data) {
            case .complete(let header): return header
            case .more: continue
            case .invalid: return nil
            }
        }
        return nil
    }

    private static func parseHeaders(_ request: String) -> [String: String] {
        var headers: [String: String] = [:]
        for line in request.components(separatedBy: "\r\n").dropFirst() {
            guard !line.isEmpty, let separator = line.firstIndex(of: ":") else { continue }
            let name = String(line[..<separator]).trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(line[line.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        return headers
    }

    private func sendRedirect(location: String, to client: SocketFD) {
        sendFixedResponse(
            status: 302,
            reason: "Found",
            body: "redirecting",
            headers: ["Location": location],
            to: client
        )
    }

    private func finishWindowsClose(sent: Bool, on client: SocketFD) {
        #if os(Windows)
        // send() only queues the response. Signal EOF on this Connection: close
        // reply and let the peer finish before the accept loop closes the socket.
        // stop() can still interrupt the receive through activeClient.
        if sent, shutdown(client, SD_SEND) == 0 {
            var trailing: UInt8 = 0
            let count = recvBytes(client, &trailing, 1)
            if count > 0 { Issue.record("Unexpected trailing bytes after the framed loopback request") }
        }
        #endif
    }

    private func sendFixedResponse(status: Int, reason: String, body: String, contentType: String = "text/plain", headers: [String: String] = [:], to client: SocketFD) {
        let extraHeaders = headers.map { "\($0.key): \($0.value)\r\n" }.joined()
        let response = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(contentType)\r\n\(extraHeaders)Content-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        let sent = sendAll(Data(response.utf8), to: client)
        finishWindowsClose(sent: sent, on: client)
        locked { if sent { counters.replies += 1 } else { counters.writeFailures += 1 } }
    }

    private func sendFiniteStream(to client: SocketFD) {
        guard sendHeaders(to: client) else { return }
        for text in ["data: one\n\n", "data: two\n\n"] {
            guard sendChunk(text, to: client) else {
                recordWriteFailure()
                return
            }
        }
        let sent = sendAll(Data("0\r\n\r\n".utf8), to: client)
        finishWindowsClose(sent: sent, on: client)
        locked { if sent { counters.replies += 1 } else { counters.writeFailures += 1 } }
    }

    private func sendEndlessStream(to client: SocketFD) {
        guard sendHeaders(to: client) else { return }
        while !isStopping() {
            guard sendChunk("data: tick\n\n", to: client) else {
                recordWriteFailure()
                return
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
    }

    private func sendHeaders(to client: SocketFD) -> Bool {
        let headers = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n"
        return sendAll(Data(headers.utf8), to: client)
    }

    private func sendChunk(_ text: String, to client: SocketFD) -> Bool {
        let chunk = String(text.utf8.count, radix: 16) + "\r\n" + text + "\r\n"
        return sendAll(Data(chunk.utf8), to: client)
    }

    private func sendAll(_ data: Data, to client: SocketFD) -> Bool {
        data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return true }
            var offset = 0
            while offset < rawBuffer.count {
                #if os(Windows) || canImport(Darwin)
                let flags: Int32 = 0
                #else
                let flags = Int32(MSG_NOSIGNAL)
                #endif
                #if os(Windows)
                let sent = sendBytes(client, baseAddress.advanced(by: offset), rawBuffer.count - offset, flags)
                #else
                let sent = send(client, baseAddress.advanced(by: offset), rawBuffer.count - offset, flags)
                #endif
                guard sent > 0 else { return false }
                offset += sent
            }
            return true
        }
    }
}
