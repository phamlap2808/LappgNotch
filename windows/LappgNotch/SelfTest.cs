// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Windows.Automation;
using Microsoft.Win32;

namespace LappgNotch;

/// <summary>
/// `LappgNotch.exe --shots thư-mục`: tự mở từng trạng thái, chụp màn hình và ghi kết quả kiểm tra vị trí.
/// Dùng trên máy Windows của GitHub Actions. Có khởi động lại Explorer và đổi giao diện sáng/tối, nên đừng chạy trên máy đang dùng.
/// </summary>
internal sealed class SelfTest(App app, string folder)
{
    private readonly List<string> log = [];
    private bool hasFailed;

    public async Task Run()
    {
        try
        {
            Directory.CreateDirectory(folder);
            app.KeepsFlyoutOpen = true;
            if (!Lang.IsVietnamese) { await CheckEnglish(); return; }
            log.Add($"Windows build {Environment.OSVersion.Version.Build}");
            await Task.Delay(6000); // đủ vài mẫu số liệu
            log.Add($"{app.Model.Snapshot}");
            log.Add($"màn hình 1024 px: thanh nhỏ {(app.Strip is { IsVisible: true } ? "hiện" : "ẩn vì thiếu chỗ")}, biểu tượng cuối ở {app.Occupied}");
            if (app.Strip is { IsVisible: true }) CheckStrip("màn hình 1024 px");
            Capture("0-narrow");

            log.Add($"đổi sang 1920x1080: {SetResolution(1920, 1080)}");
            await Task.Delay(5000);
            CheckStrip("màn hình rộng");

            await CheckToasts();
            await CheckNetwork();
            await CheckNetworkTools();
            await CheckHook();
            await CheckOrder();
            await CheckConsoleWindow();
            await CheckClaude();
            await CheckHermesPlugin();

            foreach (var isLight in new[] { false, true })
            {
                var name = isLight ? "light" : "dark";
                SetLightTheme(isLight);
                await Task.Delay(3000);
                await SendSamples();
                app.CloseAlerts();
                await Task.Delay(500);
                app.TogglePanel();
                await Task.Delay(1500);
                CheckFlyout($"bảng {name}");
                Capture($"{name}-panel");
                await MeasureCost($"bảng {name}");
                app.Flyout?.ShowTab(FlyoutTab.History);
                await Task.Delay(700);
                CheckFlyout($"lịch sử {name}");
                Check($"lịch sử {name} có thông báo", app.Model.HistoryItems.Any(item => item.Title == "Tối nay họp") && !app.Model.HasUnread,
                    $"{app.Model.HistoryItems.Count} mục");
                Capture($"{name}-history");
                await MeasureCost($"lịch sử {name}");
                foreach (var (state, status) in NetworkSamples())
                {
                    app.Network!.Fake = status;
                    app.Flyout?.ShowTab(FlyoutTab.Network);
                    await Task.Delay(700);
                    CheckFlyout($"mạng {state} {name}");
                    CheckStrip($"mạng {state} {name}");
                    Capture($"{name}-network-{state}");
                }
                await MeasureCost($"mạng {name}");
                app.Network!.Fake = NetworkSamples()[0].Item2;
                await CaptureTools(name);
                app.Network!.Fake = null;
                app.TogglePanel();
                await Task.Delay(500);
                await Send(("hook_event_name", "PermissionRequest"), ("session_id", "a"), ("tool_name", "Bash"));
                await WaitFor(() => app.Flyout?.Kind == FlyoutKind.Alert);
                Check($"yêu cầu cấp quyền hiện ngay {name}", app.Model.Alert?.Kind == AlertKind.NeedsInput, $"{app.Model.Alert?.Title}");
                await Task.Delay(1000);
                CheckFlyout($"thông báo {name}");
                Capture($"{name}-alert");
                await Send(("hook_event_name", "PostToolUse"), ("session_id", "a"), ("tool_name", "Bash"));
                await WaitFor(() => app.Flyout is null, 3);
                Check($"đã cấp quyền thì thông báo tự đóng {name}", app.Flyout is null, "");
            }

            var oldTaskbar = app.Strip?.TaskbarHandle;
            foreach (var explorer in Process.GetProcessesByName("explorer")) explorer.Kill();
            for (var i = 0; i < 20 && Native.FindWindow("Shell_TrayWnd", null) == 0; i++) await Task.Delay(500);
            if (Native.FindWindow("Shell_TrayWnd", null) == 0) Process.Start("explorer.exe");
            await WaitFor(() => app.Strip is { IsVisible: true } strip && strip.TaskbarHandle != oldTaskbar, 45);
            Check("đợi thanh tác vụ vẽ xong rồi thanh nhỏ mới hiện", app.Strip?.IsVisible != true || app.Occupied is not null, $"{app.Occupied}");
            await Task.Delay(2000);
            CheckStrip("sau khi Explorer khởi động lại");
            Capture("explorer-restarted");
            await CheckDisconnect();
            await CheckProfiles();
        }
        catch (Exception error)
        {
            hasFailed = true;
            log.Add($"LỖI: {error}");
        }
        finally
        {
            File.WriteAllLines(Path.Combine(folder, "report.txt"), log);
            app.Shutdown(hasFailed ? 1 : 0);
        }
    }

    /// <summary>Bản tiếng Anh: chụp từng màn hình và tìm chữ tiếng Việt còn sót.</summary>
    private async Task CheckEnglish()
    {
        log.Add($"1920x1080: {SetResolution(1920, 1080)}");
        SetLightTheme(false);
        await Task.Delay(5000);
        app.TogglePanel();
        await Task.Delay(1000);
        CheckNoVietnamese("bảng trống");
        app.TogglePanel();
        await SendSamples();
        app.CloseAlerts();
        await Task.Delay(500);
        app.TogglePanel();
        await Task.Delay(1500);
        Shot("panel");
        app.Flyout?.ShowTab(FlyoutTab.History);
        await Task.Delay(700);
        Shot("history");
        foreach (var (state, status) in NetworkSamples())
        {
            app.Network!.Fake = status;
            app.Flyout?.ShowTab(FlyoutTab.Network);
            await Task.Delay(700);
            Shot($"network-{state}");
        }
        app.Network!.Fake = NetworkSamples()[0].Item2;
        await CaptureTools("en");
        app.Network.Fake = null;
        app.TogglePanel();
        await Task.Delay(500);
        await Send(("hook_event_name", "PermissionRequest"), ("session_id", "a"), ("tool_name", "Bash"));
        await WaitFor(() => app.Flyout?.Kind == FlyoutKind.Alert);
        await Task.Delay(1000);
        Check("thông báo tiếng Anh", app.Model.Alert?.Title == "Claude needs permission", $"{app.Model.Alert?.Title}");
        Shot("alert");
        app.CloseAlerts();
        app.TrayMenu!.Show(1500, 1000);
        await Task.Delay(1000);
        var items = app.TrayMenu.Items.Cast<System.Windows.Forms.ToolStripItem>().Select(item => item.Text).ToList();
        Check("menu có mục cập nhật", items.Any(text => text!.StartsWith("Check for updates (version ")), string.Join(" | ", items));
        Capture("en-menu");
        app.TrayMenu.Close();

        void Shot(string name)
        {
            CheckFlyout($"{name} en");
            CheckStrip($"{name} en");
            CheckNoVietnamese(name);
            Capture($"en-{name}");
        }
    }

    private void CheckNoVietnamese(string name)
    {
        var found = System.Windows.Application.Current.Windows.Cast<System.Windows.Window>().SelectMany(Texts)
            .Where(text => text.Any(letter => "ăâđêôơư".Contains(char.ToLowerInvariant(letter)) || letter is >= '\u1EA0' and <= '\u1EF9')).ToList();
        Check($"{name} không còn tiếng Việt", found.Count == 0, string.Join(" | ", found));

        static IEnumerable<string> Texts(System.Windows.DependencyObject parent)
        {
            if (parent is System.Windows.Controls.TextBlock { IsVisible: true } block) yield return block.Text;
            if (parent is System.Windows.Window window) yield return window.Title;
            for (var i = 0; i < System.Windows.Media.VisualTreeHelper.GetChildrenCount(parent); i++)
                foreach (var text in Texts(System.Windows.Media.VisualTreeHelper.GetChild(parent, i))) yield return text;
        }
    }

    private void Check(string name, bool passed, string detail)
    {
        if (!passed) hasFailed = true;
        log.Add($"{(passed ? "ĐẠT" : "HỎNG")}: {name} ({detail})");
    }

    private async Task CheckToasts()
    {
        await TurnOffDoNotDisturb();
        app.ReplacesToasts = true;

        SendToast("Tối nay họp", "7 giờ ở phòng lớn, nhớ mang bản thiết kế");
        await WaitFor(() => app.Flyout?.Kind == FlyoutKind.Toast, 40); // máy mới bật gửi toast đầu tiên rất chậm
        await Task.Delay(1500);
        Check("toast hiện trong app", app.Flyout?.Kind == FlyoutKind.Toast && app.Model.Toast is { Title: "Tối nay họp" }, $"{app.Model.Toast}");
        // Máy chậm thì biểu tượng được phép tới sau, miễn là khi thông báo còn hiện.
        var waited = System.Diagnostics.Stopwatch.StartNew();
        await WaitFor(() => app.Model.ToastIcon is not null, 3);
        Check("toast có biểu tượng app", app.Model.ToastIcon is not null, $"{app.Model.Toast?.App}, đợi thêm {waited.ElapsedMilliseconds} ms");
        Check("banner của Windows bị dời đi", ToastLeft() is < -1000, $"x = {ToastLeft()}");
        CheckFlyout("toast");
        Capture("toast");
        await WaitFor(() => app.Flyout is null, 12);
        Check("toast tự đóng", app.Flyout is null, "");
        await Task.Delay(1500);

        SendToast("Có nút riêng", "Phải để nguyên banner", "<actions><action content='Trả lời' arguments='x'/></actions>");
        await Task.Delay(2500);
        Check("banner có nút được để nguyên", app.Flyout is null && ToastLeft() is > 0, $"x = {ToastLeft()}");
        Capture("toast-with-button");
        await Task.Delay(8000);

        SendToast("Đang hiện", "Tắt tính năng thì phải đóng theo");
        await WaitFor(() => app.Flyout?.Kind == FlyoutKind.Toast, 20);
        var wasShown = app.Flyout?.Kind == FlyoutKind.Toast;
        app.ReplacesToasts = false;
        await Task.Delay(500);
        Check("tắt tính năng thì đóng toast đang hiện", wasShown && app.Flyout is null, $"đã hiện: {wasShown}");
        await Task.Delay(7000);
        SendToast("Đã tắt", "Banner Windows hiện như cũ");
        await Task.Delay(2500);
        Check("tắt tính năng thì app không hiện toast", app.Flyout is null, "");
        Capture("toast-off");
        await Task.Delay(7000);
    }

    // MARK: Mạng

    private static (string, NetworkStatus)[] NetworkSamples()
    {
        var wifi = new NetworkLink(5, LinkKind.Wifi, "192.168.1.20", "192.168.1.1", "1.1.1.1, 8.8.8.8", 780);
        return
        [
            ("full", new(wifi, ["Tailscale"], Connectivity.Full)), ("portal", new(wifi, [], Connectivity.Portal)),
            ("offline", NetworkStatus.Offline),
        ];
    }

    private async Task CheckNetwork()
    {
        await WaitFor(() => app.Model.Network.Link is not null);
        var status = app.Model.Network;
        Check("đọc được cổng đang ra mạng", status is { Link: { Address: not null, Router: not null, Dns: not null }, HasProblem: false }, $"{status.Identity}");
        app.ChecksInternet = true;
        await WaitFor(() => app.Model.Network.Connectivity == Connectivity.Full, 20);
        Check("kiểm tra thấy có Internet", app.Model.Network.Connectivity == Connectivity.Full, $"{app.Model.Network.Connectivity}");
        app.ChecksInternet = false;
        Check("tắt kiểm tra thì về chưa rõ", app.Model.Network.Connectivity == Connectivity.Unknown, $"{app.Model.Network.Connectivity}");

        app.Network!.Fake = status with { Vpns = ["Tailscale"] };
        await WaitFor(() => app.Model.HasStripNetwork, 4);
        Check("thanh nhỏ báo bật VPN", app.Model.StripNetworkText == "Đã bật Tailscale", app.Model.StripNetworkText);
        await Task.Delay(400);
        CheckStrip("khi báo VPN");
        Capture("network-vpn");
        await WaitFor(() => !app.Model.HasStripNetwork);
        Check("tin về mạng tự hết", !app.Model.HasStripNetwork, app.Model.StripNetworkText);
        app.Network.Fake = null;
        await Task.Delay(7000); // tin "Đã tắt" hiện rồi hết

        app.ReportsNetwork = false;
        app.Network.Fake = NetworkStatus.Offline;
        Check("tắt báo mạng thì thanh nhỏ im", !app.Model.HasStripNetwork, app.Model.StripNetworkText);
        app.ReportsNetwork = true;
        Check("bật lại thì thấy mất mạng", app.Model.StripNetworkText == "Mất mạng", app.Model.StripNetworkText);
        app.Network.Fake = null;
        await WaitFor(() => app.Model.Network.Link is not null);
    }

    private static readonly NetworkProfile
        Home = new(Guid.NewGuid(), Tr("Nhà", "Home"), "Wi-Fi", new()),
        Office = new(Guid.NewGuid(), Tr("Công ty", "Office"), "Wi-Fi", new(new("10.0.0.5", "255.255.255.0", "10.0.0.1"), "10.0.0.2"));

    private async Task CaptureTools(string name)
    {
        var tools = app.Model.Tools;
        var saved = tools.Profiles;
        tools.Profiles = [Home, Office];
        await Task.Delay(1500);
        List<WifiNetwork> wifi = [new(Tr("Nhà mình 5G", "Home 5G"), 92, WifiSecurity.Password, true, true), new(Tr("Văn phòng", "Office"), 70, WifiSecurity.Enterprise, true),
            new(Tr("Cà phê góc phố", "Corner Cafe"), 55, WifiSecurity.Open, false), new(Tr("Hàng xóm", "Neighbor"), 20, WifiSecurity.Password, false)];
        List<VpnService> vpns = [new("Tailscale", VpnState.On, true), new(Tr("VPN công ty", "Office VPN"), VpnState.Off, false)];
        foreach (var showsList in new[] { false, true })
        {
            tools.Fake(wifi, vpns, showsList);
            app.Flyout?.ShowTab(FlyoutTab.Network);
            await Task.Delay(700);
            CheckFlyout($"điều khiển mạng {(showsList ? "có danh sách " : "")}{name}");
            Capture($"{name}-tools{(showsList ? "-wifi" : "")}");
        }
        tools.CloseWifiList();
        var window = app.OpenProfiles();
        window.Topmost = true; // cửa sổ dòng lệnh của máy kiểm tra hay nằm đè lên
        await Task.Delay(1200);
        Capture($"{name}-profiles");
        if (!Lang.IsVietnamese) CheckNoVietnamese("hồ sơ");
        window.Edit(Office);
        await Task.Delay(700);
        Capture($"{name}-profile-edit");
        if (!Lang.IsVietnamese) CheckNoVietnamese("sửa hồ sơ");
        window.Close();
        tools.IsFake = false;
        tools.Profiles = saved;
        await Task.Delay(1000);
    }

    /// <summary>Những phần không cần phần cứng Wi-Fi: đọc VPN, đọc cấu hình, chạy script thật.</summary>
    private async Task CheckNetworkTools()
    {
        log.Add($"Wi-Fi: {WifiControl.IsOn?.ToString() ?? "máy không có"}; VPN: {string.Join(", ", VpnService.All())}");
        // Tạo một VPN giả để thử đọc danh sách và lỗi khi nối; máy chủ này không tồn tại.
        // Windows có lúc từ chối tạo, nên hỏi lại chính nó để không đổ lỗi nhầm cho app.
        for (var attempt = 1; attempt <= 3; attempt++)
        {
            var watch = System.Diagnostics.Stopwatch.StartNew();
            var (code, output) = await Task.Run(() => Tool.Run("powershell.exe", ["-NoProfile", "-Command",
                "Add-VpnConnection -Name 'VPN thử á' -ServerAddress 'vpn.invalid' -TunnelType Ikev2 2>&1 | Out-String; 'co:' + @(Get-VpnConnection).Count"], 60));
            log.Add($"tạo VPN giả lần {attempt}: mã {code?.ToString() ?? "quá giờ"}, {watch.Elapsed.TotalSeconds:F0} s, {output.ReplaceLineEndings(" ").Trim()}");
            if (output.Contains("co:1")) break;
            await Task.Delay(3000);
        }
        var vpn = VpnService.All().Find(item => item.Name == "VPN thử á");
        Check("thấy VPN của Windows", vpn is { State: VpnState.Off }, $"{vpn}");
        if (vpn is not null)
        {
            var error = await Task.Run(() => vpn.Set(true));
            Check("VPN hỏng thì báo lỗi", error is not null, error ?? "");
        }
        Tool.Run("powershell.exe", ["-NoProfile", "-Command", "Remove-VpnConnection -Name 'VPN thử á' -Force"], 60);

        var scripts = new NetworkScripts(Path.Combine(Path.GetTempPath(), "lappg á network.d"), 4);
        Directory.CreateDirectory(scripts.Folder);
        File.WriteAllText(Path.Combine(scripts.Folder, "10-a.cmd"), "@echo %1 %2 %CONNECTIVITY_STATE%>cmd.txt\r\n");
        File.WriteAllText(Path.Combine(scripts.Folder, "20-b.ps1"), "\"$($args[0]) $($args[1]) $env:CONNECTION_ID\" | Out-File ps.txt -Encoding utf8\nexit 3\n");
        File.WriteAllText(Path.Combine(scripts.Folder, "30-c.cmd"), "@ping -n 30 127.0.0.1 >nul\r\n");
        File.WriteAllText(Path.Combine(scripts.Folder, "note.txt"), "x");
        var status = new NetworkStatus(new(5, LinkKind.Wifi), [], Connectivity.Full);
        var failures = await Task.Run(() => scripts.Run(new(NetworkChange.VpnUp, Vpn: "A & echo hỏng"), status));
        string Text(string file) => File.Exists(Path.Combine(scripts.Folder, file)) ? File.ReadAllText(Path.Combine(scripts.Folder, file)).Trim() : "(không có)";
        Check("script .cmd nhận đúng tham số", Text("cmd.txt") == "5 vpn-up FULL", Text("cmd.txt"));
        Check("script .ps1 nhận đúng tham số", Text("ps.txt") == "5 vpn-up A & echo hỏng", Text("ps.txt"));
        Check("báo script lỗi và quá giờ", failures is ["20-b.ps1: mã 3", "30-c.cmd: quá 4 giây"], string.Join("; ", failures));
        Directory.Delete(scripts.Folder, true);
    }

    /// <summary>Đổi cấu hình thật của card: một hồ sơ dùng được, rồi một hồ sơ hỏng phải tự hoàn tác.</summary>
    private async Task CheckProfiles()
    {
        if (Environment.GetEnvironmentVariable("LAPPG_TEST_NETWORK") is null) return;
        await Task.Delay(5000);
        var index = app.Model.Network.Link?.Index;
        var card = System.Net.NetworkInformation.NetworkInterface.GetAllNetworkInterfaces()
            .First(item => item.OperationalStatus == System.Net.NetworkInformation.OperationalStatus.Up && item.GetIPProperties().GetIPv4Properties()?.Index == index);
        var ip = card.GetIPProperties().UnicastAddresses.First(item => item.Address.AddressFamily == System.Net.Sockets.AddressFamily.InterNetwork);
        var original = NetworkConfigurator.Read(card.Name);
        Check("đọc được cấu hình card", original is { Manual: null }, $"{card.Name}: {original}");
        var marker = Path.Combine(Path.GetTempPath(), "lappg-network-test");
        File.WriteAllText(marker, "");
        // Phòng khi app hỏng giữa chừng: sau 3 phút trả về DHCP để máy còn gửi được kết quả.
        Process.Start(new ProcessStartInfo("cmd.exe", $"/d /c ping -n 180 127.0.0.1 >nul & if exist \"{marker}\" (netsh interface ipv4 set address name={index} source=dhcp & netsh interface ipv4 set dnsservers name={index} source=dhcp)") { CreateNoWindow = true });
        var link = app.Model.Network.Link!;
        var good = new NetworkSettings(new(ip.Address.ToString(), ip.IPv4Mask.ToString(), link.Router!), link.Dns!.Split(',')[0].Trim());

        var tools = app.Model.Tools;
        await tools.Apply(new(Guid.NewGuid(), "tốt", card.Name, good));
        Check("hồ sơ dùng được thì giữ", NetworkConfigurator.Read(card.Name) == good && tools.Message is null, $"{NetworkConfigurator.Read(card.Name)} {tools.Message}");
        await tools.Apply(new(Guid.NewGuid(), "hỏng", card.Name, good with { Dns = "192.0.2.1" }));
        Check("hồ sơ hỏng thì tự hoàn tác", NetworkConfigurator.Read(card.Name) == good && !NetworkConfigurator.HasCheckpoint && tools.Message?.Contains("trả lại") == true,
            $"{NetworkConfigurator.Read(card.Name)} {tools.Message}");
        var seen = new List<string>();
        var restoring = tools.Apply(new(Guid.NewGuid(), "cũ", card.Name, original!));
        while (!restoring.IsCompleted)
        {
            var now = card.GetIPProperties();
            seen.Add($"{now.UnicastAddresses.LastOrDefault()?.Address} gw {now.GatewayAddresses.FirstOrDefault()?.Address} dns {now.DnsAddresses.FirstOrDefault()} ra {NetworkMonitor.Primary()}");
            await Task.WhenAny(restoring, Task.Delay(4000));
            card = System.Net.NetworkInformation.NetworkInterface.GetAllNetworkInterfaces().First(item => item.Id == card.Id);
        }
        log.Add("về DHCP: " + string.Join(" | ", seen));
        File.Delete(marker);
        Check("về lại DHCP", NetworkConfigurator.Read(card.Name) == original && tools.Message is null, $"{NetworkConfigurator.Read(card.Name)} {tools.Message}");
    }

    /// <summary>Trả địa chỉ IP rồi xin lại. Lệnh chạy riêng để mạng luôn được nối lại, kể cả khi app hỏng giữa chừng.</summary>
    private async Task CheckDisconnect()
    {
        if (Environment.GetEnvironmentVariable("LAPPG_TEST_NETWORK") is null) { log.Add("bỏ qua ngắt mạng thật"); return; }
        Process.Start(new ProcessStartInfo("cmd.exe", "/d /c ipconfig /release & ping -n 14 127.0.0.1 & ipconfig /renew") { CreateNoWindow = true });
        await WaitFor(() => app.Model.Network.Link is null, 12);
        Check("mất mạng thật thì app biết", app.Model.Network.Link is null, $"{app.Model.Network.Identity}");
        Check("thanh nhỏ báo mất mạng", app.Model.StripNetworkText == "Mất mạng", app.Model.StripNetworkText);
        await Task.Delay(500);
        Capture("network-lost");
        await WaitFor(() => app.Model.StripNetworkText.StartsWith("Đã nối"), 60);
        Check("nối lại thì app báo", app.Model.StripNetworkText.StartsWith("Đã nối"), $"{app.Model.StripNetworkText} {app.Model.Network.Identity}");
    }

    // MARK: Claude và Hermes

    private static readonly string Exe = Environment.ProcessPath!;

    /// <summary>Gửi một sự kiện đúng cách Claude Code làm: chạy LappgNotch.exe --hook và đưa JSON vào stdin.</summary>
    private static async Task<(int Code, string Output, long Time)> Send(params (string Key, object Value)[] fields)
    {
        var start = new ProcessStartInfo(Exe, HookInstaller.Argument)
        {
            RedirectStandardInput = true, RedirectStandardOutput = true, StandardInputEncoding = new System.Text.UTF8Encoding(false),
        };
        var watch = Stopwatch.StartNew();
        using var process = Process.Start(start)!;
        await process.StandardInput.WriteAsync(System.Text.Json.JsonSerializer.Serialize(fields.ToDictionary(field => field.Key, field => field.Value)));
        process.StandardInput.Close();
        var output = await process.StandardOutput.ReadToEndAsync();
        await process.WaitForExitAsync();
        return (process.ExitCode, output, watch.ElapsedMilliseconds);
    }

    private static async Task SendSamples()
    {
        await Send(("hook_event_name", "UserPromptSubmit"), ("session_id", "c"), ("cwd", @"C:\w\api-server"), ("prompt", "x"));
        await Send(("hook_event_name", "Stop"), ("session_id", "c"), ("last_assistant_message", Tr("Đã sửa lỗi phân trang, 42 test đều qua", "Fixed the pagination bug, all 42 tests pass")));
        await Send(("hook_event_name", "UserPromptSubmit"), ("session_id", "hermes:b"), ("agent", "hermes"), ("cwd", @"C:\w\data-report"), ("prompt", Tr("Tổng hợp số liệu tháng 12", "Summarize the December numbers")));
        await Send(("hook_event_name", "UserPromptSubmit"), ("session_id", "a"), ("cwd", @"C:\w\shop-web"), ("prompt", Tr("Thêm trang thanh toán và viết test", "Add a checkout page and write tests")));
        for (var i = 1; i <= 5; i++) await Send(("hook_event_name", "TaskCreated"), ("session_id", "a"), ("task_id", $"{i}"), ("task_subject", "t"));
        for (var i = 1; i <= 3; i++) await Send(("hook_event_name", "TaskCompleted"), ("session_id", "a"), ("task_id", $"{i}"), ("task_subject", Tr("Viết test cho giỏ hàng", "Write tests for the cart")));
        await Task.Delay(500);
    }

    private async Task CheckHook()
    {
        var first = await Send(("hook_event_name", "UserPromptSubmit"), ("session_id", "t"), ("cwd", @"C:\Dự án\thử"), ("prompt", "Xin chào ✻"));
        await WaitFor(() => app.Model.Sessions.Any(session => session.Id == "t"), 3);
        var found = app.Model.Sessions.FirstOrDefault(session => session.Id == "t");
        Check("hook gửi được sự kiện, giữ đúng tiếng Việt", found is { State: SessionState.Working, Project: "thử", Detail: "Xin chào ✻" }, $"{found}");
        Check("hook không in gì và thoát mã 0", first is { Code: 0, Output: "" }, $"mã {first.Code}, in '{first.Output}'");
        var times = new List<long>();
        for (var i = 0; i < 5; i++) times.Add((await Send(("hook_event_name", "PostToolUse"), ("session_id", "t"), ("tool_response", new string('x', 300_000)))).Time);
        log.Add($"thời gian mỗi hook (ms): {string.Join(", ", times)}");
        await Send(("hook_event_name", "SessionEnd"), ("session_id", "t"));
        await WaitFor(() => app.Model.Sessions.All(session => session.Id != "t"), 3);
        Check("SessionEnd gỡ phiên", app.Model.Sessions.All(session => session.Id != "t"), "");
    }

    /// <summary>Các sự kiện sát nhau phải tới đúng thứ tự, nếu không sẽ sót báo "Xong task".</summary>
    private async Task CheckOrder()
    {
        const int count = 15;
        var before = app.Model.HistoryItems.Count;
        for (var done = 0; done <= count; done++)
        {
            var tasks = Enumerable.Range(1, count).Select(i => new { id = $"{i}", subject = $"Việc {i}", done = i <= done });
            var json = System.Text.Json.JsonSerializer.Serialize(new { hook_event_name = "TaskList", session_id = "hermes:o", agent = "hermes", tasks });
            await Task.Run(() => HookPipe.Send(System.Text.Encoding.UTF8.GetBytes(json)));
        }
        await WaitFor(() => app.Model.HistoryItems.Count >= before + count, 5);
        var titles = app.Model.HistoryItems.Take(app.Model.HistoryItems.Count - before).Select(item => item.Title).Reverse();
        Check("sự kiện sát nhau tới đủ và đúng thứ tự", titles.SequenceEqual(Enumerable.Range(1, count).Select(i => $"Xong task {i}/{count}")), string.Join("; ", titles));
        app.CloseAlerts();
        await Send(("hook_event_name", "SessionEnd"), ("session_id", "hermes:o"));
    }

    /// <summary>CPU mà riêng app dùng khi bảng đang mở, tính theo một nhân.</summary>
    private async Task MeasureCost(string name)
    {
        using var process = Process.GetCurrentProcess();
        var (start, watch) = (process.TotalProcessorTime, Stopwatch.StartNew());
        await Task.Delay(4000);
        process.Refresh();
        var cost = (process.TotalProcessorTime - start) / watch.Elapsed;
        Check($"{name} nhẹ máy", cost < 0.15, $"{cost:P1} một nhân");
    }

    /// <summary>Phiên chạy trong cửa sổ dòng lệnh: phải tìm ra đúng cửa sổ đó.</summary>
    private async Task CheckConsoleWindow()
    {
        var script = $"'{{\"hook_event_name\":\"UserPromptSubmit\",\"session_id\":\"w\",\"prompt\":\"x\"}}' | & '{Exe}' {HookInstaller.Argument} | Out-Null; Start-Sleep 12";
        var encoded = Convert.ToBase64String(System.Text.Encoding.Unicode.GetBytes(script));
        using var console = Process.Start(new ProcessStartInfo("powershell.exe", $"-NoProfile -EncodedCommand {encoded}") { UseShellExecute = true });
        await WaitFor(() => app.Model.Sessions.Any(session => session.Id == "w"), 10);
        var origin = app.Model.Sessions.FirstOrDefault(session => session.Id == "w")?.Origin;
        Check("tìm được cửa sổ dòng lệnh của phiên", origin is { Window: not 0 }, origin is null ? "không thấy" : Describe(origin.Window));
        if (origin is not null)
        {
            App.OpenOrigin(origin);
            await Task.Delay(500);
            log.Add($"cửa sổ ở trước sau khi mở phiên: {Describe(Native.GetForegroundWindow())}");
        }
        console?.Kill(entireProcessTree: true);
        await Send(("hook_event_name", "SessionEnd"), ("session_id", "w"));
    }

    /// <summary>Claude Code thật, gọi tới một máy chủ không tồn tại: đủ để thấy lượt bắt đầu và dừng vì lỗi.</summary>
    private async Task CheckClaude()
    {
        app.Connect(Agent.Claude, true);
        Check("cài hook Claude", app.Model.IsClaudeConnected, HookInstaller.DefaultPath);
        if (Environment.GetEnvironmentVariable("LAPPG_TEST_CLAUDE") is null) { log.Add("bỏ qua Claude Code thật"); return; }
        var before = app.Model.HistoryItems.Count;
        var output = await Command("claude -p \"Xin chào\"", 60, ("ANTHROPIC_BASE_URL", "http://127.0.0.1:9"), ("ANTHROPIC_API_KEY", "test"), ("CLAUDE_CODE_MAX_RETRIES", "0"));
        await Task.Delay(1000);
        var alerts = app.Model.HistoryItems.Take(app.Model.HistoryItems.Count - before).Select(item => item.Title).ToList();
        Check("Claude Code thật báo về app", alerts.Any(title => title.StartsWith("Claude ")), $"{string.Join("; ", alerts)} | {output}");
        app.CloseAlerts();
        app.Connect(Agent.Claude, false);
        Check("gỡ hook Claude", !app.Model.IsClaudeConnected, "");
    }

    /// <summary>Plugin Hermes chạy bằng Python thật, với các hook được gọi như trong một lượt.</summary>
    private async Task CheckHermesPlugin()
    {
        if (Environment.GetEnvironmentVariable("LAPPG_TEST_PLUGIN") is not { } driver) { log.Add("bỏ qua plugin Hermes"); return; }
        var plugin = Path.Combine(folder, "plugin.py");
        await using (var file = File.Create(plugin)) typeof(App).Assembly.GetManifestResourceStream("plugin.py")!.CopyTo(file);
        // Lặp lại nhiều lần vì mất sự kiện là lỗi chỉ thỉnh thoảng mới gặp.
        const int rounds = 12;
        var (good, bad) = (0, "");
        for (var i = 0; i < rounds; i++)
        {
            var before = app.Model.HistoryItems.Count;
            var output = await Command($"python \"{driver}\" \"{plugin}\"", 30);
            await WaitFor(() => app.Model.HistoryItems.Count >= before + 3, 2);
            var alerts = app.Model.HistoryItems.Take(app.Model.HistoryItems.Count - before).Select(item => $"{item.Title}: {item.Body}").Reverse().ToList();
            if (alerts is ["Xong task 1/2: Đọc mã nguồn", "Hermes cần cấp quyền: xoá build/cache", var done]
                && done.StartsWith("Hermes đã xong") && done.EndsWith(": Đã tổng hợp xong")) good++;
            else bad = $"{string.Join("; ", alerts)} | {output}";
            app.CloseAlerts();
            await Send(("hook_event_name", "SessionEnd"), ("session_id", "hermes:p1"));
            await WaitFor(() => app.Model.Sessions.All(session => session.Id != "hermes:p1"), 2);
        }
        Check("plugin Hermes báo đủ về app", good == rounds, $"{good}/{rounds} lần {bad} | {HookPipe.Status.ReplaceLineEndings(" ")}");
    }

    private static async Task<string> Command(string command, int seconds, params (string Key, string Value)[] environment)
    {
        var start = new ProcessStartInfo("cmd.exe", $"/d /c {command}")
        {
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true, CreateNoWindow = true,
            StandardOutputEncoding = System.Text.Encoding.UTF8, StandardErrorEncoding = System.Text.Encoding.UTF8,
        };
        foreach (var (key, value) in environment) start.Environment[key] = value;
        using var process = Process.Start(start)!;
        process.StandardInput.Close();
        var output = process.StandardOutput.ReadToEndAsync();
        var errors = process.StandardError.ReadToEndAsync();
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(seconds));
        try { await process.WaitForExitAsync(timeout.Token); }
        catch (OperationCanceledException) { process.Kill(entireProcessTree: true); return $"quá {seconds} giây"; }
        var text = (await output + " " + await errors).ReplaceLineEndings(" ");
        return $"mã {process.ExitCode}: {(text.Length > 600 ? text[^600..] : text)}";
    }

    private int? ToastLeft() => app.Toasts is { Window: not 0 and var window } && Native.GetWindowRect(window, out var box) ? box.Left : null;

    private static async Task WaitFor(Func<bool> condition, int seconds = 6)
    {
        for (var i = 0; i < seconds * 10 && !condition(); i++) await Task.Delay(100);
    }

    private static void SendToast(string title, string body, string extra = "")
    {
        var script = $$"""
            [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
            [void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom, ContentType = WindowsRuntime]
            $x = New-Object Windows.Data.Xml.Dom.XmlDocument
            $x.LoadXml("<toast><visual><binding template='ToastGeneric'><text>{{title}}</text><text>{{body}}</text></binding></visual>{{extra}}</toast>")
            $id = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
            [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($id).Show((New-Object Windows.UI.Notifications.ToastNotification $x))
            """;
        var encoded = Convert.ToBase64String(System.Text.Encoding.Unicode.GetBytes(script));
        Process.Start(new ProcessStartInfo("powershell.exe", $"-NoProfile -EncodedCommand {encoded}") { CreateNoWindow = true });
    }

    /// <summary>Máy ảo mới bật sẵn Không làm phiền, nên không có banner nào để thử.</summary>
    private async Task TurnOffDoNotDisturb()
    {
        Process.Start(new ProcessStartInfo("ms-settings:notifications") { UseShellExecute = true });
        for (var i = 0; i < 20; i++)
        {
            await Task.Delay(500);
            var toggle = AutomationElement.RootElement.FindAll(TreeScope.Children, new PropertyCondition(AutomationElement.NameProperty, "Settings"))
                .Cast<AutomationElement>().SelectMany(w => w.FindAll(TreeScope.Descendants,
                    new PropertyCondition(AutomationElement.NameProperty, "Do not disturb")).Cast<AutomationElement>())
                .FirstOrDefault(t => t.TryGetCurrentPattern(TogglePattern.Pattern, out _));
            if (toggle is null) continue;
            var pattern = (TogglePattern)toggle.GetCurrentPattern(TogglePattern.Pattern);
            if (pattern.Current.ToggleState == ToggleState.On) pattern.Toggle();
            await Task.Delay(1000);
            log.Add($"Không làm phiền: {pattern.Current.ToggleState}");
            break;
        }
        foreach (var process in Process.GetProcessesByName("SystemSettings")) process.Kill();
        await Task.Delay(1500);
    }

    private void CheckStrip(string when)
    {
        if (Taskbar.Read() is not { } taskbar) { Check($"thanh tác vụ {when}", false, "không thấy"); return; }
        var box = app.Strip?.Bounds ?? default;
        var detail = $"thanh nhỏ {box}, thanh tác vụ {taskbar.Bounds}, khay {taskbar.Tray}, tỉ lệ {taskbar.Scale}";
        Check($"thanh nhỏ nằm trong thanh tác vụ {when}", app.Strip is { IsVisible: true } && box.Width > 0
            && box.Left >= taskbar.Bounds.Left && box.Right <= (taskbar.Tray is { Width: > 0 } tray ? tray.Left : taskbar.Bounds.Right)
            && box.Top >= taskbar.Bounds.Top && box.Bottom <= taskbar.Bounds.Bottom, detail);
        Check($"thanh nhỏ không đè biểu tượng {when}", app.Occupied is { } edge && box.Left > edge,
            $"biểu tượng cuối ở {app.Occupied}, thu nhỏ: {app.Strip?.IsCompact}");
        CheckOnTop($"thanh nhỏ không bị che {when}", box, app.Strip?.Handle ?? 0);
    }

    private void CheckFlyout(string name)
    {
        if (Taskbar.Read() is not { } taskbar) return;
        var box = app.Flyout?.Bounds ?? default;
        Check($"{name} nằm trên thanh tác vụ, trong màn hình", box.Width > 0 && box.Bottom <= taskbar.Bounds.Top
            && box.Left >= taskbar.Monitor.Left && box.Right <= taskbar.Monitor.Right && box.Top >= taskbar.Monitor.Top, $"{box}");
        CheckOnTop($"{name} không bị che", box, app.Flyout?.Handle ?? 0);
    }

    private void CheckOnTop(string name, Box box, nint handle)
    {
        var (x, y) = ((box.Left + box.Right) / 2, (box.Top + box.Bottom) / 2);
        var hit = Native.GetAncestor(Native.WindowFromPoint((long)y << 32 | (uint)x), 2);
        Check(name, handle != 0 && hit == handle, hit == handle ? $"{handle:X}" : $"bị che bởi {Describe(hit)}");
    }

    private static unsafe string Describe(nint window)
    {
        var name = stackalloc char[128];
        var length = Native.GetClassName(window, name, 128);
        Native.GetWindowThreadProcessId(window, out var id);
        using var process = Process.GetProcessById((int)id);
        return $"{process.ProcessName}, lớp {new string(name, 0, length)}";
    }

    private static unsafe int SetResolution(uint width, uint height)
    {
        // DEVMODEW: dmSize ở byte 68, dmFields 72, dmPelsWidth 172, dmPelsHeight 176.
        var mode = stackalloc byte[220];
        new Span<byte>(mode, 220).Clear();
        *(ushort*)(mode + 68) = 220;
        *(uint*)(mode + 72) = 0x180000;
        *(uint*)(mode + 172) = width;
        *(uint*)(mode + 176) = height;
        return Native.ChangeDisplaySettings(mode, 0);
    }

    private static void SetLightTheme(bool isLight)
    {
        const string key = @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";
        Registry.SetValue(key, "SystemUsesLightTheme", isLight ? 1 : 0, RegistryValueKind.DWord);
        Registry.SetValue(key, "AppsUseLightTheme", isLight ? 1 : 0, RegistryValueKind.DWord);
        Native.SendMessageTimeout(0xFFFF, 0x1A, 0, "ImmersiveColorSet", 2, 2000, out _); // WM_SETTINGCHANGE
    }

    private void Capture(string name)
    {
        if (Taskbar.Read() is not { } taskbar) return;
        using var image = new Bitmap(taskbar.Monitor.Width, taskbar.Monitor.Height);
        using (var graphics = Graphics.FromImage(image))
            graphics.CopyFromScreen(taskbar.Monitor.Left, taskbar.Monitor.Top, 0, 0, image.Size);
        image.Save(Path.Combine(folder, name + ".png"), ImageFormat.Png);
    }
}
