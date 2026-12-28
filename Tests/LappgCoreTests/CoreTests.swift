// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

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
        #expect(alert?.title == "Xong task 1/2")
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
        #expect(ask?.title == "Hermes cần cấp quyền")
        #expect(ask?.message == "rm x")
        _ = store.handle(try event("PostToolUse", ["tool_name": "read_file"]))
        #expect(store.sessions.first?.isWaiting == true)
        _ = store.handle(try event("PostToolUse", ["tool_name": "approval"]))
        #expect(store.sessions.first?.state == .working)
        let done = store.handle(try event("Stop"))
        #expect(done?.title == "Hermes đã xong")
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
        #expect(alert?.title == "Xong task 1/2")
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
