// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

using System.Net.NetworkInformation;
using System.Runtime.InteropServices;

namespace LappgNotch;

internal sealed record Snapshot(double? Cpu, double? Gpu, double? Memory, double? Down, double? Up, double? Battery, bool IsPluggedIn);

/// <summary>Đo tải hệ thống. CPU và mạng là hiệu giữa hai lần gọi liên tiếp. Gọi từ một luồng.</summary>
internal sealed class SystemSampler
{
    private (long Idle, long Total)? lastCpu;
    private (long Down, long Up, long Tick)? lastNetwork;
    private readonly nint gpuQuery, gpuCounter;

    public SystemSampler()
    {
        if (Native.PdhOpenQuery(0, 0, out gpuQuery) != 0) return;
        if (Native.PdhAddEnglishCounter(gpuQuery, @"\GPU Engine(*engtype_3D)\Utilization Percentage", 0, out gpuCounter) != 0) gpuCounter = 0;
    }

    public Snapshot Sample()
    {
        var (down, up) = Network();
        double? battery = null;
        var isPluggedIn = false;
        if (Native.GetSystemPowerStatus(out var power))
        {
            isPluggedIn = power.AcLine == 1;
            // 128: máy không có pin; 255: không rõ.
            if ((power.Flag & 128) == 0 && power.Percent <= 100) battery = power.Percent / 100.0;
        }
        return new(Cpu(), Gpu(), Memory(), down, up, battery, isPluggedIn);
    }

    private double? Cpu()
    {
        if (!Native.GetSystemTimes(out var idle, out var kernel, out var user)) return null;
        var now = (Idle: idle, Total: kernel + user); // thời gian kernel đã gồm idle
        var last = lastCpu;
        lastCpu = now;
        if (last is not { } l || now.Total <= l.Total) return null;
        return Math.Clamp(1 - (double)(now.Idle - l.Idle) / (now.Total - l.Total), 0, 1);
    }

    private static double? Memory()
    {
        var status = new Native.MemoryStatus { Length = Marshal.SizeOf<Native.MemoryStatus>() };
        return Native.GlobalMemoryStatusEx(ref status) ? 1 - (double)status.AvailablePhysical / status.TotalPhysical : null;
    }

    private (double? Down, double? Up) Network()
    {
        long down = 0, up = 0;
        try
        {
            foreach (var card in NetworkInterface.GetAllNetworkInterfaces())
            {
                // Chỉ card thật: VPN và switch ảo đếm lại cùng một lưu lượng.
                if (card.OperationalStatus != OperationalStatus.Up
                    || card.NetworkInterfaceType is not (NetworkInterfaceType.Ethernet or NetworkInterfaceType.Wireless80211)
                    || card.Description.Contains("Virtual", StringComparison.OrdinalIgnoreCase)) continue;
                var stats = card.GetIPStatistics();
                down += stats.BytesReceived;
                up += stats.BytesSent;
            }
        }
        catch (NetworkInformationException) { return (null, null); }
        var now = (Down: down, Up: up, Tick: Environment.TickCount64);
        var last = lastNetwork;
        lastNetwork = now;
        if (last is not { } l || now.Tick <= l.Tick || down < l.Down || up < l.Up) return (null, null);
        var seconds = (now.Tick - l.Tick) / 1000.0;
        return ((down - l.Down) / seconds, (up - l.Up) / seconds);
    }

    /// <summary>Tổng phần 3D của mọi tiến trình, giống con số trong Task Manager.</summary>
    private unsafe double? Gpu()
    {
        const uint asDouble = 0x200, moreData = 0x800007D2;
        if (gpuCounter == 0 || Native.PdhCollectQueryData(gpuQuery) != 0) return null;
        uint size = 0;
        if (Native.PdhGetFormattedCounterArray(gpuCounter, asDouble, ref size, out _, null) != moreData) return null;
        var buffer = new byte[size];
        fixed (byte* pointer = buffer)
        {
            if (Native.PdhGetFormattedCounterArray(gpuCounter, asDouble, ref size, out var count, pointer) != 0) return null;
            double total = 0;
            foreach (var item in new ReadOnlySpan<Native.CounterItem>(pointer, (int)count))
                if (item.Status is 0 or 1) total += item.Value;
            return Math.Clamp(total / 100, 0, 1);
        }
    }
}
