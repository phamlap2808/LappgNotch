// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.ComponentModel;
using System.IO;
using System.Text.Json;
using Microsoft.Win32;

namespace LappgNotch;

/// <summary>Một công tắc VPN ở tab Mạng.</summary>
internal sealed record VpnRow(VpnService Service)
{
    public string Name => Service.Name;
    public bool IsOn => Service.State != VpnState.Off;
    public bool IsEnabled => Service.State != VpnState.Changing;
}

internal sealed record ProfileRow(NetworkProfile Profile, bool IsActive, bool IsEnabled)
{
    public string Name => Profile.Name;
    public string Summary => $"{Profile.Card} · {Profile.Settings.Manual?.Address ?? Tr("IP tự động", "Automatic IP")} · {(Profile.Settings.Dns.Length > 0 ? "DNS " + Profile.Settings.Dns.Replace(",", ", ") : Tr("DNS tự động", "Automatic DNS"))}";
}

internal sealed record WifiRow(WifiNetwork Network, bool IsJoining)
{
    public string Name => Network.Name;
    public string Detail => IsJoining ? Tr("Đang nối…", "Joining…") : Network.IsCurrent ? Tr("Đang dùng", "In use") : Network.IsKnown ? Tr("Đã lưu", "Saved") : "";
    /// <summary>Biểu tượng sóng bốn mức của Windows.</summary>
    public string Icon => Network.Signal switch { >= 75 => "\uE701", >= 50 => "\uE874", >= 25 => "\uE873", _ => "\uE872" };
    public bool IsLocked => Network.Security != WifiSecurity.Open;
}

/// <summary>Các việc đổi mạng thật sự: chỉ chạy khi người dùng bấm. Tạo và gọi trên luồng giao diện.</summary>
internal sealed class NetworkTools : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;
    private void Changed() => PropertyChanged?.Invoke(this, new(null));

    /// <summary>Hỏi mật khẩu Wi-Fi; null khi người dùng huỷ.</summary>
    public Func<string, string?>? AskPassword { get; set; }

    private bool isScanning, confirmsOff, needsLocation, isRefreshing;
    private string? joining;
    private Guid? applying;
    private List<WifiNetwork> networks = [];
    private List<VpnService> vpns = [];
    private Guid? active;
    private bool? isWifiOn;

    public string? Message { get; private set; }
    public bool HasMessage => Message is not null;
    /// <summary>Lần đổi hồ sơ trước bị cắt ngang; trả lại cấu hình cũ cần quyền quản trị nên phải đợi người dùng bấm.</summary>
    public bool NeedsRestore { get; private set; }

    public bool HasWifi => isWifiOn is not null;
    public bool IsWifiOn => isWifiOn == true;
    public string WifiName => networks.Find(network => network.IsCurrent)?.Name ?? "Wi-Fi";
    public bool HasWifiButton => IsWifiOn;
    public string WifiButton => confirmsOff ? Tr("Tắt, sẽ mất mạng", "Turn off, disconnect") : ShowsWifiList ? Tr("Đóng", "Close") : Tr("Chọn mạng", "Choose network");
    public bool ShowsWifiList { get; private set; }
    public IReadOnlyList<WifiRow> WifiRows { get; private set; } = [];
    public string WifiHint => needsLocation ? Tr("Windows chỉ cho xem tên Wi-Fi khi bật quyền Vị trí. App không đọc vị trí của bạn.", "Windows only shows Wi-Fi names when Location access is on. The app does not read your location.") : isScanning ? Tr("Đang tìm Wi-Fi…", "Looking for Wi-Fi…") : Tr("Không thấy Wi-Fi nào", "No Wi-Fi networks found");
    public bool HasWifiHint => WifiRows.Count == 0;
    public bool NeedsLocation => needsLocation;
    public IReadOnlyList<VpnRow> VpnRows { get; private set; } = [];
    public IReadOnlyList<ProfileRow> ProfileRows { get; private set; } = [];
    public bool HasProfiles => ProfileRows.Count > 0;
    public bool HasControls => HasWifi || VpnRows.Count > 0 || HasProfiles || HasMessage || NeedsRestore;

    // MARK: Hồ sơ đã lưu

    public List<NetworkProfile> Profiles
    {
        get
        {
            try { return JsonSerializer.Deserialize<List<NetworkProfile>>(Registry.GetValue(App.SettingsKey, "NetworkProfiles", null) as string ?? "[]") ?? []; }
            catch (JsonException) { return []; }
        }
        set { Registry.SetValue(App.SettingsKey, "NetworkProfiles", JsonSerializer.Serialize(value)); Refresh(); }
    }

    /// <summary>Đọc lại từ hệ thống: VPN và Wi-Fi có thể bị đổi ở nơi khác.</summary>
    public async void Refresh()
    {
        if (isRefreshing || IsFake) return;
        isRefreshing = true;
        try
        {
            var profiles = Profiles;
            // Tên mạng đang nối có thể bị giấu; danh sách cũ vẫn dùng được cho tới lần quét sau.
            var (vpnsNow, isOnNow, activeNow, needsRestore, found) = await Task.Run(() => (Try(VpnService.All) ?? [], WifiControl.IsOn,
                profiles.Find(profile => NetworkConfigurator.Read(profile.Card) == profile.Settings)?.Id, NetworkConfigurator.HasCheckpoint, Try(WifiControl.List)));
            if (IsFake) return;
            (vpns, isWifiOn, active, NeedsRestore) = (vpnsNow, isOnNow, activeNow, needsRestore);
            if (applying is not null) NeedsRestore = false; // tiến trình phụ đang làm dở, chưa phải hỏng
            networks = found ?? networks;
            if (!IsWifiOn) ShowsWifiList = false;
            Rebuild(profiles);
        }
        finally { isRefreshing = false; }
    }

    private static T? Try<T>(Func<T> read) where T : class
    {
        try { return read(); }
        catch (Exception error) when (error is Win32Exception or System.Net.NetworkInformation.NetworkInformationException) { return null; }
    }

    private void Rebuild(List<NetworkProfile>? profiles = null)
    {
        VpnRows = [.. vpns.Select(vpn => new VpnRow(vpn))];
        ProfileRows = [.. (profiles ?? Profiles).Select(profile => new ProfileRow(profile, profile.Id == active, applying is null))];
        WifiRows = [.. networks.Select(network => new WifiRow(network, network.Name == joining))];
        Changed();
    }

    /// <summary>Đang chụp ảnh với dữ liệu mẫu: không để dữ liệu thật ghi đè.</summary>
    internal bool IsFake { get; set; }

    /// <summary>Chỉ dùng khi tự chụp ảnh.</summary>
    internal void Fake(List<WifiNetwork> wifi, List<VpnService> vpn, bool showsList)
    {
        IsFake = true;
        (isWifiOn, networks, vpns, ShowsWifiList) = (true, wifi, vpn, showsList);
        active = Profiles.FirstOrDefault()?.Id;
        Rebuild();
    }

    private void Say(string? message) { Message = message; Changed(); }

    // MARK: VPN

    public async void Toggle(VpnRow row)
    {
        Say(null);
        vpns = [.. vpns.Select(vpn => vpn == row.Service ? vpn with { State = VpnState.Changing } : vpn)];
        Rebuild();
        Say(await Task.Run(() => row.Service.Set(!row.IsOn)));
        Refresh();
    }

    // MARK: Wi-Fi

    /// <summary>`isInUse`: đang ra mạng bằng Wi-Fi, tắt là mất mạng nên phải bấm hai lần.</summary>
    public async void ToggleWifi(bool isInUse)
    {
        if (IsWifiOn && isInUse && !confirmsOff)
        {
            confirmsOff = true;
            Changed();
            await Task.Delay(4000);
            confirmsOff = false;
            Changed();
            return;
        }
        var turnsOn = !IsWifiOn;
        confirmsOff = false;
        Say(null);
        try { await Task.Run(() => WifiControl.SetPower(turnsOn)); }
        catch (Win32Exception error) { Say(Tr($"Không đổi được Wi-Fi: {error.Message}", $"Wi-Fi could not be changed: {error.Message}")); }
        await Task.Delay(500);
        Refresh();
    }

    public void PressWifiButton()
    {
        if (confirmsOff) { ToggleWifi(false); return; }
        ShowsWifiList = !ShowsWifiList;
        Changed();
        if (ShowsWifiList) Scan();
    }

    public void CloseWifiList() { ShowsWifiList = false; Changed(); }

    private async void Scan()
    {
        if (isScanning) return;
        isScanning = true;
        needsLocation = false;
        Say(null);
        try { networks = await Task.Run(WifiControl.Scan); }
        catch (Win32Exception error) when (error.NativeErrorCode == WifiControl.AccessDenied) { needsLocation = true; networks = []; }
        catch (Win32Exception error) { Message = Tr($"Không quét được Wi-Fi: {error.Message}", $"Wi-Fi scan failed: {error.Message}"); }
        isScanning = false;
        Rebuild();
    }

    public async void Join(WifiRow row)
    {
        if (joining is not null || row.Network.IsCurrent) return;
        // Mạng công ty chưa lưu cần tài khoản hoặc chứng chỉ riêng.
        if (row.Network is { Security: WifiSecurity.Enterprise, IsKnown: false }) { Open("ms-settings:network-wifi"); return; }
        string? password = null;
        if (row.Network is { Security: WifiSecurity.Password, IsKnown: false })
        {
            password = AskPassword?.Invoke(row.Name);
            if (password is null) return;
        }
        joining = row.Name;
        Message = null;
        Rebuild();
        try { if (!await Task.Run(() => WifiControl.Join(row.Network, password))) Message = Tr($"Không nối được {row.Name}{(password is null ? "" : ", có thể sai mật khẩu")}", $"Could not join {row.Name}{(password is null ? "" : ". The password may be wrong")}"); }
        catch (Win32Exception error) { Message = Tr($"Không nối được {row.Name}: {error.Message}", $"Could not join {row.Name}: {error.Message}"); }
        joining = null;
        Rebuild();
        Refresh();
    }

    public static void OpenLocationSettings() => Open("ms-settings:privacy-location");
    private static void Open(string link) => System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(link) { UseShellExecute = true });

    // MARK: Hồ sơ

    public Task Apply(NetworkProfile profile) => Change(profile.Id, () => NetworkConfigurator.Apply(profile));
    public Task Restore() => Change(Guid.Empty, NetworkConfigurator.Restore);

    private async Task Change(Guid id, Func<string?> work)
    {
        if (applying is not null) return;
        applying = id;
        NeedsRestore = false;
        Message = Tr("Đang đổi cấu hình và thử mạng…", "Changing settings and testing the network…");
        Rebuild();
        var error = await Task.Run(work);
        applying = null;
        Say(error);
        Refresh();
    }

    // MARK: Script

    /// <summary>Mặc định tắt: chạy tệp trên máy là việc người dùng phải tự chọn.</summary>
    public bool RunsScripts
    {
        get => Registry.GetValue(App.SettingsKey, "RunsNetworkScripts", 0) is 1;
        set { Registry.SetValue(App.SettingsKey, "RunsNetworkScripts", value ? 1 : 0, RegistryValueKind.DWord); if (value) Directory.CreateDirectory(Scripts.Folder); }
    }

    public NetworkScripts Scripts { get; } = new(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "LappgNotch", "network.d"));
    /// <summary>Script chạy lần lượt, không chồng lên nhau khi mạng đổi liên tiếp.</summary>
    private Task running = Task.CompletedTask;

    public void OpenScriptFolder() { Directory.CreateDirectory(Scripts.Folder); Open(Scripts.Folder); }

    public void RunScripts(NetworkEvent change, NetworkStatus status, Action<string> onFailure)
    {
        if (!RunsScripts) return;
        var context = SynchronizationContext.Current;
        running = running.ContinueWith(_ =>
        {
            var failures = Scripts.Run(change, status);
            if (failures.Count > 0) context?.Post(_ => onFailure(string.Join('\n', failures)), null);
        }, TaskScheduler.Default);
    }
}
