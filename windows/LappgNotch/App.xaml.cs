// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Windows;
using System.Windows.Threading;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace LappgNotch;

public partial class App : Application
{
    private readonly AppModel model = new();
    private readonly SystemSampler sampler = new();
    private Mutex? instance;
    private Forms.NotifyIcon? tray;
    private StripWindow? strip;
    private FlyoutWindow? flyout;
    private DispatcherTimer? alertTimer;
    private long flyoutClosedAt;
    private int? occupied;
    private long stripCreatedAt;
    private bool isReadingButtons;
    private readonly SessionStore store = new();
    private readonly List<SessionAlert> alerts = [];
    private readonly CancellationTokenSource stop = new();
    private readonly HookInstaller claude = new(HookInstaller.DefaultPath, Environment.ProcessPath!);
    private readonly HermesInstaller hermes = new(HermesInstaller.DefaultHome);
    private bool isChangingHermes;
    private ToastInterceptor? toasts;
    private NetworkMonitor? network;
    private DispatcherTimer? networkTimer;

    internal AppModel Model => model;
    internal StripWindow? Strip => strip;
    internal FlyoutWindow? Flyout => flyout;
    internal int? Occupied => occupied;
    internal ToastInterceptor? Toasts => toasts;
    internal NetworkMonitor? Network => network;
    internal Forms.ContextMenuStrip? TrayMenu => tray?.ContextMenuStrip;

    /// <summary>Hiện thông báo của mọi app ở đây thay cho banner của Windows. Mặc định tắt.</summary>
    internal bool ReplacesToasts
    {
        get => Registry.GetValue(SettingsKey, "ReplacesToasts", 0) is 1;
        set { Registry.SetValue(SettingsKey, "ReplacesToasts", value ? 1 : 0, RegistryValueKind.DWord); SyncToasts(); }
    }
    /// <summary>Báo ở thanh nhỏ khi mất mạng, đổi mạng, bật tắt VPN. Mặc định bật.</summary>
    internal bool ReportsNetwork
    {
        get => Registry.GetValue(SettingsKey, "ReportsNetwork", 1) is not 0;
        set { Registry.SetValue(SettingsKey, "ReportsNetwork", value ? 1 : 0, RegistryValueKind.DWord); model.ReportsNetwork = value; }
    }

    /// <summary>Mặc định tắt: khi bật, app gửi yêu cầu ra Internet đều đặn.</summary>
    internal bool ChecksInternet
    {
        get => Registry.GetValue(SettingsKey, "ChecksInternet", 0) is 1;
        set
        {
            Registry.SetValue(SettingsKey, "ChecksInternet", value ? 1 : 0, RegistryValueKind.DWord);
            if (network is not null) network.ChecksInternet = value;
        }
    }

    /// <summary>"vi" hoặc "en", chưa chọn thì là "en". LAPPG_LANG dùng khi kiểm tra được ưu tiên hơn.</summary>
    internal static string Language =>
        Environment.GetEnvironmentVariable("LAPPG_LANG") ?? (Registry.GetValue(SettingsKey, "Language", "") as string == "vi" ? "vi" : "en");

    /// <summary>Tên menu và tên ngôn ngữ không dịch, để ai lỡ chọn nhầm vẫn tìm lại được.</summary>
    private Forms.ToolStripMenuItem LanguageMenu()
    {
        var menu = new Forms.ToolStripMenuItem("Ngôn ngữ / Language");
        foreach (var (title, value) in new[] { ("English", "en"), ("Tiếng Việt", "vi") })
        {
            menu.DropDownItems.Add(new Forms.ToolStripMenuItem(title, null, (sender, _) =>
            {
                Registry.SetValue(SettingsKey, "Language", value);
                foreach (Forms.ToolStripMenuItem item in menu.DropDownItems) item.Checked = item == sender;
                tray?.ShowBalloonTip(4000, "LappgNotch", Tr("Mở lại app để đổi ngôn ngữ.", "Reopen the app to change the language."), Forms.ToolTipIcon.Info);
            }) { Checked = Language == value });
        }
        return menu;
    }

    internal const string SettingsKey = @"HKEY_CURRENT_USER\Software\LappgNotch";

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        instance = new Mutex(true, "LappgNotch", out var isFirst);
        if (!isFirst) { Shutdown(); return; }

        // Tính năng phụ hỏng thì app vẫn chạy: hook và plugin cũ vẫn gửi được sự kiện.
        try { if (claude.NeedsUpdate) claude.Install(); hermes.Update(); }
        catch (Exception error) when (IsExpected(error)) { ReadConnections(error.Message); }
        if (model.ConnectionError is null) ReadConnections();
        AddTrayIcon();
        HookPipe.Listen(OnHook, stop.Token);
        model.ReportsNetwork = ReportsNetwork;
        model.Tools.AskPassword = ProfilesWindow.AskPassword;
        model.Tools.Refresh();
        network = new(ChecksInternet, model.Show, OnNetworkEvent);
        // Theo thanh tác vụ bằng cách hỏi lại đều đặn: nó tự ẩn, đổi cỡ, đổi màn hình mà không báo cho app khác.
        Every(TimeSpan.FromMilliseconds(200), FollowTaskbar);
        Every(TimeSpan.FromSeconds(1.5), ReadButtons);
        Every(TimeSpan.FromSeconds(2), () => model.Apply(sampler.Sample()));
        Every(TimeSpan.FromMinutes(1), () => { if (store.Prune(DateTime.Now)) model.Show(store.Sessions); });
        SystemEvents.UserPreferenceChanged += OnPreferenceChanged;
        SyncToasts();

        if (e.Args is ["--shots", var folder]) { _ = new SelfTest(this, folder).Run(); return; }
        StartUpdateChecks();
        if (e.Args is ["--update"]) _ = UpdateNow();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        SystemEvents.UserPreferenceChanged -= OnPreferenceChanged;
        stop.Cancel();
        toasts?.Dispose();
        network?.Dispose();
        tray?.Dispose();
        base.OnExit(e);
    }

    private void Every(TimeSpan interval, Action action)
    {
        action();
        new DispatcherTimer(interval, DispatcherPriority.Background, (_, _) => action(), Dispatcher).Start();
    }

    private void OnPreferenceChanged(object sender, UserPreferenceChangedEventArgs e) => Dispatcher.BeginInvoke(() =>
    {
        model.ThemeChanged();
        if (strip is not null) Theme.Apply(strip.Resources);
        if (flyout is not null) Theme.Apply(flyout.Resources);
    });

    /// <summary>Biểu tượng ở khay là đường lùi khi thanh nhỏ không có chỗ hiện.</summary>
    private void AddTrayIcon()
    {
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add(Tr("Mở bảng theo dõi", "Open panel"), null, (_, _) => TogglePanel());
        menu.Items.Add(Tr("Thử thông báo", "Test notification"), null, (_, _) => Enqueue(new(AlertKind.Info, Agent.Claude, "", "LappgNotch", Tr("Thông báo thử", "Test notification"), Tr("Thông báo của trợ lý sẽ hiện ở đây", "Assistant notifications will appear here"))));
        menu.Items.Add(new Forms.ToolStripSeparator());
        var toClaude = new Forms.ToolStripMenuItem(Tr("Kết nối Claude Code", "Connect Claude Code"), null, (_, _) => Connect(Agent.Claude, !model.IsClaudeConnected));
        var toHermes = new Forms.ToolStripMenuItem(Tr("Kết nối Hermes", "Connect Hermes"), null, (_, _) => Connect(Agent.Hermes, !model.IsHermesConnected));
        menu.Items.Add(toClaude);
        menu.Items.Add(toHermes);
        menu.Opening += (_, _) =>
        {
            ReadConnections(model.ConnectionError);
            (toClaude.Checked, toHermes.Checked) = (model.IsClaudeConnected, model.IsHermesConnected);
            toHermes.Visible = model.HasHermes || model.IsHermesConnected;
            toHermes.Enabled = !isChangingHermes;
        };
        var replaces = new Forms.ToolStripMenuItem(Tr("Thay thông báo của Windows", "Replace Windows notifications")) { Checked = ReplacesToasts, CheckOnClick = true };
        replaces.CheckedChanged += (_, _) => ReplacesToasts = replaces.Checked;
        menu.Items.Add(replaces);
        menu.Items.Add(new Forms.ToolStripSeparator());
        var reports = new Forms.ToolStripMenuItem(Tr("Báo khi mạng đổi", "Notify when the network changes")) { Checked = ReportsNetwork, CheckOnClick = true };
        reports.CheckedChanged += (_, _) => ReportsNetwork = reports.Checked;
        menu.Items.Add(reports);
        var checks = new Forms.ToolStripMenuItem(Tr("Kiểm tra có Internet thật", "Check for a working Internet connection"))
        {
            Checked = ChecksInternet, CheckOnClick = true, ToolTipText = Tr("Tải một trang nhỏ của Microsoft mỗi 5 phút và mỗi lần đổi mạng", "Loads a small Microsoft page every 5 minutes and after each network change"),
        };
        checks.CheckedChanged += (_, _) => ChecksInternet = checks.Checked;
        menu.Items.Add(checks);
        menu.Items.Add(Tr("Hồ sơ mạng…", "Network profiles…"), null, (_, _) => OpenProfiles());
        var scripts = new Forms.ToolStripMenuItem(Tr("Chạy lệnh khi mạng đổi", "Run scripts when the network changes")) { Checked = model.Tools.RunsScripts, CheckOnClick = true, ToolTipText = Tr("Chạy các tệp .cmd, .bat, .ps1, .exe trong thư mục network.d", "Runs the .cmd, .bat, .ps1 and .exe files in the network.d folder") };
        scripts.CheckedChanged += (_, _) => model.Tools.RunsScripts = scripts.Checked;
        menu.Items.Add(scripts);
        menu.Items.Add(Tr("Mở thư mục network.d", "Open the network.d folder"), null, (_, _) => model.Tools.OpenScriptFolder());
        menu.Items.Add(new Forms.ToolStripSeparator());
        AddUpdateItems(menu);
        menu.Items.Add(LanguageMenu());
        menu.Items.Add(Tr("Thoát LappgNotch", "Quit LappgNotch"), null, (_, _) => Shutdown());
        using var icon = typeof(App).Assembly.GetManifestResourceStream("app.ico")!;
        tray = new() { Icon = new System.Drawing.Icon(icon, Forms.SystemInformation.SmallIconSize), Text = "LappgNotch", ContextMenuStrip = menu, Visible = true };
        tray.MouseClick += (_, e) => { if (e.Button == Forms.MouseButtons.Left) TogglePanel(); };
    }

    private void FollowTaskbar()
    {
        var taskbar = Taskbar.Read();
        // Explorer khởi động lại: thanh tác vụ cũ mất và kéo theo cửa sổ nó làm chủ.
        if (strip is not null && (strip.TaskbarHandle != taskbar?.Handle || !Native.IsWindow(strip.Handle)))
        {
            var old = strip;
            strip = null;
            old.Close();
        }
        if (taskbar is null) return;
        if (strip is null)
        {
            strip = new StripWindow(model, taskbar.Handle);
            occupied = null;
            stripCreatedAt = Environment.TickCount64;
            strip.Clicked += TogglePanel;
            // Chữ dài ra thì cửa sổ nở sang phải: dời ngay, không đợi nhịp sau, để không đè lên khay hệ thống.
            strip.SizeChanged += (_, _) => Dispatcher.BeginInvoke(FollowTaskbar, DispatcherPriority.Loaded);
            strip.Show();
        }
        // Explorer vừa chạy lại thì thanh tác vụ còn trống: đợi nó vẽ xong nút, quá lâu thì cứ hiện.
        var isReady = occupied is not null || Environment.TickCount64 - stripCreatedAt > 20_000;
        strip.Follow(isReady ? taskbar : taskbar with { IsCovered = true }, occupied);
    }

    private async void ReadButtons()
    {
        if (isReadingButtons || Taskbar.Read() is not { } taskbar) return;
        isReadingButtons = true;
        try
        {
            var edge = await Task.Run(() => TaskbarButtons.RightEdge(taskbar));
            if (strip?.TaskbarHandle == taskbar.Handle) occupied = edge;
        }
        finally { isReadingButtons = false; }
    }

    internal void TogglePanel()
    {
        // Bấm vào thanh nhỏ khi bảng đang mở: bảng vừa tự đóng vì mất focus, đừng mở lại.
        if (flyout is not null) { flyout.Close(); return; }
        if (Environment.TickCount64 - flyoutClosedAt < 250) return;
        Open(FlyoutKind.Dashboard);
    }

    private void SyncToasts()
    {
        if (ReplacesToasts)
        {
            AppLookup.Warm();
            toasts ??= new(OnToast, () => flyout is null or { Kind: FlyoutKind.Toast });
        }
        else
        {
            toasts?.Dispose();
            toasts = null;
            // Không còn ai báo banner hết giờ để đóng nó.
            if (flyout is { Kind: FlyoutKind.Toast }) flyout.Close();
        }
    }

    private async void OnToast(Toast? toast)
    {
        if (toast is null)
        {
            // Banner hết giờ thì thôi, trừ khi người dùng đang rê chuột đọc.
            if (flyout is { Kind: FlyoutKind.Toast } old)
            {
                if (old.IsMouseOver) old.MouseLeave += (_, _) => old.Close(); else old.Close();
            }
            return;
        }
        // Lần đầu gặp một app phải dò danh sách app; quá lâu thì hiện trước, biểu tượng tới sau.
        var icon = AppLookup.Prepare(toast.App);
        await Task.WhenAny(icon, Task.Delay(400));
        if (!icon.IsCompleted) _ = icon.ContinueWith(_ => Dispatcher.BeginInvoke(model.Refresh), TaskScheduler.Default);
        model.Show(toast);
        if (flyout is not null || toasts?.Current != toast) return;
        Open(FlyoutKind.Toast);
        if (flyout is not null) flyout.MessageClicked += () => { if (toasts?.Open() != true) OpenNotificationCenter(); };
    }

    private static void OpenNotificationCenter() =>
        System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("ms-actioncenter:") { UseShellExecute = true });

    private ProfilesWindow? profiles;

    internal ProfilesWindow OpenProfiles()
    {
        if (profiles is null)
        {
            profiles = new(model.Tools);
            profiles.Closed += (_, _) => profiles = null;
            profiles.Show();
        }
        profiles.Activate();
        return profiles;
    }

    /// <summary>Tin về mạng hiện vài giây ở thanh nhỏ; sự cố thì ở lại cho tới khi hết.</summary>
    private void OnNetworkEvent(NetworkEvent change)
    {
        model.Show(change);
        model.Tools.Refresh();
        model.Tools.RunScripts(change, model.Network, message => tray?.ShowBalloonTip(5000, Tr("Lệnh khi mạng đổi bị lỗi", "A network change script failed"), message, Forms.ToolTipIcon.Warning));
        networkTimer?.Stop();
        networkTimer = new(TimeSpan.FromSeconds(4), DispatcherPriority.Background, (_, _) => { networkTimer?.Stop(); model.Show((NetworkEvent?)null); }, Dispatcher);
    }

    // MARK: Claude và Hermes

    /// <summary>Chạy trên luồng nền của pipe: việc dò cửa sổ không được làm khựng giao diện.</summary>
    private void OnHook(string text)
    {
        if (AgentEvent.Parse(text) is not { } e) return;
        if (e.Origin is null && e.ProcessId > 0 && e.Name is ("SessionStart" or "UserPromptSubmit" or "PermissionRequest"))
        {
            var (window, app) = ProcessTree.FindWindow(e.ProcessId, e.Name == "UserPromptSubmit");
            // Phiên chạy trong app Hermes thì mở đúng cuộc trò chuyện thay vì chỉ đưa app ra trước.
            var link = e.Agent == Agent.Hermes && app.Equals("Hermes", StringComparison.OrdinalIgnoreCase) ? AgentEvent.Link(e.SessionId) : null;
            if (window != 0) e = e with { Origin = new(link, window) };
        }
        Dispatcher.BeginInvoke(() => Receive(e));
    }

    private void Receive(AgentEvent e)
    {
        var alert = store.Handle(e, DateTime.Now);
        model.Show(store.Sessions);
        // Đã trả lời ở phiên rồi thì không nhắc nữa.
        if (flyout is { Kind: FlyoutKind.Alert } open && IsAnswered(model.Alert)) open.Close();
        if (alert is not null) Enqueue(alert);
    }

    private bool IsAnswered(SessionAlert? alert) =>
        alert is { Kind: AlertKind.NeedsInput } && !store.IsWaiting(alert.SessionId);

    private void Enqueue(SessionAlert alert)
    {
        model.Record(alert);
        // Tin mới của cùng phiên thay cho tin cũ chưa kịp hiện.
        alerts.RemoveAll(old => old.SessionId == alert.SessionId && old.Kind != AlertKind.NeedsInput);
        alerts.Add(alert);
        var isUrgent = alert.Kind == AlertKind.NeedsInput && model.Alert?.Kind != AlertKind.NeedsInput;
        // Trợ lý được ưu tiên hơn toast, và việc chờ bạn hơn tin báo xong; tin bị thay vẫn còn trong lịch sử.
        if (flyout is { Kind: FlyoutKind.Toast } || flyout is { Kind: FlyoutKind.Alert } && isUrgent) flyout.Close();
        else ShowNextAlert();
    }

    private void ShowNextAlert()
    {
        // Bảng đang mở thì người dùng đã thấy phiên và số chưa đọc ở đó.
        if (flyout is { Kind: FlyoutKind.Dashboard }) { alerts.Clear(); return; }
        if (flyout is not null) return;
        alerts.RemoveAll(IsAnswered);
        if (IsFullScreen()) alerts.Clear();
        if ((alerts.Find(alert => alert.Kind == AlertKind.NeedsInput) ?? alerts.FirstOrDefault()) is { } alert)
        {
            alerts.Remove(alert);
            model.Show(alert);
            Open(FlyoutKind.Alert);
            var isUrgent = alert.Kind is AlertKind.NeedsInput or AlertKind.Failed;
            (isUrgent ? System.Media.SystemSounds.Exclamation : System.Media.SystemSounds.Asterisk).Play();
            var seconds = isUrgent ? 12 : alerts.Count > 0 ? 3 : 6;
            alertTimer = new DispatcherTimer(TimeSpan.FromSeconds(seconds), DispatcherPriority.Normal, (_, _) =>
            {
                if (flyout is { IsMouseOver: false }) flyout.Close(); // đang rê chuột đọc thì hỏi lại ở nhịp sau
            }, Dispatcher);
        }
    }

    internal void CloseAlerts()
    {
        alerts.Clear();
        flyout?.Close();
    }

    /// <summary>Đang chơi game, xem phim hay trình chiếu toàn màn hình: chỉ ghi vào lịch sử.</summary>
    private static bool IsFullScreen() => Native.SHQueryUserNotificationState(out var state) == 0 && state is (2 or 3 or 4);

    internal static void OpenOrigin(Origin origin)
    {
        if (origin.Link is { } link)
        {
            try
            {
                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(link) { UseShellExecute = true });
                return;
            }
            catch (System.ComponentModel.Win32Exception) { } // không có app nào nhận link này
        }
        if (!Native.IsWindow(origin.Window)) return;
        if (Native.IsIconic(origin.Window)) Native.ShowWindow(origin.Window, 9);
        Native.SetForegroundWindow(origin.Window);
    }

    private static void OpenHistory(HistoryItem item)
    {
        if (item.Alert is { } alert) { if (alert.Origin is { } origin) OpenOrigin(origin); }
        else if (!AppLookup.Open(item.App)) OpenNotificationCenter();
    }

    internal async void Connect(Agent agent, bool connect)
    {
        string? message = null;
        try
        {
            if (agent == Agent.Claude) { if (connect) claude.Install(); else claude.Uninstall(); }
            else if (!isChangingHermes)
            {
                isChangingHermes = true;
                try { await Task.Run(connect ? hermes.Install : hermes.Uninstall); }
                finally { isChangingHermes = false; }
            }
        }
        catch (Exception error) when (IsExpected(error)) { message = error.Message; }
        ReadConnections(message);
        if (message is not null) tray?.ShowBalloonTip(5000, Tr($"Không đổi được kết nối {agent}", $"The {agent} connection could not be changed"), message, Forms.ToolTipIcon.Warning);
    }

    private void ReadConnections(string? error = null) =>
        model.SetConnections(claude.IsInstalled, hermes.IsInstalled, hermes.IsAvailable, error);

    private static bool IsExpected(Exception error) => error is System.IO.IOException or System.IO.InvalidDataException
        or UnauthorizedAccessException or InvalidOperationException or System.ComponentModel.Win32Exception;

    internal bool KeepsFlyoutOpen { get; set; }

    private void Open(FlyoutKind kind)
    {
        if (Taskbar.Read() is not { } taskbar) return;
        var window = new FlyoutWindow(model, kind) { KeepsOpen = KeepsFlyoutOpen };
        window.Closed += (_, _) =>
        {
            flyoutClosedAt = Environment.TickCount64;
            alertTimer?.Stop();
            if (flyout == window) flyout = null;
            Dispatcher.BeginInvoke(ShowNextAlert);
        };
        window.OriginClicked += OpenOrigin;
        window.HistoryClicked += OpenHistory;
        window.LogInClicked += () => System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(NetworkMonitor.LoginUrl) { UseShellExecute = true });
        window.ConnectClicked += agent => Connect(agent, true);
        flyout = window;
        var anchor = strip is { IsVisible: true } ? strip.Bounds : taskbar.Tray ?? taskbar.Bounds;
        window.ShowNear(anchor, taskbar);
    }
}
