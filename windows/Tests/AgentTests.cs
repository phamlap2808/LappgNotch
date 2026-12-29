// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Text.Json.Nodes;
using LappgNotch;
using Xunit;

public sealed class AgentTests : IDisposable
{
    private static readonly DateTime Start = new(2026, 12, 28, 9, 0, 0);
    private readonly string folder = Directory.CreateTempSubdirectory("lappg").FullName;
    private readonly SessionStore store = new();
    private string Settings => Path.Combine(folder, "settings.json");
    private const string Exe = @"C:\Program Files\LappgNotch\LappgNotch.exe";

    public void Dispose() => Directory.Delete(folder, recursive: true);

    private SessionAlert? Send(string json, int seconds = 0) => store.Handle(AgentEvent.Parse(json)!, Start.AddSeconds(seconds));

    [Fact]
    public void ParsesHeaderAndIgnoresBadFields()
    {
        var e = AgentEvent.Parse("lappg1\tlocal_ab-12\t42\n{\"hook_event_name\":\"Stop\",\"session_id\":\"a\",\"prompt\":5,\"background_tasks\":[{\"status\":\"running\"},{\"status\":\"completed\"},7]}")!;
        Assert.Equal(("claude://code/continue?session=local_ab-12", 42, null, 1), (e.Origin?.Link, e.ProcessId, e.Prompt, e.RunningBackgroundTasks));
        Assert.Equal("hermes://open/x_1", AgentEvent.Parse("lappg1\thermes:x_1\t0\n{\"hook_event_name\":\"Stop\",\"session_id\":\"a\"}")!.Origin?.Link);
        Assert.Null(AgentEvent.Parse("lappg1\tlocal_a&b=c\t0\n{\"hook_event_name\":\"Stop\",\"session_id\":\"a\"}")!.Origin);
        Assert.Null(AgentEvent.Parse("không phải JSON"));
        Assert.Null(AgentEvent.Parse("[]"));
        Assert.Null(AgentEvent.Parse(""));
    }

    [Fact]
    public void FollowsATurn()
    {
        Assert.Null(Send("""{"hook_event_name":"UserPromptSubmit","session_id":"a","cwd":"C:\\\\w\\\\shop-web\\\\","prompt":"# **Thêm** trang"}""".Replace("\\\\", "\\")));
        Assert.Equal(("shop-web", "Thêm trang", SessionState.Working), (store.Sessions[0].Project, store.Sessions[0].Detail, store.Sessions[0].State));
        Assert.Equal(Tr("Claude cần cấp quyền", "Claude needs permission"), Send("""{"hook_event_name":"PermissionRequest","session_id":"a","tool_name":"Bash"}""")!.Title);
        Assert.Null(Send("""{"hook_event_name":"Notification","session_id":"a","notification_type":"permission_prompt","message":"x"}"""));
        Send("""{"hook_event_name":"PostToolUse","session_id":"a","tool_name":"Read"}""");
        Assert.True(store.IsWaiting("a"));
        Send("""{"hook_event_name":"PostToolUse","session_id":"a","tool_name":"Bash"}""");
        Assert.False(store.IsWaiting("a"));
        var done = Send("""{"hook_event_name":"Stop","session_id":"a","last_assistant_message":"Xong"}""", 192)!;
        Assert.Equal((AlertKind.Done, Tr("Claude đã xong sau 3 phút 12 giây", "Claude finished · 3m 12s"), "Xong"), (done.Kind, done.Title, done.Message));
        Send("""{"hook_event_name":"PostToolUse","session_id":"a","agent_id":"sub","tool_name":"Read"}""");
        Assert.Equal(SessionState.Done, store.Sessions[0].State);
        Send("""{"hook_event_name":"SessionEnd","session_id":"a"}""");
        Assert.Empty(store.Sessions);
    }

    [Fact]
    public void CountsTasks()
    {
        foreach (var id in new[] { 1, 2 }) Send($$"""{"hook_event_name":"TaskCreated","session_id":"a","task_id":"{{id}}","task_subject":"Việc {{id}}"}""");
        var alert = Send("""{"hook_event_name":"TaskCompleted","session_id":"a","task_id":"1"}""")!;
        Assert.Equal((Tr("Xong task 1/2", "Task 1/2 done"), "Việc 1"), (alert.Title, alert.Message));
        Assert.Null(Send("""{"hook_event_name":"TaskCompleted","session_id":"a","task_id":"1"}"""));

        const string list = """{"hook_event_name":"TaskList","session_id":"hermes:b","agent":"hermes","tasks":[{"id":"1","subject":"Đọc","done":DONE},{"id":"2","subject":"Viết","done":false}]}""";
        Assert.Null(Send(list.Replace("DONE", "false")));
        Assert.Equal((Agent.Hermes, Tr("Xong task 1/2", "Task 1/2 done"), "Đọc"), Send(list.Replace("DONE", "true")) is { } a ? (a.Agent, a.Title, a.Message) : default);
    }

    [Fact]
    public void SortsAndPrunes()
    {
        Send("""{"hook_event_name":"SessionStart","session_id":"old"}""");
        Send("""{"hook_event_name":"UserPromptSubmit","session_id":"run"}""", 3600);
        Send("""{"hook_event_name":"PermissionRequest","session_id":"wait"}""", 3600);
        Assert.Equal(["wait", "run", "old"], store.Sessions.Select(session => session.Id));
        Assert.True(store.Prune(Start.AddHours(2)));
        Assert.Equal(["wait", "run"], store.Sessions.Select(session => session.Id));
    }

    [Fact]
    public void SummaryKeepsOneCleanLine()
    {
        Assert.Equal("Chạy build", SessionStore.Summary("\r\n```sh\r\n## Chạy `build`\r\nkhác"));
        Assert.Equal("", SessionStore.Summary(null));
        Assert.Equal(160, SessionStore.Summary(new string('a', 300)).Length);
        Assert.DoesNotContain('\uFFFD', System.Text.Encoding.UTF8.GetString(System.Text.Encoding.UTF8.GetBytes(SessionStore.Summary(new string('a', 158) + "😀😀😀"))));
    }

    [Fact]
    public void InstallKeepsOtherSettings()
    {
        const string original = """{"model":"opus","hooks":{"Stop":[{"matcher":"x","hooks":[{"type":"command","command":"say xong"}]}]}}""";
        File.WriteAllText(Settings, original);
        var installer = new HookInstaller(Settings, Exe);
        Assert.False(installer.IsInstalled);
        installer.Install();
        installer.Install();
        Assert.True(installer.IsInstalled);
        Assert.False(installer.NeedsUpdate);
        var stop = JsonNode.Parse(File.ReadAllText(Settings))!["hooks"]!["Stop"]!.AsArray();
        Assert.Equal(2, stop.Count);
        Assert.Equal((Exe, "--hook"), ((string?)stop[1]!["hooks"]![0]!["command"], (string?)stop[1]!["hooks"]![0]!["args"]![0]));
        Assert.True(new HookInstaller(Settings, @"D:\khác\LappgNotch.exe").NeedsUpdate);
        Assert.NotEmpty(Directory.GetFiles(folder, "*.bak"));

        installer.Uninstall();
        Assert.True(JsonNode.DeepEquals(JsonNode.Parse(original), JsonNode.Parse(File.ReadAllText(Settings))));
    }

    [Theory]
    [InlineData("{ hỏng")]
    [InlineData("[]")]
    [InlineData("""{"hooks":[]}""")]
    [InlineData("""{"hooks":{"Stop":"x"}}""")]
    [InlineData("""{"hooks":{},"hooks":{}}""")]
    public void NeverTouchesSettingsItDoesNotUnderstand(string text)
    {
        File.WriteAllText(Settings, text);
        var installer = new HookInstaller(Settings, Exe);
        Assert.Throws<InvalidDataException>(installer.Install);
        Assert.False(installer.IsInstalled);
        Assert.Equal(text, File.ReadAllText(Settings));
        Assert.Single(Directory.GetFiles(folder));
    }

    [Fact]
    public void InstallCreatesMissingFile()
    {
        var installer = new HookInstaller(Path.Combine(folder, "mới", "settings.json"), Exe);
        installer.Install();
        Assert.True(installer.IsInstalled);
        installer.Uninstall();
        Assert.Equal("{}", File.ReadAllText(Path.Combine(folder, "mới", "settings.json")).Trim());
    }

    [Theory]
    [InlineData("plugins:\n  enabled:\n  - khác\n  - lappgnotch\n", true)]
    [InlineData("plugins:\r\n  enabled:\r\n    - \"lappgnotch\" # x\r\n", true)]
    [InlineData("plugins:\n  enabled: [a, lappgnotch]\n", true)]
    [InlineData("plugins:\n  enabled:\n  - a\n  disabled:\n  - lappgnotch\n", false)]
    [InlineData("other:\n  enabled:\n  - lappgnotch\n", false)]
    [InlineData("", false)]
    public void ReadsHermesConfig(string config, bool enabled) => Assert.Equal(enabled, HermesInstaller.IsEnabled(config));
}
