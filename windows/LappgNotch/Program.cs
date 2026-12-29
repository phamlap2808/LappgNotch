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
        _ => RunApp(args),
    };

    private static int RunApp(string[] args)
    {
        // Trước khi nạp giao diện. Bài tự kiểm tra so với chữ tiếng Việt, trừ khi được gọi bằng LAPPG_LANG=en.
        if ((App.Language ?? (args is ["--shots", _] ? "vi" : null)) is { } language) Lang.IsVietnamese = language == "vi";
        var app = new App();
        app.InitializeComponent();
        return app.Run();
    }
}
