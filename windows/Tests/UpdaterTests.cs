// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.IO.Compression;
using System.Security.Cryptography;
using LappgNotch;
using Xunit;

public sealed class UpdaterTests : IDisposable
{
    private const string Hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    private readonly string root = Directory.CreateTempSubdirectory("lappg update ").FullName;
    public void Dispose() => Directory.Delete(root, true);

    private static string Json(string tag = "v9.0.0", string digest = Hash, string repository = AppRelease.Repository) => $$"""
        {"tag_name":"{{tag}}","assets":[{"name":"LappgNotch-9.0.0-windows-x64.zip","size":5,"digest":"{{digest}}","browser_download_url":"{{repository}}/releases/download/v9.0.0/LappgNotch-9.0.0-windows-x64.zip"}]}
        """;

    [Fact]
    public void VersionsCompareByNumber()
    {
        Assert.True(AppRelease.ParseVersion("0.10.0") > AppRelease.ParseVersion("0.9.9"));
        Assert.Equal(AppRelease.ParseVersion("1.0"), AppRelease.ParseVersion("v1.0.0.0"));
        Assert.Null(AppRelease.ParseVersion("1.2-beta"));
        Assert.Null(AppRelease.ParseVersion("latest"));
    }

    [Fact]
    public void OnlyAcceptsVerifiableFilesFromThisRepository()
    {
        Assert.Equal(Hash[7..], AppRelease.Parse(Json(), "-windows-x64.zip").File?.Sha256);
        Assert.Null(AppRelease.Parse(Json(), "-windows-arm64.zip").File);
        Assert.Null(AppRelease.Parse(Json(digest: ""), "-windows-x64.zip").File);
        Assert.Null(AppRelease.Parse(Json(repository: "https://github.com/someone/else"), "-windows-x64.zip").File);
        foreach (var bad in new[] { "{}", "[]", "x", Json(tag: "latest") }) Assert.Throws<InvalidDataException>(() => AppRelease.Parse(bad, ""));
    }

    private string Write(string path, string text)
    {
        var full = Path.Combine(root, path);
        Directory.CreateDirectory(Path.GetDirectoryName(full)!);
        File.WriteAllText(full, text);
        return full;
    }

    private string Read(string path) => File.ReadAllText(Path.Combine(root, path));

    /// <summary>App cũ trong `app`, gói mới trong new.zip. Nội dung LappgNotch.exe là số phiên bản.</summary>
    private (string Archive, AppRelease.Asset File, string Target, string Work) Prepare()
    {
        Write("app/LappgNotch.exe", "1.0.0.0");
        Write("app/vi/res.dll", "cũ");
        Write("app/của tôi.txt", "giữ");
        Write("pack/LappgNotch/LappgNotch.exe", "1.1.0.0");
        Write("pack/LappgNotch/vi/res.dll", "mới");
        Write("pack/LappgNotch/thêm.dll", "mới");
        var target = Path.Combine(root, "app");
        var work = Directory.CreateDirectory(Path.Combine(target, ".update-1")).FullName;
        var archive = Path.Combine(work, "new.zip");
        ZipFile.CreateFromDirectory(Path.Combine(root, "pack"), archive);
        var bytes = File.ReadAllBytes(archive);
        return (archive, new("", bytes.Length, Convert.ToHexStringLower(SHA256.HashData(bytes))), target, work);
    }

    [Fact]
    public void ReplacesFilesAndKeepsTheUsersOwn()
    {
        var (archive, file, target, work) = Prepare();
        Updater.Apply(archive, file, new(1, 1, 0), target, work, File.ReadAllText);
        Assert.Equal(("1.1.0.0", "mới", "mới", "giữ"), (Read("app/LappgNotch.exe"), Read("app/vi/res.dll"), Read("app/thêm.dll"), Read("app/của tôi.txt")));
        Updater.CleanUp(target);
        Assert.False(Directory.Exists(work));
    }

    [Fact]
    public void RefusesAnythingThatDoesNotMatch()
    {
        var (archive, file, target, work) = Prepare();
        Assert.Throws<InvalidDataException>(() => Updater.Apply(archive, file with { Sha256 = Hash[7..] }, new(1, 1, 0), target, work, File.ReadAllText));
        Assert.Throws<InvalidDataException>(() => Updater.Apply(archive, file with { Size = 1 }, new(1, 1, 0), target, work, File.ReadAllText));
        Assert.Throws<InvalidDataException>(() => Updater.Apply(archive, file, new(1, 2, 0), target, work, File.ReadAllText));
        Assert.Equal("1.0.0.0", Read("app/LappgNotch.exe"));
    }

    [Fact]
    public void PutsEverythingBackWhenAFileCannotBeReplaced()
    {
        var (archive, file, target, work) = Prepare();
        Directory.CreateDirectory(Path.Combine(target, "thêm.dll")); // chỗ của tệp mới bị một thư mục chiếm
        Assert.ThrowsAny<IOException>(() => Updater.Apply(archive, file, new(1, 1, 0), target, work, File.ReadAllText));
        Assert.Equal(("1.0.0.0", "cũ", "giữ"), (Read("app/LappgNotch.exe"), Read("app/vi/res.dll"), Read("app/của tôi.txt")));
    }
}
