// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation

public enum FocusStatus: Equatable, Sendable {
    case off
    case on(name: String, symbol: String?)
    /// macOS chặn đọc: cần cấp Full Disk Access.
    case needsPermission
    /// Tệp trạng thái không tồn tại hoặc đã đổi định dạng.
    case unavailable
}

/// Đọc trạng thái Focus từ cơ sở dữ liệu của macOS.
///
/// Apple không có API công khai trả về tên Focus; `INFocusStatusCenter` đòi entitlement riêng.
/// Đây là định dạng nội bộ, nên mọi điều không nhận ra đều thành `.unavailable` chứ không đoán là "tắt".
public struct FocusReader: Sendable {
    private let directory: URL

    public init(directory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/DoNotDisturb/DB", directoryHint: .isDirectory)) {
        self.directory = directory
    }

    public func read() -> FocusStatus {
        do {
            let assertions = try Data(contentsOf: directory.appending(path: "Assertions.json"))
            let modes = try? Data(contentsOf: directory.appending(path: "ModeConfigurations.json"))
            return Self.parse(assertions: assertions, modes: modes)
        } catch let error as CocoaError where error.code == .fileReadNoPermission {
            return .needsPermission
        } catch {
            return .unavailable
        }
    }

    static func parse(assertions: Data, modes: Data?) -> FocusStatus {
        guard let store = firstEntry(assertions) else { return .unavailable }
        // Khi không có Focus nào bật, macOS bỏ hẳn khoá storeAssertionRecords.
        guard let records = store["storeAssertionRecords"] as? [[String: Any]], let record = records.last else {
            return .off
        }
        guard let details = record["assertionDetails"] as? [String: Any],
              let identifier = details["assertionDetailsModeIdentifier"] as? String else { return .unavailable }

        let configurations = modes.flatMap(firstEntry)?["modeConfigurations"] as? [String: Any]
        let mode = (configurations?[identifier] as? [String: Any])?["mode"] as? [String: Any]
        return .on(name: mode?["name"] as? String ?? tr("Đang bật", "On"), symbol: mode?["symbolImageName"] as? String)
    }

    private static func firstEntry(_ data: Data) -> [String: Any]? {
        let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (root?["data"] as? [[String: Any]])?.first
    }
}
