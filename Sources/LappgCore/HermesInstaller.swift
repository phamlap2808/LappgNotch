// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation

/// Cài/gỡ plugin của LappgNotch trong Hermes Agent. Việc bật, tắt plugin giao cho lệnh `hermes`
/// để chính Hermes sửa `config.yaml` (giữ chú thích và thứ tự trong tệp).
public struct HermesInstaller: Sendable {
    public enum InstallError: LocalizedError {
        case commandNotFound
        case commandFailed(String)
        public var errorDescription: String? {
            switch self {
            case .commandNotFound: tr("Không tìm thấy lệnh hermes trên máy.", "The hermes command was not found on this Mac.")
            case let .commandFailed(output): tr("Hermes báo lỗi: \(output)", "Hermes reported an error: \(output)")
            }
        }
    }

    private let home: URL
    private let executable: URL?

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".hermes"),
        executable: URL? = HermesInstaller.findExecutable()
    ) {
        self.home = home
        self.executable = executable
    }

    public static func findExecutable() -> URL? {
        // App mở từ Finder không có PATH của shell nên phải tự tìm.
        [FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false) + "/.local/bin/hermes",
         "/opt/homebrew/bin/hermes", "/usr/local/bin/hermes"]
            .first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(filePath: $0) }
    }

    public var isAvailable: Bool { executable != nil }

    public var isInstalled: Bool {
        guard FileManager.default.fileExists(atPath: codeURL.path(percentEncoded: false)),
              let config = try? String(contentsOf: home.appending(path: "config.yaml"), encoding: .utf8) else { return false }
        return Self.isEnabled(inConfig: config)
    }

    /// Đã kết nối từ bản app cũ, tệp plugin cần thay bằng bản hiện tại.
    public var needsUpdate: Bool {
        isInstalled && (try? String(contentsOf: codeURL, encoding: .utf8)) != HermesPlugin.code
    }

    /// Chạy vài giây vì phải khởi động Hermes; đừng gọi trên main thread.
    public func install() throws {
        let isNew = !FileManager.default.fileExists(atPath: directory.path(percentEncoded: false))
        try writeFiles()
        do {
            try run("enable")
        } catch {
            if isNew { try? FileManager.default.removeItem(at: directory) }
            throw error
        }
    }

    public func writeFiles() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(HermesPlugin.manifest.utf8).write(to: directory.appending(path: "plugin.yaml"), options: .atomic)
        try Data(HermesPlugin.code.utf8).write(to: codeURL, options: .atomic)
    }

    public func uninstall() throws { try run("remove") }

    // MARK: Nội bộ

    private var directory: URL { home.appending(path: "plugins/\(HermesPlugin.name)") }
    private var codeURL: URL { directory.appending(path: "__init__.py") }

    /// Chỉ tìm `lappgnotch` trong `plugins: → enabled:`; không cần cả bộ đọc YAML cho việc này.
    static func isEnabled(inConfig config: String) -> Bool {
        var inPlugins = false
        var enabledIndent: Int?
        for line in config.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text.hasPrefix("#") { continue }
            let indent = line.prefix { $0 == " " }.count
            if indent == 0, !text.hasPrefix("-") {
                inPlugins = text.hasPrefix("plugins:")
                enabledIndent = nil
            } else if inPlugins {
                if text.hasPrefix("enabled:") {
                    enabledIndent = indent
                    if text.contains(/[\[,\s'"]lappgnotch[\],\s'"]/) { return true } // dạng [a, b]
                } else if let base = enabledIndent {
                    if text.hasPrefix("- "), indent >= base {
                        let item = text.dropFirst(2).prefix { $0 != "#" }
                        if item.trimmingCharacters(in: .init(charactersIn: " '\"")) == HermesPlugin.name { return true }
                    } else if indent <= base {
                        enabledIndent = nil
                    }
                }
            }
        }
        return false
    }

    private func run(_ action: String) throws {
        guard let executable else { throw InstallError.commandNotFound }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["plugins", action, HermesPlugin.name]
        process.environment = ProcessInfo.processInfo.environment.merging(
            ["HERMES_HOME": home.path(percentEncoded: false), "NO_COLOR": "1"]
        ) { $1 }
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let timeout = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: timeout)
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        timeout.cancel()
        guard process.terminationStatus == 0 else {
            let tail = text.split(whereSeparator: \.isNewline).suffix(3).joined(separator: " ")
            throw InstallError.commandFailed(tail.isEmpty ? tr("mã \(process.terminationStatus)", "code \(process.terminationStatus)") : tail)
        }
    }
}
