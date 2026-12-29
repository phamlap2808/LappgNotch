// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.IO;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace LappgNotch;

/// <summary>Thêm/gỡ hook của LappgNotch trong settings.json của Claude Code, giữ nguyên mọi hook khác.</summary>
/// <param name="path">Tệp settings.json.</param>
/// <param name="executable">Tệp LappgNotch.exe mà Claude sẽ gọi, không qua shell nên không cần Git Bash.</param>
internal sealed class HookInstaller(string path, string executable)
{
    public const string Argument = "--hook";

    public static readonly string[] Events =
    [
        "SessionStart", "SessionEnd", "UserPromptSubmit", "PermissionRequest", "Notification",
        "PostToolUse", "PostToolUseFailure", "TaskCreated", "TaskCompleted", "Stop", "StopFailure", "Interrupt",
    ];

    private static readonly JsonSerializerOptions Output = new() { WriteIndented = true, Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    public static string DefaultPath => Path.Combine(
        Environment.GetEnvironmentVariable("CLAUDE_CONFIG_DIR") is { Length: > 0 } folder ? folder
            : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude"),
        "settings.json");

    /// <summary>Có hook của app, kể cả hook trỏ tới chỗ cũ của tệp exe.</summary>
    public bool IsInstalled => Ours().Any();

    /// <summary>App đã đổi chỗ hoặc đổi danh sách sự kiện: hook cần ghi lại.</summary>
    public bool NeedsUpdate => Ours().ToList() is { Count: > 0 } ours
        && (ours.Count != Events.Length || ours.Any(hook => Text(hook["command"]) != executable));

    public void Install()
    {
        var settings = Load();
        Remove(settings);
        var hooks = settings["hooks"] as JsonObject ?? [];
        settings["hooks"] = hooks;
        foreach (var name in Events)
        {
            if (hooks[name] is not JsonArray groups) hooks[name] = groups = [];
            groups.Add(new JsonObject
            {
                ["hooks"] = new JsonArray(new JsonObject
                {
                    ["type"] = "command", ["command"] = executable, ["args"] = new JsonArray(Argument), ["timeout"] = 5,
                }),
            });
        }
        Save(settings);
    }

    public void Uninstall()
    {
        var settings = Load();
        if (Remove(settings)) Save(settings);
    }

    private IEnumerable<JsonObject> Ours()
    {
        JsonObject settings;
        try { settings = Load(); }
        catch (Exception error) when (error is InvalidDataException or IOException or UnauthorizedAccessException) { return []; }
        return (settings["hooks"] as JsonObject ?? []).SelectMany(entry => entry.Value as JsonArray ?? [])
            .SelectMany(group => (group as JsonObject)?["hooks"] as JsonArray ?? []).OfType<JsonObject>().Where(IsOurs);
    }

    private static bool IsOurs(JsonObject hook) =>
        Text(hook["command"]) is { } command && command.EndsWith("LappgNotch.exe", StringComparison.OrdinalIgnoreCase)
        && hook["args"] is JsonArray { Count: 1 } args && Text(args[0]) == Argument;

    private static string? Text(JsonNode? node) => node is JsonValue value && value.TryGetValue<string>(out var text) ? text : null;

    private static bool Remove(JsonObject settings)
    {
        if (settings["hooks"] is not JsonObject hooks) return false;
        var changed = false;
        foreach (var name in hooks.Select(entry => entry.Key).ToList())
        {
            if (hooks[name] is not JsonArray groups) continue;
            foreach (var group in groups.OfType<JsonObject>().ToList())
            {
                if (group["hooks"] is not JsonArray entries) continue;
                var ours = entries.OfType<JsonObject>().Where(IsOurs).ToList();
                if (ours.Count == 0) continue;
                changed = true;
                foreach (var hook in ours) entries.Remove(hook);
                if (entries.Count == 0) groups.Remove(group);
            }
            if (changed && groups.Count == 0) hooks.Remove(name);
        }
        if (changed && hooks.Count == 0) settings.Remove("hooks");
        return changed;
    }

    private JsonObject Load()
    {
        if (!File.Exists(path)) return [];
        var text = File.ReadAllText(path);
        if (string.IsNullOrWhiteSpace(text)) return [];
        try
        {
            // Sai kiểu nghĩa là ta không hiểu cấu trúc: không được ghi đè.
            if (JsonNode.Parse(text) is JsonObject settings && (settings["hooks"] is null
                || settings["hooks"] is JsonObject hooks && hooks.All(entry => entry.Value is JsonArray))) return settings;
        }
        catch (Exception error) when (error is JsonException or ArgumentException) { } // ArgumentException: khoá bị lặp
        throw new InvalidDataException(Tr("settings.json không phải JSON hợp lệ nên app không sửa. Hãy kiểm tra lại tệp rồi thử lại.", "settings.json is not valid JSON, so the app left it alone. Check the file and try again."));
    }

    private void Save(JsonObject settings)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        // Nhiều người symlink dotfiles; ghi vào tệp thật để không phá liên kết.
        var target = (File.Exists(path) ? File.ResolveLinkTarget(path, returnFinalTarget: true)?.FullName : null) ?? path;
        if (File.Exists(target)) File.Copy(target, $"{path}.lappgnotch-{DateTime.Now:yyyyMMdd-HHmmss}.bak", overwrite: true);
        var temporary = target + ".lappgnotch.tmp";
        File.WriteAllText(temporary, settings.ToJsonString(Output) + Environment.NewLine, new UTF8Encoding(false));
        File.Move(temporary, target, overwrite: true);
    }
}
