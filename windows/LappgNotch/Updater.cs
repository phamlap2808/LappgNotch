// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Net.Http;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;

namespace LappgNotch;

/// <summary>Bản mới nhất trên GitHub Releases.</summary>
/// <param name="File">null khi bản này không có tệp cho loại máy đang dùng, hoặc GitHub không cho mã kiểm tra.</param>
internal sealed record AppRelease(Version Version, string Page, AppRelease.Asset? File)
{
    internal sealed record Asset(string Url, long Size, string Sha256);

    public const string Repository = "https://github.com/phamlap2808/LappgNotch";
    public const string LatestUrl = "https://api.github.com/repos/phamlap2808/LappgNotch/releases/latest";

    public static string PlatformSuffix =>
        RuntimeInformation.ProcessArchitecture == Architecture.Arm64 ? "-windows-arm64.zip" : "-windows-x64.zip";

    public static Version? ParseVersion(string text) =>
        Version.TryParse(text.StartsWith('v') ? text[1..] : text, out var version) ? new(version.Major, version.Minor, Math.Max(0, version.Build)) : null;

    public static AppRelease Parse(string json, string suffix)
    {
        try
        {
            using var document = JsonDocument.Parse(json);
            var tag = document.RootElement.GetProperty("tag_name").GetString()!;
            if (ParseVersion(tag) is not { } version) throw new FormatException();
            Asset? file = null;
            foreach (var asset in document.RootElement.GetProperty("assets").EnumerateArray())
            {
                if (!asset.GetProperty("name").GetString()!.EndsWith(suffix, StringComparison.Ordinal)) continue;
                var url = asset.GetProperty("browser_download_url").GetString()!;
                var digest = asset.TryGetProperty("digest", out var value) ? value.GetString() : null;
                // Chỉ nhận tệp trong release của đúng repo này, và phải có mã để đối chiếu.
                if (url.StartsWith($"{Repository}/releases/download/", StringComparison.Ordinal) && digest is { Length: 71 } && digest.StartsWith("sha256:", StringComparison.Ordinal))
                    file = new(url, asset.GetProperty("size").GetInt64(), digest[7..].ToLowerInvariant());
                break;
            }
            return new(version, $"{Repository}/releases/tag/{tag}", file);
        }
        catch (Exception error) when (error is JsonException or KeyNotFoundException or InvalidOperationException or FormatException or ArgumentNullException or NullReferenceException)
        {
            throw new InvalidDataException(Tr("GitHub trả lời không đọc được.", "GitHub sent an answer the app cannot read."), error);
        }
    }
}

/// <summary>Hỏi GitHub về bản mới và thay các tệp của app. Lỗi ở bước nào thì bản cũ vẫn nguyên.</summary>
internal static class Updater
{
    private const string FolderPrefix = ".update-";

    /// <summary>Yêu cầu chỉ mang tên app, không kèm gì về máy hay người dùng.</summary>
    private static HttpClient Client(TimeSpan timeout)
    {
        var client = new HttpClient { Timeout = timeout };
        client.DefaultRequestHeaders.UserAgent.ParseAdd("LappgNotch");
        return client;
    }

    private static void Check(HttpResponseMessage response)
    {
        if (response.StatusCode == HttpStatusCode.OK) return;
        throw new InvalidDataException(response.StatusCode is HttpStatusCode.Forbidden or HttpStatusCode.TooManyRequests
            ? Tr("GitHub đang giới hạn số lần hỏi. Thử lại sau một giờ.", "GitHub is limiting requests. Try again in an hour.")
            : Tr($"GitHub báo lỗi {(int)response.StatusCode}.", $"GitHub returned error {(int)response.StatusCode}."));
    }

    public static async Task<AppRelease> Latest(CancellationToken stop)
    {
        using var client = Client(TimeSpan.FromSeconds(30));
        using var response = await client.GetAsync(AppRelease.LatestUrl, stop);
        Check(response);
        return AppRelease.Parse(await response.Content.ReadAsStringAsync(stop), AppRelease.PlatformSuffix);
    }

    /// <param name="target">Thư mục chứa LappgNotch.exe.</param>
    /// <param name="progress">Phần trăm đã tải.</param>
    public static async Task Install(AppRelease release, string target, IProgress<int> progress, CancellationToken stop)
    {
        var file = release.File ?? throw new InvalidDataException(Tr("Bản này không có tệp cho loại máy này.", "This version has no download for this kind of PC."));
        // Nằm ngay trong thư mục app: cùng ổ đĩa để đổi tên được, và biết sớm nếu không có quyền ghi.
        var work = Directory.CreateDirectory(Path.Combine(target, FolderPrefix + Guid.NewGuid().ToString("N")));
        try
        {
            var archive = Path.Combine(work.FullName, "new.zip");
            using (var client = Client(Timeout.InfiniteTimeSpan))
            using (var response = await client.GetAsync(file.Url, HttpCompletionOption.ResponseHeadersRead, stop))
            {
                Check(response);
                await using var input = await response.Content.ReadAsStreamAsync(stop);
                await using var output = File.Create(archive);
                await Copy(input, output, file.Size, progress, stop);
            }
            await Task.Run(() => Apply(archive, file, release.Version, target, work.FullName, exe => FileVersionInfo.GetVersionInfo(exe).FileVersion), stop);
        }
        catch
        {
            // Còn tệp trong "old" tức là chưa trả lại hết được: giữ chúng.
            var old = Path.Combine(work.FullName, "old");
            if (!Directory.Exists(old) || Directory.GetFiles(old, "*", SearchOption.AllDirectories).Length == 0) CleanUp(target);
            throw;
        }
    }

    private static async Task Copy(Stream input, Stream output, long size, IProgress<int> progress, CancellationToken stop)
    {
        var buffer = new byte[1 << 17];
        long total = 0;
        while (true)
        {
            // Mạng treo giữa chừng thì bỏ, thay vì đợi mãi.
            using var idle = CancellationTokenSource.CreateLinkedTokenSource(stop);
            idle.CancelAfter(TimeSpan.FromSeconds(60));
            int read;
            try { read = await input.ReadAsync(buffer, idle.Token); }
            catch (OperationCanceledException) when (!stop.IsCancellationRequested) { throw new IOException(Tr("Mạng quá chậm hoặc đã ngắt.", "The network is too slow or has dropped.")); }
            if (read == 0) return;
            total += read;
            if (total > size) throw Corrupted();
            await output.WriteAsync(buffer.AsMemory(0, read), stop);
            progress.Report((int)(total * 100 / size));
        }
    }

    private static InvalidDataException Corrupted() =>
        new(Tr("Tệp tải về không khớp mã SHA-256 trên GitHub, nên app chưa thay gì.", "The download does not match its SHA-256 on GitHub, so nothing was changed."));

    /// <summary>Đối chiếu mã, giải nén rồi thay tệp.</summary>
    internal static void Apply(string archive, AppRelease.Asset file, Version version, string target, string work, Func<string, string?> versionOf)
    {
        using (var stream = File.OpenRead(archive))
            if (stream.Length != file.Size || Convert.ToHexStringLower(SHA256.HashData(stream)) != file.Sha256) throw Corrupted();
        var unpacked = Path.Combine(work, "new");
        ZipFile.ExtractToDirectory(archive, unpacked);
        var source = Path.Combine(unpacked, "LappgNotch");
        var exe = Path.Combine(source, "LappgNotch.exe");
        if (!File.Exists(exe) || versionOf(exe) is not { } found || AppRelease.ParseVersion(found) != version)
            throw new InvalidDataException(Tr("Tệp tải về không phải bản LappgNotch hợp lệ, nên app chưa thay gì.", "The download is not a valid copy of LappgNotch, so nothing was changed."));
        Swap(source, target, Path.Combine(work, "old"));
    }

    /// <summary>
    /// Đổi tên từng tệp cũ sang `backup` rồi đưa tệp mới vào. Windows cho đổi tên tệp đang chạy dù không cho ghi đè.
    /// Hỏng giữa chừng thì trả mọi thứ về như cũ. Tệp riêng của người dùng trong thư mục không bị đụng tới.
    /// </summary>
    internal static void Swap(string source, string target, string backup)
    {
        var undo = new Stack<Action>();
        try
        {
            foreach (var from in Directory.GetFiles(source, "*", SearchOption.AllDirectories))
            {
                var name = Path.GetRelativePath(source, from);
                var (to, old) = (Path.Combine(target, name), Path.Combine(backup, name));
                Directory.CreateDirectory(Path.GetDirectoryName(to)!);
                if (File.Exists(to))
                {
                    Directory.CreateDirectory(Path.GetDirectoryName(old)!);
                    File.Move(to, old);
                    undo.Push(() => File.Move(old, to));
                }
                File.Move(from, to);
                undo.Push(() => File.Move(to, from));
            }
        }
        catch
        {
            while (undo.TryPop(out var step)) step();
            throw;
        }
    }

    /// <summary>Xoá tệp cũ còn lại sau lần cập nhật trước. Tệp nào còn đang chạy thì để lần mở sau.</summary>
    public static void CleanUp(string target)
    {
        try
        {
            foreach (var folder in Directory.GetDirectories(target, FolderPrefix + "*"))
                try { Directory.Delete(folder, true); }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
    }
}
