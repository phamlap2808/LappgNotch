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
