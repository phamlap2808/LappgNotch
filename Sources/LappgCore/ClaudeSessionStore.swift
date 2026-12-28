// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation

public struct ClaudeSession: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case idle
        case working
        /// Trợ lý dừng lại chờ người dùng; `tool` là công cụ đang xin quyền (nếu biết).
        case waiting(tool: String?)
        case done(backgroundTasks: Int)
        case failed
    }

    public struct Item: Equatable, Sendable {
        public var subject: String
        public var isDone: Bool
    }

    public let id: String
    public let agent: Agent
    /// Máy chạy phiên; nil khi là máy này.
    public let host: String?
    public var project: String
    public var title: String?
    public var state: State
    public var detail: String?
    public var origin: SessionOrigin?
    public var turnStartedAt: Date?
    public var updatedAt: Date
    public var tasks: [String: Item] = [:]

    public var completedTaskCount: Int { tasks.values.count(where: \.isDone) }
    public var isWaiting: Bool { if case .waiting = state { true } else { false } }
}

public struct ClaudeAlert: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case needsInput, done, failed, taskCompleted, info }

    public let id: UUID
    public var kind: Kind
    public var agent: Agent
    public var host: String?
    public var sessionID: String
    public var project: String
    public var title: String
    public var message: String
    /// Thời gian của lượt vừa xong; chỉ có với `.done`.
    public var turnDuration: TimeInterval?
    /// Giữ riêng ở đây vì phiên có thể đã đóng khi người dùng bấm vào thông báo.
    public var origin: SessionOrigin?

    public init(
        kind: Kind, agent: Agent = .claude, host: String? = nil, sessionID: String, project: String, title: String, message: String,
        turnDuration: TimeInterval? = nil, origin: SessionOrigin? = nil
    ) {
        id = UUID()
        self.kind = kind
        self.agent = agent
        self.host = host
        self.sessionID = sessionID
        self.project = project
        self.title = title
        self.message = message
        self.turnDuration = turnDuration
        self.origin = origin
    }
}

/// Biến chuỗi sự kiện hook thành trạng thái từng phiên, và quyết định sự kiện nào đáng thông báo.
public struct ClaudeSessionStore: Sendable {
    private var byID: [String: ClaudeSession] = [:]
    private static let staleAfter: TimeInterval = 2 * 60 * 60

    public init() {}

    /// Phiên cần chú ý trước, rồi đến phiên đang chạy, rồi mới nhất.
    public var sessions: [ClaudeSession] {
        func rank(_ session: ClaudeSession) -> Int {
            switch session.state {
            case .waiting: 0
            case .working: 1
            case .failed: 2
            case .done, .idle: 3
            }
        }
        return byID.values.sorted {
            (rank($0), $1.updatedAt, $0.id) < (rank($1), $0.updatedAt, $1.id)
        }
    }

    /// Phiên bị tắt đột ngột không gửi SessionEnd, nên dọn những phiên im lặng quá lâu.
    public mutating func prune(now: Date = .now) {
        byID = byID.filter { now.timeIntervalSince($0.value.updatedAt) < Self.staleAfter }
    }

    /// Mất kết nối tới một máy thì không còn biết phiên ở đó ra sao.
    public mutating func removeSessions(host: String) { byID = byID.filter { $0.value.host != host } }

    public mutating func handle(_ event: ClaudeEvent, now: Date = .now) -> ClaudeAlert? {
        if event.name == "SessionEnd" {
            byID[event.sessionID] = nil
            return nil
        }

        var session = byID[event.sessionID] ?? ClaudeSession(
            id: event.sessionID, agent: event.agent, host: event.host, project: event.agent.name, state: .idle, updatedAt: now
        )
        // Subagent có thể chạy trong worktree riêng: tên dự án lấy theo phiên chính.
        if event.agentID == nil, let cwd = event.cwd, !cwd.isEmpty {
            session.project = URL(filePath: cwd).lastPathComponent
        }
        if let origin = event.origin { session.origin = origin }
        if let title = event.sessionTitle, !title.isEmpty { session.title = title }
        session.updatedAt = now
        let name = session.agent.name
        defer { byID[event.sessionID] = session }

        func alert(_ kind: ClaudeAlert.Kind, _ title: String, _ message: String, duration: TimeInterval? = nil) -> ClaudeAlert {
            ClaudeAlert(
                kind: kind, agent: session.agent, host: session.host, sessionID: session.id, project: session.project,
                title: title, message: message, turnDuration: duration, origin: session.origin
            )
        }

        switch event.name {
        case "UserPromptSubmit":
            session.state = .working
            session.turnStartedAt = now
            session.detail = event.prompt.map(Self.summary)
            // Danh sách task đã xong hết thuộc về yêu cầu trước.
            if session.completedTaskCount == session.tasks.count { session.tasks = [:] }
            return nil

        case "PostToolUse", "PostToolUseFailure":
            switch session.state {
            case let .waiting(tool):
                // Công cụ khác chạy song song xong không có nghĩa là quyền đã được cấp.
                if tool == nil || tool == event.toolName { session.state = .working }
            case .working:
                break
            case .idle, .done, .failed:
                // Subagent chạy nền vẫn báo về sau khi lượt chính đã kết thúc.
                if event.agentID == nil { session.state = .working }
            }
            return nil

        case "PermissionRequest":
            let tool = event.toolName
            session.state = .waiting(tool: tool)
            return switch tool {
            case "AskUserQuestion", "clarify", "elicitation": alert(.needsInput, "\(name) có câu hỏi", "Mở phiên để trả lời")
            case "ExitPlanMode": alert(.needsInput, "Kế hoạch chờ duyệt", "Mở phiên để xem kế hoạch")
            // Hermes gửi loại yêu cầu thay cho tên công cụ, kèm lệnh cần duyệt (đã che bí mật).
            case "approval": alert(.needsInput, "\(name) cần cấp quyền", event.message.map(Self.summary) ?? "")
            case "sudo", "secret", "vault.unlock_prompt", "vault.code", "vault.save_login":
                alert(.needsInput, "\(name) cần bạn nhập thông tin", "Mở phiên để trả lời")
            default: alert(.needsInput, "\(name) cần cấp quyền", "Công cụ: \(tool ?? "không rõ")")
            }

        case "Notification":
            return handleNotification(event, session: &session, alert: alert)

        case "TaskCreated":
            if let id = event.taskID {
                session.tasks[id] = .init(subject: event.taskSubject ?? "Task \(id)", isDone: false)
            }
            return nil

        case "TaskCompleted":
            guard let id = event.taskID else { return nil }
            let subject = event.taskSubject ?? session.tasks[id]?.subject ?? "Task \(id)"
            let wasDone = session.tasks[id]?.isDone ?? false
            session.tasks[id] = .init(subject: subject, isDone: true)
            guard !wasDone else { return nil }
            return alert(.taskCompleted, "Xong task \(session.completedTaskCount)/\(session.tasks.count)", Self.summary(subject))

        case "TaskList":
            let previous = session.tasks
            session.tasks = Dictionary((event.tasks ?? []).map { ($0.id, .init(subject: $0.subject, isDone: $0.done)) }) { $1 }
            // Nhiều task xong cùng lúc chỉ cần một thông báo.
            guard let finished = event.tasks?.last(where: { $0.done && previous[$0.id]?.isDone == false }) else { return nil }
            return alert(
                .taskCompleted, "Xong task \(session.completedTaskCount)/\(session.tasks.count)", Self.summary(finished.subject)
            )

        case "Stop":
            let finished = ["completed", "failed", "killed", "stopped", "cancelled"]
            let running = (event.backgroundTasks ?? []).count { !finished.contains($0.status ?? "running") }
            let duration = session.turnStartedAt.map { now.timeIntervalSince($0) }
            session.state = .done(backgroundTasks: running)
            session.turnStartedAt = nil
            session.detail = event.lastAssistantMessage.map(Self.summary) ?? session.detail
            let title = running > 0 ? "Xong lượt, còn \(running) tác vụ nền" : "\(name) đã xong"
            return alert(.done, title, session.detail ?? "", duration: duration)

        case "StopFailure":
            session.state = .failed
            session.turnStartedAt = nil
            let reason = Self.failureText(event.error)
            session.detail = reason
            return alert(.failed, "\(name) dừng vì lỗi", reason)

        case "Interrupt":
            session.state = .idle
            session.turnStartedAt = nil
            session.detail = "Đã ngắt"
            return nil

        default: // SessionStart và sự kiện chưa biết: chỉ ghi nhận phiên.
            return nil
        }
    }

    private func handleNotification(
        _ event: ClaudeEvent,
        session: inout ClaudeSession,
        alert: (ClaudeAlert.Kind, String, String, TimeInterval?) -> ClaudeAlert
    ) -> ClaudeAlert? {
        let message = event.message.map(Self.summary) ?? ""
        switch event.notificationType {
        case "permission_prompt", "agent_needs_input", "elicitation_dialog", "elicitation_url_dialog":
            // PermissionRequest đã báo trước đó thì không báo lại.
            guard !session.isWaiting else { return nil }
            session.state = .waiting(tool: nil)
            return alert(.needsInput, "\(session.agent.name) đang chờ bạn", message, nil)
        case "elicitation_complete", "elicitation_response":
            if session.isWaiting { session.state = .working }
            return nil
        case "idle_prompt", "auth_success":
            return nil // Stop đã báo xong; nhắc lại chỉ gây nhiễu.
        case "agent_completed":
            return alert(.done, "Agent đã xong", message, nil)
        default:
            return message.isEmpty ? nil : alert(.info, "Claude Code", message, nil)
        }
    }

    static func summary(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("```") } ?? ""
        let plain = line
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacing(/^#+\s*/, with: "")
        return plain.count > 160 ? plain.prefix(159) + "…" : plain
    }

    private static func failureText(_ error: String?) -> String {
        switch error {
        case "rate_limit", "upstream_rate_limit": "Đã chạm giới hạn sử dụng"
        case "authentication_failed", "oauth_org_not_allowed", "auth", "auth_permanent": "Lỗi đăng nhập"
        case "billing_error", "billing", "account_on_hold": "Lỗi thanh toán hoặc tài khoản"
        case "server_error", "overloaded": "Máy chủ gặp lỗi"
        case "max_output_tokens": "Vượt giới hạn độ dài trả lời"
        case "timeout": "Máy chủ không phản hồi"
        case "context_overflow", "payload_too_large": "Ngữ cảnh quá dài"
        case "model_not_found": "Không tìm thấy model"
        case "unknown": "Không rõ nguyên nhân"
        case let other?: "Lỗi: \(other)"
        case nil: "Không rõ nguyên nhân"
        }
    }
}
