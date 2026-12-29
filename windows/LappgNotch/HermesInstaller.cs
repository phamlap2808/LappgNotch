// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Diagnostics;
using System.IO;
using System.Text;

namespace LappgNotch;

/// <summary>
/// Cài/gỡ plugin của LappgNotch trong Hermes Agent. Việc bật, tắt plugin giao cho lệnh `hermes`
/// để chính Hermes sửa `config.yaml` (giữ chú thích và thứ tự trong tệp).
/// </summary>
internal sealed class HermesInstaller(string home)
{
    private const string PluginName = "lappgnotch";

    public static string DefaultHome => Environment.GetEnvironmentVariable("HERMES_HOME") is { Length: > 0 } custom ? custom
        : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "hermes");

    private string Folder => Path.Combine(home, "plugins", PluginName);
    private string CodePath => Path.Combine(Folder, "__init__.py");

    private string? Executable => (Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries)
        .Prepend(Path.Combine(home, "bin"))
        .SelectMany(folder => new[] { "hermes.exe", "hermes.cmd" }.Select(name => Path.Combine(folder.Trim('"'), name)))
        .FirstOrDefault(File.Exists);

    public bool IsAvailable => Executable is not null;

    public bool IsInstalled
    {
        get
        {
            try { return File.Exists(CodePath) && IsEnabled(File.ReadAllText(Path.Combine(home, "config.yaml"))); }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return false; }
        }
    }

    /// <summary>Chép lại plugin khi app có bản mới hơn. Có hiệu lực từ lần Hermes khởi động sau.</summary>
    public void Update()
    {
        if (IsInstalled && File.ReadAllText(CodePath) != Resource("plugin.py")) WriteFiles();
    }

    /// <summary>Chạy vài giây vì phải khởi động Hermes; đừng gọi trên luồng giao diện.</summary>
    public void Install()
    {
        var isNew = !Directory.Exists(Folder);
        WriteFiles();
        try { Run("enable"); }
        catch { if (isNew) Directory.Delete(Folder, recursive: true); throw; }
    }

    public void Uninstall() => Run("remove");

    private void WriteFiles()
    {
        Directory.CreateDirectory(Folder);
        File.WriteAllText(Path.Combine(Folder, "plugin.yaml"), Resource("plugin.yaml"));
        File.WriteAllText(CodePath, Resource("plugin.py"));
    }

    private static string Resource(string name)
    {
        using var reader = new StreamReader(typeof(HermesInstaller).Assembly.GetManifestResourceStream(name)!);
        return reader.ReadToEnd();
    }

    /// <summary>Chỉ tìm `lappgnotch` trong `plugins: → enabled:`; không cần cả bộ đọc YAML cho việc này.</summary>
    internal static bool IsEnabled(string config)
    {
        var inPlugins = false;
        int? enabledIndent = null;
        foreach (var line in config.Split('\n'))
        {
            var text = line.Trim();
            if (text.Length == 0 || text[0] == '#') continue;
            var indent = line.Length - line.TrimStart(' ').Length;
            if (indent == 0 && !text.StartsWith('-'))
            {
                inPlugins = text.StartsWith("plugins:", StringComparison.Ordinal);
                enabledIndent = null;
            }
            else if (inPlugins && text.StartsWith("enabled:", StringComparison.Ordinal))
            {
                enabledIndent = indent;
                if (text["enabled:".Length..].Split('[', ']', ',', ' ', '\'', '"').Contains(PluginName)) return true; // dạng [a, b]
            }
            else if (inPlugins && enabledIndent is { } start)
            {
                if (text.StartsWith("- ", StringComparison.Ordinal) && indent >= start)
                {
                    if (text[2..].Split('#')[0].Trim(' ', '\'', '"') == PluginName) return true;
                }
                else if (indent <= start) enabledIndent = null;
            }
        }
        return false;
    }

    private void Run(string action)
    {
        var start = new ProcessStartInfo(Executable ?? throw new InvalidOperationException(Tr("Không tìm thấy lệnh hermes trên máy.", "The hermes command was not found on this PC.")))
        {
            ArgumentList = { "plugins", action, PluginName }, CreateNoWindow = true, UseShellExecute = false,
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8,
            Environment = { ["HERMES_HOME"] = home, ["NO_COLOR"] = "1", ["PYTHONIOENCODING"] = "utf-8" },
        };
        using var process = Process.Start(start)!;
        process.StandardInput.Close();
        var output = process.StandardOutput.ReadToEndAsync();
        var errors = process.StandardError.ReadToEndAsync();
        if (!process.WaitForExit(120_000))
        {
            process.Kill(entireProcessTree: true);
            throw new InvalidOperationException(Tr("Hermes không trả lời sau 2 phút.", "Hermes did not respond within 2 minutes."));
        }
        if (process.ExitCode == 0) return;
        var text = (output.Result + "\n" + errors.Result).Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        throw new InvalidOperationException(Tr($"Hermes báo lỗi: {(text.Length > 0 ? string.Join(" ", text.TakeLast(3)) : $"mã {process.ExitCode}")}", $"Hermes reported an error: {(text.Length > 0 ? string.Join(" ", text.TakeLast(3)) : $"code {process.ExitCode}")}"));
    }
}
