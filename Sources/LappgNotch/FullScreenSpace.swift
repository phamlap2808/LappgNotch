// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import AppKit

extension NSScreen {
    /// Màn hình này có đang ở không gian toàn màn hình không.
    ///
    /// macOS không có API công khai cho việc này. Không đọc được thì coi như không.
    var isShowingFullScreenSpace: Bool {
        typealias Connection = @convention(c) () -> Int32
        typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
        let anyLibrary = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let connection = dlsym(anyLibrary, "CGSMainConnectionID"),
              let copySpaces = dlsym(anyLibrary, "CGSCopyManagedDisplaySpaces"),
              let number = deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
              let displays = unsafeBitCast(copySpaces, to: CopySpaces.self)(
                  unsafeBitCast(connection, to: Connection.self)()
              )?.takeRetainedValue() as? [[String: Any]] else { return false }

        let identifier = CFUUIDCreateString(nil, uuid) as String
        // "Main" xuất hiện khi tắt "Displays have separate Spaces".
        let display = displays.first { $0["Display Identifier"] as? String == identifier }
            ?? displays.first { $0["Display Identifier"] as? String == "Main" }
        return (display?["Current Space"] as? [String: Any])?["type"] as? Int == 4
    }
}
