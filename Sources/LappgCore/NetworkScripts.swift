// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation

/// Chạy các tệp của người dùng khi mạng đổi, theo quy ước của NetworkManager-dispatcher:
/// tham số 1 là cổng, tham số 2 là việc vừa xảy ra; chi tiết ở biến môi trường.
public struct NetworkScripts: Sendable {
    public let folder: URL
    private let timeout: TimeInterval

    public init(folder: URL, timeout: TimeInterval = 30) {
        self.folder = folder
        self.timeout = timeout
    }

    public static func arguments(for event: NetworkEvent, status: NetworkStatus) -> (action: String, environment: [String: String]) {
        var environment = ["CONNECTIVITY_STATE": status.connectivity.name]
        environment["DEVICE_IP_IFACE"] = status.link?.interface
        environment["IP4_ADDRESS"] = status.link?.address
        environment["IP4_GATEWAY"] = status.link?.router
        switch event {
        case .connected: return ("up", environment)
        case .disconnected: return ("down", environment)
        case .needsLogin, .noInternet, .online: return ("connectivity-change", environment)
        case let .vpnUp(name):
            environment["CONNECTION_ID"] = name
            return ("vpn-up", environment)
        case let .vpnDown(name):
            environment["CONNECTION_ID"] = name
            return ("vpn-down", environment)
        }
    }

    /// Tệp mà người khác sửa được thì không chạy.
    public func runnable() -> [URL] {
        guard isPrivate(folder) else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return files.filter { file in
            // attributesOfItem không đi theo liên kết, nên liên kết trỏ ra ngoài bị loại ở đây.
            (try? FileManager.default.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType) == .typeRegular
                && isPrivate(file) && FileManager.default.isExecutableFile(atPath: file.path)
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func isPrivate(_ url: URL) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let mode = attributes[.posixPermissions] as? Int, let owner = attributes[.ownerAccountID] as? Int else { return false }
        return owner == Int(getuid()) && mode & 0o022 == 0
    }

    public func createFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    /// Chạy lần lượt theo tên. Trả về những tệp hỏng. Gọi ngoài main thread.
    public func run(_ event: NetworkEvent, status: NetworkStatus) -> [String] {
        let (action, details) = Self.arguments(for: event, status: status)
        return runnable().compactMap { file in
            let process = Process()
            process.executableURL = file
            process.arguments = [status.link?.interface ?? "none", action]
            process.environment = ProcessInfo.processInfo.environment.merging(details) { $1 }
            process.currentDirectoryURL = folder
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            let finished = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in finished.signal() }
            do { try process.run() } catch { return "\(file.lastPathComponent): \(error.localizedDescription)" }
            if finished.wait(timeout: .now() + timeout) == .timedOut {
                process.terminate()
                if finished.wait(timeout: .now() + 2) == .timedOut { kill(process.processIdentifier, SIGKILL) }
                return tr("\(file.lastPathComponent): quá \(Int(timeout)) giây", "\(file.lastPathComponent): over \(Int(timeout))s")
            }
            return process.terminationStatus == 0 ? nil : tr("\(file.lastPathComponent): mã \(process.terminationStatus)", "\(file.lastPathComponent): code \(process.terminationStatus)")
        }
    }
}

extension Connectivity {
    /// Tên theo NetworkManager, để dùng lại được script sẵn có.
    var name: String {
        switch self {
        case .unknown: "UNKNOWN"
        case .none: "NONE"
        case .portal: "PORTAL"
        case .limited: "LIMITED"
        case .full: "FULL"
        }
    }
}
