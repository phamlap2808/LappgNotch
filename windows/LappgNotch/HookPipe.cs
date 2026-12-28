// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.IO;
using System.IO.Pipes;
using System.Text;
using System.Threading.Channels;

namespace LappgNotch;

/// <summary>Kênh nội bộ giữa hook và app. Chỉ tài khoản đang đăng nhập mở được.</summary>
internal static class HookPipe
{
    private const int MaxBytes = 16 << 20;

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
            Send(data.GetBuffer().AsSpan(0, (int)data.Length));
        }
        catch (Exception error) when (error is IOException or TimeoutException or UnauthorizedAccessException) { }
        return 0;
    }

    public static void Send(ReadOnlySpan<byte> data)
    {
        using var pipe = new NamedPipeClientStream(".", Name, PipeDirection.Out);
        pipe.Connect(500);
        pipe.Write(data);
        // Đóng trước khi app kịp nhận kết nối thì Windows bỏ luôn dữ liệu, nên đợi app đọc xong.
        pipe.WaitForPipeDrain();
    }

    /// <summary>
    /// Nghe tới khi app thoát. `received` được gọi trên luồng nền, theo đúng thứ tự các hook kết nối: mỗi lúc chỉ một pipe
    /// chờ kết nối, còn việc đọc thì chạy song song để hook sau không phải đợi hook trước.
    /// </summary>
    public static void Listen(Action<string> received, CancellationToken stop)
    {
        var queue = Channel.CreateUnbounded<Task<string?>>();
        _ = Task.Run(Accept, stop);
        _ = Task.Run(Deliver, stop);

        async Task Accept()
        {
            NamedPipeServerStream? next = null;
            while (!stop.IsCancellationRequested)
            {
                try
                {
                    var pipe = next ?? Create();
                    next = null;
                    try { await pipe.WaitForConnectionAsync(stop); }
                    catch { await pipe.DisposeAsync(); throw; }
                    // Mở sẵn pipe kế tiếp trước khi đọc, để không lúc nào hook thấy pipe biến mất.
                    try { next = Create(); }
                    finally { queue.Writer.TryWrite(Read(pipe)); }
                }
                catch (OperationCanceledException) { }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException) { await Task.Delay(100, CancellationToken.None); }
            }
        }

        // InOut vì Python mở pipe ở chế độ đọc và ghi.
        static NamedPipeServerStream Create() => new(Name, PipeDirection.InOut, NamedPipeServerStream.MaxAllowedServerInstances,
            PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly, 1 << 16, 0);

        async Task Deliver()
        {
            await foreach (var message in queue.Reader.ReadAllAsync(stop))
                if (await message is { } text) received(text);
        }

        async Task<string?> Read(NamedPipeServerStream pipe)
        {
            await using var _ = pipe;
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(stop);
            timeout.CancelAfter(TimeSpan.FromSeconds(3));
            try
            {
                var data = new MemoryStream();
                var buffer = new byte[1 << 16];
                int count;
                while ((count = await pipe.ReadAsync(buffer, timeout.Token)) > 0 && data.Length < MaxBytes) data.Write(buffer, 0, count);
                return Encoding.UTF8.GetString(data.GetBuffer(), 0, (int)data.Length);
            }
            catch (Exception error) when (error is IOException or OperationCanceledException) { return null; }
        }
    }
}
