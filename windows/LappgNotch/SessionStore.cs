// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Collections.Immutable;
using System.Text.RegularExpressions;

namespace LappgNotch;

internal enum SessionState { Idle, Working, Waiting, Done, Failed }

internal sealed partial record Session(string Id, Agent Agent)
{
    public string Project { get; init; } = Agent.ToString();
    public string Detail { get; init; } = "";
    public SessionState State { get; init; }
    /// <summary>Công cụ đang xin quyền, nếu biết.</summary>
    public string? Tool { get; init; }
    public int BackgroundTasks { get; init; }
    public DateTime? StartedAt { get; init; }
    public DateTime UpdatedAt { get; init; }
    public Origin? Origin { get; init; }
    public ImmutableDictionary<string, TaskItem> Tasks { get; init; } = ImmutableDictionary<string, TaskItem>.Empty;
    public int TasksDone => Tasks.Values.Count(task => task.IsDone);
    public int TasksTotal => Tasks.Count;
}

internal enum AlertKind { NeedsInput, Done, Failed, TaskCompleted, Info }

internal sealed partial record SessionAlert(
    AlertKind Kind, Agent Agent, string SessionId, string Project, string Title, string Message, Origin? Origin = null);

/// <summary>Biến chuỗi sự kiện hook thành trạng thái từng phiên, và quyết định sự kiện nào đáng thông báo. Theo đúng bản macOS.</summary>
internal sealed partial class SessionStore
{
    private static readonly TimeSpan StaleAfter = TimeSpan.FromHours(2);
    private readonly Dictionary<string, Session> byId = [];

    /// <summary>Phiên cần chú ý trước, rồi đến phiên đang chạy, rồi mới nhất.</summary>
    public IReadOnlyList<Session> Sessions => [.. byId.Values
        .OrderBy(session => session.State switch
        {
            SessionState.Waiting => 0, SessionState.Working => 1, SessionState.Failed => 2, _ => 3,
        })
        .ThenByDescending(session => session.UpdatedAt).ThenBy(session => session.Id, StringComparer.Ordinal)];

    public bool IsWaiting(string id) => byId.TryGetValue(id, out var session) && session.State == SessionState.Waiting;

    /// <summary>Phiên bị tắt đột ngột không gửi SessionEnd, nên dọn những phiên im lặng quá lâu.</summary>
    public bool Prune(DateTime now)
    {
        var stale = byId.Values.Where(session => now - session.UpdatedAt >= StaleAfter).Select(session => session.Id).ToList();
        foreach (var id in stale) byId.Remove(id);
        return stale.Count > 0;
    }

    public SessionAlert? Handle(AgentEvent e, DateTime now)
    {
        if (e.Name == "SessionEnd") { byId.Remove(e.SessionId); return null; }

        var session = byId.GetValueOrDefault(e.SessionId) ?? new Session(e.SessionId, e.Agent);
        session = session with { UpdatedAt = now, Origin = e.Origin ?? session.Origin };
        // Subagent có thể chạy trong worktree riêng: tên dự án lấy theo phiên chính.
        if (e.AgentId is null && FolderName(e.Cwd) is { Length: > 0 } folder) session = session with { Project = folder };
        var name = session.Agent.ToString();
        var alert = Apply();
        byId[e.SessionId] = session;
        return alert;

        SessionAlert Alert(AlertKind kind, string title, string message) =>
            new(kind, session.Agent, session.Id, session.Project, title, message, session.Origin);

        SessionAlert? Apply()
        {
            switch (e.Name)
            {
                case "UserPromptSubmit":
                    session = session with { State = SessionState.Working, Tool = null, StartedAt = now, Detail = Summary(e.Prompt) };
                    // Danh sách task đã xong hết thuộc về yêu cầu trước.
                    if (session.TasksDone == session.TasksTotal) session = session with { Tasks = session.Tasks.Clear() };
                    return null;

                case "PostToolUse" or "PostToolUseFailure":
                    var resumes = session.State switch
                    {
                        // Công cụ khác chạy song song xong không có nghĩa là quyền đã được cấp.
                        SessionState.Waiting => session.Tool is null || session.Tool == e.ToolName,
                        SessionState.Working => true,
                        // Subagent chạy nền vẫn báo về sau khi lượt chính đã kết thúc.
                        _ => e.AgentId is null,
                    };
                    if (resumes) session = session with { State = SessionState.Working, Tool = null };
                    return null;

                case "PermissionRequest":
                    session = session with { State = SessionState.Waiting, Tool = e.ToolName };
                    return e.ToolName switch
                    {
                        "AskUserQuestion" or "clarify" or "elicitation" => Alert(AlertKind.NeedsInput, Tr($"{name} có câu hỏi", $"{name} has a question"), Tr("Mở phiên để trả lời", "Open the session to answer")),
                        "ExitPlanMode" => Alert(AlertKind.NeedsInput, Tr("Kế hoạch chờ duyệt", "Plan ready for review"), Tr("Mở phiên để xem kế hoạch", "Open the session to see the plan")),
                        // Hermes gửi loại yêu cầu thay cho tên công cụ, kèm lệnh cần duyệt (đã che bí mật).
                        "approval" => Alert(AlertKind.NeedsInput, Tr($"{name} cần cấp quyền", $"{name} needs permission"), Summary(e.Message)),
                        "sudo" or "secret" or "vault.unlock_prompt" or "vault.code" or "vault.save_login" =>
                            Alert(AlertKind.NeedsInput, Tr($"{name} cần bạn nhập thông tin", $"{name} needs your input"), Tr("Mở phiên để trả lời", "Open the session to answer")),
                        _ => Alert(AlertKind.NeedsInput, Tr($"{name} cần cấp quyền", $"{name} needs permission"), Tr($"Công cụ: {e.ToolName ?? "không rõ"}", $"Tool: {e.ToolName ?? "unknown"}")),
                    };

                case "Notification":
                    var message = Summary(e.Message);
                    switch (e.NotificationType)
                    {
                        case "permission_prompt" or "agent_needs_input" or "elicitation_dialog" or "elicitation_url_dialog":
                            // PermissionRequest đã báo trước đó thì không báo lại.
                            if (session.State == SessionState.Waiting) return null;
                            session = session with { State = SessionState.Waiting, Tool = null };
                            return Alert(AlertKind.NeedsInput, Tr($"{name} đang chờ bạn", $"{name} is waiting for you"), message);
                        case "elicitation_complete" or "elicitation_response":
                            if (session.State == SessionState.Waiting) session = session with { State = SessionState.Working, Tool = null };
                            return null;
                        case "idle_prompt" or "auth_success":
                            return null; // Stop đã báo xong; nhắc lại chỉ gây nhiễu.
                        case "agent_completed":
                            return Alert(AlertKind.Done, Tr("Agent đã xong", "Agent finished"), message);
                        default:
                            return message.Length == 0 ? null : Alert(AlertKind.Info, "Claude Code", message);
                    }

                case "TaskCreated":
                    if (e.TaskId is { } created)
                        session = session with { Tasks = session.Tasks.SetItem(created, new(created, e.TaskSubject ?? $"Task {created}", false)) };
                    return null;

                case "TaskCompleted":
                    if (e.TaskId is not { } id) return null;
                    var known = session.Tasks.GetValueOrDefault(id);
                    var subject = e.TaskSubject ?? known?.Subject ?? $"Task {id}";
                    session = session with { Tasks = session.Tasks.SetItem(id, new(id, subject, true)) };
                    return known is { IsDone: true } ? null : TaskAlert(subject);

                case "TaskList":
                    var before = session.Tasks;
                    session = session with { Tasks = (e.Tasks ?? []).Aggregate(before.Clear(), (all, task) => all.SetItem(task.Id, task)) };
                    // Nhiều task xong cùng lúc chỉ cần một thông báo.
                    var finished = e.Tasks?.LastOrDefault(task => task.IsDone && before.GetValueOrDefault(task.Id) is { IsDone: false });
                    return finished is null ? null : TaskAlert(finished.Subject);

                case "Stop":
                    var duration = now - session.StartedAt;
                    session = session with
                    {
                        State = SessionState.Done, Tool = null, StartedAt = null, BackgroundTasks = e.RunningBackgroundTasks,
                        Detail = e.LastAssistantMessage is null ? session.Detail : Summary(e.LastAssistantMessage),
                    };
                    var title = e.RunningBackgroundTasks > 0 ? Tr($"Xong lượt, còn {e.RunningBackgroundTasks} tác vụ nền", $"Turn done, {e.RunningBackgroundTasks} still in background") : Tr($"{name} đã xong", $"{name} finished");
                    return Alert(AlertKind.Done, duration is { } time ? Tr($"{title} sau {Format.Duration(time)}", $"{title} · {Format.Duration(time)}") : title, session.Detail);

                case "StopFailure":
                    session = session with { State = SessionState.Failed, Tool = null, StartedAt = null, Detail = FailureText(e.Error) };
                    return Alert(AlertKind.Failed, Tr($"{name} dừng vì lỗi", $"{name} stopped with an error"), session.Detail);

                case "Interrupt":
                    session = session with { State = SessionState.Idle, Tool = null, StartedAt = null, Detail = Tr("Đã ngắt", "Interrupted") };
                    return null;

                default: // SessionStart và sự kiện chưa biết: chỉ ghi nhận phiên.
                    return null;
            }
        }

        SessionAlert TaskAlert(string subject) =>
            Alert(AlertKind.TaskCompleted, Tr($"Xong task {session.TasksDone}/{session.TasksTotal}", $"Task {session.TasksDone}/{session.TasksTotal} done"), Summary(subject));
    }

    /// <summary>Đường dẫn có thể đến từ Windows hoặc Git Bash.</summary>
    private static string? FolderName(string? path) => path?.TrimEnd('\\', '/').Split('\\', '/')[^1];

    [GeneratedRegex(@"\A#+\s*")] private static partial Regex Heading();

    internal static string Summary(string? text)
    {
        var line = (text ?? "").Split('\r', '\n').Select(part => part.Trim())
            .FirstOrDefault(part => part.Length > 0 && !part.StartsWith("```", StringComparison.Ordinal)) ?? "";
        line = Heading().Replace(line.Replace("**", "").Replace("`", ""), "");
        if (line.Length <= 160) return line;
        // Không cắt đôi một emoji.
        return line[..(char.IsHighSurrogate(line[158]) ? 158 : 159)] + "…";
    }

    private static string FailureText(string? error) => error switch
    {
        "rate_limit" or "upstream_rate_limit" => Tr("Đã chạm giới hạn sử dụng", "Usage limit reached"),
        "authentication_failed" or "oauth_org_not_allowed" or "auth" or "auth_permanent" => Tr("Lỗi đăng nhập", "Sign-in failed"),
        "billing_error" or "billing" or "account_on_hold" => Tr("Lỗi thanh toán hoặc tài khoản", "Billing or account problem"),
        "server_error" or "overloaded" => Tr("Máy chủ gặp lỗi", "Server error"),
        "max_output_tokens" => Tr("Vượt giới hạn độ dài trả lời", "Reply hit the length limit"),
        "timeout" => Tr("Máy chủ không phản hồi", "The server did not respond"),
        "context_overflow" or "payload_too_large" => Tr("Ngữ cảnh quá dài", "Context is too long"),
        "model_not_found" => Tr("Không tìm thấy model", "Model not found"),
        null or "unknown" => Tr("Không rõ nguyên nhân", "Unknown cause"),
        _ => Tr($"Lỗi: {error}", $"Error: {error}"),
    };
}
