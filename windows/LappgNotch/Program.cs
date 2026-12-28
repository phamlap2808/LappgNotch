// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

namespace LappgNotch;

internal static class Program
{
    /// <summary>Hook chạy sau mỗi lần Claude dùng công cụ, nên phải thoát trước khi nạp WPF.</summary>
    [STAThread]
    private static int Main(string[] args) => args is [HookInstaller.Argument] ? HookPipe.Forward() : RunApp();

    private static int RunApp()
    {
        var app = new App();
        app.InitializeComponent();
        return app.Run();
    }
}
