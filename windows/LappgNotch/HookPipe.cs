// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.IO;
using System.IO.Pipes;
using System.Text;

namespace LappgNotch;

/// <summary>Kênh nội bộ giữa hook và app. Chỉ tài khoản đang đăng nhập mở được.</summary>
internal static class HookPipe
{
    private const int Listeners = 4, MaxBytes = 16 << 20;

    public static string Name => $"LappgNotch-{Environment.GetEnvironmentVariable("USERNAME")?.ToLowerInvariant()}";

    /// <summary>
    /// `LappgNotch.exe --hook`: chuyển JSON từ stdin sang app. Không in gì vì với vài sự kiện, Claude đọc stdout của hook
    /// vào ngữ cảnh. Luôn thoát mã 0: app không chạy thì Claude vẫn làm việc bình thường.
    /// </summary>
    public static int Forward()
    {
        try
        {
            using var input = Console.OpenStandardInput();
            var data = new MemoryStream();
            data.Write(Encoding.UTF8.GetBytes(
                $"lappg1\t{Environment.GetEnvironmentVariable("CLAUDE_CODE_HOST_SESSION_ID")}\t{ProcessTree.Parent(Environment.ProcessId)}\n"));
            input.CopyTo(data);
            // Trả về ngay khi app không chạy, khác với Connect vốn chờ hết giờ.
            if (!Native.WaitNamedPipe($@"\\.\pipe\{Name}", 500)) return 0;
            using var pipe = new NamedPipeClientStream(".", Name, PipeDirection.Out);
            pipe.Connect(500);
            pipe.Write(data.GetBuffer(), 0, (int)data.Length);
        }
        catch (Exception error) when (error is IOException or TimeoutException or UnauthorizedAccessException) { }
        return 0;
    }

    /// <summary>Nghe tới khi app thoát. `received` được gọi trên luồng nền.</summary>
    public static void Listen(Action<string> received, CancellationToken stop)
    {
        for (var i = 0; i < Listeners; i++) _ = Task.Run(Loop, stop);

        async Task Loop()
        {
            while (!stop.IsCancellationRequested)
            {
                try
                {
                    // InOut vì Python mở pipe ở chế độ đọc và ghi.
                    await using var pipe = new NamedPipeServerStream(Name, PipeDirection.InOut, Listeners, PipeTransmissionMode.Byte,
                        PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly, 1 << 16, 0);
                    await pipe.WaitForConnectionAsync(stop);
                    using var timeout = CancellationTokenSource.CreateLinkedTokenSource(stop);
                    timeout.CancelAfter(TimeSpan.FromSeconds(3));
                    var data = new MemoryStream();
                    var buffer = new byte[1 << 16];
                    int count;
                    while ((count = await pipe.ReadAsync(buffer, timeout.Token)) > 0 && data.Length < MaxBytes) data.Write(buffer, 0, count);
                    received(Encoding.UTF8.GetString(data.GetBuffer(), 0, (int)data.Length));
                }
                catch (OperationCanceledException) { }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException) { await Task.Delay(1000, CancellationToken.None); }
            }
        }
    }
}
