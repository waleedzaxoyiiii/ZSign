import Foundation
import Darwin

/// Short-lived loopback-only server used by Apple's installation service.
/// The signed IPA is never sent to the remote manifest generator.
final class LocalInstallServer: @unchecked Sendable {
    private let lock = NSLock()
    private var listener: Int32 = -1
    private var running = false
    private var token = ""
    private var ipaURL: URL?
    private var delivered = false
    private var deliveryHandler: (() -> Void)?

    var onPackageDelivered: (() -> Void)? {
        get {
            lock.lock(); defer { lock.unlock() }
            return deliveryHandler
        }
        set {
            lock.lock(); defer { lock.unlock() }
            deliveryHandler = newValue
        }
    }

    func start(ipaURL: URL) throws -> URL {
        guard FileManager.default.fileExists(atPath: ipaURL.path) else {
            throw SignerError.cannotStartLocalServer("signed IPA file is missing")
        }
        stop()
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SignerError.cannotStartLocalServer(String(cString: strerror(errno))) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let reason = String(cString: strerror(errno))
            Darwin.close(fd)
            throw SignerError.cannotStartLocalServer(reason)
        }
        guard Darwin.listen(fd, SOMAXCONN) == 0 else {
            let reason = String(cString: strerror(errno))
            Darwin.close(fd)
            throw SignerError.cannotStartLocalServer(reason)
        }

        var boundAddress = sockaddr_in()
        var boundLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &boundAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &boundLength)
            }
        }
        guard nameResult == 0 else {
            let reason = String(cString: strerror(errno))
            Darwin.close(fd)
            throw SignerError.cannotStartLocalServer(reason)
        }

        let newToken = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        lock.lock()
        listener = fd
        running = true
        token = newToken
        self.ipaURL = ipaURL
        delivered = false
        lock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.acceptLoop(fd: fd)
        }
        let port = UInt16(bigEndian: boundAddress.sin_port)
        guard let url = URL(string: "http://127.0.0.1:\(port)/\(newToken)/app.ipa") else {
            stop()
            throw SignerError.cannotStartLocalServer("could not create the local package URL")
        }
        return url
    }

    func stop() {
        lock.lock()
        let fd = listener
        listener = -1
        running = false
        ipaURL = nil
        lock.unlock()
        if fd >= 0 {
            _ = Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
        }
    }

    private func acceptLoop(fd: Int32) {
        while isRunning {
            let client = Darwin.accept(fd, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                if !isRunning { break }
                usleep(10_000)
                continue
            }
            var noSignal: Int32 = 1
            _ = withUnsafePointer(to: &noSignal) {
                Darwin.setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, $0, socklen_t(MemoryLayout<Int32>.size))
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handle(client)
                Darwin.close(client)
            }
        }
    }

    private var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return running
    }

    private func handle(_ client: Int32) {
        var requestData = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        let terminator = Data([13, 10, 13, 10])
        while requestData.count < 16_384 && requestData.range(of: terminator) == nil {
            let received = buffer.withUnsafeMutableBytes { raw in
                Darwin.recv(client, raw.baseAddress, raw.count, 0)
            }
            if received < 0, errno == EINTR { continue }
            guard received > 0 else { return }
            requestData.append(contentsOf: buffer.prefix(received))
        }
        guard let headerEnd = requestData.range(of: terminator)?.lowerBound,
              let headers = String(data: requestData[..<headerEnd], encoding: .utf8) else { return }
        let lines = headers.components(separatedBy: "\r\n")
        guard let firstLine = lines.first else { return }
        let requestParts = firstLine.split(separator: " ")
        guard requestParts.count >= 2 else { return }
        let method = String(requestParts[0]).uppercased()
        let path = String(requestParts[1])
        guard method == "GET" || method == "HEAD" else {
            sendResponse(client, status: "405 Method Not Allowed", body: Data(), headers: "Allow: GET, HEAD\r\n")
            return
        }
        lock.lock()
        let expectedPath = "/\(token)/app.ipa"
        let currentIPA = ipaURL
        let serving = running
        lock.unlock()
        guard serving, path == expectedPath, let ipaURL = currentIPA else {
            sendResponse(client, status: "404 Not Found", body: Data())
            return
        }
        let rangeHeader = lines.dropFirst().first { $0.lowercased().hasPrefix("range:") }
            .map { String($0.dropFirst("range:".count)).trimmingCharacters(in: .whitespaces) }
        sendFile(client, ipaURL: ipaURL, headOnly: method == "HEAD", rangeHeader: rangeHeader)
    }

    private func sendFile(_ client: Int32, ipaURL: URL, headOnly: Bool, rangeHeader: String?) {
        guard let handle = try? FileHandle(forReadingFrom: ipaURL),
              let size = try? handle.seekToEnd() else {
            sendResponse(client, status: "500 Internal Server Error", body: Data())
            return
        }
        let fileSize = Int64(size)
        guard fileSize > 0 else {
            try? handle.close()
            sendResponse(client, status: "404 Not Found", body: Data())
            return
        }

        var start: Int64 = 0
        var end = fileSize - 1
        var partial = false
        if let rangeHeader, rangeHeader.lowercased().hasPrefix("bytes=") {
            let value = String(rangeHeader.dropFirst("bytes=".count))
            if !value.contains(","), let dash = value.firstIndex(of: "-") {
                let left = String(value[..<dash])
                let right = String(value[value.index(after: dash)...])
                if left.isEmpty, let suffix = Int64(right), suffix > 0 {
                    start = max(0, fileSize - suffix)
                    partial = true
                } else if let requestedStart = Int64(left), requestedStart >= 0 {
                    start = requestedStart
                    if !right.isEmpty, let requestedEnd = Int64(right), requestedEnd >= requestedStart {
                        end = min(requestedEnd, fileSize - 1)
                    }
                    partial = true
                }
            }
        }
        guard start < fileSize, start <= end else {
            try? handle.close()
            sendResponse(client, status: "416 Range Not Satisfiable", body: Data(), headers: "Content-Range: bytes */\(fileSize)\r\n")
            return
        }
        let length = end - start + 1
        guard (try? handle.seek(toOffset: UInt64(start))) != nil else {
            try? handle.close()
            sendResponse(client, status: "500 Internal Server Error", body: Data())
            return
        }
        let status = partial ? "206 Partial Content" : "200 OK"
        var extra = "Accept-Ranges: bytes\r\n"
        if partial { extra += "Content-Range: bytes \(start)-\(end)/\(fileSize)\r\n" }
        let header = "HTTP/1.1 \(status)\r\nContent-Type: application/octet-stream\r\nContent-Length: \(length)\r\n\(extra)Connection: close\r\n\r\n"
        guard sendAll(client, Data(header.utf8)) else { try? handle.close(); return }
        if headOnly { try? handle.close(); return }

        var remaining = length
        var deliveredBytes: Int64 = 0
        while remaining > 0, isRunning {
            let count = Int(min(Int64(256 * 1024), remaining))
            guard let chunk = try? handle.read(upToCount: count),
                  !chunk.isEmpty,
                  sendAll(client, chunk) else { break }
            deliveredBytes += Int64(chunk.count)
            remaining -= Int64(chunk.count)
        }
        try? handle.close()
        if remaining == 0, start == 0, deliveredBytes == fileSize {
            reportDelivered()
        }
    }

    private func reportDelivered() {
        lock.lock()
        guard !delivered else { lock.unlock(); return }
        delivered = true
        let handler = deliveryHandler
        lock.unlock()
        DispatchQueue.main.async { handler?() }
    }

    private func sendResponse(_ client: Int32, status: String, body: Data, headers: String = "") {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: text/plain\r\nContent-Length: \(body.count)\r\n\(headers)Connection: close\r\n\r\n"
        _ = sendAll(client, Data(header.utf8))
        _ = sendAll(client, body)
    }

    private func sendAll(_ fd: Int32, _ data: Data) -> Bool {
        var sent = 0
        return data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return data.isEmpty }
            while sent < data.count {
                let count = Darwin.send(fd, base.advanced(by: sent), data.count - sent, 0)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                sent += count
            }
            return true
        }
    }
}
