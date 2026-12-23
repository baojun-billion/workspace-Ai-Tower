import Foundation
import Darwin

// MARK: - IPC Protocol Wire Types

public enum IPCError: Error, LocalizedError, Sendable {
    case socketPathTooLong(String)
    case socketCreationFailed(Int32)
    case bindFailed(Int32)
    case listenFailed(Int32)
    case connectFailed(Int32)
    case peerAuthFailed
    case timeout
    case encodingFailed
    case decodingFailed
    case closed

    public var errorDescription: String? {
        switch self {
        case .socketPathTooLong(let p): return "Socket path exceeds sun_path limit: \(p)"
        case .socketCreationFailed(let e): return "socket() failed: errno \(e)"
        case .bindFailed(let e): return "bind() failed: errno \(e)"
        case .listenFailed(let e): return "listen() failed: errno \(e)"
        case .connectFailed(let e): return "connect() failed: errno \(e)"
        case .peerAuthFailed: return "Peer UID verification failed"
        case .timeout: return "IPC request timed out (fail-open)"
        case .encodingFailed: return "Failed to encode IPC message"
        case .decodingFailed: return "Failed to decode IPC message"
        case .closed: return "IPC connection closed"
        }
    }
}

public struct IPCApprovalPayload: Codable, Equatable, Sendable {
    public let requestId: String
    public let sessionId: String
    public let agentName: String
    public let toolName: String
    public let commandPreview: String
    public let workingDirectory: String
    public let timeoutSeconds: Double

    public init(
        requestId: String = UUID().uuidString,
        sessionId: String = "",
        agentName: String = "Claude Code",
        toolName: String,
        commandPreview: String,
        workingDirectory: String = "",
        timeoutSeconds: Double = IPCConstants.defaultFailOpenTimeoutSeconds
    ) {
        self.requestId = requestId
        self.sessionId = sessionId
        self.agentName = agentName
        self.toolName = toolName
        self.commandPreview = commandPreview
        self.workingDirectory = workingDirectory
        self.timeoutSeconds = timeoutSeconds
    }
}

public struct IPCClaudeEventPayload: Codable, Equatable, Sendable {
    public let eventName: String
    public let sessionId: String
    public let agentName: String
    public let workingDirectory: String
    public let summary: String
    public let detail: String

    public init(
        eventName: String,
        sessionId: String = "",
        agentName: String = "Claude Code",
        workingDirectory: String = "",
        summary: String,
        detail: String = ""
    ) {
        self.eventName = eventName
        self.sessionId = sessionId
        self.agentName = agentName
        self.workingDirectory = workingDirectory
        self.summary = summary
        self.detail = detail
    }
}

public struct IPCAgentReportPayload: Codable, Equatable, Sendable {
    public let agentName: String
    public let status: String
    public let summary: String
    public let workingDirectory: String
    public let pid: Int32?

    public init(
        agentName: String,
        status: String = "info",
        summary: String,
        workingDirectory: String = "",
        pid: Int32? = nil
    ) {
        self.agentName = agentName
        self.status = status
        self.summary = summary
        self.workingDirectory = workingDirectory
        self.pid = pid
    }
}

public enum IPCRequest: Codable, Equatable, Sendable {
    case ping
    case approvalRequest(IPCApprovalPayload)
    case claudeEvent(IPCClaudeEventPayload)
    case agentReport(IPCAgentReportPayload)
}

public struct IPCPongPayload: Codable, Equatable, Sendable {
    public let version: String
    public let pid: Int32
    public let mode: String
    public let uptimeSeconds: Double
    public let pendingApprovals: Int

    public init(version: String, pid: Int32, mode: String, uptimeSeconds: Double, pendingApprovals: Int) {
        self.version = version
        self.pid = pid
        self.mode = mode
        self.uptimeSeconds = uptimeSeconds
        self.pendingApprovals = pendingApprovals
    }
}

public enum IPCResponse: Codable, Equatable, Sendable {
    case pong(IPCPongPayload)
    case approvalDecision(ApprovalDecision)
    case ack(message: String)
    case error(message: String)
}

public enum IPCConstants {
    public static let protocolVersion = "1.0.0"
    public static let defaultFailOpenTimeoutSeconds: TimeInterval = 45.0
    public static let maxLineBytes = 512 * 1024
}

// MARK: - Socket Helper

enum UnixSocketHelper {
    static func makeAddress(path: String) throws -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let utf8 = Array(path.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard utf8.count <= maxLen else {
            throw IPCError.socketPathTooLong(path)
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuf in
            for idx in 0..<utf8.count {
                rawBuf[idx] = UInt8(bitPattern: utf8[idx])
            }
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return addr
    }

    static func disableSigPipe(fd: Int32) {
        var yes: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
    }

    static func setNonBlocking(fd: Int32, enabled: Bool) {
        let flags = fcntl(fd, F_GETFL, 0)
        guard flags >= 0 else { return }
        let newFlags = enabled ? (flags | O_NONBLOCK) : (flags & ~O_NONBLOCK)
        _ = fcntl(fd, F_SETFL, newFlags)
    }

    static func writeAll(fd: Int32, data: Data, deadline: Date) -> Bool {
        var totalWritten = 0
        let count = data.count
        return data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return false }
            while totalWritten < count {
                let remainingMs = Int32(max(1.0, deadline.timeIntervalSinceNow * 1000.0))
                if deadline.timeIntervalSinceNow <= 0 {
                    return false
                }
                var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                let ready = poll(&pfd, 1, min(remainingMs, 1000))
                if ready < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if ready == 0 { continue }
                if (pfd.revents & Int16(POLLERR | POLLHUP | POLLNVAL)) != 0 {
                    return false
                }
                let n = Darwin.write(fd, base.advanced(by: totalWritten), count - totalWritten)
                if n > 0 {
                    totalWritten += n
                } else if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
    }

    static func readLine(fd: Int32, deadline: Date, maxBytes: Int = IPCConstants.maxLineBytes) -> Data? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)

        while true {
            if let newlineIdx = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                return buffer.subdata(in: 0..<newlineIdx)
            }
            if buffer.count >= maxBytes {
                return nil
            }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                return nil
            }
            let waitMs = Int32(max(1.0, min(remaining * 1000.0, 500.0)))
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, waitMs)
            if ready < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if ready == 0 {
                continue
            }
            if (pfd.revents & Int16(POLLIN)) != 0 {
                let n = Darwin.read(fd, &chunk, chunk.count)
                if n > 0 {
                    buffer.append(contentsOf: chunk[0..<n])
                    continue
                } else if n == 0 {
                    return buffer.isEmpty ? nil : buffer
                } else if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR {
                    continue
                } else {
                    return nil
                }
            }
            if (pfd.revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 {
                return buffer.isEmpty ? nil : buffer
            }
        }
    }
}

// MARK: - 0600 Duplex Unix Socket Server (Zero-Timer Event-Driven)

public final class IPCServer: @unchecked Sendable {
    public struct Handlers: Sendable {
        public var onPing: @Sendable () -> IPCPongPayload
        public var onApprovalRequest: @Sendable (ApprovalRequest, @escaping @Sendable (ApprovalDecision) -> Void) -> Void
        public var onApprovalExpired: @Sendable (String) -> Void
        public var onClaudeEvent: @Sendable (IPCClaudeEventPayload) -> Void
        public var onAgentReport: @Sendable (IPCAgentReportPayload) -> Void

        public init(
            onPing: @escaping @Sendable () -> IPCPongPayload,
            onApprovalRequest: @escaping @Sendable (ApprovalRequest, @escaping @Sendable (ApprovalDecision) -> Void) -> Void,
            onApprovalExpired: @escaping @Sendable (String) -> Void = { _ in },
            onClaudeEvent: @escaping @Sendable (IPCClaudeEventPayload) -> Void,
            onAgentReport: @escaping @Sendable (IPCAgentReportPayload) -> Void
        ) {
            self.onPing = onPing
            self.onApprovalRequest = onApprovalRequest
            self.onApprovalExpired = onApprovalExpired
            self.onClaudeEvent = onClaudeEvent
            self.onAgentReport = onAgentReport
        }
    }

    private let socketPath: String
    private let handlers: Handlers
    private let acceptQueue = DispatchQueue(label: "com.qitower.ipc.accept", qos: .userInitiated)
    private let workerQueue = DispatchQueue(label: "com.qitower.ipc.worker", qos: .userInitiated, attributes: .concurrent)

    private var serverFd: Int32 = -1
    private var readSource: DispatchSourceRead?
    private let stateLock = NSLock()
    private var isRunning = false

    public init(socketPath: String = QiTowerPaths.socketPath, handlers: Handlers) {
        self.socketPath = socketPath
        self.handlers = handlers
    }

    deinit {
        stop()
    }

    public func start() throws {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard !isRunning else { return }

        let parentDir = (socketPath as NSString).deletingLastPathComponent
        let fm = FileManager.default
        if !fm.fileExists(atPath: parentDir) {
            try fm.createDirectory(
                atPath: parentDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: Int16(0o700))]
            )
        }
        chmod(parentDir, 0o700)

        // Remove stale socket path before binding.
        unlink(socketPath)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw IPCError.socketCreationFailed(errno)
        }
        UnixSocketHelper.disableSigPipe(fd: fd)
        UnixSocketHelper.setNonBlocking(fd: fd, enabled: true)

        var addr = try UnixSocketHelper.makeAddress(path: socketPath)
        let bindRC = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindRC == 0 else {
            let err = errno
            close(fd)
            throw IPCError.bindFailed(err)
        }

        // Strict owner-only socket permission (0600).
        chmod(socketPath, 0o600)

        guard listen(fd, 32) == 0 else {
            let err = errno
            close(fd)
            unlink(socketPath)
            throw IPCError.listenFailed(err)
        }

        self.serverFd = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections()
        }
        source.setCancelHandler { [fd, path = self.socketPath] in
            close(fd)
            unlink(path)
        }
        self.readSource = source
        self.isRunning = true
        source.resume()
    }

    public func stop() {
        stateLock.lock()
        guard isRunning else {
            stateLock.unlock()
            return
        }
        isRunning = false
        let source = readSource
        readSource = nil
        serverFd = -1
        stateLock.unlock()

        source?.cancel()
    }

    private func acceptPendingConnections() {
        while true {
            var clientAddr = sockaddr_un()
            var addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFd = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(serverFd, sockPtr, &addrLen)
                }
            }
            if clientFd < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    break
                }
                if errno == EINTR {
                    continue
                }
                break
            }

            // Verify peer effective UID matches current user via getpeereid().
            var peerUID: uid_t = 0
            var peerGID: gid_t = 0
            guard getpeereid(clientFd, &peerUID, &peerGID) == 0, peerUID == geteuid() else {
                close(clientFd)
                continue
            }

            UnixSocketHelper.disableSigPipe(fd: clientFd)
            UnixSocketHelper.setNonBlocking(fd: clientFd, enabled: true)

            workerQueue.async { [weak self] in
                self?.handleClient(fd: clientFd)
            }
        }
    }

    private func handleClient(fd: Int32) {
        let readDeadline = Date().addingTimeInterval(3.0)
        guard let lineData = UnixSocketHelper.readLine(fd: fd, deadline: readDeadline) else {
            close(fd)
            return
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        guard let request = try? decoder.decode(IPCRequest.self, from: lineData) else {
            sendResponse(.error(message: "Malformed IPC request"), to: fd)
            close(fd)
            return
        }

        switch request {
        case .ping:
            let pong = handlers.onPing()
            sendResponse(.pong(pong), to: fd)
            close(fd)

        case .claudeEvent(let payload):
            handlers.onClaudeEvent(payload)
            sendResponse(.ack(message: "recorded"), to: fd)
            close(fd)

        case .agentReport(let payload):
            handlers.onAgentReport(payload)
            sendResponse(.ack(message: "reported"), to: fd)
            close(fd)

        case .approvalRequest(let payload):
            handleApprovalClient(fd: fd, payload: payload)
        }
    }

    private func handleApprovalClient(fd: Int32, payload: IPCApprovalPayload) {
        let clampedTimeout = min(max(payload.timeoutSeconds, 5.0), IPCConstants.defaultFailOpenTimeoutSeconds)
        let approval = ApprovalRequest(
            id: payload.requestId,
            sessionId: payload.sessionId,
            agentName: payload.agentName,
            toolName: payload.toolName,
            commandPreview: payload.commandPreview,
            workingDirectory: payload.workingDirectory,
            createdAt: Date(),
            timeoutSeconds: clampedTimeout
        )

        final class OnceGate: @unchecked Sendable {
            private let lock = NSLock()
            private var fired = false
            func tryFire() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                if fired { return false }
                fired = true
                return true
            }
        }

        let gate = OnceGate()

        let finish: @Sendable (ApprovalDecision) -> Void = { [weak self] decision in
            guard gate.tryFire() else { return }
            self?.sendResponse(.approvalDecision(decision), to: fd)
            close(fd)
        }

        // Strict Fail-Open deadline: if operator does not respond within timeout,
        // send passthrough so qitower-hook exits cleanly and falls back to terminal.
        workerQueue.asyncAfter(deadline: .now() + clampedTimeout) { [weak self, handlers = self.handlers, reqId = approval.id] in
            guard gate.tryFire() else { return }
            handlers.onApprovalExpired(reqId)
            let failOpen = ApprovalDecision(requestId: reqId, action: .passthrough, guidanceMessage: nil)
            self?.sendResponse(.approvalDecision(failOpen), to: fd)
            close(fd)
        }

        handlers.onApprovalRequest(approval, finish)
    }

    private func sendResponse(_ response: IPCResponse, to fd: Int32) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard var data = try? encoder.encode(response) else { return }
        data.append(UInt8(ascii: "\n"))
        _ = UnixSocketHelper.writeAll(fd: fd, data: data, deadline: Date().addingTimeInterval(2.0))
    }
}

// MARK: - 0600 Duplex Unix Socket Client (Used by qitower-hook CLI)

public struct IPCClient: Sendable {
    public let socketPath: String

    public init(socketPath: String = QiTowerPaths.socketPath) {
        self.socketPath = socketPath
    }

    /// Sends an IPCRequest and waits up to `readTimeout` seconds for an IPCResponse.
    /// Designed for ultra-low startup overhead with zero Swift Concurrency dependencies.
    public func send(
        _ request: IPCRequest,
        connectTimeout: TimeInterval = 1.5,
        readTimeout: TimeInterval = IPCConstants.defaultFailOpenTimeoutSeconds
    ) throws -> IPCResponse {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw IPCError.socketCreationFailed(errno)
        }
        defer { close(fd) }

        UnixSocketHelper.disableSigPipe(fd: fd)
        UnixSocketHelper.setNonBlocking(fd: fd, enabled: true)

        var addr = try UnixSocketHelper.makeAddress(path: socketPath)
        let connectRC = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }

        if connectRC != 0 {
            let err = errno
            if err == EINPROGRESS {
                var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                let ready = poll(&pfd, 1, Int32(max(100.0, connectTimeout * 1000.0)))
                guard ready > 0 else {
                    throw IPCError.connectFailed(ETIMEDOUT)
                }
                var soErr: Int32 = 0
                var len = socklen_t(MemoryLayout<Int32>.size)
                getsockopt(fd, SOL_SOCKET, SO_ERROR, &soErr, &len)
                guard soErr == 0 else {
                    throw IPCError.connectFailed(soErr)
                }
            } else {
                throw IPCError.connectFailed(err)
            }
        }

        // Verify server peer UID matches current user before sending sensitive payloads.
        var peerUID: uid_t = 0
        var peerGID: gid_t = 0
        guard getpeereid(fd, &peerUID, &peerGID) == 0, peerUID == geteuid() else {
            throw IPCError.peerAuthFailed
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard var payload = try? encoder.encode(request) else {
            throw IPCError.encodingFailed
        }
        payload.append(UInt8(ascii: "\n"))

        let writeDeadline = Date().addingTimeInterval(2.0)
        guard UnixSocketHelper.writeAll(fd: fd, data: payload, deadline: writeDeadline) else {
            throw IPCError.closed
        }

        let readDeadline = Date().addingTimeInterval(readTimeout)
        guard let line = UnixSocketHelper.readLine(fd: fd, deadline: readDeadline) else {
            throw IPCError.timeout
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let response = try? decoder.decode(IPCResponse.self, from: line) else {
            throw IPCError.decodingFailed
        }
        return response
    }
}
