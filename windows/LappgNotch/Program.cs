// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

namespace LappgNotch;

internal static class Program
{
    /// <summary>Hook chạy sau mỗi lần Claude dùng công cụ, nên phải thoát trước khi nạp WPF.</summary>
    [STAThread]
    private static int Main(string[] args) => args switch
    {
        [HookInstaller.Argument] => HookPipe.Forward(),
        [NetworkConfigurator.ApplyArgument, _] or [NetworkConfigurator.RestoreArgument] => NetworkConfigurator.Run(args),
        _ => RunApp(),
    };

    private static int RunApp()
    {
        Lang.IsVietnamese = App.Language == "vi"; // trước khi nạp giao diện
        var app = new App();
        app.InitializeComponent();
        return app.Run();
    }
}
