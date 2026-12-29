// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation

/// Máy khác (VM, server) mà app nối tới qua SSH.
public struct RemoteHost: Codable, Identifiable, Equatable, Sendable {
    /// Cũng là tên socket trên máy kia, nên nhiều máy Mac dùng chung một VM không giẫm lên nhau.
    public let id: String
    /// Như gõ sau lệnh `ssh`: tên trong ~/.ssh/config, `user@host` hoặc `ssh://user@host:port`.
    public let destination: String

    /// nil khi chuỗi có thể bị ssh hiểu thành tuỳ chọn, hoặc chứa ký tự lạ.
    public init?(destination: String) {
        let text = destination.trimmingCharacters(in: .whitespaces)
        guard text.wholeMatch(of: /(ssh:\/\/)?[A-Za-z0-9_\[][A-Za-z0-9._@:%\[\]-]{0,250}/) != nil else { return nil }
        self.destination = text
        id = String(UUID().uuidString.prefix(8)).lowercased()
    }

    /// Tên ngắn để hiện ở notch.
    public var name: String {
        let host = destination.replacing(/^ssh:\/\//, with: "").split(separator: "@").last.map(String.init) ?? destination
        return host.replacing(/:\d+$/, with: "")
    }
}

public enum RemoteError: LocalizedError, Equatable {
    case permissionDenied, unknownHostKey, noAgent, noRuntime, noForwarding, settingsChanged, timedOut
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied: tr("SSH từ chối đăng nhập. App chỉ dùng khoá SSH hoặc ssh-agent, không hỏi mật khẩu.", "SSH refused the login. The app only uses SSH keys or ssh-agent and never asks for a password.")
        case .unknownHostKey: tr("Chưa xác nhận được khoá của máy này. Hãy mở Terminal và chạy ssh tới máy đó một lần.", "The host key could not be verified. Open Terminal and connect to that machine with ssh once.")
        case .noAgent: tr("Không tìm thấy Claude Code hay Hermes Agent trên máy đó.", "Neither Claude Code nor Hermes Agent was found on that machine.")
        case .noRuntime: tr("Máy đó cần có python3 hoặc perl để gửi thông báo.", "That machine needs python3 or perl to send notifications.")
        case .noForwarding: tr("Máy chủ SSH không cho chuyển tiếp socket (AllowStreamLocalForwarding).", "The SSH server does not allow socket forwarding (AllowStreamLocalForwarding).")
        case .settingsChanged: tr("settings.json trên máy đó vừa bị thay đổi. Hãy thử lại.", "settings.json on that machine has just changed. Try again.")
        case .timedOut: tr("Máy đó không phản hồi kịp.", "That machine did not respond in time.")
        case let .failed(text): text.isEmpty ? tr("SSH dừng đột ngột.", "SSH stopped unexpectedly.") : text
        }
    }

    /// Thử lại cũng vô ích, mà đăng nhập sai liên tục còn có thể bị máy chủ chặn.
    var needsUser: Bool { self == .permissionDenied || self == .unknownHostKey || self == .noForwarding }

    init(stderr: String) {
        if stderr.contains("Permission denied") || stderr.contains("Too many authentication failures") {
            self = .permissionDenied
        } else if stderr.contains("Host key verification failed") {
            self = .unknownHostKey
        } else {
            self = .failed(stderr.split(whereSeparator: \.isNewline).last.map(String.init) ?? "")
        }
    }
}

/// Chạy script `sh` trên máy kia. Script đi qua stdin nên không phụ thuộc shell đăng nhập (fish, zsh…).
struct RemoteShell: Sendable {
    let host: RemoteHost
    var executable = URL(filePath: "/usr/bin/ssh")

    func process(options: [String]) -> Process {
        let process = Process()
        process.executableURL = executable
        process.arguments = [
            "-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10",
            "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=3",
            // Dùng kết nối riêng: qua kết nối chung thì socket chuyển tiếp không đóng theo app.
            "-o", "ControlMaster=no", "-o", "ControlPath=none", "-o", "RemoteCommand=none",
        ] + options + ["--", host.destination, "sh"]
        return process
    }

    /// Chặn luồng gọi; đừng dùng trên main thread.
    func run(_ script: String, timeout: TimeInterval = 40) throws -> String {
        let process = process(options: ["-o", "ClearAllForwardings=yes"])
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let stderr = DrainedText(errors)
        let expired = Flag()
        let timer = DispatchWorkItem { expired.set(); process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        input.fileHandleForWriting.writeIgnoringClosedPipe(script)
        try? input.fileHandleForWriting.close()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        timer.cancel()
        if expired.isSet { throw RemoteError.timedOut }
        guard process.terminationStatus == 0 else { throw RemoteError(stderr: stderr.value) }
        return text
    }
}

/// Cài/gỡ hook Claude Code và plugin Hermes trên máy kia.
public struct RemoteInstaller: Sendable {
    let shell: RemoteShell

    public init(host: RemoteHost) { shell = RemoteShell(host: host) }
    init(shell: RemoteShell) { self.shell = shell }

    static let hook = HookInstaller.Hook(
        command: #"[ ! -x "$HOME/.lappgnotch/hook" ] || "$HOME/.lappgnotch/hook" >/dev/null 2>&1 || true"#,
        marker: ".lappgnotch/hook"
    )

    /// Gửi stdin tới mọi máy Mac đang nối. Không có ai nối thì thoát ngay.
    static let hookScript = #"""
    #!/bin/sh
    # SPDX-License-Identifier: GPL-3.0-or-later
    # Managed by LappgNotch: forwards Claude Code hook events over the SSH-forwarded socket.
    cd "$HOME/.lappgnotch" 2>/dev/null || exit 0
    set -- *.sock
    [ -S "$1" ] || exit 0
    if command -v python3 >/dev/null 2>&1; then
      exec python3 -c '
    import os, socket, sys
    data = ("lappg1\t%s\t\n" % os.environ.get("CLAUDE_CODE_HOST_SESSION_ID", "")).encode() + sys.stdin.buffer.read()
    for path in sys.argv[1:]:
        try:
            with socket.socket(socket.AF_UNIX) as client:
                client.settimeout(1)
                client.connect(path)
                client.sendall(data)
        except OSError:
            pass
    ' "$@"
    fi
    exec perl -MSocket -e '
    $SIG{PIPE} = "IGNORE"; $SIG{ALRM} = sub { exit 0 }; alarm 3;
    my $id = $ENV{CLAUDE_CODE_HOST_SESSION_ID} // "";
    my $data = do { local $/; <STDIN> };
    for my $path (@ARGV) {
      socket(my $client, PF_UNIX, SOCK_STREAM, 0) or next;
      connect($client, sockaddr_un($path)) or next;
      select((select($client), $| = 1)[0]);
      print $client "lappg1\t$id\t\n$data";
      close $client;
    }
    ' "$@"

    """#

    private static let path = #"PATH="$HOME/.local/bin:$HOME/.claude/local:/opt/homebrew/bin:/usr/local/bin:$PATH""#
    private static let pluginDirectory = #""${HERMES_HOME:-$HOME/.hermes}/plugins/lappgnotch""#

    /// Heredoc có dấu nháy: shell không diễn giải nội dung.
    private static func write(_ text: String, to path: String) -> String {
        let end = "LAPPG_\(UUID().uuidString.prefix(8))"
        return "cat > \(path) <<'\(end)'\n\(text)\(text.hasSuffix("\n") ? "" : "\n")\(end)\n"
    }

    /// Dòng `LAPPG:khoá=giá trị`; phần khác có thể là lời chào từ .bashrc của người dùng.
    private static func value(_ key: String, in output: String) -> String? {
        output.split(separator: "\n").last { $0.hasPrefix("LAPPG:\(key)=") }
            .map { String($0.dropFirst("LAPPG:\(key)=".count)) }
    }

    private struct Status {
        var hasClaude, hasHermes, hasRuntime: Bool
        var settings: String?
        var checksum: String
    }

    private func status() throws -> Status {
        let output = try shell.run(#"""
        \#(Self.path)
        f="$HOME/.claude/settings.json"
        if [ -d "$HOME/.claude" ] || command -v claude >/dev/null 2>&1; then echo LAPPG:claude=1; fi
        if command -v hermes >/dev/null 2>&1; then echo LAPPG:hermes=1; fi
        if command -v python3 >/dev/null 2>&1 || perl -MSocket -e 1 >/dev/null 2>&1; then echo LAPPG:runtime=1; fi
        if [ -f "$f" ]; then
          echo "LAPPG:sum=$(cksum < "$f")"
          echo LAPPG:begin; cat "$f"; echo; echo LAPPG:end
        fi
        echo LAPPG:ok=1
        """#)
        guard Self.value("ok", in: output) != nil else { throw RemoteError.failed(tr("Máy đó không chạy được lệnh sh.", "That machine could not run sh.")) }
        var settings: String?
        if let start = output.range(of: "LAPPG:begin\n"), let end = output.range(of: "\nLAPPG:end", options: .backwards) {
            settings = start.upperBound <= end.lowerBound ? String(output[start.upperBound ..< end.lowerBound]) : ""
        }
        return Status(
            hasClaude: Self.value("claude", in: output) != nil, hasHermes: Self.value("hermes", in: output) != nil,
            hasRuntime: Self.value("runtime", in: output) != nil,
            settings: settings, checksum: Self.value("sum", in: output) ?? ""
        )
    }

    /// Sao lưu, rồi thay tệp mà vẫn giữ quyền và symlink. Dừng nếu tệp đã đổi từ lúc đọc.
    private static func replaceSettings(with text: String, checksum: String) -> String {
        #"""
        mkdir -p "$HOME/.claude"
        f="$HOME/.claude/settings.json"
        if [ -f "$f" ]; then
          [ "$(cksum < "$f")" = "\#(checksum)" ] || { echo LAPPG:changed=1; exit 0; }
          f=$(readlink -f "$f")
          cp -p "$f" "$f.lappgnotch-$(date +%Y%m%d-%H%M%S).bak"
          cp -p "$f" "$f.lappgnotch.tmp"
        elif [ -n "\#(checksum)" ]; then echo LAPPG:changed=1; exit 0
        else (umask 077; : > "$f.lappgnotch.tmp"); fi

        """# + write(text, to: #""$f.lappgnotch.tmp""#) + #"""
        mv -f "$f.lappgnotch.tmp" "$f"

        """#
    }

    private static let writeHook = """
    umask 077
    mkdir -p "$HOME/.lappgnotch"

    """ + write(hookScript, to: #""$HOME/.lappgnotch/hook.tmp""#) + """
    chmod 700 "$HOME/.lappgnotch/hook.tmp" && mv -f "$HOME/.lappgnotch/hook.tmp" "$HOME/.lappgnotch/hook"

    """

    private static let writePlugin = "mkdir -p \(pluginDirectory)\n"
        + write(HermesPlugin.manifest, to: pluginDirectory + "/plugin.yaml")
        + write(HermesPlugin.code, to: pluginDirectory + "/__init__.py")

    public struct Installation: Equatable, Sendable {
        public var agents: [Agent]
        /// Máy có Hermes nhưng lệnh `hermes` báo lỗi. Claude vẫn dùng được nên không coi là hỏng cả.
        public var hermesError: String?
    }

    public func install() throws -> Installation {
        let status = try status()
        guard status.hasClaude || status.hasHermes else { throw RemoteError.noAgent }
        guard status.hasRuntime else { throw RemoteError.noRuntime }
        var script = "set -e\n\(Self.path)\n" + Self.writeHook
        if status.hasClaude {
            let old = status.settings ?? ""
            let new = try HookInstaller.rewrite(old, hook: Self.hook, install: true)
            if let new { script += Self.replaceSettings(with: new, checksum: status.checksum) }
        }
        if status.hasHermes {
            script += Self.writePlugin + #"""
            if ! out=$(NO_COLOR=1 hermes plugins enable lappgnotch </dev/null 2>&1); then
              rm -rf \#(Self.pluginDirectory)
              echo "LAPPG:hermeserror=$(printf '%s' "$out" | tail -n 1)"
            fi

            """#
        }
        let hermesError = Self.value("hermeserror", in: try finish(script))
        if let hermesError, !status.hasClaude { throw RemoteError.failed(tr("Hermes báo lỗi: \(hermesError)", "Hermes reported an error: \(hermesError)")) }
        return Installation(
            agents: (status.hasClaude ? [.claude] : []) + (status.hasHermes && hermesError == nil ? [.hermes] : []),
            hermesError: hermesError
        )
    }

    /// Giữ lại hook nếu còn máy Mac khác dùng chung.
    public func uninstall() throws {
        let socket = "\"$HOME/.lappgnotch/\(shell.host.id).sock\""
        let others = try shell.run(#"""
        rm -f \#(socket)
        for s in "$HOME"/.lappgnotch/*.sock; do [ -S "$s" ] && echo LAPPG:others=1; done
        :
        """#)
        if Self.value("others", in: others) != nil { return }
        let status = try status()
        var script = "set -e\n\(Self.path)\n"
        if let old = status.settings, let new = try HookInstaller.rewrite(old, hook: Self.hook, install: false) {
            script += Self.replaceSettings(with: new, checksum: status.checksum)
        }
        if status.hasHermes {
            script += "if [ -d \(Self.pluginDirectory) ]; then NO_COLOR=1 hermes plugins remove lappgnotch </dev/null >&2; fi\n"
        }
        script += #"""
        rm -f "$HOME/.lappgnotch/hook"
        rmdir "$HOME/.lappgnotch" 2>/dev/null || :

        """#
        try finish(script)
    }

    @discardableResult
    private func finish(_ script: String) throws -> String {
        let output = try shell.run(script + "echo LAPPG:done=1\n", timeout: 150) // hermes khởi động mất vài giây
        if Self.value("changed", in: output) != nil { throw RemoteError.settingsChanged }
        guard Self.value("done", in: output) != nil else { throw RemoteError.failed(tr("Cài đặt trên máy đó chưa xong.", "Setup on that machine did not finish.")) }
        return output
    }

    /// Trước mỗi lần nối: xoá socket cũ (sshd không tự ghi đè) và cập nhật tệp của app nếu đã cài.
    /// Trả về đường dẫn socket trên máy kia.
    func prepare() throws -> String {
        let output = try shell.run(#"""
        mkdir -p "$HOME/.lappgnotch" && chmod 700 "$HOME/.lappgnotch"
        rm -f "$HOME/.lappgnotch/\#(shell.host.id).sock"
        if [ -f "$HOME/.lappgnotch/hook" ]; then
        \#(Self.writeHook)
        fi
        if [ -f \#(Self.pluginDirectory)/__init__.py ]; then
        \#(Self.writePlugin)
        fi
        echo "LAPPG:home=$HOME"
        """#)
        guard let home = Self.value("home", in: output), home.hasPrefix("/"), !home.contains(":") else {
            throw RemoteError.failed(tr("Không đọc được thư mục home trên máy đó.", "The home folder on that machine could not be read."))
        }
        return "\(home)/.lappgnotch/\(shell.host.id).sock"
    }
}

/// Giữ một kết nối SSH chuyển tiếp socket trên máy kia về máy này, tự nối lại khi rớt.
public final class RemoteTunnel: @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case connecting
        case connected
        /// `retries` là false khi phải chờ người dùng xử lý rồi bấm thử lại.
        case failed(String, retries: Bool)
    }

    private let shell: RemoteShell
    private let localSocket: String
    private let onState: @Sendable (State) -> Void
    private let lock = NSLock()
    private let wakeUp = DispatchSemaphore(value: 0)
    // Được `lock` bảo vệ.
    private var isStopped = false
    private var current: (process: Process, input: FileHandle)?

    public convenience init(host: RemoteHost, localSocket: String, onState: @escaping @Sendable (State) -> Void) {
        self.init(shell: RemoteShell(host: host), localSocket: localSocket, onState: onState)
    }

    init(shell: RemoteShell, localSocket: String, onState: @escaping @Sendable (State) -> Void) {
        self.shell = shell
        self.localSocket = localSocket
        self.onState = onState
    }

    public func start() {
        // Luồng riêng vì vòng lặp gần như luôn đứng chờ ssh.
        Thread.detachNewThread { [self] in loop() }
    }

    public func stop() {
        lock.withLock {
            isStopped = true
            // Đóng stdin để máy kia tự dọn socket; quá 2 giây thì ngắt hẳn.
            guard let current else { return }
            try? current.input.close()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if current.process.isRunning { current.process.terminate() }
            }
        }
        wakeUp.signal()
    }

    /// Nối lại ngay, ví dụ sau khi máy thức dậy hoặc người dùng bấm thử lại.
    public func reconnect() {
        lock.withLock { if let current, current.process.isRunning { current.process.terminate() } }
        wakeUp.signal()
    }

    private var stopped: Bool { lock.withLock { isStopped } }

    private func loop() {
        var delay = 5.0
        while !stopped {
            onState(.connecting)
            var failure: RemoteError
            do {
                let (wasConnected, stderr) = try holdConnection()
                if wasConnected { delay = 5 }
                failure = RemoteError(stderr: stderr)
            } catch {
                failure = error as? RemoteError ?? .failed(error.localizedDescription)
            }
            if stopped { return }
            onState(.failed(failure.localizedDescription, retries: !failure.needsUser))
            while wakeUp.wait(timeout: .now()) == .success {} // tín hiệu cũ
            if failure.needsUser {
                wakeUp.wait()
            } else if wakeUp.wait(timeout: .now() + delay) == .timedOut {
                delay = min(60, delay * 2)
            }
        }
    }

    /// Trả về khi kết nối đã đóng.
    private func holdConnection() throws -> (wasConnected: Bool, stderr: String) {
        let remoteSocket = try RemoteInstaller(shell: shell).prepare()
        let process = shell.process(options: ["-R", "\(remoteSocket):\(localSocket)"])
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        let isRunning = try lock.withLock {
            if isStopped { return false }
            try process.run()
            current = (process, input.fileHandleForWriting)
            return true
        }
        guard isRunning else { return (false, "") }
        defer { lock.withLock { current = nil } }
        let stderr = DrainedText(errors)
        let quoted = "'" + remoteSocket.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
        // `cat` chờ tới khi app đóng stdin (kể cả khi app bị tắt đột ngột), rồi socket được dọn.
        input.fileHandleForWriting.writeIgnoringClosedPipe(
            "[ -S \(quoted) ] && echo LAPPG:ready || { echo LAPPG:refused; exit 0; }\ncat >/dev/null; rm -f \(quoted)\n"
        )

        var received = "", wasConnected = false, wasRefused = false
        while case let data = output.fileHandleForReading.availableData, !data.isEmpty {
            guard !wasConnected else { continue }
            received += String(decoding: data, as: UTF8.self)
            if received.contains("LAPPG:refused") { wasRefused = true }
            if received.contains("LAPPG:ready") {
                wasConnected = true
                onState(.connected)
            }
        }
        process.waitUntilExit()
        if wasRefused { throw RemoteError.noForwarding }
        return (wasConnected, stderr.value)
    }
}

// MARK: - Tiện ích

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

/// Đọc stderr ở luồng khác để ssh không bị nghẽn khi in nhiều.
private final class DrainedText: @unchecked Sendable {
    private let group = DispatchGroup()
    private var data = Data()

    init(_ pipe: Pipe) {
        let handle = pipe.fileHandleForReading
        DispatchQueue.global().async(group: group) { [self] in data = handle.readDataToEndOfFile() }
    }

    var value: String {
        _ = group.wait(timeout: .now() + 2)
        return String(decoding: data, as: UTF8.self)
    }
}

private extension FileHandle {
    /// ssh có thể thoát trước khi đọc hết; mặc định việc ghi khi đó sẽ giết cả app bằng SIGPIPE.
    func writeIgnoringClosedPipe(_ text: String) {
        _ = fcntl(fileDescriptor, F_SETNOSIGPIPE, 1)
        try? write(contentsOf: Data(text.utf8))
    }
}
