// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation

/// Thêm/gỡ hook của LappgNotch trong `~/.claude/settings.json`, giữ nguyên mọi hook khác.
public struct HookInstaller: Sendable {
    public enum InstallError: LocalizedError {
        case unreadableSettings
        public var errorDescription: String? {
            tr("settings.json không phải JSON hợp lệ nên app không sửa. Hãy kiểm tra lại tệp rồi thử lại.", "settings.json is not valid JSON, so the app left it alone. Check the file and try again.")
        }
    }

    /// Lệnh hook, và dấu hiệu để nhận ra nó trong settings.json.
    struct Hook: Sendable {
        var command: String
        var marker: String
    }

    private static let local = Hook(command: command, marker: "LappgNotch/hook.sock")

    static let events = [
        "SessionStart", "SessionEnd", "UserPromptSubmit", "PermissionRequest", "Notification",
        "PostToolUse", "PostToolUseFailure", "TaskCreated", "TaskCompleted", "Stop", "StopFailure", "Interrupt",
    ]

    /// stdout bị bỏ vì với vài sự kiện, Claude đọc stdout của hook vào ngữ cảnh.
    /// Luôn thoát mã 0: app không chạy thì Claude vẫn làm việc bình thường.
    static let command =
        #"{ printf 'lappg1\t%s\t%s\n' "$CLAUDE_CODE_HOST_SESSION_ID" "$__CFBundleIdentifier"; cat; } | /usr/bin/nc -U -w 1 "$HOME/Library/Application Support/LappgNotch/hook.sock" >/dev/null 2>&1 || true"#

    public static let defaultSocketPath = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/LappgNotch/hook.sock").path(percentEncoded: false)

    private let settingsURL: URL

    public init(settingsURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: ".claude/settings.json")) {
        // Nhiều người symlink dotfiles; ghi vào tệp thật để không phá liên kết.
        self.settingsURL = settingsURL.resolvingSymlinksInPath()
    }

    public var isInstalled: Bool {
        guard let hooks = (try? load())?["hooks"] as? [String: Any] else { return false }
        return Self.events.allSatisfy { event in
            (hooks[event] as? [[String: Any]] ?? []).contains { Self.isOurs($0, Self.local) }
        }
    }

    /// Đã kết nối từ bản app cũ, lệnh hook cần thay bằng bản hiện tại.
    public var needsUpdate: Bool {
        guard let hooks = (try? load())?["hooks"] as? [String: Any] else { return false }
        return hooks.values.contains { groups in
            (groups as? [[String: Any]] ?? []).contains { group in
                (group["hooks"] as? [[String: Any]] ?? []).contains {
                    guard let command = $0["command"] as? String else { return false }
                    return command.contains(Self.local.marker) && command != Self.command
                }
            }
        }
    }

    public func install() throws { try save(Self.addingHooks(Self.local, to: try load())) }

    public func uninstall() throws {
        try save(Self.removingHooks(Self.local, from: try load()))
    }

    // MARK: Nội bộ

    /// Sửa nội dung settings.json của máy khác. Trả về nil khi không có gì phải đổi.
    static func rewrite(_ text: String, hook: Hook, install: Bool) throws -> String? {
        let isEmpty = text.allSatisfy(\.isWhitespace)
        let old = isEmpty ? [:] : try parse(Data(text.utf8))
        let new = install ? try addingHooks(hook, to: old) : removingHooks(hook, from: old)
        if (old as NSDictionary).isEqual(to: new) { return nil }
        return String(decoding: try serialize(new), as: UTF8.self)
    }

    private static func addingHooks(_ hook: Hook, to settings: [String: Any]) throws -> [String: Any] {
        var settings = removingHooks(hook, from: settings)
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        for event in events {
            // Sai kiểu nghĩa là ta không hiểu cấu trúc: không được ghi đè.
            guard hooks[event] == nil || hooks[event] is [[String: Any]] else { throw InstallError.unreadableSettings }
            let entry: [String: Any] = ["hooks": [["type": "command", "command": hook.command, "timeout": 5]]]
            hooks[event] = (hooks[event] as? [[String: Any]] ?? []) + [entry]
        }
        settings["hooks"] = hooks
        return settings
    }

    private static func isOurs(_ group: [String: Any], _ hook: Hook) -> Bool {
        (group["hooks"] as? [[String: Any]] ?? []).contains { ($0["command"] as? String)?.contains(hook.marker) == true }
    }

    private static func removingHooks(_ hook: Hook, from settings: [String: Any]) -> [String: Any] {
        guard var hooks = settings["hooks"] as? [String: Any] else { return settings }
        for (event, value) in hooks {
            guard let groups = value as? [[String: Any]], groups.contains(where: { isOurs($0, hook) }) else { continue }
            let kept: [[String: Any]] = groups.compactMap { group in
                guard isOurs(group, hook), let entries = group["hooks"] as? [[String: Any]] else { return group }
                let others = entries.filter { ($0["command"] as? String)?.contains(hook.marker) != true }
                guard !others.isEmpty else { return nil }
                var group = group
                group["hooks"] = others
                return group
            }
            hooks[event] = kept.isEmpty ? nil : kept
        }
        var settings = settings
        settings["hooks"] = hooks.isEmpty ? nil : hooks
        return settings
    }

    private static func parse(_ data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["hooks"] == nil || object["hooks"] is [String: Any] else {
            throw InstallError.unreadableSettings
        }
        return object
    }

    private static func serialize(_ settings: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys])
    }

    private func load() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: settingsURL.path(percentEncoded: false)) else { return [:] }
        return try Self.parse(Data(contentsOf: settingsURL))
    }

    private func save(_ settings: [String: Any]) throws {
        let manager = FileManager.default
        let path = settingsURL.path(percentEncoded: false)
        let data = try Self.serialize(settings)
        try manager.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        var permissions: Any = 0o600
        if manager.fileExists(atPath: path) {
            permissions = try manager.attributesOfItem(atPath: path)[.posixPermissions] ?? permissions
            let stamp = Date.now.formatted(.verbatim(
                "\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
                timeZone: .current, calendar: .init(identifier: .gregorian)
            ))
            let backup = settingsURL.appendingPathExtension("lappgnotch-\(stamp).bak")
            if !manager.fileExists(atPath: backup.path(percentEncoded: false)) {
                try manager.copyItem(at: settingsURL, to: backup)
            }
        }
        try data.write(to: settingsURL, options: .atomic)
        try manager.setAttributes([.posixPermissions: permissions], ofItemAtPath: path)
    }
}
