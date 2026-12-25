// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation

/// JSON mà Claude Code đưa vào stdin của hook. Chỉ giải mã những trường app dùng tới.
public struct ClaudeEvent: Decodable, Sendable {
    public struct BackgroundTask: Decodable, Sendable {
        public var status: String?
    }

    public var name: String
    public var sessionID: String
    public var cwd: String?
    public var agentID: String?
    public var sessionTitle: String?
    public var prompt: String?
    public var message: String?
    public var notificationType: String?
    public var lastAssistantMessage: String?
    public var error: String?
    public var toolName: String?
    public var taskID: String?
    public var taskSubject: String?
    public var backgroundTasks: [BackgroundTask]?
    /// Không nằm trong JSON của Claude Code; HookServer điền từ dòng đầu của lệnh hook.
    public var origin: SessionOrigin?

    enum CodingKeys: String, CodingKey {
        case name = "hook_event_name"
        case sessionID = "session_id"
        case cwd
        case agentID = "agent_id"
        case sessionTitle = "session_title"
        case prompt
        case message
        case notificationType = "notification_type"
        case lastAssistantMessage = "last_assistant_message"
        case error
        case toolName = "tool_name"
        case taskID = "task_id"
        case taskSubject = "task_subject"
        case backgroundTasks = "background_tasks"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        sessionID = try c.decode(String.self, forKey: .sessionID)
        // Trường phụ sai kiểu (phiên bản Claude Code khác) không được làm mất cả sự kiện.
        func text(_ key: CodingKeys) -> String? { try? c.decodeIfPresent(String.self, forKey: key) }
        cwd = text(.cwd)
        agentID = text(.agentID)
        sessionTitle = text(.sessionTitle)
        prompt = text(.prompt)
        message = text(.message)
        notificationType = text(.notificationType)
        lastAssistantMessage = text(.lastAssistantMessage)
        error = text(.error)
        toolName = text(.toolName)
        taskID = text(.taskID)
        taskSubject = text(.taskSubject)
        backgroundTasks = try? c.decodeIfPresent([BackgroundTask].self, forKey: .backgroundTasks)
    }
}
