// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Darwin
import Foundation

/// Nhận JSON từ hook Claude Code và plugin Hermes qua Unix socket chỉ người dùng hiện tại truy cập được.
/// Không mở cổng mạng nào.
public final class HookServer: Sendable {
    public enum ServerError: Error { case pathTooLong, system(call: String, code: Int32) }

    private static let maximumPayload = 16 * 1024 * 1024
    private let descriptor: Int32
    private let source: any DispatchSourceRead

    /// `host` là máy ở đầu kia của socket; nil khi là chính máy này.
    public init(path: String, host: String? = nil, onEvent: @escaping @Sendable (ClaudeEvent) -> Void) throws {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw ServerError.pathTooLong }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }

        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        unlink(path) // socket cũ còn sót nếu lần trước app bị tắt đột ngột

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ServerError.system(call: "socket", code: errno) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 64) == 0 else {
            let code = errno
            close(fd)
            throw ServerError.system(call: "bind/listen", code: code)
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)

        // Hàng đợi nối tiếp giữ đúng thứ tự sự kiện. Mỗi kết nối chỉ kéo dài vài mili giây.
        let queue = DispatchQueue(label: "LappgNotch.HookServer")
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler {
            while case let client = accept(fd, nil, nil), client >= 0 {
                if let event = Self.readEvent(from: client) { onEvent(host.map(event.from) ?? event) }
                close(client)
            }
        }
        source.setCancelHandler {
            close(fd)
            unlink(path)
        }
        source.resume()
        descriptor = fd
        self.source = source
    }

    public func stop() { source.cancel() }

    deinit { source.cancel() }

    /// Chấp nhận cả hook bản cũ, vốn chỉ gửi JSON.
    static func parse(_ data: Data) -> ClaudeEvent? {
        var json = data
        var origin: SessionOrigin?
        if data.starts(with: Data(SessionOrigin.headerPrefix.utf8)), let end = data.firstIndex(of: 0x0A) {
            origin = SessionOrigin(header: String(decoding: data[..<end], as: UTF8.self))
            json = data[data.index(after: end)...]
        }
        var event = try? JSONDecoder().decode(ClaudeEvent.self, from: json)
        event?.origin = origin
        return event
    }

    private static func readEvent(from client: Int32) -> ClaudeEvent? {
        _ = fcntl(client, F_SETFL, 0)
        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count < maximumPayload {
            let count = read(client, &chunk, chunk.count)
            guard count > 0 else { break }
            data.append(contentsOf: chunk[0 ..< count])
            // nc giữ kết nối tới khi phía này đóng, nên dừng ngay khi đã đủ một JSON.
            let last = data.last { !($0 == 0x20 || $0 == 0x0A || $0 == 0x0D) }
            if last == UInt8(ascii: "}"), let event = parse(data) {
                return event
            }
        }
        return nil
    }
}
