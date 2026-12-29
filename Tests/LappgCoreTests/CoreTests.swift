// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import CryptoKit
import Foundation
import Testing
@testable import LappgCore

private func event(_ name: String, session: String = "s1", _ extra: [String: Any] = [:]) throws -> ClaudeEvent {
    var json: [String: Any] = ["hook_event_name": name, "session_id": session, "cwd": "/tmp/MyProject"]
    json.merge(extra) { $1 }
    return try JSONDecoder().decode(ClaudeEvent.self, from: JSONSerialization.data(withJSONObject: json))
}

@Suite struct SessionStoreTests {
    @Test func turnLifecycle() throws {
        var store = ClaudeSessionStore()
        let start = Date(timeIntervalSince1970: 1000)
        #expect(store.handle(try event("UserPromptSubmit", ["prompt": "Sửa lỗi"]), now: start) == nil)
        #expect(store.sessions.first?.state == .working)
        #expect(store.sessions.first?.project == "MyProject")

        let alert = store.handle(
            try event("Stop", ["last_assistant_message": "\n## **Đã** sửa `x`\nchi tiết"]), now: start + 42
        )
        #expect(alert?.kind == .done)
        #expect(alert?.message == "Đã sửa x")
        #expect(alert?.turnDuration == 42)
    }

    @Test func permissionIsReportedOnceAndClearsForMatchingTool() throws {
        var store = ClaudeSessionStore()
        #expect(store.handle(try event("PermissionRequest", ["tool_name": "Bash"]))?.kind == .needsInput)
        #expect(store.handle(try event("Notification", ["notification_type": "permission_prompt", "message": "m"])) == nil)
        _ = store.handle(try event("PostToolUse", ["tool_name": "Read"]))
        #expect(store.sessions.first?.isWaiting == true)
        _ = store.handle(try event("PostToolUse", ["tool_name": "Bash"]))
        #expect(store.sessions.first?.state == .working)
    }

    @Test func tasksCountAndResetOnNextPrompt() throws {
        var store = ClaudeSessionStore()
        _ = store.handle(try event("TaskCreated", ["task_id": "1", "task_subject": "A"]))
        _ = store.handle(try event("TaskCreated", ["task_id": "2", "task_subject": "B"]))
        let alert = store.handle(try event("TaskCompleted", ["task_id": "1", "task_subject": "A"]))
        #expect(alert?.title == tr("Xong task 1/2", "Task 1/2 done"))
        #expect(store.handle(try event("TaskCompleted", ["task_id": "1"])) == nil)
        _ = store.handle(try event("UserPromptSubmit"))
        #expect(store.sessions.first?.tasks.count == 2)
        _ = store.handle(try event("TaskCompleted", ["task_id": "2"]))
        _ = store.handle(try event("UserPromptSubmit"))
        #expect(store.sessions.first?.tasks.isEmpty == true)
    }

    @Test func backgroundWorkAndSubagents() throws {
        var store = ClaudeSessionStore()
        _ = store.handle(try event("Stop", ["background_tasks": [["status": "running"], ["status": "completed"]]]))
        #expect(store.sessions.first?.state == .done(backgroundTasks: 1))
        _ = store.handle(try event("PostToolUse", ["agent_id": "a", "tool_name": "Read", "cwd": "/tmp/worktree"]))
        #expect(store.sessions.first?.state == .done(backgroundTasks: 1))
        #expect(store.sessions.first?.project == "MyProject")
    }

    @Test func failureInterruptEndAndOrdering() throws {
        var store = ClaudeSessionStore()
        #expect(store.handle(try event("StopFailure", ["error": "rate_limit"]))?.kind == .failed)
        _ = store.handle(try event("PermissionRequest", session: "s2", ["tool_name": "Bash"]))
        #expect(store.sessions.map(\.id) == ["s2", "s1"])
        _ = store.handle(try event("Interrupt", session: "s2"))
        #expect(store.sessions.first { $0.id == "s2" }?.state == .idle)
        _ = store.handle(try event("SessionEnd", session: "s2"))
        #expect(store.sessions.map(\.id) == ["s1"])
        store.prune(now: .now + 3 * 3600)
        #expect(store.sessions.isEmpty)
    }

    @Test func wrongOptionalTypesDoNotDropEvent() throws {
        #expect(try event("Stop", ["error": 5, "background_tasks": "x"]).name == "Stop")
    }
}

@Suite struct HookInstallerTests {
    private func temporarySettings(_ text: String?) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "settings.json")
        if let text { try Data(text.utf8).write(to: url) }
        return url
    }

    private func json(_ url: URL) throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary)
    }

    @Test func roundTripKeepsForeignHooks() throws {
        let url = try temporarySettings(
            #"{"env":{"A":"1"},"n":1.5,"b":true,"hooks":{"Stop":[{"hooks":[{"type":"command","command":"other"}]}],"PreToolUse":[{"matcher":"Bash","hooks":[]}]}}"#
        )
        let original = try json(url)
        let installer = HookInstaller(settingsURL: url)
        #expect(!installer.isInstalled)
        try installer.install()
        try installer.install() // cài lại không được nhân đôi
        #expect(installer.isInstalled)
        let stop = try #require((json(url)["hooks"] as? [String: Any])?["Stop"] as? [Any])
        #expect(stop.count == 2)
        try installer.uninstall()
        #expect(try json(url) == original)
    }

    @Test func updatesCommandFromOlderVersion() throws {
        let old = #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"nc LappgNotch/hook.sock"}]}]}}"#
        let url = try temporarySettings(old)
        let installer = HookInstaller(settingsURL: url)
        #expect(installer.needsUpdate)
        try installer.install()
        #expect(!installer.needsUpdate)
        #expect(((try json(url)["hooks"] as? [String: Any])?["Stop"] as? [Any])?.count == 1)
    }

    @Test func createsMissingFile() throws {
        let url = try temporarySettings(nil)
        try HookInstaller(settingsURL: url).install()
        #expect(HookInstaller(settingsURL: url).isInstalled)
    }

    @Test(arguments: ["{ not json", #"{"hooks":[]}"#, #"{"hooks":{"Stop":"x"}}"#])
    func refusesUnknownStructure(text: String) throws {
        let url = try temporarySettings(text)
        #expect(throws: HookInstaller.InstallError.self) { try HookInstaller(settingsURL: url).install() }
        #expect(try String(contentsOf: url, encoding: .utf8) == text)
    }
}

@Suite struct FocusTests {
    @Test func parsesStates() {
        let modes = Data(#"{"data":[{"modeConfigurations":{"com.apple.focus.work":{"mode":{"name":"Work","symbolImageName":"briefcase.fill"}}}}]}"#.utf8)
        let on = Data(#"{"data":[{"storeAssertionRecords":[{"assertionDetails":{"assertionDetailsModeIdentifier":"com.apple.focus.work"}}]}]}"#.utf8)
        #expect(FocusReader.parse(assertions: on, modes: modes) == .on(name: "Work", symbol: "briefcase.fill"))
        #expect(FocusReader.parse(assertions: Data(#"{"data":[{}]}"#.utf8), modes: modes) == .off)
        #expect(FocusReader.parse(assertions: Data("[]".utf8), modes: nil) == .unavailable)
    }
}

@Suite struct ServerAndSamplerTests {
    /// Chạy đúng lệnh hook thật qua `sh -c`, với HOME trỏ tới thư mục tạm.
    @Test func hookCommandDeliversEvent() async throws {
        let home = "/tmp/lappg-\(UUID().uuidString.prefix(8))"
        defer { try? FileManager.default.removeItem(atPath: home) }
        let (stream, continuation) = AsyncStream.makeStream(of: ClaudeEvent.self)
        let server = try HookServer(path: home + "/Library/Application Support/LappgNotch/hook.sock") {
            continuation.yield($0)
        }
        defer { server.stop() }

        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", HookInstaller.command]
        process.environment = [
            "HOME": home, "CLAUDE_CODE_HOST_SESSION_ID": "local_ab-12", "__CFBundleIdentifier": "com.example.App",
        ]
        let input = Pipe()
        process.standardInput = input
        try process.run()
        let big = String(repeating: "x}", count: 300_000)
        try input.fileHandleForWriting.write(contentsOf: Data(
            #"{"hook_event_name":"Stop","session_id":"abc","last_assistant_message":"\#(big)"}"#.utf8
        ))
        try input.fileHandleForWriting.close()

        var iterator = stream.makeAsyncIterator()
        let received = await iterator.next()
        #expect(received?.sessionID == "abc")
        #expect(received?.lastAssistantMessage?.count == big.count)
        #expect(received?.origin == .claudeDesktop(sessionID: "local_ab-12"))
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    @Test func samplerReturnsPlausibleValues() async throws {
        let sampler = SystemSampler()
        _ = await sampler.sample()
        try await Task.sleep(for: .milliseconds(300))
        let snapshot = await sampler.sample()
        print("SNAPSHOT", snapshot)
        #expect((0 ... 1).contains(try #require(snapshot.cpu)))
        let memory = try #require(snapshot.memory)
        #expect((0.05 ... 1).contains(memory.fraction))
        #expect(snapshot.network != nil)
    }
}

@Suite struct HUDTests {
    @Test func brightnessIgnoresAmbientDriftButShowsKeyPresses() {
        var filter = BrightnessFilter(initial: 0.5)
        let start = Date(timeIntervalSince1970: 0)
        for step in 1 ... 20 { // cảm biến: 0,2% mỗi 0,2 giây
            let shown = filter.shouldShow(0.5 + Double(step) * 0.002, at: start + Double(step) * 0.2)
            #expect(!shown)
        }
        let smallStep = filter.shouldShow(0.54 + 1.0 / 64, at: start + 10)
        let fullStep = filter.shouldShow(0.54 + 1.0 / 16, at: start + 20)
        #expect(smallStep)
        #expect(fullStep)
    }

    @Test func brightnessShowsAnimatedKeyPress() {
        var filter = BrightnessFilter(initial: 0.5)
        let start = Date(timeIntervalSince1970: 0)
        let shown = (1 ... 10).map { filter.shouldShow(0.5 + Double($0) * 0.006, at: start + Double($0) * 0.03) }
        #expect(shown.last == true)
    }

    @Test func powerReportsPlugChangesAndLowMarksOnce() {
        func battery(_ fraction: Double, plugged: Bool = false) -> BatteryStatus {
            BatteryStatus(fraction: fraction, isCharging: plugged, isPluggedIn: plugged, minutesRemaining: nil)
        }
        var filter = PowerFilter()
        let samples: [BatteryStatus?] = [
            battery(0.5), // mẫu đầu chỉ làm mốc
            battery(0.5, plugged: true), battery(0.6, plugged: true),
            battery(0.21), battery(0.20), battery(0.19), battery(0.10), nil,
        ]
        let events = samples.map { filter.event(for: $0) }
        #expect(events == [
            nil, .pluggedIn(battery: 0.5), nil, .unplugged(battery: 0.21),
            .lowBattery(battery: 0.20), nil, .lowBattery(battery: 0.10), nil,
        ])
    }
}

@Suite struct MusicAndShelfTests {
    @Test func parsesPlayerNotifications() {
        let playing = NowPlaying(
            userInfo: ["Player State": "Playing", "Name": "Bài hát", "Artist": ""], appBundleID: "com.apple.Music"
        )
        #expect(playing?.isPlaying == true)
        #expect(playing?.artist == nil)
        #expect(NowPlaying(userInfo: ["Player State": "Paused", "Name": "A"], appBundleID: "x")?.isPlaying == false)
        #expect(NowPlaying(userInfo: ["Player State": "Stopped", "Name": "A"], appBundleID: "x") == nil)
        #expect(NowPlaying(userInfo: nil, appBundleID: "x") == nil)
    }

    @Test func shelfFollowsRenamesAndNeverDeletesFiles() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let first = folder.appending(path: "a.txt"), second = folder.appending(path: "b.txt")
        try Data("a".utf8).write(to: first)
        try Data("b".utf8).write(to: second)

        var shelf = Shelf()
        shelf.add([first, second, first, URL(string: "https://example.com")!])
        #expect(shelf.items.count == 2)

        try manager.moveItem(at: first, to: folder.appending(path: "renamed.txt"))
        try manager.removeItem(at: second)
        let restored = Shelf(bookmarks: shelf.bookmarks)
        #expect(restored.items.map(\.url.lastPathComponent) == ["renamed.txt"])

        shelf.removeAll()
        #expect(manager.fileExists(atPath: folder.appending(path: "renamed.txt").path(percentEncoded: false)))
    }

    @Test func keyStepsSnapAndClamp() {
        #expect(steppedLevel(from: 0.44, up: true, fine: false) == 0.5)
        #expect(steppedLevel(from: 0.5, up: false, fine: true) == 31.0 / 64)
        #expect(steppedLevel(from: 1, up: true, fine: false) == 1)
        #expect(steppedLevel(from: 0.01, up: false, fine: false) == 0)
    }
}

@Suite struct SessionOriginTests {
    @Test func parsesHeaderAndRejectsUnsafeValues() {
        #expect(SessionOrigin(header: "lappg1\tlocal_a1\tx.y") == .claudeDesktop(sessionID: "local_a1"))
        #expect(SessionOrigin(header: "lappg1\t\tcom.googlecode.iterm2") == .app(bundleID: "com.googlecode.iterm2"))
        #expect(SessionOrigin(header: "lappg1\tlocal_a&x=1\t") == nil)
        #expect(SessionOrigin(header: "lappg1\t\t") == nil)
        #expect(SessionOrigin.claudeDesktop(sessionID: "local_a1").conversationURL?.absoluteString
            == "claude://code/continue?session=local_a1")
    }

    @Test func acceptsOldHookWithoutHeader() {
        let json = #"{"hook_event_name":"Stop","session_id":"s"}"#
        #expect(HookServer.parse(Data(json.utf8))?.origin == nil)
        #expect(HookServer.parse(Data(json.utf8))?.sessionID == "s")
        #expect(HookServer.parse(Data(("lappg1\t\tcom.a\n" + json).utf8))?.origin == .app(bundleID: "com.a"))
    }
}

@Suite struct HermesTests {
    private static let agent = ["agent": "hermes"]

    @Test func alertsNameHermesAndKeepOrigin() throws {
        var store = ClaudeSessionStore()
        var prompt = try event("UserPromptSubmit", Self.agent)
        prompt.origin = .hermesDesktop(sessionID: "a")
        _ = store.handle(prompt)
        #expect(store.sessions.first?.agent == .hermes)
        let ask = store.handle(try event("PermissionRequest", ["tool_name": "approval", "message": "rm x"]))
        #expect(ask?.title == tr("Hermes cần cấp quyền", "Hermes needs permission"))
        #expect(ask?.message == "rm x")
        _ = store.handle(try event("PostToolUse", ["tool_name": "read_file"]))
        #expect(store.sessions.first?.isWaiting == true)
        _ = store.handle(try event("PostToolUse", ["tool_name": "approval"]))
        #expect(store.sessions.first?.state == .working)
        let done = store.handle(try event("Stop"))
        #expect(done?.title == tr("Hermes đã xong", "Hermes finished"))
        #expect(done?.origin == .hermesDesktop(sessionID: "a"))
    }

    @Test func taskListReportsNewlyFinishedOnly() throws {
        func list(_ done: [Bool]) throws -> ClaudeEvent {
            try event("TaskList", ["agent": "hermes", "tasks": done.enumerated().map {
                ["id": "\($0.offset)", "subject": "T\($0.offset)", "done": $0.element] as [String: Any]
            }])
        }
        var store = ClaudeSessionStore()
        #expect(store.handle(try list([false, false])) == nil)
        let alert = store.handle(try list([true, false]))
        #expect(alert?.title == tr("Xong task 1/2", "Task 1/2 done"))
        #expect(alert?.message == "T0")
        #expect(store.handle(try list([true, false])) == nil)
    }

    @Test func originOpensHermesConversation() {
        let origin = SessionOrigin(header: "lappg1\thermes:local-a_1\tcom.nousresearch.hermes")
        #expect(origin == .hermesDesktop(sessionID: "local-a_1"))
        #expect(origin?.conversationURL?.absoluteString == "hermes://open/local-a_1")
        #expect(SessionOrigin(header: "lappg1\thermes:a/../b\t") == nil)
    }

    @Test(arguments: [
        ("plugins:\n  # x\n  enabled:\n    - td\n    - lappgnotch\nvoice: 1", true),
        ("plugins:\n  enabled:\n  - 'lappgnotch'\n", true),
        ("plugins:\n  enabled: [td, lappgnotch]\n", true),
        ("plugins:\n  enabled:\n    - td\n  disabled:\n    - lappgnotch\n", false),
        ("other:\n  enabled:\n    - lappgnotch\n", false),
    ])
    func readsEnabledList(config: String, expected: Bool) {
        #expect(HermesInstaller.isEnabled(inConfig: config) == expected)
    }

    /// Chạy plugin thật bằng Python, gửi qua socket thật.
    @Test func pluginReportsTurnsButNotSubagentsOrReviews() async throws {
        let home = URL(filePath: "/tmp/lappg-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: home) }
        try HermesInstaller(home: home, executable: nil).writeFiles()
        let (stream, continuation) = AsyncStream.makeStream(of: ClaudeEvent.self)
        let server = try HookServer(path: home.path() + "/s.sock") { continuation.yield($0) }
        defer { server.stop() }

        let script = """
        import importlib.util, json, sqlite3, sys
        db = sqlite3.connect(sys.argv[2]); db.execute("CREATE TABLE sessions (id, cwd, title, source)")
        db.executemany("INSERT INTO sessions VALUES (?, ?, ?, ?)", [
            ("a", "/tmp/Du An", "T", "local"), ("old", "/tmp/Cu", None, "local"), ("kid", "/tmp/Cu", None, "subagent")])
        db.commit()
        spec = importlib.util.spec_from_file_location("p", sys.argv[1]); p = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(p); h = {}
        class C: register_hook = staticmethod(h.__setitem__)
        p.register(C)
        h["post_tool_call"](session_id="old", turn_id="r", tool_name="skill_manage")
        h["post_tool_call"](session_id="kid", turn_id="k", tool_name="terminal")
        h["post_tool_call"](session_id="old", turn_id="0", tool_name="terminal")
        h["on_session_end"](session_id="old", turn_id="0", completed=True)
        h["pre_llm_call"](session_id="a", turn_id="1", user_message="hi")
        h["subagent_start"](child_session_id="c", parent_session_id="a")
        h["pre_llm_call"](session_id="c", turn_id="2", user_message="sub")
        h["post_tool_call"](session_id="a", turn_id="review", tool_name="memory")
        h["on_human_input_request"](session_id="c", kind="approval", prompt="rm x")
        h["on_human_input_resolved"](session_id="c", kind="approval", prompt="rm x", outcome="once")
        h["on_session_prompt"](session_id="a", kind="approval")
        h["post_tool_call"](session_id="a", turn_id="1", tool_name="todo_list", result=json.dumps(
            {"todos": [{"id": "1", "content": "A", "status": "completed"}, {"id": "2", "content": "B", "status": "cancelled"}]}))
        h["on_session_end"](session_id="c", turn_id="2", completed=True)
        h["post_llm_call"](session_id="a2", turn_id="1", assistant_response="ok")
        h["on_session_end"](session_id="a2", turn_id="1", completed=True)
        h["on_session_end"](session_id="a", interrupted=True)
        h["on_session_finalize"](session_id="a")
        """
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/python3")
        process.arguments = ["-I", "-c", script, home.path() + "/plugins/lappgnotch/__init__.py", home.path() + "/state.db"]
        process.environment = ["LAPPGNOTCH_SOCKET": home.path() + "/s.sock", "HERMES_HOME": home.path()]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)

        var events: [ClaudeEvent] = []
        for await event in stream {
            events.append(event)
            if event.name == "SessionEnd" { break }
        }
        // Lượt đang chạy từ trước khi nối plugin được nhận từ lần gọi công cụ kế tiếp.
        let adopted = events.prefix { $0.sessionID == "hermes:old" }
        #expect(adopted.map(\.name) == ["PostToolUse", "PostToolUse", "Stop"])
        #expect(adopted.first?.cwd == "/tmp/Cu")
        events.removeFirst(adopted.count)
        #expect(events.first?.cwd == "/tmp/Du An")
        #expect(events.map(\.name) == [
            "UserPromptSubmit", "PermissionRequest", "PostToolUse", "TaskList", "Stop", "SessionEnd",
        ])
        #expect(events.allSatisfy { $0.agent == .hermes && $0.sessionID == "hermes:a" })
        #expect(events[0].origin == .hermesDesktop(sessionID: "a"))
        #expect(events[3].tasks?.count == 1)
        #expect(events[4].lastAssistantMessage == "ok")
    }
}

/// Cần Hermes thật và một HERMES_HOME tạm: `LAPPG_HERMES_HOME=/tmp/x swift test --filter HermesInstallTests`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LAPPG_HERMES_HOME"] != nil))
struct HermesInstallTests {
    @Test func removesThenInstalls() throws {
        let home = URL(filePath: try #require(ProcessInfo.processInfo.environment["LAPPG_HERMES_HOME"]))
        let installer = HermesInstaller(home: home)
        try installer.install()
        #expect(installer.isInstalled && !installer.needsUpdate)
        try installer.uninstall()
        #expect(!installer.isInstalled)
        try installer.install()
        #expect(installer.isInstalled)
    }
}

@Suite struct RemoteTests {
    /// Thay ssh: chạy `sh` tại chỗ với HOME tạm; `-R` thành symlink giữa hai socket.
    private struct FakeVM {
        let home = "/tmp/lappgvm-\(UUID().uuidString.prefix(8))"
        var shell: RemoteShell

        init(host: String = "dev@vm") throws {
            try FileManager.default.createDirectory(atPath: home + "/.claude", withIntermediateDirectories: true)
            let script = """
            #!/bin/sh
            export HOME='\(home)' PATH=/usr/bin:/bin
            unset HERMES_HOME
            while [ $# -gt 0 ]; do
              [ "$1" = -R ] && ln -s "${2#*:}" "${2%%:*}"
              shift
            done
            echo "Welcome to the VM"
            exec sh
            """
            try Data(script.utf8).write(to: URL(filePath: home + "/ssh"))
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home + "/ssh")
            shell = RemoteShell(host: try #require(RemoteHost(destination: host)), executable: URL(filePath: home + "/ssh"))
        }

        var settings: URL { URL(filePath: home + "/.claude/settings.json") }
        func remove() { try? FileManager.default.removeItem(atPath: home) }
    }

    @Test(arguments: ["-oProxyCommand=x", "", "a b", "vm;ls", "$(x)", "ssh://-x"])
    func rejectsUnsafeDestinations(text: String) { #expect(RemoteHost(destination: text) == nil) }

    @Test(arguments: [("dev@10.0.0.5", "10.0.0.5"), ("my-vm", "my-vm"), (" ssh://me@vm.lan:2222 ", "vm.lan")])
    func namesHosts(text: String, name: String) { #expect(RemoteHost(destination: text)?.name == name) }

    @Test func installKeepsForeignSettingsAndUninstallRestores() throws {
        let vm = try FakeVM()
        defer { vm.remove() }
        let original = #"{"model":"x","hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo 'a' $HOME \\ `b`"}]}]}}"#
        try Data(original.utf8).write(to: vm.settings)
        let installer = RemoteInstaller(shell: vm.shell)
        #expect(try installer.install().agents == [.claude])
        let first = try String(contentsOf: vm.settings, encoding: .utf8)
        #expect(first.contains(RemoteInstaller.hook.marker))
        #expect(try installer.install().agents == [.claude]) // cài lại không đổi gì
        #expect(try String(contentsOf: vm.settings, encoding: .utf8) == first)
        try installer.uninstall()
        let restored = try JSONSerialization.jsonObject(with: Data(contentsOf: vm.settings)) as? NSDictionary
        #expect(try restored == JSONSerialization.jsonObject(with: Data(original.utf8)) as? NSDictionary)
        #expect(!FileManager.default.fileExists(atPath: vm.home + "/.lappgnotch"))
    }

    @Test func brokenHermesDoesNotBlockClaude() throws {
        let vm = try FakeVM()
        defer { vm.remove() }
        let bin = vm.home + "/.local/bin"
        try FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
        try Data("#!/bin/sh\necho boom >&2\nexit 1\n".utf8).write(to: URL(filePath: bin + "/hermes"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin + "/hermes")
        let result = try RemoteInstaller(shell: vm.shell).install()
        #expect(result == .init(agents: [.claude], hermesError: "boom"))
        #expect(!FileManager.default.fileExists(atPath: vm.home + "/.hermes/plugins/lappgnotch"))
    }

    @Test func refusesBrokenSettings() throws {
        let vm = try FakeVM()
        defer { vm.remove() }
        try Data("{ not json".utf8).write(to: vm.settings)
        #expect(throws: HookInstaller.InstallError.self) { try RemoteInstaller(shell: vm.shell).install() }
        #expect(try String(contentsOf: vm.settings, encoding: .utf8) == "{ not json")
    }

    @Test func tunnelDeliversTaggedEventsAndCleansUp() async throws {
        let vm = try FakeVM()
        defer { vm.remove() }
        _ = try RemoteInstaller(shell: vm.shell).install()

        let (events, eventSink) = AsyncStream.makeStream(of: ClaudeEvent.self)
        let (states, stateSink) = AsyncStream.makeStream(of: RemoteTunnel.State.self)
        let local = vm.home + "/local.sock"
        let server = try HookServer(path: local, host: vm.shell.host.name) { eventSink.yield($0) }
        defer { server.stop() }
        let tunnel = RemoteTunnel(shell: vm.shell, localSocket: local) { stateSink.yield($0) }
        tunnel.start()
        for await state in states where state != .connecting { #expect(state == .connected); break }

        let hook = Process()
        hook.executableURL = URL(filePath: "/bin/sh")
        hook.arguments = ["-c", RemoteInstaller.hook.command]
        hook.environment = ["HOME": vm.home, "PATH": "/usr/bin:/bin"]
        let input = Pipe()
        hook.standardInput = input
        try hook.run()
        try input.fileHandleForWriting.write(contentsOf: Data(
            #"{"hook_event_name":"Stop","session_id":"s","cwd":"/srv/shop","last_assistant_message":"Xong"}"#.utf8))
        try input.fileHandleForWriting.close()
        var iterator = events.makeAsyncIterator()
        let event = try #require(await iterator.next())
        #expect(event.host == "vm" && event.sessionID == "vm/s")

        var store = ClaudeSessionStore()
        let alert = store.handle(event)
        #expect(alert?.host == "vm" && alert?.project == "shop")
        store.removeSessions(host: "vm")
        #expect(store.sessions.isEmpty)

        let remote = vm.home + "/.lappgnotch/\(vm.shell.host.id).sock"
        tunnel.stop()
        for _ in 0 ..< 40 where (try? FileManager.default.attributesOfItem(atPath: remote)) != nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect((try? FileManager.default.attributesOfItem(atPath: remote)) == nil)
    }

    @Test func remoteCannotChooseWhichAppOpens() throws {
        func origin(_ header: String) throws -> SessionOrigin? {
            let data = Data("\(header)\n{\"hook_event_name\":\"Stop\",\"session_id\":\"s\"}".utf8)
            return try #require(HookServer.parse(data)).from("vm").origin
        }
        #expect(try origin("lappg1\t\tcom.apple.Terminal") == nil)
        #expect(try origin("lappg1\thermes:x\tcom.nousresearch.hermes") == nil)
        #expect(try origin("lappg1\tlocal_ab\t") == .claudeDesktop(sessionID: "local_ab"))
    }

    @Test func classifiesErrors() {
        #expect(RemoteError(stderr: "me@vm: Permission denied (publickey).\r\n").needsUser)
        #expect(RemoteError(stderr: "Host key verification failed.\n").needsUser)
        #expect(!RemoteError(stderr: "ssh: connect to host vm port 22: Connection refused").needsUser)
    }
}

/// Chạy với sshd thật: LAPPG_SSH là script gọi ssh kèm cấu hình thử, LAPPG_SSH_HOST là máy đích.
/// Giữ kết nối và in sự kiện trong LAPPG_SSH_SECONDS giây.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LAPPG_SSH_HOST"] != nil))
struct RemoteLiveTests {
    @Test func installConnectUninstall() async throws {
        let environment = ProcessInfo.processInfo.environment
        var shell = RemoteShell(host: try #require(RemoteHost(destination: environment["LAPPG_SSH_HOST"]!)))
        if let ssh = environment["LAPPG_SSH"] { shell.executable = URL(filePath: ssh) }
        print("installed:", try RemoteInstaller(shell: shell).install())
        let path = "/tmp/lappg dir \(shell.host.id)/remote.sock"
        let server = try HookServer(path: path, host: shell.host.name) {
            print("event:", $0.agent, $0.name, $0.sessionID, $0.cwd ?? "-", $0.toolName ?? "", $0.error ?? "")
        }
        defer { server.stop() }
        let (states, sink) = AsyncStream.makeStream(of: RemoteTunnel.State.self)
        let tunnel = RemoteTunnel(shell: shell, localSocket: path) { print("state:", $0); sink.yield($0) }
        tunnel.start()
        for await state in states where state != .connecting { try #require(state == .connected); break }
        try await Task.sleep(for: .seconds(Double(environment["LAPPG_SSH_SECONDS"] ?? "0") ?? 0))
        tunnel.stop()
        try await Task.sleep(for: .seconds(1))
        try RemoteInstaller(shell: shell).uninstall()
    }
}

@Suite struct SystemNoticeTests {
    @Test func readsAppNameFromDescription() {
        #expect(SystemNotice.appName(description: "Zalo, Lan, Tối nay họp nhé", title: "Lan") == "Zalo")
        #expect(SystemNotice.appName(description: "Foo, Inc, Lan, Chào", title: "Lan") == "Foo, Inc")
        #expect(SystemNotice.appName(description: "Mail, nội dung", title: "") == "Mail")
        #expect(SystemNotice.appName(description: "", title: "Lan") == "")
    }

    @Test func tellsBannersFromNotificationCenter() {
        #expect(SystemNotice.isBannerWindow(itemCount: 1, elementCount: 9))
        #expect(!SystemNotice.isBannerWindow(itemCount: 0, elementCount: 6))
        #expect(!SystemNotice.isBannerWindow(itemCount: 2, elementCount: 60))
        #expect(!SystemNotice.isBannerWindow(itemCount: 4, elementCount: 64))
    }

    @Test func queueKeepsCurrentAndNewest() {
        var queue = NoticeQueue()
        for id in 1...6 { queue.add(SystemNotice(id: "\(id)", app: "A", title: "T")) }
        #expect(queue.items.map(\.id) == ["1", "4", "5", "6"])
        queue.remove("1")
        #expect(queue.current?.id == "4")
    }

    @Test func leavesAgentsAlone() {
        #expect(SystemNotice(id: "1", app: "Claude", title: "x").hasOwnAlerts)
        #expect(!SystemNotice(id: "1", app: "Zalo", title: "Claude").hasOwnAlerts)
    }
}

@Suite struct NoticeHistoryTests {
    private func notice(_ id: Int) -> NoticeHistory.Entry.Source { .app(SystemNotice(id: "\(id)", app: "A", title: "\(id)")) }

    @Test func keepsNewestFirstWithinCapacity() {
        var history = NoticeHistory()
        for id in 1...130 { history.add(notice(id)) }
        #expect(history.entries.count == NoticeHistory.capacity)
        #expect(history.entries.first?.source == notice(130))
        #expect(history.unreadCount == NoticeHistory.capacity)
    }

    @Test func removingUpdatesUnread() {
        var history = NoticeHistory()
        history.add(notice(1))
        history.markAllRead()
        history.add(notice(2))
        history.remove(history.entries[1].id)
        #expect(history.unreadCount == 1)
        history.remove(history.entries[0].id)
        #expect(history.unreadCount == 0 && history.entries.isEmpty)
    }
}

@Suite struct NetworkTests {
    private static var wifi: [String: Any] { [
        "InterfaceName": "en0", "Addresses": ["192.168.1.20"], "Router": "192.168.1.1",
    ] }
    private static let kinds: [String: NetworkLink.Kind] = ["en0": .wifi, "en7": .ethernet]

    private static func store(primary: String?, _ extra: [String: [String: Any]] = [:]) -> [String: [String: Any]] {
        var store = extra
        if let primary { store["State:/Network/Global/IPv4"] = ["PrimaryInterface": primary] }
        return store
    }

    @Test func splitTunnelVPNKeepsWiFiAsPrimary() {
        let status = NetworkStatus(store: Self.store(primary: "en0", [
            "State:/Network/Service/A/IPv4": Self.wifi,
            "State:/Network/Service/B/IPv4": ["InterfaceName": "utun4", "Addresses": ["100.64.0.2"]],
            "Setup:/Network/Service/B": ["UserDefinedName": "Tailscale"],
            // Đường hầm nội bộ của macOS, không phải VPN.
            "State:/Network/Service/D/IPv6": ["InterfaceName": "utun0", "Addresses": ["fe80::1"]],
        ]), kinds: Self.kinds)
        #expect(status.link == NetworkLink(interface: "en0", kind: .wifi, address: "192.168.1.20", router: "192.168.1.1"))
        #expect(status.vpns == [VPNLink(name: "Tailscale", interface: "utun4", carriesAllTraffic: false)])
        #expect(status.connectivity == .unknown)
    }

    @Test func fullTunnelVPNFindsTheRealLinkBelowInServiceOrder() {
        let status = NetworkStatus(store: Self.store(primary: "utun4", [
            "State:/Network/Service/A/IPv4": Self.wifi,
            "State:/Network/Service/C/IPv4": ["InterfaceName": "en7", "Addresses": ["10.0.0.5"], "Router": "10.0.0.1"],
            "State:/Network/Service/B/IPv4": ["InterfaceName": "utun4", "Router": "10.8.0.1"],
            "Setup:/Network/Global/IPv4": ["ServiceOrder": ["B", "C", "A"]],
        ]), kinds: Self.kinds)
        #expect(status.link?.interface == "en7")
        #expect(status.link?.kind == .ethernet)
        #expect(status.vpns == [VPNLink(name: "VPN", interface: "utun4", carriesAllTraffic: true)])
    }

    @Test func handlesIPv6OnlyAndNoNetwork() {
        let status = NetworkStatus(store: [
            "State:/Network/Global/IPv6": ["PrimaryInterface": "en0"],
            "State:/Network/Service/A/IPv6": ["InterfaceName": "en0", "Addresses": ["2001:db8::2"], "Router": "fe80::1"],
        ], kinds: Self.kinds)
        #expect(status.link?.address == "2001:db8::2")
        // Còn địa chỉ mà không có đường ra thì vẫn là mất mạng.
        let offline = NetworkStatus(store: ["State:/Network/Service/A/IPv4": Self.wifi], kinds: Self.kinds)
        #expect(offline.link == nil)
        #expect(offline.connectivity == .none)
    }

    @Test func tellsInternetFromLoginPage() {
        let success = "<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>"
        #expect(ConnectivityProbe.evaluate(status: 200, body: success) == .full)
        #expect(ConnectivityProbe.evaluate(status: 200, body: "<html>Success! Mời đăng nhập</html>") == .portal)
        #expect(ConnectivityProbe.evaluate(status: 302, body: "") == .portal)
        #expect(ConnectivityProbe.evaluate(status: 511, body: "") == .portal)
        #expect(ConnectivityProbe.evaluate(status: 502, body: "") == .limited)
    }

    @Test func reportsOneEventPerSettledChange() {
        func status(_ interface: String?, _ connectivity: Connectivity, vpn: String? = nil) -> NetworkStatus {
            var status = NetworkStatus(link: interface.map { NetworkLink(interface: $0, kind: Self.kinds[$0] ?? .other) })
            status.connectivity = connectivity
            status.vpns = vpn.map { [VPNLink(name: $0, interface: "utun4", carriesAllTraffic: false)] } ?? []
            return status
        }
        var filter = NetworkEventFilter()
        let events = [
            status("en0", .unknown), // mẫu đầu chỉ làm mốc
            status("en0", .full), status("en0", .full, vpn: "Tailscale"), status("en0", .limited, vpn: "Tailscale"),
            status("en0", .full, vpn: "Tailscale"), status("en0", .full), status("en7", .full),
            status(nil, .none), status(nil, .none), status("en0", .portal), status("en0", .full),
        ].map { filter.event(for: $0) }
        #expect(events == [
            nil, nil, .vpnUp("Tailscale"), .noInternet, .online, .vpnDown("Tailscale"), .connected(.ethernet),
            .disconnected, nil, .needsLogin, .online,
        ])
    }
}

private final class FakeConfigurator: NetworkConfigurator, @unchecked Sendable {
    var current = NetworkSettings()
    var history: [NetworkSettings] = []
    var fails = false

    func settings(of _: String) throws -> NetworkSettings { current }
    func apply(_ settings: NetworkSettings, to _: String) throws {
        history.append(settings)
        current = settings
        if fails { fails = false; throw NetworkProfileError.failed("x") }
    }
}

@Suite struct NetworkProfileTests {
    private let checkpoint = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let office = NetworkProfile(name: "Công ty", service: "Wi-Fi", settings: .init(
        manual: .init(address: "10.0.0.5", mask: "255.255.255.0", router: "10.0.0.1"), dns: ["10.0.0.2"]
    ))

    private func switcher(_ configurator: FakeConfigurator, _ check: @escaping @Sendable () -> Connectivity) -> NetworkProfileSwitcher {
        NetworkProfileSwitcher(configurator: configurator, checkpointURL: checkpoint, check: { check() }, wait: {})
    }

    @Test func validatesAddresses() {
        #expect(office.settings.problem == nil)
        #expect(NetworkSettings(dns: ["1.1.1.1", "2606:4700:4700::1111"]).problem == nil)
        #expect(NetworkSettings(dns: ["1.1.1"]).problem != nil)
        #expect(NetworkSettings(dns: ["-empty"]).problem != nil)
        #expect(NetworkSettings(manual: office.settings.manual).problem != nil)
        #expect(NetworkSettings.isMask("255.255.254.0"))
        #expect(!NetworkSettings.isMask("255.0.255.0"))
        #expect(!NetworkSettings.isMask("0.0.0.0"))
    }

    @Test func runsOnlyNeededCommands() {
        let automatic = NetworkSettings()
        #expect(automatic.commands(from: automatic, service: "Wi-Fi").isEmpty)
        #expect(NetworkSettings(dns: ["1.1.1.1"]).commands(from: automatic, service: "Wi-Fi") == [["-setdnsservers", "Wi-Fi", "1.1.1.1"]])
        #expect(automatic.commands(from: office.settings, service: "Wi-Fi") == [["-setdhcp", "Wi-Fi"], ["-setdnsservers", "Wi-Fi", "empty"]])
        #expect(office.settings.commands(from: automatic, service: "Wi-Fi").first == ["-setmanual", "Wi-Fi", "10.0.0.5", "255.255.255.0", "10.0.0.1"])
    }

    @Test func refusesSettingsItCannotRestore() throws {
        #expect(throws: NetworkProfileError.self) { try SystemNetworkConfigurator.parse(ipv4: ["ConfigMethod": "BOOTP"], dns: [:], name: "x") }
        #expect(throws: NetworkProfileError.self) {
            try SystemNetworkConfigurator.parse(ipv4: ["ConfigMethod": "DHCP", "DHCPClientID": "a"], dns: [:], name: "x")
        }
        #expect(throws: NetworkProfileError.self) {
            try SystemNetworkConfigurator.parse(ipv4: ["ConfigMethod": "Manual", "Addresses": ["1.1.1.1", "2.2.2.2"]], dns: [:], name: "x")
        }
        #expect(try SystemNetworkConfigurator.parse(ipv4: ["ConfigMethod": "DHCP"], dns: ["ServerAddresses": ["8.8.8.8"]], name: "x") == .init(dns: ["8.8.8.8"]))
    }

    @Test func keepsWorkingProfileAndRollsBackBrokenOne() async throws {
        let good = FakeConfigurator()
        try await switcher(good) { .full }.apply(office)
        #expect(good.current == office.settings)
        #expect(!FileManager.default.fileExists(atPath: checkpoint.path))

        let bad = FakeConfigurator()
        await #expect(throws: NetworkProfileError.rolledBack) {
            try await switcher(bad) { bad.current.manual == nil ? .full : .limited }.apply(office)
        }
        #expect(bad.current == NetworkSettings())
        #expect(!FileManager.default.fileExists(atPath: checkpoint.path))

        let half = FakeConfigurator()
        half.fails = true // lệnh báo lỗi sau khi đã đổi
        await #expect(throws: NetworkProfileError.failed("x")) { try await switcher(half) { .full }.apply(office) }
        #expect(half.current == NetworkSettings())
    }

    @Test func offlineBeforehandOnlyNeedsALink() {
        #expect(NetworkProfileSwitcher.isAsGood(.limited, as: .limited))
        #expect(!NetworkProfileSwitcher.isAsGood(.limited, as: .full))
        #expect(!NetworkProfileSwitcher.isAsGood(.none, as: .limited))
    }

    @Test func restoresAfterACrash() throws {
        let configurator = FakeConfigurator()
        configurator.current = office.settings
        try JSONEncoder().encode(NetworkCheckpoint(service: "Wi-Fi", settings: .init(dns: ["9.9.9.9"]))).write(to: checkpoint)
        #expect(try switcher(configurator) { .full }.restoreInterrupted())
        #expect(configurator.current == .init(dns: ["9.9.9.9"]))
        #expect(try !switcher(configurator) { .full }.restoreInterrupted())
    }

    @Test func readsRealServices() throws {
        for service in SystemNetworkConfigurator.services() { _ = try? SystemNetworkConfigurator().settings(of: service) }
        _ = VPNService.all()
    }
}

@Suite struct NetworkControlTests {
    @Test func readsTailscaleState() {
        #expect(VPNService.tailscaleState(Data(#"{"BackendState":"Running"}"#.utf8)) == .on)
        #expect(VPNService.tailscaleState(Data(#"{"BackendState":"Stopped"}"#.utf8)) == .off)
        #expect(VPNService.tailscaleState(Data("x".utf8)) == .off)
    }

    @Test func mergesAccessPoints() {
        func network(_ name: String, _ signal: Int, known: Bool = false) -> WiFiNetwork {
            WiFiNetwork(name: name, signal: signal, security: .password, isKnown: known)
        }
        let merged = WiFiNetwork.merged([network("B", -40), network("A", -80, known: true), network("B", -70), network("C", -50)])
        #expect(merged.map(\.name) == ["A", "B", "C"])
        #expect(merged[1].signal == -40)
        #expect(network("x", -30).strength == 1)
        #expect(network("x", -95).strength == 0)
    }

    @Test func runsPrivateScriptsWithNetworkManagerArguments() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let scripts = NetworkScripts(folder: folder, timeout: 1)
        try scripts.createFolder()
        func write(_ name: String, _ body: String, mode: Int) throws {
            let url = folder.appending(path: name)
            try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
        }
        try write("10-log", "echo \"$1 $2 $CONNECTION_ID $CONNECTIVITY_STATE\" > out.txt", mode: 0o700)
        try write("20-fail", "exit 3", mode: 0o755)
        try write("30-shared", "touch hacked", mode: 0o777)
        try write("40-plain", "touch hacked", mode: 0o600)
        try write("50-slow", "exec sleep 20", mode: 0o700)
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "60-link"), withDestinationURL: folder.appending(path: "10-log"))
        var status = NetworkStatus(link: NetworkLink(interface: "en0", kind: .wifi))
        status.connectivity = .full
        #expect(scripts.run(.vpnUp("Công ty"), status: status) == [tr("20-fail: mã 3", "20-fail: code 3"), tr("50-slow: quá 1 giây", "50-slow: over 1s")])
        #expect(try String(contentsOf: folder.appending(path: "out.txt"), encoding: .utf8) == "en0 vpn-up Công ty FULL\n")
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "hacked").path))
    }
}

@Suite struct UpdaterTests {
    private func json(_ tag: String, file: String = "LappgNotch-9.0.0-macos-arm64.zip", digest: String? = "sha256:" + String(repeating: "a", count: 64), base: String = AppRelease.repository) throws -> Data {
        var asset: [String: Any] = ["name": file, "size": 5, "browser_download_url": "\(base)/releases/download/\(tag)/\(file)"]
        asset["digest"] = digest
        return try JSONSerialization.data(withJSONObject: ["tag_name": tag, "assets": [asset]])
    }

    @Test func versionsCompareByNumber() throws {
        let version = { (text: String) in try #require(AppVersion(text)) }
        #expect(try version("0.10.0") > version("0.9.9"))
        #expect(try version("v1.0") == version("1.0.0"))
        #expect(try version("0.2.0") < version("0.2.1"))
        for text in ["", "v", "1..2", "1.2-beta", "1.-2.0", "latest"] { #expect(AppVersion(text) == nil) }
    }

    @Test func onlyAcceptsVerifiableFilesFromThisRepository() throws {
        let suffix = "-macos-arm64.zip"
        #expect(try AppRelease(json: json("v9.0.0"), suffix: suffix).asset?.sha256 == String(repeating: "a", count: 64))
        #expect(try AppRelease(json: json("v9.0.0", digest: nil), suffix: suffix).asset == nil)
        #expect(try AppRelease(json: json("v9.0.0", base: "https://github.com/someone/else"), suffix: suffix).asset == nil)
        #expect(try AppRelease(json: json("v9.0.0"), suffix: "-macos-x86_64.zip").asset == nil)
        #expect(throws: UpdateError.badResponse) { try AppRelease(json: Data("{}".utf8)) }
    }

    private func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    /// Một app tối thiểu, ký ad-hoc như bản phát hành.
    private func makeApp(in folder: URL, version: String, id: String = "com.lappg.updatetest") throws -> URL {
        let app = folder.appending(path: "LappgNotch.app"), contents = app.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: contents.appending(path: "MacOS/LappgNotch"))
        let info = ["CFBundleIdentifier": id, "CFBundleExecutable": "LappgNotch", "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appending(path: "Info.plist"))
        try run("/usr/bin/codesign", "--force", "--sign", "-", app.path(percentEncoded: false))
        return app
    }

    private func pack(_ app: URL) throws -> (URL, AppRelease.Asset) {
        let archive = app.deletingLastPathComponent().appending(path: "new.zip")
        try run("/usr/bin/ditto", "-c", "-k", "--keepParent", app.path(percentEncoded: false), archive.path(percentEncoded: false))
        let data = try Data(contentsOf: archive)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return (archive, .init(url: archive, size: data.count, sha256: hash))
    }

    @Test func replacesTheAppOnlyWhenEverythingMatches() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "lappg-update-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let old = try makeApp(in: root.appending(path: "có dấu cách"), version: "1.0.0")
        let version = try #require(AppVersion("1.1.0"))
        func expectRefused(_ error: UpdateError, _ archive: URL, _ asset: AppRelease.Asset) {
            #expect(throws: error) { try Updater.install(archive: archive, asset: asset, version: version, over: old) }
            #expect(Updater.version(of: old) == AppVersion("1.0.0"))
        }

        let (good, asset) = try pack(makeApp(in: root.appending(path: "good"), version: "1.1.0"))
        expectRefused(.corrupted, good, .init(url: good, size: asset.size, sha256: String(repeating: "0", count: 64)))
        expectRefused(.corrupted, good, .init(url: good, size: asset.size + 1, sha256: asset.sha256))
        let (otherVersion, a) = try pack(makeApp(in: root.appending(path: "version"), version: "1.2.0"))
        expectRefused(.invalidApp, otherVersion, a)
        let (otherApp, b) = try pack(makeApp(in: root.appending(path: "id"), version: "1.1.0", id: "com.other"))
        expectRefused(.invalidApp, otherApp, b)
        let tampered = try makeApp(in: root.appending(path: "tampered"), version: "1.1.0")
        try FileManager.default.removeItem(at: tampered.appending(path: "Contents/MacOS/LappgNotch"))
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/false"), to: tampered.appending(path: "Contents/MacOS/LappgNotch"))
        let (broken, c) = try pack(tampered)
        expectRefused(.invalidApp, broken, c)

        try Updater.install(archive: good, asset: asset, version: version, over: old)
        #expect(Updater.version(of: old) == version)
        #expect(try FileManager.default.contentsOfDirectory(atPath: old.deletingLastPathComponent().path(percentEncoded: false)) == ["LappgNotch.app"])
    }

    @Test func refusesPlacesItCannotUpdate() {
        #expect(throws: UpdateError.translocated) { try Updater.checkLocation(URL(filePath: "/private/var/folders/x/AppTranslocation/1/d/LappgNotch.app")) }
        #expect(throws: UpdateError.notWritable("/System/Applications/")) { try Updater.checkLocation(URL(filePath: "/System/Applications/Mail.app")) }
    }

    /// Cập nhật thật từ GitHub, trên một app giả: `LAPPG_UPDATE_LIVE=1 swift test --filter UpdaterTests`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LAPPG_UPDATE_LIVE"] != nil))
    func updatesFromGitHub() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "lappg-live-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try makeApp(in: root, version: "0.1.9", id: "com.lappg.notch")
        let release = try await Updater.latest()
        try await Updater.install(release, over: app)
        #expect(Updater.version(of: app) == release.version)
        print("đã cập nhật lên", release.version)
    }
}
