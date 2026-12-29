// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;

namespace LappgNotch;

/// <summary>Tạo, sửa, xoá hồ sơ mạng. Chỉ lưu; việc đổi mạng nằm ở tab Mạng.</summary>
internal partial class ProfilesWindow : Window
{
    private readonly NetworkTools tools;
    private Guid editing;

    public ProfilesWindow(NetworkTools tools)
    {
        this.tools = tools;
        InitializeComponent();
        UseTheme(this);
        List.AddHandler(ButtonBase.ClickEvent, new RoutedEventHandler(OnRowClick));
        Add.Click += (_, _) => Edit(new(Guid.NewGuid(), "", NetworkConfigurator.Cards().FirstOrDefault() ?? "Wi-Fi", new()));
        Save.Click += (_, _) =>
        {
            var profiles = tools.Profiles;
            var index = profiles.FindIndex(profile => profile.Id == editing);
            if (index >= 0) profiles[index] = Result; else profiles.Add(Result);
            tools.Profiles = profiles;
            ShowList();
        };
        Cancel.Click += (_, _) => ShowList();
        foreach (var box in new[] { NameBox, AddressBox, MaskBox, RouterBox, DnsBox }) box.TextChanged += (_, _) => Validate();
        Automatic.Checked += (_, _) => Validate();
        Manual.Checked += (_, _) => Validate();
        ShowList();
    }

    /// <summary>Nút và ô nhập theo kiểu Windows 11, cùng tông sáng tối với bảng.</summary>
    internal static void UseTheme(Window window)
    {
        Theme.Apply(window.Resources);
#pragma warning disable WPF0001 // API còn thử nghiệm của WPF
        window.ThemeMode = Theme.IsTaskbarDark ? ThemeMode.Dark : ThemeMode.Light;
#pragma warning restore WPF0001
        window.Background = (System.Windows.Media.Brush)window.Resources["Panel"];
    }

    private void OnRowClick(object sender, RoutedEventArgs e)
    {
        if (e.OriginalSource is not Button { DataContext: ProfileRow row } button) return;
        if (button.Tag is "edit") { Edit(row.Profile); return; }
        tools.Profiles = [.. tools.Profiles.Where(profile => profile.Id != row.Profile.Id)];
        ShowList();
    }

    private void ShowList()
    {
        List.ItemsSource = tools.Profiles.Select(profile => new ProfileRow(profile, false, true)).ToList();
        (ListPage.Visibility, EditPage.Visibility) = (Visibility.Visible, Visibility.Collapsed);
    }

    internal void Edit(NetworkProfile profile)
    {
        editing = profile.Id;
        NameBox.Text = profile.Name;
        CardBox.ItemsSource = NetworkConfigurator.Cards().Append(profile.Card).Distinct().ToList();
        CardBox.SelectedItem = profile.Card;
        var manual = profile.Settings.Manual;
        (manual is null ? Automatic : Manual).IsChecked = true;
        (AddressBox.Text, MaskBox.Text, RouterBox.Text) = (manual?.Address ?? "", manual?.Mask ?? "255.255.255.0", manual?.Router ?? "");
        DnsBox.Text = profile.Settings.Dns.Replace(",", ", ");
        (ListPage.Visibility, EditPage.Visibility) = (Visibility.Collapsed, Visibility.Visible);
        Validate();
        NameBox.Focus();
    }

    private NetworkProfile Result => new(editing, NameBox.Text.Trim(), CardBox.SelectedItem as string ?? "",
        new(Manual.IsChecked == true ? new(AddressBox.Text.Trim(), MaskBox.Text.Trim(), RouterBox.Text.Trim()) : null, NetworkSettings.JoinDns(DnsBox.Text)));

    private void Validate()
    {
        ManualRows.Visibility = Manual.IsChecked == true ? Visibility.Visible : Visibility.Collapsed;
        var problem = Result.Name.Length == 0 ? Tr("Đặt tên cho hồ sơ", "Name this profile") : Result.Settings.Problem;
        Problem.Text = problem ?? "";
        Save.IsEnabled = problem is null;
    }

    /// <summary>Hỏi mật khẩu Wi-Fi. Mật khẩu chỉ đưa cho Windows, app không lưu.</summary>
    public static string? AskPassword(string network)
    {
        var box = new PasswordBox { Margin = new(0, 12, 0, 16) };
        var join = new Button { Content = Tr("Nối", "Join"), IsDefault = true, Margin = new(8, 0, 0, 0) };
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        buttons.Children.Add(new Button { Content = Tr("Huỷ", "Cancel"), IsCancel = true });
        buttons.Children.Add(join);
        var content = new StackPanel { Margin = new(20, 16, 20, 20) };
        content.Children.Add(new TextBlock { Text = Tr($"Nhập mật khẩu của “{network}”. LappgNotch đưa thẳng cho Windows và không lưu lại.", $"Enter the password for “{network}”. LappgNotch passes it to Windows and does not store it."), TextWrapping = TextWrapping.Wrap });
        content.Children.Add(box);
        content.Children.Add(buttons);
        var window = new Window
        {
            Title = Tr("Mật khẩu Wi-Fi", "Wi-Fi password"), Content = content, Width = 360, SizeToContent = SizeToContent.Height, ResizeMode = ResizeMode.NoResize,
            WindowStartupLocation = WindowStartupLocation.CenterScreen, Topmost = true,
        };
        UseTheme(window);
        join.Click += (_, _) => window.DialogResult = true;
        window.Loaded += (_, _) => box.Focus();
        return window.ShowDialog() == true && box.Password.Length > 0 ? box.Password : null;
    }
}
