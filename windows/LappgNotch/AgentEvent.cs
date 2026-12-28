// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Text.Json;
using System.Text.RegularExpressions;

namespace LappgNotch;

internal enum Agent { Claude, Hermes }

internal sealed record TaskItem(string Id, string Subject, bool IsDone);

/// <summary>Nơi một phiên đang chạy: link mở cuộc trò chuyện, hoặc cửa sổ terminal/trình soạn thảo.</summary>
internal sealed record Origin(string? Link, nint Window = 0);

/// <summary>
/// Sự kiện hook của Claude Code; plugin Hermes gửi cùng dạng. Dòng đầu là `lappg1⇥id phiên⇥pid`, sau đó là JSON.
/// </summary>
internal sealed partial record AgentEvent
{
    public required string Name { get; init; }
    public required string SessionId { get; init; }
    public Agent Agent { get; init; }
    public string? Cwd { get; init; }
    public string? AgentId { get; init; }
    public string? Prompt { get; init; }
    public string? Message { get; init; }
    public string? NotificationType { get; init; }
    public string? LastAssistantMessage { get; init; }
    public string? Error { get; init; }
    public string? ToolName { get; init; }
    public string? TaskId { get; init; }
    public string? TaskSubject { get; init; }
    public int RunningBackgroundTasks { get; init; }
    public IReadOnlyList<TaskItem>? Tasks { get; init; }
    public Origin? Origin { get; init; }
    /// <summary>Tiến trình của trợ lý, để tìm cửa sổ chứa nó.</summary>
    public int ProcessId { get; init; }

    [GeneratedRegex(@"\Alocal_[A-Za-z0-9-]{1,64}\z")] private static partial Regex ClaudeId();
    [GeneratedRegex(@"\Ahermes:([A-Za-z0-9_-]{1,128})\z")] private static partial Regex HermesId();

    /// <summary>null khi không phải sự kiện hợp lệ. Trường phụ sai kiểu không làm mất cả sự kiện.</summary>
    public static AgentEvent? Parse(string text)
    {
        string? link = null;
        var process = 0;
        if (text.StartsWith("lappg1\t", StringComparison.Ordinal) && text.IndexOf('\n') is > 0 and var end)
        {
            var fields = text[..end].TrimEnd('\r').Split('\t');
            text = text[(end + 1)..];
            if (fields.Length == 3)
            {
                link = Link(fields[1]);
                _ = int.TryParse(fields[2], out process);
            }
        }
        try
        {
            using var document = JsonDocument.Parse(text.TrimStart('\uFEFF'));
            var root = document.RootElement;
            if (root.ValueKind != JsonValueKind.Object || Text("hook_event_name") is not { } name || Text("session_id") is not { } session) return null;
            return new()
            {
                Name = name, SessionId = session, Agent = Text("agent") == "hermes" ? Agent.Hermes : Agent.Claude,
                Cwd = Text("cwd"), AgentId = Text("agent_id"), Prompt = Text("prompt"), Message = Text("message"),
                NotificationType = Text("notification_type"), LastAssistantMessage = Text("last_assistant_message"),
                Error = Text("error"), ToolName = Text("tool_name"), TaskId = Text("task_id"), TaskSubject = Text("task_subject"),
                RunningBackgroundTasks = Items("background_tasks").Count(task => Field(task, "status") is not
                    ("completed" or "failed" or "killed" or "stopped" or "cancelled")),
                Tasks = root.TryGetProperty("tasks", out _) ? [.. Items("tasks").Where(task => Field(task, "id") is not null).Select(task => new TaskItem(
                    Field(task, "id")!, Field(task, "subject") ?? "", task.TryGetProperty("done", out var done) && done.ValueKind == JsonValueKind.True))] : null,
                Origin = link is null ? null : new(link), ProcessId = process,
            };

            string? Text(string key) => Field(root, key);
            IEnumerable<JsonElement> Items(string key) =>
                root.TryGetProperty(key, out var list) && list.ValueKind == JsonValueKind.Array
                    ? list.EnumerateArray().Where(item => item.ValueKind == JsonValueKind.Object) : [];
        }
        catch (JsonException) { return null; }

        static string? Field(JsonElement item, string key) =>
            item.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;
    }

    /// <summary>Id lấy từ biến môi trường nên phải kiểm tra trước khi ghép vào link.</summary>
    internal static string? Link(string id) =>
        ClaudeId().IsMatch(id) ? $"claude://code/continue?session={id}"
        : HermesId().Match(id) is { Success: true } match ? $"hermes://open/{match.Groups[1].Value}"
        : null;
}
