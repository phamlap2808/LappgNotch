// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import CryptoKit
import Foundation
import Security

/// Số phiên bản dạng 1.2.3, có hoặc không có chữ "v" ở đầu.
public struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    private let parts: [Int]

    public init?(_ text: String) {
        let fields = (text.hasPrefix("v") ? text.dropFirst() : text[...]).split(separator: ".", omittingEmptySubsequences: false)
        let numbers = fields.compactMap { field in field.allSatisfy(\.isASCII) && !field.hasPrefix("+") && !field.hasPrefix("-") ? Int(field) : nil }
        guard (1...4).contains(fields.count), numbers.count == fields.count else { return nil }
        parts = numbers + Array(repeating: 0, count: max(0, 3 - numbers.count))
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }
    public static func < (a: Self, b: Self) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}

/// Bản mới nhất trên GitHub Releases.
public struct AppRelease: Equatable, Sendable {
    public struct Asset: Equatable, Sendable {
        public let url: URL
        public let size: Int
        public let sha256: String
    }

    public static let repository = "https://github.com/phamlap2808/LappgNotch"
    public static let latestURL = URL(string: "https://api.github.com/repos/phamlap2808/LappgNotch/releases/latest")!

    public let version: AppVersion
    public let page: URL
    /// nil khi bản này không có tệp cho loại máy đang dùng, hoặc GitHub không cho mã kiểm tra.
    public let asset: Asset?

    public init(json: Data, suffix: String = Self.platformSuffix) throws {
        struct Response: Decodable {
            struct File: Decodable {
                let name: String
                let size: Int
                let digest: String?
                let browser_download_url: String
            }
            let tag_name: String
            let assets: [File]
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: json), let version = AppVersion(response.tag_name) else {
            throw UpdateError.badResponse
        }
        self.version = version
        page = URL(string: "\(Self.repository)/releases/tag/\(response.tag_name)")!
        asset = response.assets.first { $0.name.hasSuffix(suffix) }.flatMap { file in
            // Chỉ nhận tệp trong release của đúng repo này, và phải có mã để đối chiếu.
            guard file.browser_download_url.hasPrefix("\(Self.repository)/releases/download/"), let url = URL(string: file.browser_download_url),
                  let digest = file.digest, digest.hasPrefix("sha256:"), digest.count == 71 else { return nil }
            return Asset(url: url, size: file.size, sha256: String(digest.dropFirst(7)).lowercased())
        }
    }

    public static var platformSuffix: String {
        #if arch(arm64)
        "-macos-arm64.zip"
        #else
        "-macos-x86_64.zip"
        #endif
    }
}

public enum UpdateError: LocalizedError, Equatable {
    case badResponse, http(Int), noAsset, corrupted, invalidApp, translocated, notWritable(String)

    public var errorDescription: String? {
        switch self {
        case .badResponse: tr("GitHub trả lời không đọc được.", "GitHub sent an answer the app cannot read.")
        case .http(403), .http(429): tr("GitHub đang giới hạn số lần hỏi. Thử lại sau một giờ.", "GitHub is limiting requests. Try again in an hour.")
        case let .http(code): tr("GitHub báo lỗi \(code).", "GitHub returned error \(code).")
        case .noAsset: tr("Bản này không có tệp cho loại máy Mac này.", "This version has no download for this kind of Mac.")
        case .corrupted: tr("Tệp tải về không khớp mã SHA-256 trên GitHub, nên app chưa thay gì.", "The download does not match its SHA-256 on GitHub, so nothing was changed.")
        case .invalidApp: tr("Tệp tải về không phải bản LappgNotch hợp lệ, nên app chưa thay gì.", "The download is not a valid copy of LappgNotch, so nothing was changed.")
        case .translocated: tr("macOS đang chạy app từ chỗ tạm. Kéo LappgNotch vào thư mục Ứng dụng, mở lại rồi cập nhật.", "macOS is running the app from a temporary place. Move LappgNotch to Applications, reopen it, then update.")
        case let .notWritable(folder): tr("App không có quyền ghi vào \(folder). Hãy tải bản mới từ GitHub.", "The app cannot write to \(folder). Download the new version from GitHub instead.")
        }
    }
}

public enum Updater {
    /// Yêu cầu chỉ mang tên app, không kèm gì về máy hay người dùng.
    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("LappgNotch", forHTTPHeaderField: "User-Agent")
        return request
    }

    private static func check(_ response: URLResponse) throws {
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw UpdateError.http(status) }
    }

    public static func latest() async throws -> AppRelease {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request(AppRelease.latestURL))
        try check(response)
        return try AppRelease(json: data)
    }

    /// Tải, đối chiếu mã, kiểm tra app rồi thay app cũ. Lỗi ở bước nào thì app cũ vẫn nguyên.
    public static func install(_ release: AppRelease, over app: URL) async throws {
        guard let asset = release.asset else { throw UpdateError.noAsset }
        try checkLocation(app)
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (archive, response) = try await session.download(for: request(asset.url))
        defer { try? FileManager.default.removeItem(at: archive) }
        try check(response)
        try install(archive: archive, asset: asset, version: release.version, over: app)
    }

    static func checkLocation(_ app: URL) throws {
        let path = app.path(percentEncoded: false), folder = app.deletingLastPathComponent().path(percentEncoded: false)
        if path.contains("/AppTranslocation/") { throw UpdateError.translocated }
        guard FileManager.default.isWritableFile(atPath: folder), FileManager.default.isWritableFile(atPath: path) else {
            throw UpdateError.notWritable(folder)
        }
    }

    static func install(archive: URL, asset: AppRelease.Asset, version: AppVersion, over app: URL) throws {
        let data = try Data(contentsOf: archive, options: .mappedIfSafe)
        guard data.count == asset.size, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == asset.sha256 else {
            throw UpdateError.corrupted
        }
        // Cùng ổ đĩa với app cũ để bước thay là một lần đổi tên.
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let ditto = Process()
        ditto.executableURL = URL(filePath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archive.path(percentEncoded: false), folder.path(percentEncoded: false)]
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        let new = folder.appending(path: "LappgNotch.app")
        guard ditto.terminationStatus == 0, isValid(new, version: version, identifier: identifier(of: app)) else { throw UpdateError.invalidApp }
        _ = try FileManager.default.replaceItemAt(app, withItemAt: new)
    }

    private static func info(_ app: URL) -> [String: Any]? {
        // Không dùng Bundle: nó nhớ Info.plist cũ theo đường dẫn.
        (try? Data(contentsOf: app.appending(path: "Contents/Info.plist")))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
    }

    static func identifier(of app: URL) -> String? { info(app)?["CFBundleIdentifier"] as? String }
    public static func version(of app: URL) -> AppVersion? {
        (info(app)?["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init)
    }

    private static func isValid(_ app: URL, version: AppVersion, identifier: String?) -> Bool {
        guard let identifier, self.identifier(of: app) == identifier, self.version(of: app) == version else { return false }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSCheckAllArchitectures)
        return SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    }

    /// Mở lại app sau khi tiến trình này thoát hẳn, vì hai bản không chạy cùng lúc được.
    public static func reopenAfterExit(_ app: URL) throws {
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = [
            "-c", #"while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open "$2""#,
            "sh", String(ProcessInfo.processInfo.processIdentifier), app.path(percentEncoded: false)
        ]
        shell.standardInput = FileHandle.nullDevice
        shell.standardOutput = FileHandle.nullDevice
        shell.standardError = FileHandle.nullDevice
        try shell.run()
    }
}
